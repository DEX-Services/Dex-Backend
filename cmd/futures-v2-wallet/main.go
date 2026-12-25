// Command futures-v2-wallet is the private, default-off ordinary Futures V2
// settlement listener. The public backend and legacy matcher do not start it.
package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/dex/dex-backend/internal/api"
	"github.com/dex/dex-backend/internal/repo"
)

const configLimit = 64 << 10

type grantConfig struct {
	Contract     string `json:"contract"`
	Writer       string `json:"writer"`
	ClientURI    string `json:"clientURI"`
	ReleaseRef   string `json:"releaseRef"`
	ReleaseEpoch int64  `json:"releaseEpoch"`
}

type recoveryConfig struct {
	Enabled             bool   `json:"enabled"`
	DatabaseDSNFile     string `json:"databaseDSNFile"`
	SignerPublicKeyFile string `json:"signerPublicKeyFile"`
}

type ownedAuthorityConfig struct {
	Enabled         bool   `json:"enabled"`
	DatabaseDSNFile string `json:"databaseDSNFile"`
}

type openingResolverConfig struct {
	Enabled         bool   `json:"enabled"`
	DatabaseDSNFile string `json:"databaseDSNFile"`
}

type ownedCancelConfig struct {
	Enabled         bool   `json:"enabled"`
	ResolverDSNFile string `json:"resolverDSNFile"`
	ExecutorDSNFile string `json:"executorDSNFile"`
}

type approvedCloseConfig struct {
	Enabled             bool   `json:"enabled"`
	PrepareDSNFile      string `json:"prepareDSNFile"`
	ExecuteDSNFile      string `json:"executeDSNFile"`
	ConfirmDSNFile      string `json:"confirmDSNFile"`
	SignerPublicKeyFile string `json:"signerPublicKeyFile"`
}

type publicationConfig struct {
	Enabled         bool                             `json:"enabled"`
	DatabaseDSNFile string                           `json:"databaseDSNFile"`
	Grants          []api.StandardV2PublicationGrant `json:"grants"`
}

type config struct {
	Version                    int                               `json:"version"`
	Enabled                    bool                              `json:"enabled"`
	Listen                     string                            `json:"listen"`
	ServerName                 string                            `json:"serverName"`
	ServerURI                  string                            `json:"serverURI"`
	CertificateFile            string                            `json:"certificateFile"`
	PrivateKeyFile             string                            `json:"privateKeyFile"`
	ServerCAFile               string                            `json:"serverCAFile"`
	ClientCAFile               string                            `json:"clientCAFile"`
	DatabaseDSNFile            string                            `json:"databaseDSNFile"`
	OwnedOpeningSettlement     bool                              `json:"ownedOpeningSettlement,omitempty"`
	Grants                     []grantConfig                     `json:"grants"`
	Recovery                   *recoveryConfig                   `json:"recovery,omitempty"`
	OwnedAuthority             *ownedAuthorityConfig             `json:"ownedAuthority,omitempty"`
	OpeningResolver            *openingResolverConfig            `json:"openingResolver,omitempty"`
	OwnedCancel                *ownedCancelConfig                `json:"ownedCancel,omitempty"`
	ApprovedClose              *approvedCloseConfig              `json:"approvedClose,omitempty"`
	Publication                *publicationConfig                `json:"publication,omitempty"`
	DedicatedV3                *dedicatedV3Config                `json:"dedicatedV3,omitempty"`
	DedicatedBI2XV4            *dedicatedBI2XV4Config            `json:"dedicatedBI2XV4,omitempty"`
	DedicatedBI2XV4Exit        *dedicatedBI2XV4ExitConfig        `json:"dedicatedBI2XV4Exit,omitempty"`
	DedicatedNativePrestate    *dedicatedNativePrestateConfig    `json:"dedicatedNativePrestate,omitempty"`
	DedicatedFeeV5Current      *dedicatedFeeV5CurrentConfig      `json:"dedicatedFeeV5Current,omitempty"`
	DedicatedHistoricalRelease *dedicatedHistoricalReleaseConfig `json:"dedicatedHistoricalRelease,omitempty"`
	DedicatedFeeV5Exit         *dedicatedFeeV5ExitConfig         `json:"dedicatedFeeV5Exit,omitempty"`
	DedicatedCrossV6Read       *dedicatedCrossV6ReadConfig       `json:"dedicatedCrossV6Read,omitempty"`
}

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := run(ctx, os.Args[1:], os.Stderr); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(ctx context.Context, args []string, status io.Writer) error {
	if len(args) == 0 {
		fmt.Fprintln(status, "Futures V2 private wallet listener disabled (no startup arguments)")
		return nil
	}
	if len(args) != 3 || (args[0] != "check" && args[0] != "serve") || args[1] != "-config" {
		return errors.New("usage: futures-v2-wallet {check|serve} -config /absolute/config.json")
	}
	cfg, err := loadConfig(args[2])
	if err != nil {
		return err
	}
	if cfg.DedicatedCrossV6Read != nil {
		return runDedicatedCrossV6Read(ctx, args[0], cfg, status)
	}
	if cfg.DedicatedFeeV5Exit != nil {
		return runDedicatedFeeV5Exit(ctx, args[0], cfg, status)
	}
	if cfg.DedicatedHistoricalRelease != nil {
		return runDedicatedHistoricalRelease(ctx, args[0], cfg, status)
	}
	if cfg.DedicatedFeeV5Current != nil {
		return runDedicatedFeeV5Current(ctx, args[0], cfg, status)
	}
	if cfg.DedicatedNativePrestate != nil {
		return runDedicatedNativePrestate(ctx, args[0], cfg, status)
	}
	if cfg.DedicatedBI2XV4Exit != nil {
		return runDedicatedBI2XV4Exit(ctx, args[0], cfg, status)
	}
	if cfg.DedicatedBI2XV4 != nil {
		return runDedicatedBI2XV4(ctx, args[0], cfg, status)
	}
	if cfg.DedicatedV3 != nil {
		return runDedicatedV3(ctx, args[0], cfg, status)
	}
	if args[0] == "serve" && !cfg.Enabled {
		fmt.Fprintln(status, "Futures V2 private wallet listener disabled by config")
		return nil
	}
	authority, handler, tc, err := prepare(ctx, cfg)
	if err != nil {
		return err
	}
	defer authority.Close()
	if cfg.Recovery != nil && cfg.Recovery.Enabled {
		reader, endpoint, err := prepareRecovery(ctx, cfg)
		if err != nil {
			return err
		}
		defer reader.Close()
		mux := http.NewServeMux()
		mux.Handle(api.StandardFuturesV2RecoveryPath, endpoint)
		mux.Handle("/", handler)
		handler = mux
	}
	if cfg.OwnedAuthority != nil && cfg.OwnedAuthority.Enabled {
		client, endpoint, err := prepareOwnedAuthority(ctx, cfg)
		if err != nil {
			return err
		}
		defer client.Close()
		mux := http.NewServeMux()
		mux.Handle(api.StandardFuturesV2OwnedPath, endpoint)
		mux.Handle("/", handler)
		handler = mux
	}
	if cfg.OpeningResolver != nil && cfg.OpeningResolver.Enabled {
		reader, endpoint, err := prepareOpeningResolver(ctx, cfg)
		if err != nil {
			return err
		}
		defer reader.Close()
		mux := http.NewServeMux()
		mux.Handle(api.StandardFuturesV2OpeningResolvePath, endpoint)
		mux.Handle("/", handler)
		handler = mux
	}
	if cfg.OwnedCancel != nil && cfg.OwnedCancel.Enabled {
		reader, read, err := prepareOwnedCancel(ctx, cfg, false)
		if err != nil {
			return err
		}
		defer reader.Close()
		exec, write, err := prepareOwnedCancel(ctx, cfg, true)
		if err != nil {
			return err
		}
		defer exec.Close()
		mux := http.NewServeMux()
		mux.Handle(api.StandardFuturesV2OwnedCancelResolvePath, read)
		mux.Handle(api.StandardFuturesV2OwnedCancelExecutePath, write)
		mux.Handle("/", handler)
		handler = mux
	}
	if cfg.ApprovedClose != nil && cfg.ApprovedClose.Enabled {
		endpoint, done, err := prepareApprovedClose(ctx, cfg)
		if err != nil {
			return err
		}
		defer done()
		mux := http.NewServeMux()
		mux.Handle(api.StandardV2OwnedClosePreparePath, endpoint)
		mux.Handle(api.StandardV2OwnedCloseExecutePath, endpoint)
		mux.Handle(api.StandardV2OwnedCloseConfirmPath, endpoint)
		mux.Handle("/", handler)
		handler = mux
	}
	if cfg.Publication != nil && cfg.Publication.Enabled {
		client, endpoint, err := preparePublication(ctx, cfg)
		if err != nil {
			return err
		}
		defer client.Close()
		mux := http.NewServeMux()
		mux.Handle(api.StandardFuturesV2PublicationPath, endpoint)
		mux.Handle("/", handler)
		handler = mux
	}
	if args[0] == "check" {
		fmt.Fprintln(status, "Futures V2 wallet TLS and read-only database admission checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, handler, status)
}

func loadConfig(path string) (config, error) {
	var cfg config
	raw, err := readProtectedFile(path, configLimit, true)
	if err != nil {
		return cfg, errors.New("Futures V2 wallet config must be a protected regular file")
	}
	return decodeWalletConfig(raw)
}

func decodeWalletConfig(raw []byte) (config, error) {
	var cfg config
	if duplicateKeys(raw) != nil {
		return cfg, errors.New("invalid Futures V2 wallet config")
	}
	var fields map[string]json.RawMessage
	if json.Unmarshal(raw, &fields) != nil || fields == nil {
		return cfg, errors.New("invalid Futures V2 wallet config")
	}
	for key, value := range fields {
		if (strings.EqualFold(key, "dedicatedV3") || strings.EqualFold(key, "dedicatedBI2XV4") || strings.EqualFold(key, "dedicatedBI2XV4Exit") || strings.EqualFold(key, "dedicatedNativePrestate") || strings.EqualFold(key, "dedicatedFeeV5Current") || strings.EqualFold(key, "dedicatedHistoricalRelease") || strings.EqualFold(key, "dedicatedFeeV5Exit") || strings.EqualFold(key, "dedicatedCrossV6Read")) && bytes.Equal(bytes.TrimSpace(value), []byte("null")) {
			return cfg, errors.New("invalid dedicated V3 wallet configuration")
		}
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&cfg) != nil || dec.Decode(new(any)) != io.EOF || cfg.Version != 1 {
		return config{}, errors.New("invalid Futures V2 wallet config")
	}
	return cfg, nil
}

// encoding/json otherwise silently lets a later enabled or grant value replace
// the original. Reject duplicates, including case-only aliases, in every object.
func duplicateKeys(raw []byte) error {
	dec := json.NewDecoder(bytes.NewReader(raw))
	var visit func(int) error
	visit = func(depth int) error {
		if depth > 16 {
			return errors.New("wallet config nesting limit")
		}
		value, err := dec.Token()
		if err != nil {
			return err
		}
		switch value {
		case json.Delim('{'):
			seen := map[string]bool{}
			for dec.More() {
				key, err := dec.Token()
				k, ok := key.(string)
				folded := strings.ToLower(k)
				if err != nil || !ok || seen[folded] {
					return errors.New("invalid or duplicate wallet config key")
				}
				seen[folded] = true
				if err = visit(depth + 1); err != nil {
					return err
				}
			}
			_, err = dec.Token()
		case json.Delim('['):
			for dec.More() {
				if err = visit(depth + 1); err != nil {
					return err
				}
			}
			_, err = dec.Token()
		}
		return err
	}
	return visit(0)
}

func readProtectedFile(path string, max int64, secret bool) ([]byte, error) {
	denied := errors.New("file not protected")
	if !filepath.IsAbs(path) || filepath.Clean(path) != path {
		return nil, denied
	}
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() > max ||
		info.Mode().Perm()&022 != 0 || (secret && info.Mode().Perm()&077 != 0) {
		return nil, denied
	}
	if stat, ok := info.Sys().(*syscall.Stat_t); !ok || (stat.Uid != 0 && int(stat.Uid) != os.Geteuid()) {
		return nil, denied
	}
	f, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, denied
	}
	defer f.Close()
	actual, err := f.Stat()
	if err != nil || !os.SameFile(info, actual) || actual.Mode() != info.Mode() {
		return nil, denied
	}
	raw, err := io.ReadAll(io.LimitReader(f, max+1))
	if err != nil || len(raw) == 0 || int64(len(raw)) > max {
		return nil, denied
	}
	return raw, nil
}

func privateIPv4Listen(s string) bool {
	a, err := netip.ParseAddrPort(s)
	return err == nil && a.String() == s && a.Addr().Is4() && a.Port() != 0 &&
		(a.Addr().IsLoopback() || a.Addr().IsPrivate())
}

func serviceURI(raw string) bool {
	u, err := url.Parse(raw)
	return err == nil && u.Scheme == "spiffe" && u.Hostname() == u.Host && u.Host != "" &&
		u.User == nil && u.Path != "" && u.Path != "/" && u.RawPath == "" && u.RawQuery == "" &&
		u.Fragment == "" && !u.ForceQuery && u.Opaque == "" && !strings.Contains(u.Path, "//") && u.String() == raw
}

func prepare(ctx context.Context, cfg config) (*repo.StandardV2SettlementReleaseReader, http.Handler, *tls.Config, error) {
	invalid := errors.New("invalid Futures V2 wallet listener or release scope")
	if !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) < 1 || len(cfg.Grants) > 9 {
		return nil, nil, nil, invalid
	}
	grants := make([]api.StandardV2SettlementEndpointGrant, 0, len(cfg.Grants))
	names := make([]string, 0, len(cfg.Grants))
	clientURIs := make(map[string]bool, len(cfg.Grants))
	ref, epoch := cfg.Grants[0].ReleaseRef, cfg.Grants[0].ReleaseEpoch
	for _, g := range cfg.Grants {
		if g.ReleaseRef != ref || g.ReleaseEpoch != epoch || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI {
			return nil, nil, nil, invalid
		}
		names = append(names, g.Contract)
		clientURIs[g.ClientURI] = true
		grants = append(grants, api.StandardV2SettlementEndpointGrant(g))
	}
	peers, ok := publicationPeers(cfg, names, clientURIs, ref, epoch)
	if !ok {
		return nil, nil, nil, invalid
	}
	for uri := range peers {
		clientURIs[uri] = true
	}
	sort.Strings(names)
	tc, err := serverTLS(cfg, clientURIs)
	if err != nil {
		return nil, nil, nil, err
	}
	if cfg.OwnedOpeningSettlement && (cfg.OwnedAuthority == nil || !cfg.OwnedAuthority.Enabled || cfg.Recovery == nil || !cfg.Recovery.Enabled) {
		return nil, nil, nil, errors.New("owned opening settlement requires canonical owned authority and recovery")
	}
	dsnRole := "bitdx_futures_v2_settlement_caller"
	reader := repo.NewStandardV2SettlementReleaseReader
	if cfg.OwnedOpeningSettlement {
		dsnRole = repo.StandardV2OpeningSettlementRole
		reader = repo.NewStandardV2OpeningSettlementReleaseReader
	}
	dsn, err := databaseDSNForRole(cfg.DatabaseDSNFile, dsnRole)
	if err != nil {
		return nil, nil, nil, err
	}
	probe, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	a, err := reader(probe, dsn, repo.StandardV2WriteScope{
		ReleaseRef: ref, Epoch: epoch, SymbolsCSV: strings.Join(names, ","),
	})
	if err != nil {
		return nil, nil, nil, errors.New("invalid Futures V2 wallet database configuration")
	}
	handler, err := api.NewStandardV2AuthoritativeWalletEndpoint(grants, a)
	if err != nil {
		a.Close()
		return nil, nil, nil, invalid
	}
	for _, contract := range names {
		if _, err = a.Verify(probe, contract, []string{"LIMIT_GTC"}); err != nil {
			a.Close()
			return nil, nil, nil, fmt.Errorf("Futures V2 wallet authority not ready for %s", contract)
		}
	}
	return a, handler, tc, nil
}

func publicationPeers(cfg config, markets []string, matcherURIs map[string]bool, release string, epoch int64) (map[string]bool, bool) {
	if cfg.Publication == nil || !cfg.Publication.Enabled {
		return nil, true
	}
	if len(cfg.Publication.Grants) < 1 || len(cfg.Publication.Grants) > len(markets) {
		return nil, false
	}
	publisherURIs, publisherMarkets := map[string]bool{}, map[string]bool{}
	for _, g := range cfg.Publication.Grants {
		if g.ReleaseRef != release || g.ReleaseEpoch != epoch || !serviceURI(g.ClientURI) ||
			g.ClientURI == cfg.ServerURI || matcherURIs[g.ClientURI] ||
			!slices.Contains(markets, g.Contract) || publisherMarkets[g.Contract] {
			return nil, false
		}
		publisherURIs[g.ClientURI], publisherMarkets[g.Contract] = true, true
	}
	return publisherURIs, true
}

func preparePublication(ctx context.Context, cfg config) (*repo.StandardV2PublicationAuthority, http.Handler, error) {
	bad := errors.New("Futures V2 private publication database authority is invalid")
	dsn, err := databaseDSNForRole(cfg.Publication.DatabaseDSNFile, repo.StandardV2PublicationRole)
	if err != nil {
		return nil, nil, bad
	}
	var names []string
	for _, g := range cfg.Publication.Grants {
		names = append(names, g.Contract)
	}
	sort.Strings(names)
	client, err := repo.NewStandardV2PublicationAuthority(ctx, dsn, repo.StandardV2WriteScope{
		ReleaseRef: cfg.Grants[0].ReleaseRef, Epoch: cfg.Grants[0].ReleaseEpoch, SymbolsCSV: strings.Join(names, ","),
	})
	if err != nil {
		return nil, nil, bad
	}
	if err = client.Check(ctx); err != nil {
		client.Close()
		return nil, nil, bad
	}
	h, err := api.NewStandardV2PublicationEndpoint(cfg.Publication.Grants, client.Dispatch)
	if err != nil {
		client.Close()
		return nil, nil, bad
	}
	return client, h, nil
}

func prepareApprovedClose(ctx context.Context, cfg config) (http.Handler, func(), error) {
	bad := errors.New("Futures V2 private approved paired-close authority is invalid")
	c := cfg.ApprovedClose
	if c == nil || cfg.OwnedAuthority == nil || !cfg.OwnedAuthority.Enabled || cfg.Recovery == nil || !cfg.Recovery.Enabled {
		return nil, nil, bad
	}
	raw, e := readProtectedFile(c.SignerPublicKeyFile, 256, false)
	if e != nil {
		return nil, nil, bad
	}
	s := strings.TrimSpace(string(raw))
	key, e := base64.StdEncoding.DecodeString(s)
	if e != nil || len(key) != ed25519.PublicKeySize || base64.StdEncoding.EncodeToString(key) != s {
		return nil, nil, bad
	}
	var symbols []string
	var g []api.StandardV2SettlementEndpointGrant
	for _, v := range cfg.Grants {
		symbols = append(symbols, v.Contract)
		g = append(g, api.StandardV2SettlementEndpointGrant(v))
	}
	sort.Strings(symbols)
	scope := repo.StandardV2WriteScope{ReleaseRef: cfg.Grants[0].ReleaseRef, Epoch: cfg.Grants[0].ReleaseEpoch, SymbolsCSV: strings.Join(symbols, ",")}
	var connections []*repo.StandardV2ApprovedCloseAuthority
	done := func() {
		for _, a := range connections {
			a.Close()
		}
	}
	init := func(mode, path, role string) (*repo.StandardV2ApprovedCloseAuthority, error) {
		dsn, e := databaseDSNForRole(path, role)
		if e != nil {
			return nil, e
		}
		a, e := repo.NewStandardV2ApprovedCloseAuthority(ctx, dsn, scope, mode, ed25519.PublicKey(key))
		if e != nil {
			return nil, e
		}
		connections = append(connections, a)
		if e = a.Check(ctx); e != nil {
			return nil, e
		}
		return a, nil
	}
	p, e := init("prepare", c.PrepareDSNFile, repo.StandardV2ClosePrepareRole)
	if e != nil {
		done()
		return nil, nil, bad
	}
	x, e := init("execute", c.ExecuteDSNFile, repo.StandardV2CloseExecuteRole)
	if e != nil {
		done()
		return nil, nil, bad
	}
	r, e := init("confirm", c.ConfirmDSNFile, repo.StandardV2CloseConfirmRole)
	if e != nil {
		done()
		return nil, nil, bad
	}
	h, e := api.NewStandardV2OwnedCloseEndpoints(g, api.StandardV2CloseActions{Prepare: p.Prepare, Execute: x.Execute, Confirm: r.Confirm})
	if e != nil {
		done()
		return nil, nil, bad
	}
	return h, done, nil
}

func prepareOwnedCancel(ctx context.Context, cfg config, execute bool) (*repo.StandardV2OwnedCancelAuthority, http.Handler, error) {
	incomplete := errors.New("Futures V2 private owned cancellation authority is invalid")
	if cfg.OwnedAuthority == nil || !cfg.OwnedAuthority.Enabled || cfg.Recovery == nil || !cfg.Recovery.Enabled {
		return nil, nil, incomplete
	}
	role, path := repo.StandardV2OwnedCancelResolverRole, cfg.OwnedCancel.ResolverDSNFile
	if execute {
		role, path = repo.StandardV2OwnedCancelExecutorRole, cfg.OwnedCancel.ExecutorDSNFile
	}
	dsn, e := databaseDSNForRole(path, role)
	if e != nil {
		return nil, nil, incomplete
	}
	var symbols []string
	var grants []api.StandardV2SettlementEndpointGrant
	for _, g := range cfg.Grants {
		symbols = append(symbols, g.Contract)
		grants = append(grants, api.StandardV2SettlementEndpointGrant(g))
	}
	sort.Strings(symbols)
	a, e := repo.NewStandardV2OwnedCancelAuthority(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: cfg.Grants[0].ReleaseRef, Epoch: cfg.Grants[0].ReleaseEpoch, SymbolsCSV: strings.Join(symbols, ",")}, execute)
	if e != nil {
		return nil, nil, incomplete
	}
	if e = a.Check(ctx); e != nil {
		a.Close()
		return nil, nil, incomplete
	}
	h, e := api.NewStandardV2OwnedCancelEndpoint(grants, execute, a.Apply)
	if e != nil {
		a.Close()
		return nil, nil, incomplete
	}
	return a, h, nil
}

func prepareOpeningResolver(ctx context.Context, cfg config) (*repo.StandardV2OpeningResolver, http.Handler, error) {
	incomplete := errors.New("Futures V2 private opening proof resolver authority is invalid")
	if cfg.OwnedAuthority == nil || !cfg.OwnedAuthority.Enabled || cfg.Recovery == nil || !cfg.Recovery.Enabled {
		return nil, nil, incomplete
	}
	dsn, e := databaseDSNForRole(cfg.OpeningResolver.DatabaseDSNFile, repo.StandardV2OpeningResolverRole)
	if e != nil {
		return nil, nil, incomplete
	}
	var symbols []string
	var grants []api.StandardV2SettlementEndpointGrant
	for _, g := range cfg.Grants {
		symbols = append(symbols, g.Contract)
		grants = append(grants, api.StandardV2SettlementEndpointGrant(g))
	}
	sort.Strings(symbols)
	r, e := repo.NewStandardV2OpeningResolver(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: cfg.Grants[0].ReleaseRef, Epoch: cfg.Grants[0].ReleaseEpoch, SymbolsCSV: strings.Join(symbols, ",")})
	if e != nil {
		return nil, nil, incomplete
	}
	if e = r.Check(ctx); e != nil {
		r.Close()
		return nil, nil, incomplete
	}
	h, e := api.NewStandardV2OpeningResolverEndpoint(grants, r.Resolve)
	if e != nil {
		r.Close()
		return nil, nil, incomplete
	}
	return r, h, nil
}

func prepareOwnedAuthority(ctx context.Context, cfg config) (*repo.StandardV2OwnedAuthorityClient, http.Handler, error) {
	bad := errors.New("Futures V2 private owned database authority is invalid")
	dsn, err := databaseDSNForRole(cfg.OwnedAuthority.DatabaseDSNFile, repo.StandardV2OwnedRole)
	if err != nil {
		return nil, nil, bad
	}
	var names []string
	var grants []api.StandardV2SettlementEndpointGrant
	for _, g := range cfg.Grants {
		names = append(names, g.Contract)
		grants = append(grants, api.StandardV2SettlementEndpointGrant(g))
	}
	sort.Strings(names)
	client, err := repo.NewStandardV2OwnedAuthorityClient(ctx, dsn, repo.StandardV2WriteScope{
		ReleaseRef: cfg.Grants[0].ReleaseRef, Epoch: cfg.Grants[0].ReleaseEpoch, SymbolsCSV: strings.Join(names, ","),
	})
	if err != nil {
		return nil, nil, bad
	}
	if err = client.Check(ctx); err != nil {
		client.Close()
		return nil, nil, bad
	}
	h, err := api.NewStandardV2OwnedEndpoint(grants, client.Dispatch)
	if err != nil {
		client.Close()
		return nil, nil, bad
	}
	return client, h, nil
}

func prepareRecovery(ctx context.Context, cfg config) (*repo.StandardV2RecoveryReader, http.Handler, error) {
	bad := errors.New("Futures V2 private recovery trust or database authority is invalid")
	dsn, err := databaseDSNForRole(cfg.Recovery.DatabaseDSNFile, repo.StandardV2RecoveryRole)
	if err != nil {
		return nil, nil, bad
	}
	raw, err := readProtectedFile(cfg.Recovery.SignerPublicKeyFile, 256, false)
	if err != nil {
		return nil, nil, bad
	}
	data := strings.TrimSpace(string(raw))
	key, err := base64.StdEncoding.DecodeString(data)
	if err != nil || len(key) != ed25519.PublicKeySize || base64.StdEncoding.EncodeToString(key) != data {
		return nil, nil, bad
	}
	var names []string
	var grants []api.StandardV2SettlementEndpointGrant
	for _, g := range cfg.Grants {
		names = append(names, g.Contract)
		grants = append(grants, api.StandardV2SettlementEndpointGrant(g))
	}
	sort.Strings(names)
	reader, err := repo.NewStandardV2RecoveryReader(ctx, dsn, repo.StandardV2WriteScope{
		ReleaseRef: cfg.Grants[0].ReleaseRef, Epoch: cfg.Grants[0].ReleaseEpoch, SymbolsCSV: strings.Join(names, ","),
	}, ed25519.PublicKey(key))
	if err != nil {
		return nil, nil, bad
	}
	if err = reader.Check(ctx); err != nil {
		reader.Close()
		return nil, nil, bad
	}
	handler, err := api.NewStandardV2RecoveryEndpoint(grants, reader.Read)
	if err != nil {
		reader.Close()
		return nil, nil, bad
	}
	return reader, handler, nil
}

func databaseDSN(path string) (string, error) {
	return databaseDSNForRole(path, "bitdx_futures_v2_settlement_caller")
}

func databaseDSNForRole(path, role string) (string, error) {
	invalid := errors.New("Futures V2 wallet requires a protected, explicit verify-full database URL")
	raw, err := readProtectedFile(path, 4096, true)
	if err != nil {
		return "", invalid
	}
	raw = bytes.TrimSpace(raw)
	u, err := url.Parse(string(raw))
	if err != nil || u.Scheme != "postgresql" || u.User == nil || u.User.Username() != role ||
		u.Hostname() == "" || strings.ContainsAny(u.Host, ",/ \\") || !strings.HasPrefix(u.Path, "/") ||
		len(u.Path) < 2 || strings.Contains(u.Path[1:], "/") || u.Fragment != "" || u.Opaque != "" {
		return "", invalid
	}
	port, err := strconv.ParseUint(u.Port(), 10, 16)
	q, queryErr := url.ParseQuery(u.RawQuery)
	if pass, ok := u.User.Password(); err != nil || port == 0 || queryErr != nil || !ok || pass == "" ||
		len(q) != 2 || len(q["sslmode"]) != 1 || q.Get("sslmode") != "verify-full" || len(q["sslrootcert"]) != 1 {
		return "", invalid
	}
	if _, err := readProtectedFile(q.Get("sslrootcert"), configLimit, false); err != nil {
		return "", invalid
	}
	// pgx can otherwise merge PG* service/options/password/TLS defaults with a
	// seemingly explicit URL. Require an isolated service environment.
	for _, e := range os.Environ() {
		if strings.HasPrefix(e, "PG") {
			return "", invalid
		}
	}
	return string(raw), nil
}

func roots(path string) (*x509.CertPool, []*x509.Certificate, error) {
	b, err := readProtectedFile(path, configLimit, false)
	if err != nil {
		return nil, nil, err
	}
	pool := x509.NewCertPool()
	var certs []*x509.Certificate
	for len(bytes.TrimSpace(b)) > 0 {
		block, rest := pem.Decode(b)
		if block == nil || block.Type != "CERTIFICATE" || len(block.Headers) != 0 {
			return nil, nil, errors.New("invalid wallet TLS roots")
		}
		cert, err := x509.ParseCertificate(block.Bytes)
		if err != nil || !cert.IsCA || !cert.BasicConstraintsValid {
			return nil, nil, errors.New("invalid wallet TLS CA")
		}
		pool.AddCert(cert)
		certs = append(certs, cert)
		b = rest
	}
	return pool, certs, nil
}

func serverTLS(cfg config, clients map[string]bool) (*tls.Config, error) {
	invalid := errors.New("Futures V2 wallet TLS certificate, identity or dedicated trust is invalid")
	certBytes, err := readProtectedFile(cfg.CertificateFile, configLimit, false)
	if err != nil {
		return nil, invalid
	}
	keyBytes, err := readProtectedFile(cfg.PrivateKeyFile, configLimit, true)
	if err != nil {
		return nil, invalid
	}
	cert, err := tls.X509KeyPair(certBytes, keyBytes)
	if err != nil {
		return nil, invalid
	}
	leaf, err := x509.ParseCertificate(cert.Certificate[0])
	if err != nil || leaf.IsCA || !slices.Contains(leaf.ExtKeyUsage, x509.ExtKeyUsageServerAuth) || len(leaf.URIs) != 1 || leaf.URIs[0].String() != cfg.ServerURI ||
		cfg.ServerName == "" || strings.Contains(cfg.ServerName, "*") {
		return nil, invalid
	}
	serverRoots, serverCAs, err := roots(cfg.ServerCAFile)
	if err != nil {
		return nil, invalid
	}
	clientRoots, clientCAs, err := roots(cfg.ClientCAFile)
	if err != nil || len(clientCAs) == 0 || len(serverCAs) == 0 {
		return nil, invalid
	}
	for _, sc := range serverCAs {
		for _, cc := range clientCAs {
			if bytes.Equal(sc.RawSubjectPublicKeyInfo, cc.RawSubjectPublicKeyInfo) {
				return nil, invalid
			}
		}
	}
	intermediate := x509.NewCertPool()
	for _, der := range cert.Certificate[1:] {
		c, err := x509.ParseCertificate(der)
		if err != nil {
			return nil, invalid
		}
		intermediate.AddCert(c)
	}
	if _, err = leaf.Verify(x509.VerifyOptions{
		DNSName: cfg.ServerName, Roots: serverRoots, Intermediates: intermediate,
		KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}); err != nil {
		return nil, invalid
	}
	return &tls.Config{
		Certificates: []tls.Certificate{cert}, ClientCAs: clientRoots,
		ClientAuth: tls.RequireAndVerifyClientCert, MinVersion: tls.VersionTLS13,
		MaxVersion: tls.VersionTLS13, SessionTicketsDisabled: true,
		VerifyConnection: func(cs tls.ConnectionState) error {
			if len(cs.PeerCertificates) == 0 || len(cs.VerifiedChains) == 0 {
				return errors.New("verified Futures V2 matcher identity required")
			}
			leaf := cs.PeerCertificates[0]
			if leaf.IsCA || !slices.Contains(leaf.ExtKeyUsage, x509.ExtKeyUsageClientAuth) || len(leaf.URIs) != 1 || !clients[leaf.URIs[0].String()] {
				return errors.New("unapproved Futures V2 matcher identity")
			}
			return nil
		},
	}, nil
}

func serve(ctx context.Context, listen string, tc *tls.Config, handler http.Handler, status io.Writer) error {
	if ctx.Err() != nil {
		return errors.New("Futures V2 wallet startup canceled")
	}
	ln, err := net.Listen("tcp4", listen)
	if err != nil {
		return errors.New("Futures V2 wallet could not bind its private address")
	}
	defer ln.Close()
	srv := &http.Server{
		Handler: handler, ReadHeaderTimeout: 2 * time.Second, ReadTimeout: 5 * time.Second,
		WriteTimeout: 6 * time.Second, IdleTimeout: 15 * time.Second, MaxHeaderBytes: 8 << 10,
		ErrorLog: log.New(io.Discard, "", 0),
	}
	done := make(chan error, 1)
	go func() {
		done <- srv.Serve(tls.NewListener(ln, tc))
	}()
	fmt.Fprintln(status, "Futures V2 wallet private listener started")
	select {
	case e := <-done:
		if e != nil && !errors.Is(e, http.ErrServerClosed) {
			return errors.New("Futures V2 wallet private listener stopped unexpectedly")
		}
	case <-ctx.Done():
		drain, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := srv.Shutdown(drain); err != nil {
			_ = srv.Close()
			return errors.New("Futures V2 wallet drain exceeded deadline")
		}
		<-done
	}
	return nil
}
