package api

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

// The gateway forwards the engine's stable codes so the frontend can keep an
// intent that is pending or conflicting, and clear only a proven rejection.
func TestOrder_ForwardsEngineErrorCodes(t *testing.T) {
	cases := []struct {
		name       string
		engineBody string
		engineCode int
		wantStatus int
		wantCode   string
	}{
		{"pending", `{"error":"not resubmitted","code":"client_order_pending"}`, http.StatusConflict, http.StatusConflict, "client_order_pending"},
		{"conflict", `{"error":"used for a different order","code":"client_order_conflict"}`, http.StatusConflict, http.StatusConflict, "client_order_conflict"},
		{"rejected before acceptance", `{"error":"invalid clientOrderId","code":"order_rejected"}`, http.StatusBadRequest, http.StatusBadRequest, "order_rejected"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(tc.engineCode)
				_, _ = w.Write([]byte(tc.engineBody))
			})
			body := `{"symbol":"BTC-USDT","market":"SPOT","side":"BUY","type":"LIMIT","qty":"1","price":"100","clientOrderId":"cid-codes-1"}`
			w := httptest.NewRecorder()
			ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", body))
			assertErrorCode(t, w, tc.wantStatus, tc.wantCode)
		})
	}
}

// A transport failure on a protected order means the outcome is unknown, so
// the gateway reports client_order_pending and does not look like a rejection.
func TestOrder_TransportFailureOnProtectedOrderIsPending(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		panic(http.ErrAbortHandler) // closes the connection without a response
	})
	body := `{"symbol":"BTC-USDT","market":"SPOT","side":"BUY","type":"LIMIT","qty":"1","price":"100","clientOrderId":"cid-drop-1"}`
	w := httptest.NewRecorder()
	ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", body))
	assertErrorCode(t, w, http.StatusBadGateway, "client_order_pending")
}

// The same transport failure on a legacy order carries no code.
func TestOrder_TransportFailureOnLegacyOrderHasNoCode(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		panic(http.ErrAbortHandler)
	})
	body := `{"symbol":"BTC-USDT","market":"SPOT","side":"BUY","type":"LIMIT","qty":"1","price":"100"}`
	w := httptest.NewRecorder()
	ts.Order(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/order", body))
	var got map[string]string
	_ = json.Unmarshal(w.Body.Bytes(), &got)
	if w.Code != http.StatusBadGateway || got["code"] != "" {
		t.Fatalf("status=%d body=%s, want 502 without code", w.Code, w.Body.String())
	}
}

// Cancelling an order the engine no longer holds is terminal: the gateway
// returns order_not_open, so a client does not retry it as a cancel.
func TestCancel_NotRestingIsOrderNotOpen(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "order not found", http.StatusNotFound)
	})
	body := `{"symbol":"BTC-USDT","market":"SPOT","orderId":"o1"}`
	w := httptest.NewRecorder()
	ts.Cancel(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/cancel", body))
	assertErrorCode(t, w, http.StatusNotFound, "order_not_open")
}

// A cancel whose response is lost has no proven outcome. The gateway must not
// report order_not_open for it, because that would tell the client the order
// is terminal when the cancel may in fact have succeeded.
func TestCancel_LostResponseIsNotOrderNotOpen(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		panic(http.ErrAbortHandler)
	})
	body := `{"symbol":"BTC-USDT","market":"SPOT","orderId":"o1"}`
	w := httptest.NewRecorder()
	ts.Cancel(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/cancel", body))
	var got map[string]string
	_ = json.Unmarshal(w.Body.Bytes(), &got)
	if got["code"] == "order_not_open" {
		t.Fatalf("lost cancel reported order_not_open: status=%d body=%s", w.Code, w.Body.String())
	}
	if w.Code < 500 {
		t.Fatalf("lost cancel status=%d, want a 5xx so the caller treats it as unknown", w.Code)
	}
}

// A successful engine cancel is passed through unchanged.
func TestCancel_SuccessIsForwarded(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"orderId":"o1","status":"CANCELLED"}`))
	})
	body := `{"symbol":"BTC-USDT","market":"SPOT","orderId":"o1"}`
	w := httptest.NewRecorder()
	ts.Cancel(w, sessionRequest(t, jwt, "user-A", http.MethodPost, "/trade/cancel", body))
	if w.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s, want 200", w.Code, w.Body.String())
	}
}

func assertErrorCode(t *testing.T, w *httptest.ResponseRecorder, status int, code string) {
	t.Helper()
	if w.Code != status {
		t.Fatalf("status = %d, want %d; body = %s", w.Code, status, w.Body.String())
	}
	var got map[string]string
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Fatalf("body is not JSON: %v; body = %s", err, w.Body.String())
	}
	if got["code"] != code {
		t.Fatalf("code = %q, want %q; body = %s", got["code"], code, w.Body.String())
	}
}
