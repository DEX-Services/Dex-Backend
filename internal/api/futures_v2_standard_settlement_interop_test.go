package api

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"math/big"
	"net"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
)

const nativeSettlementWalletURI = "spiffe://fixture.local/settlement-wallet"

type nativeSettlementInteropTLS struct {
	ca       *x509.CertPool
	server   tls.Certificate
	writer   tls.Certificate
	caDER    []byte
	writerPK []byte
}

func newNativeSettlementInteropTLS(t *testing.T, writerURI string) nativeSettlementInteropTLS {
	t.Helper()
	now := time.Now()
	pub, key, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	ca := &x509.Certificate{SerialNumber: big.NewInt(1), NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign}
	der, e := x509.CreateCertificate(rand.Reader, ca, ca, pub, key)
	if e != nil {
		t.Fatal(e)
	}
	root, e := x509.ParseCertificate(der)
	if e != nil {
		t.Fatal(e)
	}
	pool := x509.NewCertPool()
	pool.AddCert(root)
	cert := func(n int64, identity string, server bool) (tls.Certificate, []byte) {
		t.Helper()
		cp, ck, e := ed25519.GenerateKey(rand.Reader)
		if e != nil {
			t.Fatal(e)
		}
		uri, e := url.Parse(identity)
		if e != nil {
			t.Fatal(e)
		}
		x := &x509.Certificate{SerialNumber: big.NewInt(n), NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour),
			URIs: []*url.URL{uri}, KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth}}
		if server {
			x.IPAddresses = []net.IP{net.ParseIP("127.0.0.1")}
			x.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}
		}
		wire, e := x509.CreateCertificate(rand.Reader, x, root, cp, key)
		if e != nil {
			t.Fatal(e)
		}
		pk, e := x509.MarshalPKCS8PrivateKey(ck)
		if e != nil {
			t.Fatal(e)
		}
		return tls.Certificate{Certificate: [][]byte{wire, der}, PrivateKey: ck}, pk
	}
	s, _ := cert(2, nativeSettlementWalletURI, true)
	w, wpk := cert(3, writerURI, false)
	return nativeSettlementInteropTLS{pool, s, w, der, wpk}
}

func (f nativeSettlementInteropTLS) matcherReplay(t *testing.T, ctx context.Context, binary, origin, writerURI, symbol, writer, lease string, c wallet.Command) {
	t.Helper()
	path, err := filepath.EvalSymlinks(binary)
	fi, statErr := os.Stat(path)
	if err != nil || statErr != nil || !fi.Mode().IsRegular() || fi.Mode().Perm()&0022 != 0 ||
		!(strings.HasPrefix(path, "/private/tmp/bitdx-v2-match-probe-") || strings.HasPrefix(path, "/tmp/bitdx-v2-match-probe-")) ||
		filepath.Base(path) != "matcher-wallet-probe" {
		t.Fatal("matcher probe is not a private temporary test executable")
	}
	d, err := os.MkdirTemp("", "bitdx-v2-wallet-interop-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(d)
	write := func(name string, raw []byte) {
		t.Helper()
		if e := os.WriteFile(filepath.Join(d, name), raw, 0600); e != nil {
			t.Fatal(e)
		}
	}
	write("marker", []byte("BITDX_FUTURES_V2_STANDARD_WALLET_INTEROP_V1\n"))
	write("wallet-ca.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: f.caDER}))
	write("writer-cert.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: f.writer.Certificate[0]}))
	write("writer-key.pem", pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: f.writerPK}))
	changed := c
	changed.EvidenceID = "different-interop-evidence"
	steps := []map[string]any{
		{"command": c, "expect": "applied", "replayed": true, "writerEpoch": 7},
		{"command": changed, "expect": "rejected", "httpStatus": 409},
	}
	raw, e := json.Marshal(map[string]any{"origin": origin, "walletUri": nativeSettlementWalletURI, "writerUri": writerURI,
		"symbol": symbol, "writer": writer, "epoch": 7, "leaseToken": lease, "steps": steps})
	if e != nil {
		t.Fatal(e)
	}
	write("probe.json", raw)
	probe := exec.CommandContext(ctx, path, "-test.run", "^TestStandardWalletInteropProbe$", "-test.v")
	probe.Dir = d
	probe.Env = []string{"HOME=" + d, "PATH=" + os.Getenv("PATH"), "BITDX_V2_WALLET_INTEROP_DIR=" + d}
	if out, e := probe.CombinedOutput(); e != nil || !strings.Contains(string(out), "--- PASS: TestStandardWalletInteropProbe") {
		t.Fatalf("actual matcher wallet client probe not recorded as PASS: %v %s", e, out)
	}
	t.Log("actual standard matcher wallet client read original receipt and denied changed replay")
}
