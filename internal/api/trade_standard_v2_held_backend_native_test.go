//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/engineclient"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

// TestNativeStandardBackendToPrivateHeldMatcher is a private subprocess
// driver for the matcher's disposable integration only. Its issuer hook
// selects an already independently issued fixture ticket, never fabricates
// authority from the HTTP session. The real matcher still looks up the
// independent ticket via the private canonical wallet resolver.
func TestNativeStandardBackendToPrivateHeldMatcher(t *testing.T) {
	dir := os.Getenv("BITDX_HELD_BACKEND_FIXTURE_DIR")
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
	if string(read("marker", 128)) != "BITDX_STANDARD_HELD_BACKEND_INTEROP_V1\n" {
		t.Fatal("wrong isolated held-backend fixture marker")
	}
	var p struct {
		Origin            string    `json:"origin"`
		MatcherURI        string    `json:"matcherURI"`
		MatcherServerName string    `json:"matcherServerName"`
		MatcherPin        string    `json:"matcherPin"`
		GatewayURI        string    `json:"gatewayURI"`
		GatewayPin        string    `json:"gatewayPin"`
		ReleaseRef        string    `json:"releaseRef"`
		ReleaseEpoch      int64     `json:"releaseEpoch"`
		Symbol            string    `json:"symbol"`
		Account           string    `json:"account"`
		ClientID          string    `json:"clientId"`
		ApprovalID        string    `json:"approvalId"`
		OrderID           string    `json:"orderId"`
		Command           []byte    `json:"command"`
		CommandDigest     string    `json:"commandDigest"`
		Ticket            string    `json:"ticket"`
		ExpiresAt         time.Time `json:"expiresAt"`
		IssuerEpoch       int64     `json:"issuerEpoch"`
		IntentID          string    `json:"intentId"`
		ConsentDigest     string    `json:"consentDigest"`
		ExpectedStatus    string    `json:"expectedStatus"`
		ExpectedFilled    string    `json:"expectedFilled"`
	}
	d := json.NewDecoder(bytes.NewReader(read("held-backend-probe.json", 16<<10)))
	d.DisallowUnknownFields()
	if d.Decode(&p) != nil || d.Decode(new(any)) != io.EOF {
		t.Fatal("invalid isolated held-backend plan")
	}
	u, e := url.Parse(p.Origin)
	if e != nil || u.Scheme != "https" {
		t.Fatal("non-TLS held matcher fixture")
	}
	a, e := netip.ParseAddrPort(u.Host)
	if e != nil || a.Addr().String() != "127.0.0.1" {
		t.Fatal("unapproved non-loopback held fixture origin")
	}
	if !strings.HasPrefix(p.MatcherURI, "spiffe://fixture.local/") || !strings.HasPrefix(p.GatewayURI, "spiffe://fixture.local/") ||
		p.Symbol != "BTC-BI2XUSD" || p.ReleaseRef != "canonical-fixture-release" || p.ReleaseEpoch != 11 ||
		!strings.HasPrefix(p.Account, "owned-") || !strings.HasPrefix(p.IntentID, "fixture-gateway-") ||
		(p.ExpectedStatus != "OPEN" && p.ExpectedStatus != "PARTIALLY_FILLED" && p.ExpectedStatus != "FILLED") {
		t.Fatal("unexpected held-backend test scope")
	}
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(read("matcher-ca.pem", 64<<10)) {
		t.Fatal("invalid matcher fixture CA")
	}
	cert, e := tls.X509KeyPair(read("gateway-cert.pem", 64<<10), read("gateway-key.pem", 16<<10))
	if e != nil {
		t.Fatal("invalid matcher fixture mTLS client pair")
	}
	cfg := StandardV2HeldOpeningClientConfig{
		Origin: p.Origin, MatcherURI: p.MatcherURI, MatcherServerName: p.MatcherServerName, MatcherPublicKeySHA256: p.MatcherPin,
		GatewayURI: p.GatewayURI, GatewayPublicKeySHA256: p.GatewayPin, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch,
		SymbolsCSV: p.Symbol, Roots: roots, ClientCertificate: cert,
	}
	sink, e := NewStandardV2HeldOpeningClient(cfg)
	if e != nil {
		t.Fatal("held matcher client configuration rejected")
	}
	defer sink.Close()
	var command wallet.Command
	sha := sha256.Sum256(p.Command)
	if json.Unmarshal(p.Command, &command) != nil || command.ValidateEnvelope() != nil || command.Kind != "reserve" ||
		command.UserID != p.Account || command.Symbol != p.Symbol || command.OrderID != p.OrderID ||
		hex.EncodeToString(sha[:]) != p.CommandDigest || !p.ExpiresAt.After(time.Now()) {
		t.Fatal("fixture does not contain an independently verified exact opening command")
	}
	ticket := repo.StandardV2GatewayIssuedTicket{ApprovalID: p.ApprovalID, OrderID: p.OrderID, CommandDigest: p.CommandDigest,
		GatewayTicket: p.Ticket, Command: p.Command, ExpiresAt: p.ExpiresAt, IssuerEpoch: p.IssuerEpoch}
	backend, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		t.Error("native held opening reached generic legacy backend upstream")
	})
	var used atomic.Int32
	backend.StandardOpeningV2, e = NewStandardFuturesV2OpeningGateway(StandardFuturesV2OpeningConfig{Enabled: true, SymbolsCSV: p.Symbol,
		ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch}, testOpeningIssuer(func(_ context.Context, r repo.StandardV2GatewayIssueRequest) (repo.StandardV2GatewayIssuedTicket, error) {
		used.Add(1)
		if r.Symbol != p.Symbol || r.Account != p.Account || r.ClientID != p.ClientID || r.IntentID != p.IntentID || r.ConsentDigest != p.ConsentDigest {
			return repo.StandardV2GatewayIssuedTicket{}, repo.ErrStandardV2WriteConflict
		}
		return ticket, nil
	}), sink)
	if e != nil {
		t.Fatal("normal backend fixture gateway setup denied")
	}
	mux := http.NewServeMux()
	backend.RegisterMutationRoutes(mux)
	httpBackend := httptest.NewServer(mux)
	defer httpBackend.Close()
	side := "BUY"
	if command.Side == "SHORT" {
		side = "SELL"
	}
	body, _ := json.Marshal(map[string]any{
		"symbol": p.Symbol, "market": "FUTURES", "side": side, "type": "LIMIT", "price": renderV2CancelFill(command.LimitPriceRaw),
		"qty": renderV2CancelFill(command.QtyRaw), "leverage": command.Leverage, "marginMode": "isolated",
		"clientOrderId": p.ClientID, "v2IntentId": p.IntentID, "v2ConsentDigest": p.ConsentDigest, "account": "ignorable-spoof",
	})
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	req, e := http.NewRequestWithContext(ctx, http.MethodPost, httpBackend.URL+"/trade/order?account=ignored", bytes.NewReader(body))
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
		t.Fatal("normal backend HTTP request unavailable")
	}
	defer resp.Body.Close()
	raw, e := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if e != nil || resp.StatusCode != 200 || bytes.Contains(raw, []byte(p.Ticket)) {
		t.Fatalf("normal backend did not return sealed result, status %d, intent callback count %d", resp.StatusCode, used.Load())
	}
	var out engineclient.OrderResponse
	if json.Unmarshal(raw, &out) != nil || out.OrderID != p.OrderID || out.Status != p.ExpectedStatus ||
		out.Filled != p.ExpectedFilled || used.Load() != 1 {
		t.Fatal("wrong owner-bound sealed native outcome", out.OrderID, out.Status, out.Filled, strconv.Itoa(int(used.Load())))
	}
	t.Log("actual normal backend HTTP authenticated session and verified the independently issued canonical ticket; pinned mTLS client received exact sealed native held matcher outcome, without a legacy request")
}
