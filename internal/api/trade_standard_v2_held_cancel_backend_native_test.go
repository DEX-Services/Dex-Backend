//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/engineclient"
)

// TestNativeStandardBackendToPrivateHeldCancel drives the actual backend
// HTTP route to the real matcher's private mTLS held route in isolation.
func TestNativeStandardBackendToPrivateHeldCancel(t *testing.T) {
	dir := os.Getenv("BITDX_HELD_BACKEND_CANCEL_FIXTURE_DIR")
	if dir == "" {
		t.Skip("actual matcher held-only disposable interop fixture required")
	}
	real, e := filepath.EvalSymlinks(dir)
	fi, fe := os.Lstat(real)
	if e != nil || fe != nil || !filepath.IsAbs(dir) || filepath.Clean(dir) != dir || !fi.IsDir() || !nativeBookOwned(fi) ||
		fi.Mode().Perm() != 0700 || (filepath.Dir(real) != "/tmp" && filepath.Dir(real) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(real), "bitdx-v2-wallet-interop-") {
		t.Fatal("invalid isolated held-backend fixture directory")
	}
	read := func(name string, max int64) []byte {
		t.Helper()
		path := filepath.Join(real, name)
		f, e := os.Lstat(path)
		if e != nil || !f.Mode().IsRegular() || f.Mode().Perm() != 0600 || !nativeBookOwned(f) || f.Size() == 0 || f.Size() > max {
			t.Fatal("invalid isolated held-backend fixture file", name)
		}
		b, e := os.ReadFile(path)
		if e != nil || len(b) == 0 || int64(len(b)) > max {
			t.Fatal("unavailable isolated held-backend fixture file", name)
		}
		return b
	}
	if string(read("marker", 128)) != "BITDX_STANDARD_HELD_CANCEL_BACKEND_INTEROP_V1\n" {
		t.Fatal("wrong isolated held-backend fixture marker")
	}
	var p struct {
		Origin            string `json:"origin"`
		MatcherURI        string `json:"matcherURI"`
		MatcherServerName string `json:"matcherServerName"`
		MatcherPin        string `json:"matcherPin"`
		GatewayURI        string `json:"gatewayURI"`
		GatewayPin        string `json:"gatewayPin"`
		ReleaseRef        string `json:"releaseRef"`
		ReleaseEpoch      int64  `json:"releaseEpoch"`
		Symbol            string `json:"symbol"`
		Account           string `json:"account"`
		OrderID           string `json:"orderId"`
		OrderVersion      int64  `json:"orderVersion"`
		IntentID          string `json:"intentId"`
		ConsentDigest     string `json:"consentDigest"`
		ExpectedFilled    string `json:"expectedFilled"`
	}
	d := json.NewDecoder(bytes.NewReader(read("held-cancel-backend-probe.json", 16<<10)))
	d.DisallowUnknownFields()
	if d.Decode(&p) != nil || d.Decode(new(any)) != io.EOF {
		t.Fatal("invalid disposable held cancellation inputs")
	}
	u, e := url.Parse(p.Origin)
	if e != nil || u.Scheme != "https" {
		t.Fatal("private HTTPS required")
	}
	addr, e := netip.ParseAddrPort(u.Host)
	if e != nil || addr.Addr().String() != "127.0.0.1" {
		t.Fatal("requires disposable loopback matcher")
	}
	if !strings.HasPrefix(p.MatcherURI, "spiffe://fixture.local/") || !strings.HasPrefix(p.GatewayURI, "spiffe://fixture.local/") ||
		p.Symbol != "BTC-BI2XUSD" || p.ReleaseRef != "canonical-fixture-release" || p.ReleaseEpoch != 11 ||
		!strings.HasPrefix(p.Account, "owned-") || !strings.HasPrefix(p.IntentID, "fixture-") || p.OrderVersion < 1 {
		t.Fatal("not the exact disposable native cancellation scenario")
	}
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(read("matcher-ca.pem", 64<<10)) {
		t.Fatal("invalid matcher fixture CA")
	}
	cert, e := tls.X509KeyPair(read("gateway-cert.pem", 64<<10), read("gateway-key.pem", 16<<10))
	if e != nil {
		t.Fatal("invalid matcher fixture mTLS key pair")
	}
	sink, e := NewStandardV2HeldCancelClient(StandardV2HeldOpeningClientConfig{
		Origin: p.Origin, MatcherURI: p.MatcherURI, MatcherServerName: p.MatcherServerName, MatcherPublicKeySHA256: p.MatcherPin,
		GatewayURI: p.GatewayURI, GatewayPublicKeySHA256: p.GatewayPin, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch,
		SymbolsCSV: p.Symbol, Roots: roots, ClientCertificate: cert,
	})
	if e != nil {
		t.Fatal("held matcher cancellation client setup rejected")
	}
	defer sink.Close()
	backend, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		t.Error("native held cancel reached generic legacy path")
	})
	backend.StandardCancelV2, e = NewStandardFuturesV2CancelGateway(StandardFuturesV2CancelConfig{
		Enabled: true, SymbolsCSV: p.Symbol, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch}, sink)
	if e != nil {
		t.Fatal("normal backend cancellation gateway setup rejected")
	}
	mux := http.NewServeMux()
	backend.RegisterMutationRoutes(mux)
	httpBackend := httptest.NewServer(mux)
	defer httpBackend.Close()
	body, _ := json.Marshal(map[string]any{"symbol": p.Symbol, "market": "FUTURES", "orderId": p.OrderID,
		"v2ExpectedVersion": p.OrderVersion, "v2CancelIntentId": p.IntentID, "v2CancelConsentDigest": p.ConsentDigest, "account": "ignored"})
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	req, e := http.NewRequestWithContext(ctx, http.MethodPost, httpBackend.URL+"/trade/cancel", bytes.NewReader(body))
	if e != nil {
		t.Fatal(e)
	}
	session, _, e := jwt.Issue(p.Account, "0xabc", "")
	if e != nil {
		t.Fatal(e)
	}
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: session})
	req.Header.Set("Content-Type", "application/json")
	resp, e := httpBackend.Client().Do(req)
	if e != nil {
		t.Fatal("normal backend cancel unavailable")
	}
	defer resp.Body.Close()
	raw, e := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if e != nil || resp.StatusCode != 200 || bytes.Contains(raw, []byte(p.ConsentDigest)) {
		t.Fatalf("normal backend cancellation did not return sealed result, status %d", resp.StatusCode)
	}
	var out engineclient.OrderResponse
	if json.Unmarshal(raw, &out) != nil || out.OrderID != p.OrderID || out.Status != "CANCELLED" || out.Filled != p.ExpectedFilled {
		t.Fatal("wrong sealed owned cancellation", out.OrderID, out.Status, out.Filled)
	}
	t.Log("actual normal backend HTTP authenticated session and received exact private-mTLS native held cancellation; unchanged completed quantity, no legacy request")
}
