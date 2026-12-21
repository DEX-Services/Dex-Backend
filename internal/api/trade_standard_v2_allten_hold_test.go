package api

import (
	"context"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/engineclient"
)

type mustNotBindAllTen struct{ n *atomic.Int32 }

func (p mustNotBindAllTen) BindVerifiedHeldGateway(context.Context, StandardFuturesV2GatewayRelease) (StandardFuturesV2GatewayBinding, error) {
	p.n.Add(1)
	return StandardFuturesV2GatewayBinding{}, nil
}

func TestBackendAllTenHeldMutationEntryBreaksNoSpotAndNoFutureFallback(t *testing.T) {
	var engineCalls, usedProvider atomic.Int32
	legacy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		engineCalls.Add(1)
		if r.URL.Path != "/cancel" || r.URL.Query().Get("market") != "SPOT" || r.URL.Query().Get("symbol") != "BI2X-BI2XUSD" {
			t.Error("non-Spot request reached legacy engine")
		}
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, `{"orderId":"spot-unchanged","status":"CANCELLED","filled":"0"}`)
	}))
	defer legacy.Close()
	j := auth.NewJWTIssuer("isolated-synthetic-gateway-test-only", time.Minute)
	token, _, e := j.Issue("synthetic-account", "synthetic-wallet", "")
	if e != nil {
		t.Fatal(e)
	}
	s := &TradeServer{Server: &Server{JWT: j, Log: slog.New(slog.NewTextHandler(io.Discard, nil))}, Engine: engineclient.NewForTest(legacy.URL, "isolated-engine-fixture", legacy.Client())}
	p := mustNotBindAllTen{&usedProvider}
	c := StandardFuturesV2GatewayRelease{Version: 2, Mode: StandardFuturesV2AllTenHoldMode, ReleaseRef: "fixture-allten", ReleaseEpoch: 11, LegacyGeneration: 7,
		SymbolsCSV: StandardFuturesV2StockNineCSV, OperatorApprovalRef: "global-fixture", AllTenFenceSHA256: strings.Repeat("a", 64),
		BI2XSymbol: standardFuturesV2BI2XSymbol, BI2XProviderKind: StandardFuturesV2DedicatedBI2XHeldProvider,
		BI2XApprovalRef: "bi2x-separate", BI2XHeldEvidenceSHA256: strings.Repeat("b", 64)}
	if e = ConfigureStandardFuturesV2Gateway(context.Background(), s, c, p); e != nil {
		t.Fatal(e)
	}
	if e = ConfigureStandardFuturesV2Gateway(context.Background(), s, StandardFuturesV2GatewayRelease{}, p); e == nil {
		t.Fatal("an in-process config update released the global fence")
	}
	if !s.standardV2AllHeld || len(s.standardV2Held) != 10 || s.StandardOpeningV2 != nil || s.StandardCancelV2 != nil || usedProvider.Load() != 0 {
		t.Fatal("global hold did not retain exactly ten, or attempted private provider binding")
	}
	m := http.NewServeMux()
	s.RegisterMutationRoutes(m)
	gateway := httptest.NewServer(m)
	defer gateway.Close()
	req := func(path, body string, expected int, held bool) {
		t.Helper()
		r, e := http.NewRequest(http.MethodPost, gateway.URL+path, strings.NewReader(body))
		if e != nil {
			t.Fatal(e)
		}
		r.Header.Set("Authorization", "Bearer "+token)
		r.Header.Set("Content-Type", "application/json")
		res, e := gateway.Client().Do(r)
		if e != nil {
			t.Fatal(e)
		}
		defer res.Body.Close()
		out, e := io.ReadAll(res.Body)
		if e != nil || res.StatusCode != expected || (held && !strings.Contains(string(out), "futures_v2_held")) {
			t.Fatalf("%s -> %d (want %d): %s", path, res.StatusCode, expected, out)
		}
	}
	for _, symbol := range append(strings.Split(StandardFuturesV2StockNineCSV, ","), standardFuturesV2BI2XSymbol, "unknown-alias-BI2XUSD") {
		req("/trade/order", `{"market":" futures ","symbol":"`+symbol+`","qty":"2","side":"BUY","type":"LIMIT"}`, 503, true)
		req("/trade/order", `{"market":"FUTURES","symbol":"`+symbol+`","qty":"2","side":"SELL","reduceOnly":true}`, 503, true)
		req("/trade/cancel", `{"market":"FUTURES","symbol":"`+symbol+`","orderId":"existing-legacy"}`, 503, true)
		req("/trade/amend", `{"market":"FUTURES","symbol":"`+symbol+`","orderId":"existing-legacy","version":"1","price":"10","remaining":"1"}`, 503, true)
	}
	req("/trade/attached-order", `{"parent":{"market":"SPOT","symbol":"BI2X-BI2XUSD","qty":"1","side":"BUY"},"stopLoss":{"market":"FUTURES","symbol":"BI2X-BI2XUSD"}}`, 503, true)
	if _, e = s.submitOrderReconciled(context.Background(), "synthetic-account", engineclient.TradeOrder{Market: "FUTURES", Symbol: "BI2X-BI2XUSD"}); e != errStandardV2GatewayHeld {
		t.Fatal("background order was not held", e)
	}
	if engineCalls.Load() != 0 || usedProvider.Load() != 0 {
		t.Fatal("denied traffic called a stock or dedicated provider")
	}
	req("/trade/cancel", `{"market":"SPOT","symbol":"BI2X-BI2XUSD","orderId":"spot-unchanged"}`, 200, false)
	if engineCalls.Load() != 1 || usedProvider.Load() != 0 {
		t.Fatal("expected exactly one ordinary Spot engine call")
	}
	changed := c
	changed.Mode = "wired"
	fresh := &TradeServer{}
	if e = ConfigureStandardFuturesV2Gateway(context.Background(), fresh, changed, p); e == nil || usedProvider.Load() != 0 {
		t.Fatal("wire activation accepted distinct held format")
	}
	t.Log("all ten Futures plus unknown contract symbols held through mounted backend HTTP entrypoints; zero Futures provider/legacy calls; existing Spot cancel unchanged")
}
