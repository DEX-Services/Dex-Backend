package api

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/engineclient"
)

// newTestTradeServer wires a TradeServer whose engine calls hit a local
// httptest server, so tests can assert exactly which account ID Dex-Backend
// forwards to the engine for a given caller's session - the thing that
// actually enforces "changing a request parameter cannot read or trade
// another account" (plan.md Phase 1 / 1.2 exit criterion).
func newTestTradeServer(t *testing.T, engineHandler http.HandlerFunc) (*TradeServer, *auth.JWTIssuer) {
	t.Helper()
	engineSrv := httptest.NewServer(engineHandler)
	t.Cleanup(engineSrv.Close)

	jwt := auth.NewJWTIssuer("test-secret", time.Hour)
	base := &Server{JWT: jwt, Log: slog.Default()}
	client := engineclient.NewForTest(engineSrv.URL, "shared-secret", engineSrv.Client())
	return &TradeServer{Server: base, Engine: client}, jwt
}

func sessionRequest(t *testing.T, jwt *auth.JWTIssuer, userID string, method, target string, body string) *http.Request {
	t.Helper()
	token, _, err := jwt.Issue(userID, "0xabc", "")
	if err != nil {
		t.Fatalf("issue token: %v", err)
	}
	req := httptest.NewRequest(method, target, strings.NewReader(body))
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	return req
}

// TestOrders_UsesSessionAccountNotRequestParameter is the cross-account
// denial test plan.md 1.2 item 6 calls for: two different users' sessions
// must each see the engine called with their own account ID, and a
// browser-supplied account-like value in the request body/query must never
// override it - because the handlers never read one in the first place.
func TestOrders_UsesSessionAccountNotRequestParameter(t *testing.T) {
	var gotAccounts []string
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		gotAccounts = append(gotAccounts, r.URL.Query().Get("account"))
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"orders": []}`))
	})

	// User A's session.
	reqA := sessionRequest(t, jwt, "user-A", http.MethodGet, "/trade/orders?account=user-B", "")
	wA := httptest.NewRecorder()
	ts.Orders(wA, reqA)
	if wA.Code != http.StatusOK {
		t.Fatalf("user A: status = %d, body = %s", wA.Code, wA.Body.String())
	}

	// User B's session, same handler.
	reqB := sessionRequest(t, jwt, "user-B", http.MethodGet, "/trade/orders", "")
	wB := httptest.NewRecorder()
	ts.Orders(wB, reqB)
	if wB.Code != http.StatusOK {
		t.Fatalf("user B: status = %d, body = %s", wB.Code, wB.Body.String())
	}

	if len(gotAccounts) != 2 || gotAccounts[0] != "user-A" || gotAccounts[1] != "user-B" {
		t.Fatalf("expected engine to see [user-A user-B], got %#v (a spoofed ?account=user-B on user A's request must not reach the engine)", gotAccounts)
	}
}

func TestPositions_UnauthenticatedRequestDenied(t *testing.T) {
	ts, _ := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		t.Fatal("engine must not be called for an unauthenticated request")
	})
	req := httptest.NewRequest(http.MethodGet, "/trade/positions", nil)
	w := httptest.NewRecorder()
	ts.Positions(w, req)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want 401", w.Code)
	}
}

func TestBalance_UnauthenticatedRequestDenied(t *testing.T) {
	ts, _ := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		t.Fatal("engine must not be called for an unauthenticated request")
	})
	req := httptest.NewRequest(http.MethodGet, "/trade/balance?asset=USDC", nil)
	w := httptest.NewRecorder()
	ts.Balance(w, req)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want 401", w.Code)
	}
}

// TestOrder_RequestBodyCannotSupplyAccount confirms the order-placement DTO
// has no account field at all - a browser cannot even attempt to set one -
// and that whatever account ID is used to call the engine comes only from
// the verified session, never from the JSON body.
func TestOrder_RequestBodyCannotSupplyAccount(t *testing.T) {
	var gotAccount string
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		gotAccount = r.URL.Query().Get("account")
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"orderId":"o1","status":"OPEN","filled":"0","trades":0}`))
	})

	// Body attempts to smuggle an "account" field alongside a valid order;
	// tradeOrderRequest has no such field, so json.Decode silently drops it.
	body := `{"account":"user-B","symbol":"BTC-USDT","market":"SPOT","side":"BUY","type":"LIMIT","qty":"1","price":"100"}`
	req := sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", body)
	w := httptest.NewRecorder()
	ts.Order(w, req)

	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, body = %s", w.Code, w.Body.String())
	}
	if gotAccount != "user-A" {
		t.Fatalf("engine saw account=%q, want user-A (session identity must win over any body-supplied account)", gotAccount)
	}
	var resp map[string]any
	if err := json.NewDecoder(w.Body).Decode(&resp); err != nil {
		t.Fatalf("decode response: %v", err)
	}
}

func TestCancel_UsesSessionAccount(t *testing.T) {
	var gotAccount string
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		gotAccount = r.URL.Query().Get("account")
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"orderId":"o1","status":"CANCELLED","filled":"0"}`))
	})
	body := `{"symbol":"BTC-USDT","market":"SPOT","orderId":"o1"}`
	req := sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/cancel", body)
	w := httptest.NewRecorder()
	ts.Cancel(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, body = %s", w.Code, w.Body.String())
	}
	if gotAccount != "user-A" {
		t.Fatalf("engine saw account=%q, want user-A", gotAccount)
	}
}

// A stable clientOrderId and a futures budget are forwarded to the engine
// unchanged. A legacy request without an ID forwards no ID, so the engine
// treats it as unprotected rather than inventing a key.
func TestOrder_ForwardsClientOrderIDAndBudget(t *testing.T) {
	var got url.Values
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		got = r.URL.Query()
		_, _ = w.Write([]byte(`{"orderId":"o1","status":"FILLED","filled":"0.001980","trades":1}`))
	})
	body := `{"symbol":"BTC-BI2XUSD","market":"FUTURES","side":"BUY","type":"MARKET","qty":"","budget":"10","leverage":10,"clientOrderId":"cid-A_1"}`
	w := httptest.NewRecorder()
	ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", body))
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, body = %s", w.Code, w.Body.String())
	}
	if got.Get("clientOrderId") != "cid-A_1" || got.Get("budget") != "10" {
		t.Fatalf("engine query clientOrderId=%q budget=%q, want cid-A_1 and 10", got.Get("clientOrderId"), got.Get("budget"))
	}

	got = nil
	legacy := `{"symbol":"BTC-USDT","market":"SPOT","side":"BUY","type":"LIMIT","qty":"1","price":"100"}`
	w = httptest.NewRecorder()
	ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", legacy))
	if w.Code != http.StatusOK {
		t.Fatalf("legacy status = %d, body = %s", w.Code, w.Body.String())
	}
	if _, present := got["clientOrderId"]; present {
		t.Fatalf("legacy order must not invent a clientOrderId, got %q", got.Get("clientOrderId"))
	}
}

// A malformed clientOrderId is rejected before any engine call, so it cannot
// reach the reservation table.
func TestOrder_RejectsMalformedClientOrderID(t *testing.T) {
	for _, id := range []string{"has space", "semi;colon", strings.Repeat("a", 65), "é"} {
		called := false
		ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) { called = true })
		body := `{"symbol":"BTC-USDT","market":"SPOT","side":"BUY","type":"LIMIT","qty":"1","price":"100","clientOrderId":"` + id + `"}`
		w := httptest.NewRecorder()
		ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", body))
		if w.Code != http.StatusBadRequest || called {
			t.Fatalf("id %q: status=%d engineCalled=%v, want 400 and no engine call", id, w.Code, called)
		}
	}
}

// Budget orders are not supported on attached orders, so the request is
// refused before any leg reaches the engine.
func TestAttachedOrder_RejectsBudget(t *testing.T) {
	called := false
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) { called = true })
	body := `{"parent":{"symbol":"BTC-BI2XUSD","market":"FUTURES","side":"BUY","type":"MARKET","qty":"","budget":"10","leverage":10,"clientOrderId":"cid-att-1"},"takeProfit":{"symbol":"BTC-BI2XUSD","market":"FUTURES","side":"SELL","type":"LIMIT","qty":"1","price":"60000"}}`
	w := httptest.NewRecorder()
	ts.AttachedOrder(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/attached-order", body))
	if w.Code != http.StatusBadRequest || called {
		t.Fatalf("status=%d engineCalled=%v, want 400 and no engine call", w.Code, called)
	}
}

func TestFundingHistoryIsPrivateAndUsesSessionAccount(t *testing.T) {
	gotAccount := make(chan string, 1)
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		gotAccount <- r.URL.Query().Get("account")
		_, _ = w.Write([]byte(`{"payments":[{"symbol":"BTC","rate":"0.001","amount":"42","createdAt":"2026-01-01T00:00:00Z"}],"nextCursor":"next"}`))
	})
	const path = "/trade/funding-history?account=user-B"
	w := httptest.NewRecorder()
	ts.FundingHistory(w, httptest.NewRequest(http.MethodGet, path, nil))
	if w.Code != http.StatusUnauthorized || len(gotAccount) != 0 {
		t.Fatalf("unauthenticated funding request: %d %s", w.Code, w.Body.String())
	}

	w = httptest.NewRecorder()
	ts.FundingHistory(w, sessionRequest(t, jwt, "user-A", http.MethodGet, path, ""))
	if w.Code != http.StatusOK || w.Header().Get("Cache-Control") != "private, no-store" {
		t.Fatalf("authenticated funding response: %d %s, headers %v", w.Code, w.Body.String(), w.Header())
	}
	if len(gotAccount) != 1 || <-gotAccount != "user-A" {
		t.Fatal("engine query did not use the session account")
	}
	var got struct {
		AccountID  string
		Payments   []map[string]string
		NextCursor string
	}
	err := json.Unmarshal(w.Body.Bytes(), &got)
	if err != nil || got.AccountID != "user-A" || got.NextCursor != "next" ||
		len(got.Payments) != 1 || got.Payments[0]["amount"] != "42" {
		t.Fatalf("owner binding altered legacy history fields: %s (%v)", w.Body.String(), err)
	}
}

func TestSpotFeeQuoteUsesSessionAccount(t *testing.T) {
	gotAccount := make(chan string, 1)
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/spot-fees" {
			t.Errorf("wrong engine path: %s", r.URL.Path)
		}
		gotAccount <- r.URL.Query().Get("account")
		_, _ = w.Write([]byte(`{"makerRate":"0","takerRate":"0.0032"}`))
	})
	const path = "/trade/spot-fees?account=user-B"
	w := httptest.NewRecorder()
	ts.SpotFees(w, httptest.NewRequest(http.MethodGet, path, nil))
	if w.Code != http.StatusUnauthorized || len(gotAccount) != 0 {
		t.Fatalf("public quote: %d", w.Code)
	}
	w = httptest.NewRecorder()
	ts.SpotFees(w, sessionRequest(t, jwt, "user-A", http.MethodGet, path, ""))
	if w.Code != http.StatusOK || w.Header().Get("Cache-Control") != "private, no-store" ||
		len(gotAccount) != 1 || <-gotAccount != "user-A" ||
		!strings.Contains(w.Body.String(), `"accountId":"user-A"`) ||
		!strings.Contains(w.Body.String(), `"makerRate":"0"`) {
		t.Fatalf("session fee quote mismatch: %d %s", w.Code, w.Body.String())
	}
}

func TestFuturesFeeQuoteBindsSessionAndMarket(t *testing.T) {
	got := make(chan string, 4)
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/futures-fees" {
			t.Errorf("wrong engine path: %s", r.URL.Path)
		}
		got <- r.URL.Query().Get("account") + ":" + r.URL.Query().Get("symbol")
		_, _ = w.Write([]byte(`{"symbol":"BI2X-BI2XUSD","makerRate":"0.00015","takerRate":"0.00045","liquidationRate":"0.01","maintenanceMarginRate":"0.005","isolatedTriggerPolicy":"maintenance-only"}`))
	})
	const path = "/trade/futures-fees?symbol=BI2X-BI2XUSD"
	w := httptest.NewRecorder()
	ts.FuturesFees(w, httptest.NewRequest(http.MethodGet, path, nil))
	if w.Code != http.StatusUnauthorized || len(got) != 0 {
		t.Fatalf("public quote: %d", w.Code)
	}
	w = httptest.NewRecorder()
	ts.FuturesFees(w, sessionRequest(t, jwt, "user-A", http.MethodGet, path+"&account=user-B", ""))
	if w.Code != http.StatusBadRequest || len(got) != 0 {
		t.Fatalf("spoofed quote: %d", w.Code)
	}
	w = httptest.NewRecorder()
	ts.FuturesFees(w, sessionRequest(t, jwt, "user-A", http.MethodGet, path, ""))
	if w.Code != http.StatusOK || w.Header().Get("Cache-Control") != "private, no-store" ||
		len(got) != 1 || <-got != "user-A:BI2X-BI2XUSD" ||
		!strings.Contains(w.Body.String(), `"accountId":"user-A"`) ||
		!strings.Contains(w.Body.String(), `"liquidationRate":"0.01"`) {
		t.Fatalf("session Futures quote mismatch: %d %s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	ts.FuturesFees(w, sessionRequest(t, jwt, "user-A", http.MethodGet, "/trade/futures-fees?symbol=BTC-BI2XUSD", ""))
	if w.Code != http.StatusServiceUnavailable {
		t.Fatalf("wrong-market engine quote should be unavailable: %d %s", w.Code, w.Body.String())
	}
}
