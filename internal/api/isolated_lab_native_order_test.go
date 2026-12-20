//go:build bitdx_isolated_lab

package api

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/engineclient"
)

func TestIsolatedLabStandardTradeOrderEndpoint(t *testing.T) {
	if os.Getenv("BITDX_LAB_NATIVE_ORDER_RUN") != "1" {
		t.Skip("explicit synthetic order run only")
	}
	endpoint := os.Getenv("BITDX_LAB_NATIVE_ORDER_ENGINE")
	u, e := url.Parse(endpoint)
	if e != nil || !localLabOrigin(endpoint) || u.Hostname() != "127.0.0.1" {
		t.Fatal("requires dedicated loopback engine")
	}
	secret := os.Getenv("BITDX_LAB_NATIVE_ORDER_SECRET")
	if len(secret) < 32 {
		t.Fatal("temporary fixture secret missing")
	}
	t.Setenv("MATCHING_ENGINE_URL", endpoint)
	t.Setenv("ENGINE_SHARED_SECRET", secret)
	jwt := auth.NewJWTIssuer("synthetic-lab-jwt-issuer-for-native-order-only", time.Minute)
	// The normal HTTP gateway handler and standard service client are reused.
	// Production wallet reconciliation is not installed: the separate lab
	// engine owns fenced custody and proves both funded settlement legs.
	ts := &TradeServer{Server: &Server{JWT: jwt}, Engine: engineclient.New()}
	mux := http.NewServeMux()
	mux.HandleFunc("/trade/order", ts.Order)
	h := httptest.NewServer(mux)
	defer h.Close()
	type result struct {
		OrderID, Status, Filled string
		Trades                  int64
	}
	visit := func(actor, side, client string, auth bool) (int, result) {
		t.Helper()
		body := `{"symbol":"BI2X-BI2XUSD","market":"FUTURES","type":"LIMIT","price":"100","qty":"8.302","leverage":10,"marginMode":"ISOLATED","account":"spoofed-user","side":"` + side + `","clientOrderId":"` + client + `"}`
		req, e := http.NewRequest(http.MethodPost, h.URL+"/trade/order", strings.NewReader(body))
		if e != nil {
			t.Fatal(e)
		}
		req.Header.Set("Content-Type", "application/json")
		if auth {
			req.Header.Set("Authorization", "Bearer "+tokenFor(t, jwt, actor, labWalletAddress))
		}
		resp, e := h.Client().Do(req)
		if e != nil {
			t.Fatal(e)
		}
		defer resp.Body.Close()
		var out result
		if resp.StatusCode == 200 {
			if e := json.NewDecoder(resp.Body).Decode(&out); e != nil {
				t.Fatal(e)
			}
		}
		return resp.StatusCode, out
	}
	if code, _ := visit("wallet-1", "BUY", "take-lab", false); code != 401 {
		t.Fatalf("unauthed user got %d", code)
	}
	if code, _ := visit("wallet-1", "SELL", "rest-lab", true); code != 404 {
		t.Fatalf("wrong account got %d", code)
	}
	code, rest := visit("wallet-2", "SELL", "rest-lab", true)
	if code != 200 || rest.Status != "OPEN" || rest.Filled != "0" || rest.Trades != 0 {
		t.Fatalf("rest fixture %d %+v", code, rest)
	}
	code, fill := visit("wallet-1", "BUY", "take-lab", true)
	if code != 200 || fill.Status != "FILLED" || fill.Filled != "8.302" || fill.Trades != 1 {
		t.Fatalf("normal gateway user fill %d %+v", code, fill)
	}
	code, repeated := visit("wallet-1", "BUY", "take-lab", true)
	if code != 200 || repeated != fill {
		t.Fatalf("stable retry %d %+v", code, repeated)
	}
	code, maker := visit("wallet-2", "SELL", "rest-lab", true)
	if code != 200 || maker.Status != "FILLED" || maker.Filled != "8.302" || maker.Trades != 1 || maker.OrderID != rest.OrderID {
		t.Fatalf("other matching leg %d %+v", code, maker)
	}
}

func TestIsolatedLabStandardTradeReductions(t *testing.T) {
	if os.Getenv("BITDX_LAB_NATIVE_ORDER_RUN") != "1" {
		t.Skip("explicit synthetic reduction run only")
	}
	endpoint := os.Getenv("BITDX_LAB_NATIVE_ORDER_ENGINE")
	u, e := url.Parse(endpoint)
	if e != nil || !localLabOrigin(endpoint) || u.Hostname() != "127.0.0.1" {
		t.Fatal("requires dedicated loopback engine")
	}
	secret := os.Getenv("BITDX_LAB_NATIVE_ORDER_SECRET")
	if len(secret) < 32 {
		t.Fatal("temporary fixture secret missing")
	}
	t.Setenv("MATCHING_ENGINE_URL", endpoint)
	t.Setenv("ENGINE_SHARED_SECRET", secret)
	jwt := auth.NewJWTIssuer("synthetic-lab-jwt-issuer-for-native-order-only", time.Minute)
	ts := &TradeServer{Server: &Server{JWT: jwt}, Engine: engineclient.New()}
	mux := http.NewServeMux()
	mux.HandleFunc("/trade/order", ts.Order)
	h := httptest.NewServer(mux)
	defer h.Close()
	type result struct {
		OrderID, Status, Filled string
		Trades                  int64
	}
	visit := func(actor, side, client, qty string, reduce bool) (int, result) {
		t.Helper()
		suffix := ""
		if reduce {
			suffix = `,"reduceOnly":true`
		}
		body := `{"symbol":"BI2X-BI2XUSD","market":"FUTURES","type":"LIMIT","price":"100","qty":"` + qty + `","leverage":10,"marginMode":"ISOLATED","side":"` + side + `","clientOrderId":"` + client + `"` + suffix + `}`
		req, e := http.NewRequest(http.MethodPost, h.URL+"/trade/order", strings.NewReader(body))
		if e != nil {
			t.Fatal(e)
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", "Bearer "+tokenFor(t, jwt, actor, labWalletAddress))
		resp, e := h.Client().Do(req)
		if e != nil {
			t.Fatal(e)
		}
		defer resp.Body.Close()
		var out result
		if resp.StatusCode == 200 {
			if e := json.NewDecoder(resp.Body).Decode(&out); e != nil {
				t.Fatal(e)
			}
		}
		return resp.StatusCode, out
	}
	qty, trader, bid, reduce := "3.302", "wallet-3", "bid-part", "close-part"
	if os.Getenv("BITDX_LAB_REDUCE_PHASE") == "full" {
		qty, trader, bid, reduce = "5", "wallet-4", "bid-full", "close-full"
	}
	if code, _ := visit("wallet-2", "SELL", reduce, qty, true); code != 404 {
		t.Fatalf("foreign reduction status %d", code)
	}
	if code, _ := visit("wallet-1", "SELL", reduce, qty, false); code != 404 {
		t.Fatalf("reduction cannot open a position %d", code)
	}
	if code, rest := visit(trader, "BUY", bid, qty, false); code != 200 || rest.Status != "OPEN" {
		t.Fatalf("bid %d %+v", code, rest)
	}
	code, closed := visit("wallet-1", "SELL", reduce, qty, true)
	if code != 200 || closed.Status != "FILLED" || closed.Filled != qty || closed.Trades != 1 {
		t.Fatalf("reduction %d %+v", code, closed)
	}
	code, replayed := visit("wallet-1", "SELL", reduce, qty, true)
	if code != 200 || replayed != closed {
		t.Fatalf("repeat reduction %d %+v", code, replayed)
	}
}
