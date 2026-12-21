//go:build darwin || linux

package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/api"
	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5"
)

func TestPrivateOrdinaryAdminOffByDefault(t *testing.T) {
	t.Setenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_ENABLED", "true")
	var b bytes.Buffer
	if e := run(context.Background(), nil, &b); e != nil || !strings.Contains(b.String(), "off by default") {
		t.Fatal("default-off private Admin command ignored", e)
	}
	if e := run(context.Background(), []string{"serve", "--config", "/not/approved.json"}, io.Discard); e == nil {
		t.Fatal("unexpected unpinned startup")
	}
}

func isolatedPEM(t *testing.T) ([]byte, func(bool) ([]byte, []byte, tls.Certificate, string)) {
	t.Helper()
	pub, key, _ := ed25519.GenerateKey(rand.Reader)
	now := time.Now()
	ca := &x509.Certificate{SerialNumber: big.NewInt(3), Subject: pkix.Name{CommonName: "private-admin-synthetic-only"},
		NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour), IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign}
	der, e := x509.CreateCertificate(rand.Reader, ca, ca, pub, key)
	if e != nil {
		t.Fatal(e)
	}
	crt, e := x509.ParseCertificate(der)
	if e != nil {
		t.Fatal(e)
	}
	out := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	return out, func(server bool) ([]byte, []byte, tls.Certificate, string) {
		u, k, _ := ed25519.GenerateKey(rand.Reader)
		serial, e := rand.Int(rand.Reader, big.NewInt(1<<55))
		if e != nil {
			t.Fatal(e)
		}
		leaf := &x509.Certificate{SerialNumber: serial, Subject: pkix.Name{CommonName: "private synthetic peer"},
			NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour), KeyUsage: x509.KeyUsageDigitalSignature}
		if server {
			leaf.IPAddresses = []net.IP{net.ParseIP("127.0.0.1")}
			leaf.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}
		} else {
			id, _ := url.Parse("spiffe://isolated.sydney.example/futures-v2/ordinary-admin")
			leaf.URIs = []*url.URL{id}
			leaf.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth}
		}
		leafDER, e := x509.CreateCertificate(rand.Reader, leaf, crt, u, key)
		if e != nil {
			t.Fatal(e)
		}
		kb, e := x509.MarshalPKCS8PrivateKey(k)
		if e != nil {
			t.Fatal(e)
		}
		kPEM := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: kb})
		lPEM := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: leafDER})
		c, e := tls.X509KeyPair(lPEM, kPEM)
		if e != nil {
			t.Fatal(e)
		}
		h := sha256.Sum256(c.Leaf.RawSubjectPublicKeyInfo)
		return lPEM, kPEM, c, hex.EncodeToString(h[:])
	}
}

func TestNativeIsolatedPrivateOrdinaryAdminListener(t *testing.T) {
	if os.Getenv("BITDX_PRIVATE_ADMIN_NATIVE") != "approved-synthetic-user-owned-sydney" {
		t.Skip("native isolated-only data plane not provisioned")
	}
	d := os.Getenv("BITDX_PRIVATE_ADMIN_NATIVE_DIR")
	if !strings.HasPrefix(d, "/tmp/bitdx-canonical-treasury-native-") || strings.Contains(strings.TrimPrefix(d, "/tmp/bitdx-canonical-treasury-native-"), "/") {
		t.Fatal("untrusted isolated directory")
	}
	st, e := os.Stat(d)
	if e != nil || st.Mode().Perm() != 0700 {
		t.Fatal("fixture directory must be private")
	}
	root := filepath.Join(d, "private-admin-probe")
	if e = os.Mkdir(root, 0700); e != nil {
		t.Fatal(e)
	}
	put := func(name string, b []byte) string {
		t.Helper()
		p := filepath.Join(root, name)
		if e := os.WriteFile(p, b, 0600); e != nil {
			t.Fatal(e)
		}
		return p
	}
	owner := os.Getenv("DEX_CANONICAL_TREASURY_OWNER_DSN")
	read, password, role := os.Getenv("BITDX_PRIVATE_ADMIN_READER_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_TEST_DSN"), os.Getenv("BITDX_PRIVATE_ADMIN_ROLE_DSN")
	for _, s := range []string{read, password, role} {
		if !strings.Contains(s, "host=127.0.0.1 ") || !strings.Contains(s, " dbname=bitdx_canonical_treasury_fixture ") || !strings.Contains(s, " sslmode=verify-full sslrootcert="+d+"/server.crt") {
			t.Fatal("non-isolated native fixture DSN")
		}
	}
	if !strings.Contains(owner, "host="+d+" ") || !strings.Contains(owner, " dbname=bitdx_canonical_treasury_fixture ") {
		t.Fatal("wrong isolated owner scope")
	}
	ownerConn, e := pgx.Connect(context.Background(), owner)
	if e != nil {
		t.Fatal("isolated audit connection unavailable")
	}
	defer ownerConn.Close(context.Background())
	ca, leaf := isolatedPEM(t)
	cert, key, _, _ := leaf(true)
	_, _, client, pin := leaf(false)
	_, _, wrongPeer, _ := leaf(false)
	sp, sk, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	_, wrongIssuer, _ := ed25519.GenerateKey(rand.Reader)
	findPort, e := net.Listen("tcp4", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	addr := findPort.Addr().String()
	findPort.Close()
	origin := "https://" + addr
	c := cfg{Version: 1, Enabled: true, Mode: "read-only", Listen: addr, Release: "canonical-fixture-release", Issuer: "isolated-ops", ReleaseEpoch: 11,
		Symbols: "BTC-BI2XUSD", ClientURI: "spiffe://isolated.sydney.example/futures-v2/ordinary-admin", ClientSPKI: pin,
		NotBeforeUTC: time.Now().UTC().Add(-20 * time.Second).Format(time.RFC3339Nano), ExpiresUTC: time.Now().UTC().Add(90 * time.Second).Format(time.RFC3339Nano),
		RoleDSNFile: put("role.dsn", []byte(role)), ReaderDSNFile: put("reader.dsn", []byte(read)),
		CertFile: put("server.pem", cert), KeyFile: put("server.key", key), ClientCAFile: put("clients.pem", ca), SignerPublicFile: put("signer.raw", sp)}
	token := func(k ed25519.PrivateKey, permission, release, pinned string) string {
		now := time.Now().Unix()
		w, e := jwt.NewWithClaims(jwt.SigningMethodEdDSA, jwt.MapClaims{
			"sub": "admin", "uid": "admin", "addr": "admin", "iss": "isolated-ops", "aud": []string{"bitdx-futures-v2-admin-only"},
			"jti": "synthetic-admin-grant-001", "iat": now, "nbf": now, "exp": now + 90, "release": release,
			"clientSpkiSha256": pinned, "permission": permission}).SignedString(k)
		if e != nil {
			t.Fatal(e)
		}
		return w
	}
	readGrant := token(sk, "ordinary-clearing:read", c.Release, pin)
	writeGrant := token(sk, "ordinary-clearing:first-allocation", c.Release, pin)
	roots := x509.NewCertPool()
	roots.AppendCertsFromPEM(ca)
	h := func(cert *tls.Certificate) *http.Client {
		tr := &http.Transport{TLSClientConfig: &tls.Config{MinVersion: tls.VersionTLS13, RootCAs: roots}}
		if cert != nil {
			tr.TLSClientConfig.Certificates = []tls.Certificate{*cert}
		}
		return &http.Client{Transport: tr, Timeout: 3 * time.Second}
	}
	cl := h(&client)
	defer cl.CloseIdleConnections()
	type answer struct {
		Code int
		Data []byte
		Err  error
	}
	call := func(cl *http.Client, method, path, grant, body, requestOrigin string) answer {
		r, e := http.NewRequest(method, origin+path, strings.NewReader(body))
		if e != nil {
			t.Fatal(e)
		}
		r.Header.Set("Origin", requestOrigin)
		if grant != "" {
			r.Header.Set("Authorization", "Bearer "+grant)
		}
		if body != "" {
			r.Header.Set("Content-Type", "application/json")
		}
		res, e := cl.Do(r)
		if e != nil {
			return answer{Err: e}
		}
		defer res.Body.Close()
		payload, e := io.ReadAll(io.LimitReader(res.Body, 4096))
		return answer{res.StatusCode, payload, e}
	}
	must := func(res answer, code int) {
		t.Helper()
		if res.Err != nil || res.Code != code {
			t.Fatalf("private route status=%d want=%d transport_error=%t body=%s", res.Code, code, res.Err != nil, res.Data)
		}
	}
	start := func() func() {
		raw, e := json.Marshal(c)
		if e != nil {
			t.Fatal(e)
		}
		configPath := put("approved.json", raw)
		h := sha256.Sum256(raw)
		args := []string{"serve", "--config", configPath, "--config-sha256", hex.EncodeToString(h[:])}
		ctx, stop := context.WithCancel(context.Background())
		done := make(chan error, 1)
		go func() { done <- run(ctx, args, io.Discard) }()
		for ceiling := time.Now().Add(6 * time.Second); time.Now().Before(ceiling); time.Sleep(50 * time.Millisecond) {
			if got := call(cl, http.MethodGet, api.OrdinaryClearingAdminPath, readGrant, "", origin); got.Err == nil {
				must(got, 200)
				return func() {
					stop()
					select {
					case e := <-done:
						if e != nil {
							t.Error(e)
						}
					case <-time.After(4 * time.Second):
						t.Error("listener did not stop cleanly")
					}
					cl.CloseIdleConnections()
				}
			}
			select {
			case e := <-done:
				stop()
				t.Fatalf("private admin unable to start: %v", e)
			default:
			}
		}
		stop()
		t.Fatal("private admin start deadline")
		return func() {}
	}
	audit := func(expected int) {
		var balance, locked, receipts int
		e := ownerConn.QueryRow(context.Background(), `SELECT
		(SELECT available_raw::bigint FROM public.platform_treasury_balances WHERE asset='BI2XUSD'),
		(SELECT "BI2XUSD_locked"::bigint FROM public.user_balances WHERE user_id='fixture-clearing-btc' AND market_type='FUTURES'),
		(SELECT count(*)::bigint FROM bitdx_v2_authority.ordinary_treasury_receipts_v1)`).Scan(&balance, &locked, &receipts)
		if e != nil || balance != 70000000-expected*20000001 || locked != expected*20000001 || receipts != expected {
			t.Fatal("native cash/receipt money audit mismatch", balance, locked, receipts)
		}
	}
	disable := start()
	must(call(cl, "GET", api.StandardOrdinaryClearingTreasuryPath, readGrant, "", origin), 404)
	audit(0)
	disable()
	c.Mode = "first-allocation"
	c.MaximumAllocation = "50"
	c.TreasuryDSNFile = put("treasury.dsn", []byte(password))
	shutdown := start()
	defer shutdown()
	for _, path := range []string{"/admin/login", "/admin/dashboard", "/trade/order", "/wallet/withdraw-request", "/internal/balance/lock", "/prop-firm/purchase"} {
		must(call(cl, "GET", path, readGrant, "", origin), 404)
	}
	for _, bad := range []*http.Client{h(nil), h(&wrongPeer)} {
		if res := call(bad, "GET", api.OrdinaryClearingAdminPath, readGrant, "", origin); res.Err == nil {
			t.Fatal("TLS accepted missing or wrong pinned client leaf")
		}
		bad.CloseIdleConnections()
	}
	must(call(cl, "GET", api.OrdinaryClearingAdminPath, "", "", origin), 401)
	for _, invalid := range []string{token(wrongIssuer, "ordinary-clearing:read", c.Release, pin), token(sk, "ordinary-clearing:read", "wrong-release", pin), token(sk, "ordinary-clearing:read", c.Release, strings.Repeat("a", 64))} {
		must(call(cl, "GET", api.OrdinaryClearingAdminPath, invalid, "", origin), 401)
	}
	must(call(cl, "GET", api.OrdinaryClearingAdminPath, readGrant, "", "https://other.invalid"), 403)
	must(call(cl, "OPTIONS", api.StandardOrdinaryClearingTreasuryPath, readGrant, "", origin), 405)
	before := call(cl, "GET", api.StandardOrdinaryClearingTreasuryPath, readGrant, "", origin)
	must(before, 200)
	if !bytes.Contains(before.Data, []byte(`"available":true`)) {
		t.Fatal("eligible isolated Treasury not visible")
	}
	body := `{"requestId":"09876543-1234-4444-8aaa-123456789abc","symbol":"BTC-BI2XUSD","amount":"20.000001"}`
	must(call(cl, "POST", api.StandardOrdinaryClearingTreasuryPath, readGrant, body, origin), 403)
	audit(0)
	a := call(cl, "POST", api.StandardOrdinaryClearingTreasuryPath, writeGrant, body, origin)
	must(a, 200)
	if !bytes.Contains(a.Data, []byte(`"replayed":false`)) {
		t.Fatal("missing initial receipt")
	}
	b := call(cl, "POST", api.StandardOrdinaryClearingTreasuryPath, writeGrant, body, origin)
	must(b, 200)
	if !bytes.Contains(b.Data, []byte(`"replayed":true`)) {
		t.Fatal("missing immutable replay receipt")
	}
	must(call(cl, "POST", api.StandardOrdinaryClearingTreasuryPath, writeGrant, strings.Replace(body, "20.000001", "20.000002", 1), origin), 409)
	audit(1)
	dashboard := call(cl, "GET", api.OrdinaryClearingAdminPath, readGrant, "", origin)
	must(dashboard, 200)
	if !bytes.Contains(dashboard.Data, []byte(`"totalAvailable":"20.000001"`)) {
		t.Fatal("current native read snapshot did not reflect first allocation")
	}
	if _, e := ownerConn.Exec(context.Background(), `UPDATE public.admin_profiles SET role='Viewer' WHERE login_id='admin'`); e != nil {
		t.Fatal("isolated role revoke failed")
	}
	must(call(cl, "GET", api.OrdinaryClearingAdminPath, readGrant, "", origin), 403)
	must(call(cl, "POST", api.StandardOrdinaryClearingTreasuryPath, writeGrant, body, origin), 403)
	audit(1)
	t.Log("private admin TLS/ACL/native Treasury 20.000001 exact; one receipt after retry; no ordinary endpoints or live actions")
}
