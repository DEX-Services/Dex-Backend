package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"encoding/pem"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/api"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestPrivateWalletDefaultOffAndJSON(t *testing.T) {
	var log bytes.Buffer
	if err := run(context.Background(), nil, &log); err != nil || !strings.Contains(log.String(), "disabled") {
		t.Fatalf("default startup was not disabled: %v", err)
	}
	dir := t.TempDir()
	conf := localFile(t, dir, "disabled.json", []byte(`{"version":1,"enabled":false}`))
	if err := run(context.Background(), []string{"serve", "-config", conf}, &log); err != nil {
		t.Fatal("disabled listener tried to use TLS or DB", err)
	}
	for i, body := range []string{
		`{"version":1,"enabled":false,"Enabled":true}`, `{"version":1,"enabled":true,"bogus":0}`,
		`{"version":1,"grants":[{"contract":"BTC-BI2XUSD","Contract":"ETH-BI2XUSD"}]}`,
		`{"version":1} {"version":1}`, `{"version":2}`,
	} {
		if _, err := loadConfig(localFile(t, dir, strconv.Itoa(i), []byte(body))); err == nil {
			t.Fatalf("accepted invalid config %s", body)
		}
	}
	link := filepath.Join(dir, "link.json")
	if err := os.Symlink(conf, link); err != nil {
		t.Fatal(err)
	}
	if _, err := loadConfig(link); err == nil {
		t.Fatal("accepted symbolic link")
	}
	if err := os.Chmod(conf, 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := loadConfig(conf); err == nil {
		t.Fatal("accepted shared config permissions")
	}
}

func TestPrivateWalletListenAddress(t *testing.T) {
	for _, addr := range []string{"127.0.0.1:8443", "10.1.2.3:8443", "172.16.0.1:8443", "192.168.0.1:8443"} {
		if !privateIPv4Listen(addr) {
			t.Fatal(addr)
		}
	}
	for _, addr := range []string{"0.0.0.0:8443", ":8443", "localhost:8443", "203.0.113.9:8443", "127.0.0.1:0", "[::1]:8443", "169.254.1.9:8443"} {
		if privateIPv4Listen(addr) {
			t.Fatal(addr)
		}
	}
}

func localFile(t *testing.T, dir, name string, data []byte) string {
	t.Helper()
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, data, 0600); err != nil {
		t.Fatal(err)
	}
	return path
}

type localCA struct {
	cert *x509.Certificate
	key  *ecdsa.PrivateKey
	pem  []byte
}

func localKey(t *testing.T) *ecdsa.PrivateKey {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return key
}

func newLocalCA(t *testing.T, name string) localCA {
	t.Helper()
	key := localKey(t)
	template := &x509.Certificate{
		Subject: pkix.Name{CommonName: name}, SerialNumber: big.NewInt(1),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign,
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour),
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	c, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	return localCA{cert: c, key: key, pem: pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})}
}

func localLeaf(t *testing.T, ca localCA, serial int64, uri string, usage x509.ExtKeyUsage) ([]byte, []byte, tls.Certificate) {
	t.Helper()
	u, err := url.Parse(uri)
	if err != nil {
		t.Fatal(err)
	}
	key := localKey(t)
	template := &x509.Certificate{
		SerialNumber: big.NewInt(serial), KeyUsage: x509.KeyUsageDigitalSignature,
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour),
		URIs: []*url.URL{u}, ExtKeyUsage: []x509.ExtKeyUsage{usage},
	}
	if usage == x509.ExtKeyUsageServerAuth {
		template.IPAddresses = []net.IP{net.ParseIP("127.0.0.1")}
	}
	der, err := x509.CreateCertificate(rand.Reader, template, ca.cert, &key.PublicKey, ca.key)
	if err != nil {
		t.Fatal(err)
	}
	priv, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	cert, private := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}), pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: priv})
	pair, err := tls.X509KeyPair(cert, private)
	if err != nil {
		t.Fatal(err)
	}
	return cert, private, pair
}

func TestNativePrivateWalletListener(t *testing.T) {
	if os.Getenv("BITDX_NATIVE_PRIVATE_WALLET") != "1" {
		t.Skip("run only using the owned disposable PostgreSQL fixture")
	}
	dsn, owner, dir := os.Getenv("DEX_STANDARD_V2_SETTLEMENT_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_OWNER_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_TEST_DIR")
	o, oe := pgxpool.ParseConfig(owner)
	c, ce := pgxpool.ParseConfig(dsn)
	fi, fe := os.Lstat(dir)
	root, re := filepath.EvalSymlinks(dir)
	if oe != nil || ce != nil || fe != nil || re != nil || !fi.IsDir() || fi.Mode().Perm() != 0700 ||
		(filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(root), "bitdx-ordinary-standard-read-") ||
		o.ConnConfig.Host != dir || o.ConnConfig.Database != "bitdx_standard_read_fixture" || o.ConnConfig.User != "bitdx_fixture_owner" ||
		o.ConnConfig.TLSConfig != nil || len(o.ConnConfig.Fallbacks) != 0 || c.ConnConfig.Host != "127.0.0.1" ||
		c.ConnConfig.Port != o.ConnConfig.Port || c.ConnConfig.Database != o.ConnConfig.Database ||
		c.ConnConfig.User != "bitdx_futures_v2_settlement_caller" || c.ConnConfig.TLSConfig == nil ||
		c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 {
		t.Fatal("not the owned loopback TLS native wallet fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	admin, err := pgxpool.NewWithConfig(ctx, o)
	if err != nil {
		t.Fatal(err)
	}
	defer admin.Close()
	var data string
	if err := admin.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&data); err != nil {
		t.Fatal(err)
	}
	realData, err := filepath.EvalSymlinks(data)
	if err != nil || realData != filepath.Join(root, "data") {
		t.Fatal("wallet data directory is not owned by fixture")
	}

	const symbol, release, writer = "BTC-BI2XUSD", "fixture-release-write-v1", "wallet-fixture-writer-a"
	const clientURI, serverURI = "spiffe://fixture.local/matcher-one", "spiffe://fixture.local/futures-wallet"
	const lease = "synthetic-wallet-lease-a-0123456789abcdef0123456789"
	cmd := wallet.Command{Version: 2, Kind: "execute", EffectID: "fixture-private-wallet", Symbol: symbol, EvidenceID: "fixture-private-wallet-proof"}
	body, err := json.Marshal(cmd)
	if err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(body)
	if _, err = admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.fixture_settlement_proofs
		(effect_id,evidence_id,symbol,command_sha256,raw,payer,payee) VALUES($1,$2,$3,$4,20000001,'fixture-payer','fixture-payee')`,
		cmd.EffectID, cmd.EvidenceID, symbol, sum[:]); err != nil {
		t.Fatal(err)
	}

	serverCA, clientCA := newLocalCA(t, "server fixture only"), newLocalCA(t, "client fixture only")
	serverCert, serverKey, _ := localLeaf(t, serverCA, 2, serverURI, x509.ExtKeyUsageServerAuth)
	_, _, clientGood := localLeaf(t, clientCA, 2, clientURI, x509.ExtKeyUsageClientAuth)
	_, _, clientWrong := localLeaf(t, clientCA, 3, "spiffe://fixture.local/not-authorized", x509.ExtKeyUsageClientAuth)
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := ln.Addr().String()
	ln.Close()
	dbURL := url.URL{
		Scheme: "postgresql", Host: net.JoinHostPort("127.0.0.1", strconv.Itoa(int(c.ConnConfig.Port))),
		Path: "/" + c.ConnConfig.Database, User: url.UserPassword(c.ConnConfig.User, c.ConnConfig.Password),
		RawQuery: url.Values{"sslmode": {"verify-full"}, "sslrootcert": {filepath.Join(dir, "server.crt")}}.Encode(),
	}
	files := t.TempDir()
	cfg := config{
		Version: 1, Enabled: true, Listen: addr, ServerName: "127.0.0.1", ServerURI: serverURI,
		CertificateFile: localFile(t, files, "server-certificate", serverCert),
		PrivateKeyFile:  localFile(t, files, "server-key", serverKey),
		ServerCAFile:    localFile(t, files, "server-ca", serverCA.pem),
		ClientCAFile:    localFile(t, files, "client-ca", clientCA.pem),
		DatabaseDSNFile: localFile(t, files, "db-secret", []byte(dbURL.String())),
		Grants:          []grantConfig{{symbol, writer, clientURI, release, 31}},
		Publication:     &publicationConfig{DatabaseDSNFile: "/fixture-nonexistent-publication-secret"},
	}
	for label, mutate := range map[string]func(*config){
		"wrong wallet hostname": func(c *config) { c.ServerName = "localhost" },
		"wrong wallet workload": func(c *config) { c.ServerURI = "spiffe://fixture.local/other" },
		"non-separated roots":   func(c *config) { c.ServerCAFile = c.ClientCAFile },
		"BI2X not in release":   func(c *config) { c.Grants = []grantConfig{{"BI2X-BI2XUSD", writer, clientURI, release, 31}} },
		"wrong epoch":           func(c *config) { c.Grants = []grantConfig{{symbol, writer, clientURI, release, 30}} },
		"ungranted second market": func(c *config) {
			c.Grants = append([]grantConfig(nil), c.Grants...)
			c.Grants = append(c.Grants, grantConfig{"ETH-BI2XUSD", writer, clientURI, release, 31})
		},
	} {
		bad := cfg
		mutate(&bad)
		if a, _, _, err := prepare(ctx, bad); err == nil {
			a.Close()
			t.Fatalf("%s accepted", label)
		}
	}
	configJSON, err := json.Marshal(cfg)
	if err != nil {
		t.Fatal(err)
	}
	conf := localFile(t, files, "config.json", configJSON)
	if err := run(ctx, []string{"check", "-config", conf}, io.Discard); err != nil {
		t.Fatal("read-only command did not admit fixture", err)
	}
	assertUnbound := func() {
		t.Helper()
		if conn, err := net.DialTimeout("tcp", addr, 200*time.Millisecond); err == nil {
			conn.Close()
			t.Fatal("unexpected listener")
		}
	}
	assertUnbound()

	start := func() func() {
		t.Helper()
		lctx, stop := context.WithCancel(ctx)
		t.Cleanup(stop)
		done := make(chan error, 1)
		go func() { done <- run(lctx, []string{"serve", "-config", conf}, io.Discard) }()
		for tries := 0; ; tries++ {
			if conn, err := net.DialTimeout("tcp", addr, 100*time.Millisecond); err == nil {
				conn.Close()
				break
			}
			select {
			case err := <-done:
				t.Fatal("wallet exited before native bind", err)
			case <-time.After(20 * time.Millisecond):
			}
			if tries >= 250 {
				t.Fatal("wallet did not bind")
			}
		}
		return func() {
			t.Helper()
			stop()
			select {
			case err := <-done:
				if err != nil {
					t.Fatal(err)
				}
			case <-time.After(6 * time.Second):
				t.Fatal("wallet did not drain")
			}
			assertUnbound()
		}
	}
	pool := x509.NewCertPool()
	pool.AddCert(serverCA.cert)
	sent := func(pair tls.Certificate, wire wallet.Command, token string, maximum uint16) (api.StandardV2SettlementEndpointResult, int, error) {
		var got api.StandardV2SettlementEndpointResult
		payload, err := json.Marshal(wire)
		if err != nil {
			return got, 0, err
		}
		request, err := http.NewRequestWithContext(ctx, http.MethodPost, "https://"+addr+api.StandardFuturesV2SettlementPath, bytes.NewReader(payload))
		if err != nil {
			return got, 0, err
		}
		request.Header.Set("Content-Type", "application/json")
		request.Header.Set("Idempotency-Key", wire.EffectID)
		request.Header.Set("X-BitDx-Writer", writer)
		request.Header.Set("X-BitDx-Writer-Epoch", "7")
		request.Header.Set("X-BitDx-Lease-Token", token)
		tc := &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS12, MaxVersion: maximum}
		if len(pair.Certificate) != 0 {
			tc.Certificates = []tls.Certificate{pair}
		}
		tr := &http.Transport{TLSClientConfig: tc, DisableKeepAlives: true}
		defer tr.CloseIdleConnections()
		res, err := (&http.Client{Transport: tr, Timeout: 6 * time.Second}).Do(request)
		if err != nil {
			return got, 0, err
		}
		defer res.Body.Close()
		if res.StatusCode == http.StatusOK {
			err = json.NewDecoder(res.Body).Decode(&got)
		}
		return got, res.StatusCode, err
	}
	assertLedger := func(wantPayer, wantPayee int64, wantCount int) {
		t.Helper()
		var p, q int64
		var effects, audits int
		err := admin.QueryRow(ctx, `SELECT
			(SELECT total_raw FROM bitdx_v2_authority.fixture_settlement_wallet WHERE owner='fixture-payer'),
			(SELECT total_raw FROM bitdx_v2_authority.fixture_settlement_wallet WHERE owner='fixture-payee'),
			(SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_effects WHERE effect_id=$1),
			(SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_cash_audit WHERE effect_id=$1)`, cmd.EffectID).Scan(&p, &q, &effects, &audits)
		if err != nil || p != wantPayer || q != wantPayee || effects != wantCount || audits != wantCount {
			t.Fatalf("wrong debit/credit/effect/audit: %d/%d/%d/%d, err=%v", p, q, effects, audits, err)
		}
	}
	stop := start()
	pubReq, e := http.NewRequestWithContext(ctx, http.MethodPost, "https://"+addr+api.StandardFuturesV2PublicationPath, nil)
	if e != nil {
		t.Fatal(e)
	}
	pubTr := &http.Transport{TLSClientConfig: &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{clientGood}}, DisableKeepAlives: true}
	defer pubTr.CloseIdleConnections()
	pubRes, e := (&http.Client{Transport: pubTr, Timeout: 6 * time.Second}).Do(pubReq)
	if e != nil {
		t.Fatal("default-off publication route probe failed", e)
	}
	pubRes.Body.Close()
	if pubRes.StatusCode != http.StatusNotFound {
		t.Fatalf("disabled publication route was mounted on real wallet listener: %d", pubRes.StatusCode)
	}
	for label, pair := range map[string]tls.Certificate{"missing client certificate": {}, "unapproved client URI": clientWrong} {
		if _, code, err := sent(pair, cmd, lease, tls.VersionTLS13); err == nil || code != 0 {
			t.Fatalf("%s made HTTP request", label)
		}
	}
	if _, code, err := sent(clientGood, cmd, lease, tls.VersionTLS12); err == nil || code != 0 {
		t.Fatal("TLS 1.2 admitted")
	}
	if _, code, err := sent(clientGood, cmd, "synthetic-incorrect-lease-0123456789abcd", tls.VersionTLS13); err != nil || code != http.StatusConflict {
		t.Fatalf("incorrect database fence not rejected: %v %d", err, code)
	}
	assertLedger(80_000_000, 20_000_000, 0)
	committed, code, err := sent(clientGood, cmd, lease, tls.VersionTLS13)
	if err != nil || code != http.StatusOK || committed.Replayed || committed.EffectID != cmd.EffectID || committed.WriterEpoch != 7 {
		t.Fatalf("no canonical committed receipt: %d %v", code, err)
	}
	assertLedger(59_999_999, 40_000_001, 1)
	stop()
	stop = start()
	replay, code, err := sent(clientGood, cmd, lease, tls.VersionTLS13)
	if err != nil || code != http.StatusOK || !replay.Replayed || replay.EffectID != committed.EffectID ||
		replay.CommandDigest != committed.CommandDigest || replay.WriterEpoch != committed.WriterEpoch {
		t.Fatalf("no exact receipt replay after listener/pool restart: %d %v", code, err)
	}
	changed := cmd
	changed.EvidenceID = "fixture-private-wallet-changed"
	if _, code, err := sent(clientGood, changed, lease, tls.VersionTLS13); err != nil || code != http.StatusConflict {
		t.Fatalf("changed replay not rejected: %d %v", code, err)
	}
	assertLedger(59_999_999, 40_000_001, 1)
	if _, err := admin.Exec(ctx, `UPDATE bitdx_v2_authority.fixture_grants SET release_state='REVOKED' WHERE purpose='settlement' AND symbol=$1`, symbol); err != nil {
		t.Fatal(err)
	}
	if _, code, err := sent(clientGood, cmd, lease, tls.VersionTLS13); err != nil || code < 400 {
		t.Fatalf("withdrawn release grant admitted an old receipt: %d %v", code, err)
	}
	stop()
	if err := run(ctx, []string{"serve", "-config", conf}, io.Discard); err == nil || ctx.Err() != nil {
		t.Fatal("startup did not fail before bind when DB grant was withdrawn")
	}
	assertUnbound()
	assertLedger(59_999_999, 40_000_001, 1)
	t.Log("localhost standard listener: TLS identity and grant withdrawal fenced; restart receipt conserved 20.000001 BI2XUSD")
}

func TestPrivateOwnedAuthorityDefaultOffDoesNotReadCredentials(t *testing.T) {
	conf := localFile(t, t.TempDir(), "disabled-owned.json",
		[]byte(`{"version":1,"enabled":false,"ownedAuthority":{"enabled":true,"databaseDSNFile":"/nonexistent/owned-credentials"}}`))
	var result bytes.Buffer
	if err := run(context.Background(), []string{"serve", "-config", conf}, &result); err != nil ||
		!strings.Contains(result.String(), "disabled") {
		t.Fatalf("disabled listener consulted the owned authority: %q %v", result.String(), err)
	}
}

func TestPublicationPeerConfigurationIsDefaultOffAndIndependent(t *testing.T) {
	const matcher, publisher, server = "spiffe://fixture.local/matcher", "spiffe://fixture.local/publisher", "spiffe://fixture.local/wallet"
	const sym, release = "BTC-BI2XUSD", "fixture-release"
	matchers := map[string]bool{matcher: true}
	markets := []string{sym}
	cfg := config{ServerURI: server}
	peers, ok := publicationPeers(cfg, markets, matchers, release, 2)
	if !ok || len(peers) != 0 {
		t.Fatal("default unexpectedly enabled a publication peer")
	}
	cfg.Publication = &publicationConfig{DatabaseDSNFile: "/not-a-real-publisher-credential", Grants: []api.StandardV2PublicationGrant{
		{Contract: sym, ClientURI: publisher, ReleaseRef: release, ReleaseEpoch: 2, Destination: "fixture-dest"},
	}}
	peers, ok = publicationPeers(cfg, markets, matchers, release, 2)
	if !ok || len(peers) != 0 {
		t.Fatal("disabled opt-in looked at a configured publisher")
	}
	cfg.Publication.Enabled = true
	peers, ok = publicationPeers(cfg, markets, matchers, release, 2)
	if !ok || len(peers) != 1 || !peers[publisher] || matchers[publisher] {
		t.Fatal("independent publication workload not isolated")
	}
	grant := cfg.Publication.Grants[0]
	for _, change := range []func(*api.StandardV2PublicationGrant){
		func(g *api.StandardV2PublicationGrant) { g.ClientURI = matcher },
		func(g *api.StandardV2PublicationGrant) { g.ClientURI = server },
		func(g *api.StandardV2PublicationGrant) { g.Contract = "ETH-BI2XUSD" },
		func(g *api.StandardV2PublicationGrant) { g.ReleaseEpoch = 3 },
	} {
		cfg.Publication.Grants[0] = grant
		change(&cfg.Publication.Grants[0])
		if _, ok := publicationPeers(cfg, markets, matchers, release, 2); ok {
			t.Fatal("shared or out-of-release publication peer admitted")
		}
	}
}
