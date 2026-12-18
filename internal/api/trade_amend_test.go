package api

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAmendUsesOnlySessionAccountAndForwardsSameOrder(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		if r.Method != "POST" || r.URL.Path != "/amend" || q.Get("account") != "actual-owner" ||
			q.Get("order_id") != "original" || q.Get("price") != "12.47" || q.Get("remaining") != "5" ||
			q.Get("version") != "loaded-at" || q.Get("market") != "SPOT" {
			t.Errorf("incorrect upstream request: %s %s", r.Method, r.URL.String())
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"id":"original","price":"12.47","qty":"6","filled":"1","status":"PARTIALLY_FILLED"}`))
	})
	body := `{"account":"spoof","symbol":"BI2X-BI2XUSD","market":"spot","orderId":"original","version":"loaded-at","price":"12.47","remaining":"5"}`
	w := httptest.NewRecorder()
	ts.Amend(w, sessionRequest(t, jwt, "actual-owner", http.MethodPost, "/trade/amend?account=spoof", body))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"id":"original"`) {
		t.Fatalf("got %d %s", w.Code, w.Body.String())
	}
}

func TestAmendRejectsUnsupportedAndUnauthenticatedBeforeEngine(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		t.Error("invalid amend must not reach engine")
	})
	w := httptest.NewRecorder()
	ts.Amend(w, httptest.NewRequest(http.MethodPost, "/trade/amend", nil))
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("got %d", w.Code)
	}
	w = httptest.NewRecorder()
	ts.Amend(w, sessionRequest(t, jwt, "owner", http.MethodPost, "/trade/amend", `{"symbol":"BTC-USD","market":"FUTURES","orderId":"id","version":"now","price":"10","remaining":"1"}`))
	if w.Code != http.StatusBadRequest {
		t.Fatalf("got %d", w.Code)
	}
}
