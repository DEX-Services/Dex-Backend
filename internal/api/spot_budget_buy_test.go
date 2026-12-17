package api

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

const budgetBuyBody = `{"accountId":"someone-else","symbol":"BTC-USDT","market":"SPOT","side":"BUY","type":"MARKET","spotQuoteBudget":"1299.424366","clientOrderId":"budget-1"}`

func TestSpotBudgetQuoteUsesAuthenticatedVersionedEngineRoute(t *testing.T) {
	for _, mode := range []string{"budget", ""} {
		t.Run("quote-"+mode, func(t *testing.T) {
			ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
				path, slippage := "/spot-buy-quote", "50"
				if mode == "budget" {
					path, slippage = "/spot-budget-buy-quote", ""
				}
				q := r.URL.Query()
				if r.Method != http.MethodGet || r.URL.Path != path ||
					q.Get("account") != "user-A" || q.Get("symbol") != "BTC-USDT" ||
					q.Get("maxSpend") != "1299.424366" || q.Get("slippageBps") != slippage {
					t.Errorf("unexpected engine quote: %s %s", r.Method, r.URL)
				}
				fmt.Fprintf(w, `{"accountId":"ignored","mode":%q,"qty":"5","fee":"0.25","reserved":"1299.40"}`, mode)
			})
			w := httptest.NewRecorder()
			ts.SpotBuyQuote(w, sessionRequest(t, jwt, "user-A", http.MethodGet,
				"/trade/spot-buy-quote?account=someone-else&symbol=BTC-USDT&maxSpend=1299.424366&slippageBps=50&mode="+mode, ""))
			var result map[string]string
			if err := json.Unmarshal(w.Body.Bytes(), &result); w.Code != http.StatusOK || err != nil ||
				result["accountId"] != "user-A" || result["mode"] != mode || result["qty"] != "5" ||
				result["reserved"] != "1299.40" || w.Header().Get("Cache-Control") != "private, no-store" {
				t.Fatalf("status=%d body=%s headers=%v", w.Code, w.Body.String(), w.Header())
			}
		})
	}
}

func TestSpotBudgetQuoteDoesNotFallBack(t *testing.T) {
	for _, legacy200 := range []bool{false, true} {
		t.Run(fmt.Sprintf("legacy200-%v", legacy200), func(t *testing.T) {
			ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/spot-budget-buy-quote" {
					t.Errorf("unexpected fallback: %s", r.URL)
				}
				if legacy200 {
					fmt.Fprint(w, `{"qty":"5"}`)
					return
				}
				http.NotFound(w, r)
			})
			w := httptest.NewRecorder()
			ts.SpotBuyQuote(w, sessionRequest(t, jwt, "user-A", http.MethodGet,
				"/trade/spot-buy-quote?symbol=BTC-USDT&maxSpend=5&mode=budget", ""))
			assertErrorCode(t, w, http.StatusServiceUnavailable, "spot_budget_unavailable")
		})
	}
}

func TestSpotBudgetBuyVersionedAndRetryUnchanged(t *testing.T) {
	var calls atomic.Int32
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		if r.Method != http.MethodPost || r.URL.Path != "/spot-budget-buy" || len(q) != 4 ||
			q.Get("spotQuoteBudget") != "1299.424366" || q.Get("account") != "user-A" ||
			q.Get("symbol") != "BTC-USDT" || q.Get("clientOrderId") != "budget-1" {
			t.Errorf("unexpected order forwarded: %s %s", r.Method, r.URL)
		}
		if calls.Add(1) == 1 {
			panic(http.ErrAbortHandler)
		}
		fmt.Fprint(w, `{"orderId":"saved-order","status":"FILLED","filled":"5","trades":1}`)
	})
	for i := range 2 {
		w := httptest.NewRecorder()
		ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", budgetBuyBody))
		if i == 0 {
			assertErrorCode(t, w, http.StatusBadGateway, "client_order_pending")
		} else if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "saved-order") {
			t.Fatalf("status=%d body=%s", w.Code, w.Body.String())
		}
	}
	if calls.Load() != 2 {
		t.Fatalf("calls=%d", calls.Load())
	}
}

func TestSpotBudgetBuyStopsOnLegacyEngine(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/spot-budget-buy" || r.URL.Query().Has("qty") {
			t.Errorf("unexpected fallback or quantity: %s", r.URL)
		}
		http.NotFound(w, r)
	})
	w := httptest.NewRecorder()
	body := strings.TrimSuffix(budgetBuyBody, "}") + `,"qty":"0"}`
	ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", body))
	assertErrorCode(t, w, http.StatusServiceUnavailable, "spot_budget_unavailable")
}

func TestSpotBudgetBuyRejectsUnsupportedShapesWithoutEngine(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		t.Errorf("invalid order reached engine: %s", r.URL)
	})
	for _, body := range []string{
		strings.Replace(budgetBuyBody, `,"clientOrderId":"budget-1"`, "", 1),
		strings.Replace(budgetBuyBody, `"1299.424366"`, `null`, 1),
		strings.Replace(budgetBuyBody, `"1299.424366"`, `0`, 1),
		strings.Replace(budgetBuyBody, `"1299.424366"`, `"0.0"`, 1),
		strings.Replace(budgetBuyBody, `"1299.424366"`, `"1e10"`, 1),
		strings.Replace(budgetBuyBody, `"SPOT"`, `"FUTURES"`, 1),
		strings.Replace(budgetBuyBody, `"BUY"`, `"SELL"`, 1),
		strings.Replace(budgetBuyBody, `"MARKET"`, `"LIMIT"`, 1),
		strings.TrimSuffix(budgetBuyBody, "}") + `,"qty":"1"}`,
		strings.TrimSuffix(budgetBuyBody, "}") + `,"spotMaxSpend":"1"}`,
		strings.TrimSuffix(budgetBuyBody, "}") + `,"spotMaxPrice":"1"}`,
		strings.TrimSuffix(budgetBuyBody, "}") + `,"slippageBps":50}`,
	} {
		w := httptest.NewRecorder()
		ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", body))
		assertErrorCode(t, w, http.StatusBadRequest, "order_rejected")
	}
	w := httptest.NewRecorder()
	ts.AttachedOrder(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order/attached",
		`{"parent":`+budgetBuyBody+`}`))
	assertErrorCode(t, w, http.StatusBadRequest, "order_rejected")
}
