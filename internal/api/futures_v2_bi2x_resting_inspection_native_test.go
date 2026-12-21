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
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
)

func TestBI2XHeldOpeningNativeTLSInspection(t *testing.T) {
	dir := os.Getenv("DEX_BI2X_RESTING_HTTP_FIXTURE")
	if dir == "" {
		t.Skip("external isolated native inspector fixture required")
	}
	actual, e := filepath.EvalSymlinks(dir)
	info, ie := os.Lstat(dir)
	if e != nil || ie != nil || actual != dir || filepath.Dir(dir) != "/tmp" ||
		!strings.HasPrefix(filepath.Base(dir), "bitdx-bi2x-shared-native-") || !info.IsDir() || info.Mode().Perm() != 0700 {
		t.Fatal("not isolated native fixture")
	}
	p := filepath.Join(dir, "bi2x-resting-inspection-fixture.json")
	f, e := os.Lstat(p)
	if e != nil || !f.Mode().IsRegular() || f.Mode().Perm() != 0600 || f.Size() < 20 || f.Size() > 8192 {
		t.Fatal("invalid isolated proof input")
	}
	var fx struct {
		Marker  string
		Pins    repo.BI2XHeldOpeningInspectionPins
		ID      repo.StandardV2WriteIdentity
		Request repo.BI2XHeldOpeningInspectionRequest
	}
	raw, e := os.ReadFile(p)
	if e != nil || json.Unmarshal(raw, &fx) != nil || fx.Marker != "isolated-native-BI2X-inspector-no-order-writes" || !fx.Request.Valid() {
		t.Fatal("invalid fixture proof")
	}
	dsn := os.Getenv("DEX_BI2X_HELD_OPENING_INSPECTOR_DSN")
	if !strings.Contains(dsn, "host=127.0.0.1 ") || !strings.Contains(dsn, " dbname=bitdx_bi2x_shared_fixture ") ||
		!strings.Contains(dsn, " sslmode=verify-full sslrootcert="+dir+"/server.crt") {
		t.Fatal("inspector DSN not fixture scope")
	}
	ctx, stop := context.WithTimeout(context.Background(), 5*time.Second)
	defer stop()
	view, e := repo.NewBI2XHeldOpeningInspector(ctx, dsn, fx.Pins)
	if e != nil {
		t.Fatal(e)
	}
	defer view.Close()
	const uri = "spiffe://fixture.local/bi2x-opening-inspector"
	const recoveryURI = "spiffe://fixture.local/bi2x-recovery"
	aPub, aKey, _ := ed25519.GenerateKey(rand.Reader)
	now := time.Now()
	ca := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "isolated BI2X inspection"}, NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign}
	aRaw, e := x509.CreateCertificate(rand.Reader, ca, ca, aPub, aKey)
	if e != nil {
		t.Fatal(e)
	}
	a, e := x509.ParseCertificate(aRaw)
	if e != nil {
		t.Fatal(e)
	}
	leaf := func(n int64, server bool) (tls.Certificate, string) {
		t.Helper()
		p, k, _ := ed25519.GenerateKey(rand.Reader)
		c := &x509.Certificate{SerialNumber: big.NewInt(n), NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour), KeyUsage: x509.KeyUsageDigitalSignature}
		if server {
			c.IPAddresses = []net.IP{net.ParseIP("127.0.0.1")}
			c.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}
		} else {
			u, _ := url.Parse(uri)
			c.URIs = []*url.URL{u}
			c.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth}
		}
		r, e := x509.CreateCertificate(rand.Reader, c, a, p, aKey)
		if e != nil {
			t.Fatal(e)
		}
		x, e := x509.ParseCertificate(r)
		if e != nil {
			t.Fatal(e)
		}
		h := sha256.Sum256(x.RawSubjectPublicKeyInfo)
		return tls.Certificate{Certificate: [][]byte{r}, PrivateKey: k, Leaf: x}, hex.EncodeToString(h[:])
	}
	server, _ := leaf(2, true)
	client, spki := leaf(3, false)
	wrong, _ := leaf(4, false)
	g := StandardV2SettlementEndpointGrant{Contract: fx.ID.Symbol, Writer: fx.ID.WriterID, ClientURI: uri, ReleaseRef: fx.ID.ReleaseRef, ReleaseEpoch: fx.ID.ReleaseEpoch}
	if _, e = NewBI2XHeldOpeningInspectionEndpoint(g, spki, recoveryURI, false, view.Inspect); e == nil {
		t.Fatal("default-off inspector mounted")
	}
	h, e := NewBI2XHeldOpeningInspectionEndpoint(g, spki, recoveryURI, true, view.Inspect)
	if e != nil {
		t.Fatal(e)
	}
	roots := x509.NewCertPool()
	roots.AddCert(a)
	s := httptest.NewUnstartedServer(h)
	s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: roots, Certificates: []tls.Certificate{server}}
	s.StartTLS()
	defer s.Close()
	makeClient := func(cert tls.Certificate) *http.Client {
		return &http.Client{Transport: &http.Transport{TLSClientConfig: &tls.Config{
			MinVersion: tls.VersionTLS13, RootCAs: roots, Certificates: []tls.Certificate{cert}}}, Timeout: 2 * time.Second}
	}
	ok := makeClient(client)
	defer ok.CloseIdleConnections()
	bad := makeClient(wrong)
	defer bad.CloseIdleConnections()
	body, _ := json.Marshal(fx.Request)
	call := func(c *http.Client, path string, input []byte, generation int64, want int) repo.BI2XHeldOpeningInspectionReply {
		t.Helper()
		req, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+path, bytes.NewReader(input))
		if e != nil {
			t.Fatal(e)
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-BitDx-Writer", fx.ID.WriterID)
		req.Header.Set("X-BitDx-Writer-Epoch", strconv.FormatInt(generation, 10))
		req.Header.Set("X-BitDx-Lease-Token", fx.ID.LeaseToken)
		out, e := c.Do(req)
		if e != nil {
			t.Fatal(e)
		}
		defer out.Body.Close()
		if out.StatusCode != want {
			t.Fatalf("inspector private status %d want %d", out.StatusCode, want)
		}
		var r repo.BI2XHeldOpeningInspectionReply
		if want == 200 && json.NewDecoder(out.Body).Decode(&r) != nil {
			t.Fatal("invalid native inspection wire")
		}
		return r
	}
	r := call(ok, BI2XHeldOpeningInspectPath, body, fx.ID.Generation, 200)
	if r.State != "ready" || r.Request != fx.Request || r.OrderVersion != 0 || r.FilledRaw != 0 || r.PlacementDigest != "" {
		t.Fatal("HTTP response pretended to place")
	}
	call(ok, BI2XHeldOpeningConfirmPath, body, fx.ID.Generation, 409)
	call(ok, BI2XHeldOpeningInspectPath, body, fx.ID.Generation-1, 409)
	call(bad, BI2XHeldOpeningInspectPath, body, fx.ID.Generation, 403)
	foreign := fx.Request
	foreign.Symbol = "BTC-BI2XUSD"
	foreign.CandidateDigest = foreign.Digest()
	x, _ := json.Marshal(foreign)
	call(ok, BI2XHeldOpeningInspectPath, x, fx.ID.Generation, 400)
	call(ok, "/internal/v2/futures/bi2x/held/opening/execute", body, fx.ID.Generation, 404)
	t.Log("actual pinned TLS1.3 BI2X inspector reached native scoped SQL; confirmation/execute denied")
}
