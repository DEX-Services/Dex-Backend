package engineclient

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
)

func TestSubmitAttachedOrderForwardsOnlyParentClientOrderID(t *testing.T) {
	requests := make(chan url.Values, 2)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/attached-order" || r.Method != http.MethodPost {
			http.Error(w, "wrong attached route", http.StatusBadRequest)
			return
		}
		requests <- r.URL.Query()
		_, _ = w.Write([]byte("{\"orderId\":\"one\",\"status\":\"OPEN\",\"protectionPending\":true}"))
	}))
	defer srv.Close()
	c := &Client{baseURL: srv.URL, secret: "fixture", http: srv.Client()}
	attachment := AttachedOrder{
		Parent:     TradeOrder{ClientOrderID: "stable-parent"},
		TakeProfit: &TradeOrder{Price: "110", ClientOrderID: "not-a-parent"},
		StopLoss:   &TradeOrder{StopPrice: "90", ClientOrderID: "not-a-parent"},
	}
	for i := 0; i < 2; i++ {
		out, err := c.SubmitAttachedOrder(context.Background(), attachment)
		if err != nil {
			t.Fatal(err)
		}
		if !out.ProtectionPending {
			t.Fatal("pending protection flag was dropped")
		}
		q := <-requests
		if q.Get("clientOrderId") != "stable-parent" || len(q["clientOrderId"]) != 1 || q.Get("tpPrice") != "110" || q.Get("slStopPrice") != "90" {
			t.Fatalf("wrong attached retry payload: %+v", q)
		}
	}
	attachment.TakeProfit.Price = ""
	if _, err := c.SubmitAttachedOrder(context.Background(), attachment); err != nil {
		t.Fatal(err)
	}
	if q := <-requests; !q.Has("tpPrice") {
		t.Fatal("an invalid target must reach validation, not silently become an omitted leg")
	}
}
