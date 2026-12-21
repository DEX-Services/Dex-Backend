package api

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
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
)

func TestBI2XHeldOpeningNativeAtomicTLS(t *testing.T) {
	work := os.Getenv("DEX_BI2X_ATOMIC_PLACE_HTTP_FIXTURE")
	if work == "" {
		t.Skip("externally provisioned disposable PostgreSQL fixture required")
	}
	actual, e := filepath.EvalSymlinks(work)
	info, se := os.Lstat(work)
	if e != nil || se != nil || actual != work || filepath.Dir(work) != "/tmp" ||
		!strings.HasPrefix(filepath.Base(work), "bitdx-bi2x-shared-native-") || !info.IsDir() || info.Mode().Perm() != 0700 {
		t.Fatal("not an isolated BI2X native fixture")
	}
	readExact := func(name string, limit int64) []byte {
		t.Helper()
		p := filepath.Join(work, name)
		i, e := os.Lstat(p)
		if e != nil || !i.Mode().IsRegular() || i.Mode().Perm() != 0600 || i.Size() < 1 || i.Size() > limit {
			t.Fatal("invalid isolated fixture file", name)
		}
		raw, e := os.ReadFile(p)
		if e != nil {
			t.Fatal(e)
		}
		return raw
	}
	put := func(name string, b []byte) {
		t.Helper()
		f, e := os.OpenFile(filepath.Join(work, name), os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if e != nil {
			t.Fatal(e)
		}
		defer f.Close()
		if _, e = f.Write(b); e != nil {
			t.Fatal(e)
		}
	}
	var fx struct {
		Marker, Phase                                                             string
		Pins                                                                      repo.BI2XHeldAtomicRestingPins
		Identity                                                                  repo.StandardV2WriteIdentity
		Body                                                                      []byte
		RecoveredCheckpoint                                                       string
		RecoveredSequence                                                         int64
		RecoveredSigner, RecoveredSnapshot, RecoveredManifest, RecoveredSignature []byte
		LoseWarmReply                                                             bool
	}
	if e = json.Unmarshal(readExact("atomic-place-wallet-input.json", 1050000), &fx); e != nil || fx.Marker != "isolated-native-BI2X-atomic-placed-or-replayed" ||
		(fx.Phase != "warm" && fx.Phase != "cold" && fx.Phase != "recovered") {
		t.Fatal("invalid isolated test input")
	}
	var in BI2XHeldAtomicRestingPlaceRequest
	if json.Unmarshal(fx.Body, &in) != nil || !in.Request.Valid() || fx.Identity.Symbol != in.Request.Symbol {
		t.Fatal("invalid isolated held packet")
	}
	dsn := os.Getenv("DEX_BI2X_HELD_ATOMIC_RESTING_DSN")
	if !strings.Contains(dsn, "host=127.0.0.1 ") || !strings.Contains(dsn, " dbname=bitdx_bi2x_shared_fixture ") ||
		!strings.Contains(dsn, " sslmode=verify-full sslrootcert="+work+"/server.crt") {
		t.Fatal("wallet DSN outside disposable TLS scope")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 9*time.Second)
	defer cancel()
	wallet, e := repo.NewBI2XHeldAtomicResting(ctx, dsn, fx.Pins)
	if e != nil {
		t.Fatal(e)
	}
	defer wallet.Close()

	const serverURI = "spiffe://fixture.local/bi2x-atomic-wallet"
	const clientURI = "spiffe://fixture.local/bi2x-atomic-matcher"
	const observerURI = "spiffe://fixture.local/bi2x-opening-inspector"
	const recoveryURI = "spiffe://fixture.local/bi2x-recovery"
	stamp := time.Now()
	pub, private, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	ca := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "isolated BI2X atomic placement"}, IsCA: true,
		BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign, NotBefore: stamp.Add(-time.Minute), NotAfter: stamp.Add(time.Hour)}
	caRaw, e := x509.CreateCertificate(rand.Reader, ca, ca, pub, private)
	if e != nil {
		t.Fatal(e)
	}
	caParsed, e := x509.ParseCertificate(caRaw)
	if e != nil {
		t.Fatal(e)
	}
	roots := x509.NewCertPool()
	roots.AddCert(caParsed)
	leaf := func(n int64, who string, server bool) (tls.Certificate, string) {
		t.Helper()
		pk, sk, e := ed25519.GenerateKey(rand.Reader)
		if e != nil {
			t.Fatal(e)
		}
		uri, e := url.Parse(who)
		if e != nil {
			t.Fatal(e)
		}
		cert := &x509.Certificate{SerialNumber: big.NewInt(n), KeyUsage: x509.KeyUsageDigitalSignature,
			NotBefore: stamp.Add(-time.Minute), NotAfter: stamp.Add(time.Hour), URIs: []*url.URL{uri}, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth}}
		if server {
			cert.IPAddresses = []net.IP{net.ParseIP("127.0.0.1")}
			cert.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}
		}
		der, e := x509.CreateCertificate(rand.Reader, cert, caParsed, pk, private)
		if e != nil {
			t.Fatal(e)
		}
		parsed, e := x509.ParseCertificate(der)
		if e != nil {
			t.Fatal(e)
		}
		spki := sha256.Sum256(parsed.RawSubjectPublicKeyInfo)
		return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: sk, Leaf: parsed}, hex.EncodeToString(spki[:])
	}
	srv, srvSPKI := leaf(2, serverURI, true)
	placement, placeSPKI := leaf(3, clientURI, false)
	wrongKey, _ := leaf(4, clientURI, false)
	reader, _ := leaf(5, observerURI, false)
	g := StandardV2SettlementEndpointGrant{Contract: fx.Identity.Symbol, Writer: fx.Identity.WriterID, ClientURI: clientURI,
		ReleaseRef: fx.Identity.ReleaseRef, ReleaseEpoch: fx.Identity.ReleaseEpoch}
	if h, e := NewBI2XHeldAtomicRestingEndpoint(g, placeSPKI, observerURI, recoveryURI, false, wallet); h != nil || e == nil {
		t.Fatal("default-off placement mounted")
	}
	if h, e := NewBI2XHeldAtomicRestingEndpoint(g, placeSPKI, clientURI, recoveryURI, true, wallet); h != nil || e == nil {
		t.Fatal("inspector silently reused placement authority")
	}
	endpoint, e := NewBI2XHeldAtomicRestingEndpoint(g, placeSPKI, observerURI, recoveryURI, true, wallet)
	if e != nil {
		t.Fatal(e)
	}

	var lost atomic.Bool
	guarded := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !fx.LoseWarmReply || fx.Phase != "warm" || lost.Load() {
			endpoint.ServeHTTP(w, r)
			return
		}
		saved := httptest.NewRecorder()
		endpoint.ServeHTTP(saved, r)
		if saved.Code == 200 && lost.CompareAndSwap(false, true) {
			conn, _, e := w.(http.Hijacker).Hijack()
			if e == nil {
				_ = conn.Close()
			}
			return
		}
		for key, v := range saved.Header() {
			w.Header()[key] = v
		}
		w.WriteHeader(saved.Code)
		_, _ = w.Write(saved.Body.Bytes())
	})
	server := httptest.NewUnstartedServer(guarded)
	server.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: roots, Certificates: []tls.Certificate{srv}}
	server.StartTLS()
	defer server.Close()
	makeHTTP := func(cert tls.Certificate) *http.Client {
		return &http.Client{Transport: &http.Transport{Proxy: nil, TLSClientConfig: &tls.Config{
			MinVersion: tls.VersionTLS13, RootCAs: roots, Certificates: []tls.Certificate{cert}}}, Timeout: 2 * time.Second}
	}
	doHTTP := func(client *http.Client, path string, body []byte, gen int64, expect int, origin bool) []byte {
		t.Helper()
		req, e := http.NewRequestWithContext(ctx, http.MethodPost, server.URL+path, bytes.NewReader(body))
		if e != nil {
			t.Fatal(e)
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-BitDx-Writer", fx.Identity.WriterID)
		req.Header.Set("X-BitDx-Writer-Epoch", strconv.FormatInt(gen, 10))
		req.Header.Set("X-BitDx-Lease-Token", fx.Identity.LeaseToken)
		if origin {
			req.Header.Set("Origin", "https://fixture.local")
		}
		got, e := client.Do(req)
		if expect == 0 && e != nil {
			return nil
		}
		if e != nil {
			t.Fatal("private placement transport failed", e)
		}
		defer got.Body.Close()
		if got.StatusCode != expect {
			t.Fatalf("private placement status got %d want %d", got.StatusCode, expect)
		}
		raw, e := io.ReadAll(io.LimitReader(got.Body, 12289))
		if e != nil || len(raw) > 12288 {
			t.Fatal("private response malformed")
		}
		return raw
	}
	client := makeHTTP(placement)
	defer client.CloseIdleConnections()
	otherKey := makeHTTP(wrongKey)
	defer otherKey.CloseIdleConnections()
	observer := makeHTTP(reader)
	defer observer.CloseIdleConnections()
	if fx.Phase == "warm" {
		doHTTP(otherKey, BI2XHeldAtomicRestingPlacePath, fx.Body, fx.Identity.Generation, 403, false)
		doHTTP(observer, BI2XHeldAtomicRestingPlacePath, fx.Body, fx.Identity.Generation, 403, false)
		doHTTP(client, BI2XHeldAtomicRestingPlacePath, fx.Body, fx.Identity.Generation-1, 409, false)
		doHTTP(client, BI2XHeldAtomicRestingPlacePath, fx.Body, fx.Identity.Generation, 401, true)
		doHTTP(client, BI2XHeldOpeningInspectPath, fx.Body, fx.Identity.Generation, 404, false)
		var altered BI2XHeldAtomicRestingPlaceRequest
		_ = json.Unmarshal(fx.Body, &altered)
		altered.AuthoritySignature[0] ^= 1
		b, _ := json.Marshal(altered)
		doHTTP(client, BI2XHeldAtomicRestingPlacePath, b, fx.Identity.Generation, 409, false)
	}
	var raw []byte
	if probe := os.Getenv("BITDX_BI2X_ATOMIC_PLACE_MATCHER_PROBE"); probe != "" {
		actual, e := filepath.EvalSymlinks(probe)
		i, se := os.Lstat(probe)
		if e != nil || se != nil || actual != probe || !strings.HasPrefix(probe, "/tmp/bitdx-syd-atomic-") ||
			!i.Mode().IsRegular() || i.Mode().Perm()&0077 != 0 || i.Mode().Perm()&0100 == 0 {
			t.Fatal("not an exact isolated matcher probe")
		}
		pk, e := x509.MarshalPKCS8PrivateKey(placement.PrivateKey)
		if e != nil {
			t.Fatal(e)
		}
		key := map[string][]byte{"atomic-place-ca.pem": pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: caRaw}),
			"atomic-place-client.pem": pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: placement.Certificate[0]}),
			"atomic-place-client.key": pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: pk})}
		// Files are replaced only between independently authenticated probe phases,
		// and only inside the marker-validated owner-only disposable directory.
		for name, content := range key {
			put(name, content)
			defer os.Remove(filepath.Join(work, name))
		}
		packet := map[string]any{"phase": fx.Phase, "origin": server.URL, "serverURI": serverURI, "serverSPKI": srvSPKI, "writer": fx.Identity.WriterID,
			"leaseToken": fx.Identity.LeaseToken, "placementSigner": fx.Pins.PlacementSigner, "recoverySignerDigest": fx.Pins.RecoverySignerDigest,
			"markSignerDigest": fx.Pins.MarkSignerDigest, "intentSignerDigest": fx.Pins.IntentSignerDigest, "body": fx.Body, "loseWarmReply": fx.LoseWarmReply,
			"recoveredCheckpoint": fx.RecoveredCheckpoint, "recoveredSigner": fx.RecoveredSigner, "recoveredSnapshot": fx.RecoveredSnapshot,
			"recoveredManifest": fx.RecoveredManifest, "recoveredSignature": fx.RecoveredSignature, "recoveredSequence": fx.RecoveredSequence}
		b, e := json.Marshal(packet)
		if e != nil {
			t.Fatal(e)
		}
		put("bi2x-atomic-place-probe.marker", []byte("BITDX_BI2X_ATOMIC_PLACE_MATCHER_V1\n"))
		defer os.Remove(filepath.Join(work, "bi2x-atomic-place-probe.marker"))
		put("bi2x-atomic-place-probe.json", b)
		defer os.Remove(filepath.Join(work, "bi2x-atomic-place-probe.json"))
		proc := exec.CommandContext(ctx, probe, "-test.run", "^TestNativeBI2XAtomicPlacementWalletInterop$", "-test.v", "-test.timeout", "8s")
		proc.Env = []string{"PATH=/usr/bin:/bin", "LANG=C", "GOMAXPROCS=2", "BITDX_BI2X_ATOMIC_PLACE_PROBE_DIR=" + work}
		log, e := proc.CombinedOutput()
		if e != nil || !bytes.Contains(log, []byte("--- PASS: TestNativeBI2XAtomicPlacementWalletInterop")) {
			t.Fatalf("native matcher test failed in %s: %v %s", fx.Phase, e, log)
		}
		t.Logf("%s", log)
		if fx.Phase == "recovered" {
			return
		}
		raw = readExact("bi2x-atomic-place-result.json", 12288)
		defer os.Remove(filepath.Join(work, "bi2x-atomic-place-result.json"))
	} else {
		if fx.Phase == "recovered" {
			return
		}
		if fx.Phase == "warm" && fx.LoseWarmReply {
			doHTTP(client, BI2XHeldAtomicRestingPlacePath, fx.Body, fx.Identity.Generation, 0, false)
		}
		raw = doHTTP(client, BI2XHeldAtomicRestingPlacePath, fx.Body, fx.Identity.Generation, 200, false)
	}
	if fx.Phase == "warm" && fx.LoseWarmReply && !lost.Load() {
		t.Fatal("expected one lost committed response")
	}
	var output repo.BI2XHeldOpeningInspectionReply
	if json.Unmarshal(raw, &output) != nil || output.State != "committed" || output.Request != in.Request || output.OrderVersion != 1 || output.FilledRaw != 0 || len(output.PlacementDigest) != 64 {
		t.Fatal("real wallet reply did not prove exact committed placement")
	}
	canonical, e := json.Marshal(output)
	if e != nil {
		t.Fatal(e)
	}
	put("atomic-place-wallet-output.json", canonical)
	t.Logf("ATOMIC_BI2X_PINNED_TLS_NATIVE %s original sealed response; direct lab matcher=%t", fx.Phase, os.Getenv("BITDX_BI2X_ATOMIC_PLACE_MATCHER_PROBE") != "")
}
