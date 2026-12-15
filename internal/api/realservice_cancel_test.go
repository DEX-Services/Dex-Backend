package api

// Real-service tests: they call a running backend (and the matching engine it
// talks to) over HTTP. They are skipped unless RT_BACKEND_URL is set, so unit
// runs never touch a live service. Required env:
//
//	RT_BACKEND_URL   base URL of the backend under test (e.g. http://127.0.0.1:8081)
//	RT_TAKER_JWT     bearer token for a funded taker account
//	RT_MAKER_JWT     bearer token for a funded maker account (BI2X supply)
//
// A lossy proxy sits between the test client and the backend. For a chosen
// route it forwards the request, lets the backend act, then drops the
// response, which is the "lost response after success" case.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

const rtSymbol = "BI2X-BI2XUSD"

type rtEnv struct {
	backend string
	taker   string
	maker   string
}

func rtRequireEnv(t *testing.T) rtEnv {
	t.Helper()
	e := rtEnv{os.Getenv("RT_BACKEND_URL"), os.Getenv("RT_TAKER_JWT"), os.Getenv("RT_MAKER_JWT")}
	if e.backend == "" {
		t.Skip("RT_BACKEND_URL not set; real-service test skipped")
	}
	if e.taker == "" || e.maker == "" {
		t.Fatal("RT_TAKER_JWT and RT_MAKER_JWT are required with RT_BACKEND_URL")
	}
	return e
}

// dropProxy forwards to target. When dropPath is set, the first request whose
// path matches is forwarded and processed, but its response is discarded and
// the client connection is closed without a reply.
type dropProxy struct {
	target   string
	dropPath string
	dropped  atomic.Int32
	srv      *http.Server
	ln       net.Listener
	mu       sync.Mutex
}

func newDropProxy(t *testing.T, target string) *dropProxy {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	p := &dropProxy{target: target, ln: ln}
	p.srv = &http.Server{Handler: http.HandlerFunc(p.serve)}
	go p.srv.Serve(ln)
	t.Cleanup(func() { p.srv.Close() })
	return p
}

func (p *dropProxy) URL() string { return "http://" + p.ln.Addr().String() }

func (p *dropProxy) armDrop(path string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.dropPath = path
}

func (p *dropProxy) serve(w http.ResponseWriter, r *http.Request) {
	body, _ := io.ReadAll(r.Body)
	req, _ := http.NewRequest(r.Method, p.target+r.URL.RequestURI(), bytes.NewReader(body))
	req.Header = r.Header.Clone()
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	defer resp.Body.Close()
	p.mu.Lock()
	drop := p.dropPath != "" && r.URL.Path == p.dropPath
	if drop {
		p.dropPath = ""
	}
	p.mu.Unlock()
	if drop {
		// The backend already acted. Hang up without a response.
		hj, ok := w.(http.Hijacker)
		if !ok {
			http.Error(w, "no hijack", http.StatusInternalServerError)
			return
		}
		conn, _, err := hj.Hijack()
		if err == nil {
			conn.Close()
		}
		p.dropped.Add(1)
		return
	}
	for k, v := range resp.Header {
		w.Header()[k] = v
	}
	w.WriteHeader(resp.StatusCode)
	io.Copy(w, resp.Body)
}

type rtResult struct {
	status int
	body   map[string]any
	err    error
}

func rtPost(t *testing.T, base, token, path string, payload any) rtResult {
	t.Helper()
	b, _ := json.Marshal(payload)
	req, _ := http.NewRequest(http.MethodPost, base+path, bytes.NewReader(b))
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/json")
	resp, err := (&http.Client{Timeout: 90 * time.Second}).Do(req)
	if err != nil {
		return rtResult{err: err}
	}
	defer resp.Body.Close()
	out := map[string]any{}
	_ = json.NewDecoder(resp.Body).Decode(&out)
	return rtResult{status: resp.StatusCode, body: out}
}

func rtGet(t *testing.T, base, token, path string) map[string]any {
	t.Helper()
	req, _ := http.NewRequest(http.MethodGet, base+path, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	resp, err := (&http.Client{Timeout: 90 * time.Second}).Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	out := map[string]any{}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		t.Fatalf("decode %s: %v", path, err)
	}
	return out
}

// rtQuote returns the account's BI2XUSD available and locked amounts.
func rtQuote(t *testing.T, e rtEnv, token string) (avail, locked string) {
	t.Helper()
	bal := rtGet(t, e.backend, token, "/wallet/balance")
	return bal["balances"].(map[string]any)["BI2XUSD"].(string),
		bal["locked"].(map[string]any)["BI2XUSD"].(string)
}

func rtOpenOrderIDs(t *testing.T, e rtEnv, token string) []string {
	t.Helper()
	out := rtGet(t, e.backend, token, "/trade/orders")
	var ids []string
	for _, o := range out["orders"].([]any) {
		ids = append(ids, o.(map[string]any)["id"].(string))
	}
	return ids
}

func rtLimit(cid string, side, price, qty string) map[string]any {
	m := map[string]any{
		"symbol": rtSymbol, "market": "SPOT", "side": side, "type": "LIMIT",
		"price": price, "qty": qty,
	}
	if cid != "" {
		m["clientOrderId"] = cid
	}
	return m
}

func rtUniqueCID(prefix string) string {
	return fmt.Sprintf("%s-%d", prefix, time.Now().UnixNano())
}

// Places a resting limit, cancels it through the backend (the real path to the
// engine), and checks that the reservation is released once. A repeat cancel
// is refused with order_not_open.
func TestRealService_CancelReleasesOnce(t *testing.T) {
	e := rtRequireEnv(t)
	_, lockedBefore := rtQuote(t, e, e.taker)

	res := rtPost(t, e.backend, e.taker, "/trade/order", rtLimit(rtUniqueCID("rt-cancel"), "BUY", "1", "10"))
	if res.err != nil || res.status != 200 {
		t.Fatalf("place: status=%d err=%v body=%v", res.status, res.err, res.body)
	}
	oid := res.body["orderId"].(string)
	_, lockedPlaced := rtQuote(t, e, e.taker)
	if lockedPlaced == lockedBefore {
		t.Fatalf("expected a lock after placing, locked stayed %s", lockedPlaced)
	}

	c1 := rtPost(t, e.backend, e.taker, "/trade/cancel", map[string]any{"symbol": rtSymbol, "market": "SPOT", "orderId": oid})
	if c1.status != 200 || c1.body["status"] != "CANCELLED" {
		t.Fatalf("cancel: status=%d body=%v", c1.status, c1.body)
	}
	_, lockedAfter := rtQuote(t, e, e.taker)
	if lockedAfter != lockedBefore {
		t.Fatalf("locked after cancel = %s, want %s", lockedAfter, lockedBefore)
	}

	c2 := rtPost(t, e.backend, e.taker, "/trade/cancel", map[string]any{"symbol": rtSymbol, "market": "SPOT", "orderId": oid})
	if c2.status != 404 || c2.body["code"] != "order_not_open" {
		t.Fatalf("repeat cancel: status=%d body=%v", c2.status, c2.body)
	}
	if _, l := rtQuote(t, e, e.taker); l != lockedBefore {
		t.Fatalf("repeat cancel changed locked to %s", l)
	}
}

// The cancel succeeds at the backend and the response is lost. The client
// then retries the cancel. The retry must be refused as order_not_open, and
// the reservation must be released exactly once.
func TestRealService_LostCancelResponseThenRetry(t *testing.T) {
	e := rtRequireEnv(t)
	_, lockedBefore := rtQuote(t, e, e.taker)

	res := rtPost(t, e.backend, e.taker, "/trade/order", rtLimit(rtUniqueCID("rt-lost"), "BUY", "1", "10"))
	if res.status != 200 {
		t.Fatalf("place: %d %v", res.status, res.body)
	}
	oid := res.body["orderId"].(string)

	proxy := newDropProxy(t, e.backend)
	proxy.armDrop("/trade/cancel")
	lost := rtPost(t, proxy.URL(), e.taker, "/trade/cancel", map[string]any{"symbol": rtSymbol, "market": "SPOT", "orderId": oid})
	if lost.err == nil {
		t.Fatalf("expected transport error from dropped response, got %d %v", lost.status, lost.body)
	}
	if proxy.dropped.Load() != 1 {
		t.Fatalf("drop did not occur")
	}

	// The backend already cancelled the order, so the lock is gone now.
	if _, l := rtQuote(t, e, e.taker); l != lockedBefore {
		t.Fatalf("after lost cancel, locked = %s, want %s", l, lockedBefore)
	}
	retry := rtPost(t, e.backend, e.taker, "/trade/cancel", map[string]any{"symbol": rtSymbol, "market": "SPOT", "orderId": oid})
	if retry.status != 404 || retry.body["code"] != "order_not_open" {
		t.Fatalf("retry after lost cancel: status=%d body=%v", retry.status, retry.body)
	}
	if _, l := rtQuote(t, e, e.taker); l != lockedBefore {
		t.Fatalf("retry double-released; locked = %s, want %s", l, lockedBefore)
	}
}

// A marketable order fills right away. A later cancel must be refused and must
// not release or change any balance.
func TestRealService_CancelAfterFullFill(t *testing.T) {
	e := rtRequireEnv(t)
	maker := rtPost(t, e.backend, e.maker, "/trade/order", rtLimit(rtUniqueCID("rt-mk"), "SELL", "1", "10"))
	if maker.status != 200 {
		t.Fatalf("maker place: %d %v", maker.status, maker.body)
	}
	makerOID := maker.body["orderId"].(string)

	availBefore, lockedBefore := rtQuote(t, e, e.taker)
	take := rtPost(t, e.backend, e.taker, "/trade/order", rtLimit(rtUniqueCID("rt-take"), "BUY", "1", "10"))
	if take.status != 200 {
		t.Fatalf("taker place: %d %v", take.status, take.body)
	}
	takeOID := take.body["orderId"].(string)
	if take.body["status"] != "FILLED" {
		t.Fatalf("taker status = %v, want FILLED", take.body["status"])
	}
	_ = makerOID

	c := rtPost(t, e.backend, e.taker, "/trade/cancel", map[string]any{"symbol": rtSymbol, "market": "SPOT", "orderId": takeOID})
	if c.status != 404 || c.body["code"] != "order_not_open" {
		t.Fatalf("cancel of filled order: status=%d body=%v", c.status, c.body)
	}
	availAfter, lockedAfter := rtQuote(t, e, e.taker)
	if lockedAfter != lockedBefore {
		t.Fatalf("locked changed after refused cancel: %s -> %s", lockedBefore, lockedAfter)
	}
	if availAfter == availBefore {
		t.Fatalf("fill did not change available; before=%s after=%s", availBefore, availAfter)
	}
}

// Cancel-and-replace: cancel the first order, then place a replacement with a
// new client order ID. The replacement's response is lost. A retry with the
// same client order ID must return the original order and must not create a
// duplicate.
func TestRealService_CancelAndReplaceUncertainReplacement(t *testing.T) {
	e := rtRequireEnv(t)
	first := rtPost(t, e.backend, e.taker, "/trade/order", rtLimit(rtUniqueCID("rt-rep-old"), "BUY", "1", "10"))
	if first.status != 200 {
		t.Fatalf("first place: %d %v", first.status, first.body)
	}
	c := rtPost(t, e.backend, e.taker, "/trade/cancel", map[string]any{"symbol": rtSymbol, "market": "SPOT", "orderId": first.body["orderId"]})
	if c.status != 200 {
		t.Fatalf("cancel old: %d %v", c.status, c.body)
	}

	newCID := rtUniqueCID("rt-rep-new")
	payload := rtLimit(newCID, "BUY", "1", "9")
	proxy := newDropProxy(t, e.backend)
	proxy.armDrop("/trade/order")
	lost := rtPost(t, proxy.URL(), e.taker, "/trade/order", payload)
	if lost.err == nil {
		t.Fatalf("expected dropped replacement response, got %d %v", lost.status, lost.body)
	}

	retry := rtPost(t, e.backend, e.taker, "/trade/order", payload)
	if retry.status != 200 {
		t.Fatalf("retry replacement: %d %v", retry.status, retry.body)
	}
	ids := rtOpenOrderIDs(t, e, e.taker)
	count := 0
	for _, id := range ids {
		if id == retry.body["orderId"] {
			count++
		}
	}
	if count != 1 {
		t.Fatalf("replacement appears %d times among open orders %v", count, ids)
	}
	if len(ids) != 1 {
		t.Fatalf("expected exactly one open order after replace, got %v", ids)
	}
	rtPost(t, e.backend, e.taker, "/trade/cancel", map[string]any{"symbol": rtSymbol, "market": "SPOT", "orderId": retry.body["orderId"]})
}
