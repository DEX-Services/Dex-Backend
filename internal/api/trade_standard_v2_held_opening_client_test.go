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
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/engineclient"
	"github.com/dex/dex-backend/internal/repo"
)

func fixtureSPKIFingerprint(t *testing.T, cert tls.Certificate) string {
	t.Helper()
	leaf, e := x509.ParseCertificate(cert.Certificate[0])
	if e != nil {
		t.Fatal(e)
	}
	h := sha256.Sum256(leaf.RawSubjectPublicKeyInfo)
	return hex.EncodeToString(h[:])
}

func TestStandardV2HeldOpeningClientPinsPeerAndExactOutcome(t *testing.T) {
	const gatewayURI = "spiffe://fixture.local/backend-issuer-gateway"
	f := newNativeSettlementInteropTLS(t, gatewayURI)
	ticket := testOpeningTicket(time.Now().Add(30 * time.Second))
	var mode atomic.Value
	mode.Store("valid")
	var hits atomic.Int32
	var server *httptest.Server
	server = httptest.NewUnstartedServer(http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		hits.Add(1)
		uri, ok := verifiedSettlementClientURI(r)
		if !ok || uri != gatewayURI || r.URL.EscapedPath() != StandardFuturesV2HeldOpeningPath || r.URL.RawQuery != "" ||
			r.Method != http.MethodPost || len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("X-Engine-Secret")) != 0 ||
			r.Header.Get("X-BitDx-V2-Gateway-Proof") != ticket.GatewayTicket {
			t.Errorf("incorrect private held workload request")
			out.WriteHeader(403)
			return
		}
		raw, _ := io.ReadAll(r.Body)
		var in standardV2HeldOpeningWire
		if json.Unmarshal(raw, &in) != nil {
			t.Error("invalid private held order")
			out.WriteHeader(400)
			return
		}
		enc, _ := json.Marshal(in)
		if !bytes.Equal(enc, raw) || in.Symbol != testOpeningSymbol || in.Account != testOpeningAccount ||
			in.ClientID != testOpeningClient || in.ReleaseRef != testOpeningRelease || in.ReleaseEpoch != 11 ||
			in.QtyRaw != 200000000 || in.PriceRaw != 10000000000 || in.Leverage != 10 || in.Side != "BUY" {
			t.Error("private held matcher received different scoped order", in)
			out.WriteHeader(400)
			return
		}
		got := standardV2HeldOpeningOutcome{Symbol: in.Symbol, Account: in.Account, ClientID: in.ClientID, ReleaseRef: in.ReleaseRef,
			ReleaseEpoch: in.ReleaseEpoch, OrderID: ticket.OrderID, Status: "PARTIALLY_FILLED", QuantityRaw: in.QtyRaw,
			FilledRaw: 50000000, TradeIDs: []string{"held-native-trade"}}
		switch mode.Load().(string) {
		case "redirect":
			http.Redirect(out, r, server.URL+"/order", http.StatusTemporaryRedirect)
			return
		case "bad symbol":
			got.Symbol = "ETH-BI2XUSD"
		case "bad identity":
			got.OrderID = "foreign"
		case "dup trades":
			got.TradeIDs = append(got.TradeIDs, got.TradeIDs[0])
		case "loss":
			out.WriteHeader(503)
			return
		case "bad encoding":
			out.Header().Set("Content-Encoding", "gzip")
		}
		writeJSON(out, 200, got)
	}))
	server.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: f.ca, Certificates: []tls.Certificate{f.server}}
	server.StartTLS()
	defer server.Close()
	cfg := StandardV2HeldOpeningClientConfig{Origin: server.URL, MatcherURI: nativeSettlementWalletURI, MatcherServerName: "127.0.0.1",
		MatcherPublicKeySHA256: fixtureSPKIFingerprint(t, f.server), GatewayURI: gatewayURI, GatewayPublicKeySHA256: fixtureSPKIFingerprint(t, f.writer),
		ReleaseRef: testOpeningRelease, ReleaseEpoch: 11, SymbolsCSV: testOpeningSymbol, Roots: f.ca, ClientCertificate: f.writer}
	sink, e := NewStandardV2HeldOpeningClient(cfg)
	if e != nil {
		t.Fatal(e)
	}
	defer sink.Close()
	leverage := 10
	in := StandardFuturesV2OpeningInput{Order: engineclient.TradeOrder{AccountID: testOpeningAccount, Symbol: testOpeningSymbol,
		ClientOrderID: testOpeningClient, Type: "LIMIT", Market: "FUTURES", MarginMode: "isolated", Price: "100", Qty: "2", Leverage: &leverage, Side: "BUY"},
		ReleaseRef: testOpeningRelease, ReleaseEpoch: 11, Authorization: ticket}
	for _, m := range []string{"bad symbol", "bad identity", "dup trades", "loss", "bad encoding", "redirect"} {
		mode.Store(m)
		if _, e = sink.SubmitHeldOpening(context.Background(), in); e == nil {
			t.Fatal("held request accepted", m)
		}
	}
	if hits.Load() != 6 {
		t.Fatal("redirect or retry caused extra request", hits.Load())
	}
	tmp := in
	tmp.Order.Qty = "1"
	if _, e = sink.SubmitHeldOpening(context.Background(), tmp); e == nil || hits.Load() != 6 {
		t.Fatal("changed command leaked to matcher")
	}
	for _, wrong := range []StandardV2HeldOpeningClientConfig{
		func() StandardV2HeldOpeningClientConfig {
			x := cfg
			x.MatcherPublicKeySHA256 = strings.Repeat("F", 64)
			return x
		}(),
		func() StandardV2HeldOpeningClientConfig {
			x := cfg
			x.MatcherPublicKeySHA256 = strings.Repeat("f", 64)
			return x
		}(),
		func() StandardV2HeldOpeningClientConfig {
			x := cfg
			x.MatcherURI = "spiffe://fixture.local/other"
			return x
		}(),
		func() StandardV2HeldOpeningClientConfig { x := cfg; x.Origin = "https://198.51.100.1:443"; return x }(),
	} {
		bad, err := NewStandardV2HeldOpeningClient(wrong)
		if err == nil {
			if _, err = bad.SubmitHeldOpening(context.Background(), in); err == nil {
				t.Fatal("unapproved peer accepted")
			}
			bad.Close()
		}
	}
	if hits.Load() != 6 {
		t.Fatal("unapproved peer received opaque ticket", hits.Load())
	}

	// Actual normal public order handler must preserve the existing session
	// ownership and use the distinct pinned transport, never a generic client.
	mode.Store("valid")
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) { t.Error("normal V2 order used legacy engine") })
	ts.StandardOpeningV2, e = NewStandardFuturesV2OpeningGateway(StandardFuturesV2OpeningConfig{Enabled: true, SymbolsCSV: testOpeningSymbol,
		ReleaseRef: testOpeningRelease, ReleaseEpoch: 11}, testOpeningIssuer(func(_ context.Context, req repo.StandardV2GatewayIssueRequest) (repo.StandardV2GatewayIssuedTicket, error) {
		if req.Account != testOpeningAccount {
			return repo.StandardV2GatewayIssuedTicket{}, repo.ErrStandardV2WriteConflict
		}
		return ticket, nil
	}), sink)
	if e != nil {
		t.Fatal(e)
	}
	mux := http.NewServeMux()
	ts.RegisterMutationRoutes(mux)
	body := "{\"symbol\":\"BTC-BI2XUSD\",\"market\":\"FUTURES\",\"type\":\"LIMIT\",\"side\":\"BUY\",\"price\":\"100\",\"qty\":\"2\",\"marginMode\":\"isolated\",\"leverage\":10,\"clientOrderId\":\"stable-client\",\"v2IntentId\":\"independent-intent\",\"v2ConsentDigest\":\"" + strings.Repeat("e", 64) + "\"}"
	out := httptest.NewRecorder()
	mux.ServeHTTP(out, sessionRequest(t, jwt, testOpeningAccount, http.MethodPost, "/trade/order", body))
	if out.Code != 200 || !strings.Contains(out.Body.String(), "\"filled\":\"0.5\"") ||
		strings.Contains(out.Body.String(), ticket.GatewayTicket) || hits.Load() != 7 {
		t.Fatal("normal authentication to private mTLS held matcher not verified", out.Code, out.Body.String(), hits.Load())
	}
}
