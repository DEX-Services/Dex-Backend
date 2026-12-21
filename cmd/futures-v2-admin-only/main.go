//go:build darwin || linux

// This process only exposes private, authenticated ordinary Futures clearing
// Admin operations; it never boots the standard backend or any of its jobs.
package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/dex/dex-backend/internal/api"
	"github.com/dex/dex-backend/internal/repo"
)

const usage = "usage: futures-v2-admin-only {check|serve} --config /absolute/private.json --config-sha256 <pinned-sha256>"

var unavailable = errors.New("private ordinary Admin configuration or authority unavailable")

type cfg struct {
	Version                                                       int
	Enabled                                                       bool
	Mode, Listen, Release, Issuer, Symbols, ClientURI, ClientSPKI string
	ReleaseEpoch                                                  int64
	MaximumAllocation                                             string
	NotBeforeUTC, ExpiresUTC                                      string
	RoleDSNFile, ReaderDSNFile, TreasuryDSNFile                   string
	CertFile, KeyFile, ClientCAFile, SignerPublicFile             string
}

func readProtected(path string, max int64) ([]byte, error) {
	if !filepath.IsAbs(path) || filepath.Clean(path) != path {
		return nil, unavailable
	}
	dir := filepath.Dir(path)
	real, e := filepath.EvalSymlinks(dir)
	if e != nil || real != dir {
		return nil, unavailable
	}
	opened, e := os.OpenRoot(dir)
	if e != nil {
		return nil, unavailable
	}
	defer opened.Close()
	di, e := opened.Stat(".")
	if e != nil || !di.IsDir() || di.Mode().Perm()&0022 != 0 {
		return nil, unavailable
	}
	owner := uint32(os.Geteuid())
	if sys, ok := di.Sys().(*syscall.Stat_t); !ok || (sys.Uid != owner && sys.Uid != 0) {
		return nil, unavailable
	}
	f, e := opened.OpenFile(filepath.Base(path), syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK|syscall.O_CLOEXEC, 0)
	if e != nil {
		return nil, unavailable
	}
	defer f.Close()
	st, e := f.Stat()
	if e != nil || !st.Mode().IsRegular() || st.Mode().Perm() != 0600 || st.Size() < 1 || st.Size() > max {
		return nil, unavailable
	}
	if sys, ok := st.Sys().(*syscall.Stat_t); !ok || sys.Uid != owner || sys.Nlink != 1 {
		return nil, unavailable
	}
	b, e := io.ReadAll(io.LimitReader(f, max+1))
	if e != nil || int64(len(b)) != st.Size() {
		return nil, unavailable
	}
	return b, nil
}

func load(path, pin string, now time.Time) (cfg, time.Time, error) {
	var c cfg
	var zero time.Time
	h, e := hex.DecodeString(pin)
	if e != nil || len(h) != sha256.Size || hex.EncodeToString(h) != pin {
		return c, zero, unavailable
	}
	b, e := readProtected(path, 64<<10)
	if e != nil {
		return c, zero, e
	}
	sha := sha256.Sum256(b)
	if subtle.ConstantTimeCompare(sha[:], h) != 1 {
		return c, zero, unavailable
	}
	d := json.NewDecoder(bytes.NewReader(b))
	v, e := d.Token()
	if e != nil || v != json.Delim('{') {
		return c, zero, unavailable
	}
	seen := map[string]bool{}
	for d.More() {
		t, e := d.Token()
		n, ok := t.(string)
		n = strings.ToLower(n)
		if e != nil || !ok || seen[n] {
			return c, zero, unavailable
		}
		seen[n] = true
		var raw json.RawMessage
		if d.Decode(&raw) != nil || bytes.Equal(raw, []byte("null")) {
			return c, zero, unavailable
		}
	}
	t, e := d.Token()
	if e != nil || t != json.Delim('}') || d.Decode(new(any)) != io.EOF {
		return c, zero, unavailable
	}
	d = json.NewDecoder(bytes.NewReader(b))
	d.DisallowUnknownFields()
	if d.Decode(&c) != nil || d.Decode(new(any)) != io.EOF || c.Version != 1 {
		return c, zero, unavailable
	}
	if !c.Enabled {
		return c, zero, nil
	}
	a, e := netip.ParseAddrPort(c.Listen)
	if e != nil || a.String() != c.Listen || !a.Addr().Is4() || !a.Addr().IsLoopback() || a.Port() < 1024 ||
		c.RoleDSNFile == "" || c.ReaderDSNFile == "" || c.RoleDSNFile == c.ReaderDSNFile ||
		c.CertFile == "" || c.KeyFile == "" || c.ClientCAFile == "" || c.SignerPublicFile == "" || c.ReleaseEpoch < 1 {
		return c, zero, unavailable
	}
	switch c.Mode {
	case "read-only":
		if c.TreasuryDSNFile != "" || c.MaximumAllocation != "" {
			return c, zero, unavailable
		}
	case "first-allocation":
		if _, ok := api.ParseStandardOrdinaryTreasuryLimit(c.MaximumAllocation); !ok || c.TreasuryDSNFile == "" ||
			c.TreasuryDSNFile == c.RoleDSNFile || c.TreasuryDSNFile == c.ReaderDSNFile {
			return c, zero, unavailable
		}
	default:
		return c, zero, unavailable
	}
	start, e1 := time.Parse(time.RFC3339Nano, c.NotBeforeUTC)
	end, e2 := time.Parse(time.RFC3339Nano, c.ExpiresUTC)
	if e1 != nil || e2 != nil || !strings.HasSuffix(c.NotBeforeUTC, "Z") || !strings.HasSuffix(c.ExpiresUTC, "Z") ||
		start.After(now) || !end.After(now) || end.Sub(start) > 30*time.Minute {
		return c, zero, unavailable
	}
	return c, end, nil
}

func run(ctx context.Context, args []string, out io.Writer) error {
	if len(args) == 0 || (len(args) == 1 && args[0] == "--help") {
		fmt.Fprintln(out, usage+"; off by default")
		return nil
	}
	if len(args) != 5 || (args[0] != "check" && args[0] != "serve") || args[1] != "--config" || args[3] != "--config-sha256" {
		return errors.New(usage)
	}
	c, end, e := load(args[2], args[4], time.Now())
	if e != nil {
		return e
	}
	if !c.Enabled {
		fmt.Fprintln(out, "private ordinary Admin disabled")
		return nil
	}
	runCtx, stop := context.WithDeadline(ctx, end)
	defer stop()
	readDSN := func(path string) (string, error) {
		b, e := readProtected(path, 8192)
		return strings.TrimSpace(string(b)), e
	}
	cert, e := readProtected(c.CertFile, 64<<10)
	if e != nil {
		return e
	}
	key, e := readProtected(c.KeyFile, 32<<10)
	if e != nil {
		return e
	}
	pem, e := readProtected(c.ClientCAFile, 64<<10)
	if e != nil {
		return e
	}
	pub, e := readProtected(c.SignerPublicFile, ed25519.PublicKeySize)
	if e != nil || len(pub) != ed25519.PublicKeySize {
		return unavailable
	}
	pair, e := tls.X509KeyPair(cert, key)
	if e != nil || pair.Leaf == nil {
		return unavailable
	}
	addr, e := netip.ParseAddrPort(c.Listen)
	if e != nil || pair.Leaf.VerifyHostname(addr.Addr().String()) != nil {
		return unavailable
	}
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(pem) {
		return unavailable
	}
	rDSN, e := readDSN(c.RoleDSNFile)
	if e != nil {
		return e
	}
	sDSN, e := readDSN(c.ReaderDSNFile)
	if e != nil || rDSN == sDSN {
		return unavailable
	}
	roles, e := repo.NewPrivateOrdinaryAdminRoleReader(runCtx, rDSN)
	if e != nil {
		return unavailable
	}
	defer roles.Close()
	read, e := repo.NewStandardOrdinaryClearingReader(runCtx, sDSN, c.Symbols, c.Release)
	if e != nil {
		return unavailable
	}
	defer read.Close()
	origin := "https://" + c.Listen
	readCfg := api.StandardOrdinaryClearingAdminConfig{Enabled: true, SymbolsCSV: c.Symbols, Origin: origin, Reader: read}
	funds := api.StandardOrdinaryTreasuryAdminConfig{}
	if c.Mode == "first-allocation" {
		tDSN, e := readDSN(c.TreasuryDSNFile)
		if e != nil || tDSN == rDSN || tDSN == sDSN {
			return unavailable
		}
		m, _ := api.ParseStandardOrdinaryTreasuryLimit(c.MaximumAllocation)
		db, e := repo.NewStandardOrdinaryTreasuryAuthority(runCtx, tDSN, repo.StandardV2WriteScope{ReleaseRef: c.Release, Epoch: c.ReleaseEpoch, SymbolsCSV: c.Symbols})
		if e != nil {
			return unavailable
		}
		defer db.Close()
		funds = api.StandardOrdinaryTreasuryAdminConfig{Enabled: true, SymbolsCSV: c.Symbols, Origin: origin, OperatorMaxRaw: m, Authority: db}
		check, cancel := context.WithTimeout(runCtx, 5*time.Second)
		_, e = db.TreasuryCapabilities(check, m)
		cancel()
		if e != nil {
			return unavailable
		}
	}
	peer := api.OrdinaryAdminOnlyControl{Origin: origin, Release: c.Release, Issuer: c.Issuer, ClientURI: c.ClientURI, ClientSPKI: c.ClientSPKI, Key: ed25519.PublicKey(pub), Roles: roles}
	handler, e := api.NewPrivateOrdinaryAdminHandler(peer, readCfg, funds)
	if e != nil {
		return unavailable
	}
	check, cancel := context.WithTimeout(runCtx, 5*time.Second)
	defer cancel()
	current, e := roles.Profile(check, "admin")
	if e != nil || current.Role != "Super Admin" {
		return unavailable
	}
	if _, e = read.ReadOrdinaryClearingAdmin(check); e != nil || runCtx.Err() != nil {
		return unavailable
	}
	if args[0] == "check" {
		fmt.Fprintln(out, "private ordinary Admin scoped read gates passed; no listener or allocation")
		return nil
	}
	l, e := net.Listen("tcp4", c.Listen)
	if e != nil {
		return unavailable
	}
	defer l.Close()
	server := http.Server{Handler: handler, TLSConfig: &tls.Config{
		MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{pair}, ClientAuth: tls.RequireAndVerifyClientCert,
		ClientCAs: roots, VerifyConnection: peer.VerifyPeer,
		// No shared TLS tickets across separate operator windows.
		SessionTicketsDisabled: true,
	}, ReadHeaderTimeout: 2 * time.Second, ReadTimeout: 5 * time.Second, WriteTimeout: 8 * time.Second, IdleTimeout: 10 * time.Second, MaxHeaderBytes: 8 << 10,
		BaseContext: func(net.Listener) context.Context { return runCtx }}
	done := make(chan struct{})
	go func() {
		select {
		case <-runCtx.Done():
			x, c := context.WithTimeout(context.Background(), 2*time.Second)
			defer c()
			_ = server.Shutdown(x)
			_ = server.Close()
		case <-done:
		}
	}()
	defer close(done)
	fmt.Fprintln(out, "PRIVATE_ORDINARY_ADMIN_ONLY_STARTED")
	e = server.ServeTLS(l, "", "")
	if e != nil && !errors.Is(e, http.ErrServerClosed) {
		return unavailable
	}
	fmt.Fprintln(out, "PRIVATE_ORDINARY_ADMIN_ONLY_STOPPED")
	return nil
}

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if e := run(ctx, os.Args[1:], os.Stderr); e != nil {
		fmt.Fprintln(os.Stderr, e)
		os.Exit(1)
	}
}
