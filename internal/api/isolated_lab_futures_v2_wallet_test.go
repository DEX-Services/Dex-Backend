//go:build bitdx_isolated_lab

package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/dex/dex-backend/internal/futuresv2wire"
)

const v2TestToken = "synthetic-wallet-v2-token-used-only-locally-12345"
const v2TestRequest = `{"version":2,"kind":"execute","effectId":"native:trade-1","symbol":"BI2X-BI2XUSD","evidenceId":"native:proof-1"}`

type v2Stub struct {
	request  futuresv2wire.Command
	result   futuresv2wire.Receipt
	err      error
	calls    int
	deadline bool
}

func (s *v2Stub) Apply(ctx context.Context, r futuresv2wire.Command) (futuresv2wire.Receipt, error) {
	s.calls++
	s.request = r
	_, s.deadline = ctx.Deadline()
	return s.result, s.err
}

func makeV2Request(method, path, body string) *http.Request {
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	r.RemoteAddr = "127.0.0.1:12345"
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("X-Engine-Secret", v2TestToken)
	return r
}

func recordV2(mux *http.ServeMux, r *http.Request) *httptest.ResponseRecorder {
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	return w
}

func TestFuturesV2ServiceAuthAndStrictWire(t *testing.T) {
	t.Parallel()
	stub := &v2Stub{}
	mux := http.NewServeMux()
	if err := RegisterFuturesV2Wallet(mux, stub, v2TestToken); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name, body string
		change     func(*http.Request)
		status     int
	}{
		{"no token", v2TestRequest, func(r *http.Request) { r.Header.Del("X-Engine-Secret") }, 403},
		{"incorrect token", v2TestRequest, func(r *http.Request) { r.Header.Set("X-Engine-Secret", strings.Repeat("x", 32)) }, 403},
		{"duplicate token", v2TestRequest, func(r *http.Request) { r.Header.Add("X-Engine-Secret", v2TestToken) }, 403},
		{"nonlocal peer", v2TestRequest, func(r *http.Request) { r.RemoteAddr = "192.0.2.1:2345"; r.Header.Set("Forwarded", "for=127.0.0.1") }, 403},
		{"origin", v2TestRequest, func(r *http.Request) { r.Header.Set("Origin", "http://127.0.0.1:3000") }, 403},
		{"cookie", v2TestRequest, func(r *http.Request) { r.Header.Set("Cookie", "dummy=fixture") }, 403},
		{"bearer", v2TestRequest, func(r *http.Request) { r.Header.Set("Authorization", "Bearer fixture") }, 403},
		{"browser", v2TestRequest, func(r *http.Request) { r.Header.Set("Sec-Fetch-Site", "same-origin") }, 403},
		{"query", v2TestRequest, func(r *http.Request) { r.URL.RawQuery = "user=other" }, 400},
		{"wrong method", v2TestRequest, func(r *http.Request) { r.Method = http.MethodGet }, 405},
		{"wrong mime", v2TestRequest, func(r *http.Request) { r.Header.Set("Content-Type", "text/plain") }, 415},
		{"wrong charset", v2TestRequest, func(r *http.Request) { r.Header.Set("Content-Type", "application/json; charset=utf-16") }, 415},
		{"unsupported encoding", v2TestRequest, func(r *http.Request) { r.Header.Set("Content-Encoding", "gzip") }, 415},
		{"body beyond limit", strings.Repeat(" ", int(futuresV2MaxBody)+1), nil, 413},
		{"chunked body beyond limit", strings.Repeat(" ", int(futuresV2MaxBody)+1), func(r *http.Request) { r.ContentLength = -1 }, 413},
		{"duplicate case", strings.Replace(v2TestRequest, `"kind":"execute"`, `"kind":"reserve","Kind":"execute"`, 1), nil, 400},
		{"duplicate Unicode spelling", strings.Replace(v2TestRequest, `"kind":"execute"`, `"kind":"reserve","\u006bind":"execute"`, 1), nil, 400},
		{"noncanonical field", strings.Replace(v2TestRequest, `"effectId"`, `"EffectID"`, 1), nil, 400},
		{"unknown debit", strings.Replace(v2TestRequest, `"evidenceId"`, `"creditAccount"`, 1), nil, 400},
		{"null identity", strings.Replace(v2TestRequest, `"native:proof-1"`, `null`, 1), nil, 400},
		{"trailing request", v2TestRequest + " {}", nil, 400},
		{"array body", "[" + v2TestRequest + "]", nil, 400},
		{"old version", strings.Replace(v2TestRequest, `"version":2`, `"version":1`, 1), nil, 400},
		{"evidence-only", strings.TrimSuffix(v2TestRequest, "}") + `,"feeRaw":100}`, nil, 400},
	} {
		t.Run(tc.name, func(t *testing.T) {
			r := makeV2Request(http.MethodPost, FuturesV2WalletPath, tc.body)
			if tc.change != nil {
				tc.change(r)
			}
			w := recordV2(mux, r)
			if w.Code != tc.status || w.Header().Get("Cache-Control") != "private, no-store" || w.Header().Get("Access-Control-Allow-Origin") != "" {
				t.Fatalf("status %d want %d, headers %v", w.Code, tc.status, w.Header())
			}
		})
	}
	if stub.calls != 0 {
		t.Fatalf("invalid requests called wallet %d times", stub.calls)
	}
	var missing *v2Stub
	if RegisterFuturesV2Wallet(http.NewServeMux(), missing, v2TestToken) == nil || RegisterFuturesV2Wallet(http.NewServeMux(), stub, "insecure") == nil {
		t.Fatal("route configured without safe private wallet binding")
	}
}

func TestFuturesV2ReceiptReplayAndSanitizedErrors(t *testing.T) {
	t.Parallel()
	stub := &v2Stub{result: futuresv2wire.Receipt{EffectID: "native:trade-1", Kind: "execute", Symbol: "BI2X-BI2XUSD", EvidenceID: "native:proof-1", Version: 1, Status: "applied"}}
	mux := http.NewServeMux()
	if err := RegisterFuturesV2Wallet(mux, stub, v2TestToken); err != nil {
		t.Fatal(err)
	}
	post := func() *httptest.ResponseRecorder {
		return recordV2(mux, makeV2Request(http.MethodPost, FuturesV2WalletPath, v2TestRequest))
	}
	for _, wantReplay := range []bool{false, true} {
		stub.result.Replayed = wantReplay
		w := post()
		var got futuresv2wire.Receipt
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil || got != stub.result || !stub.deadline || stub.request.Version != 2 {
			t.Fatalf("receipt mismatch: %d %+v", w.Code, got)
		}
	}
	for _, tc := range []struct {
		err    error
		status int
		code   string
	}{
		{futuresv2wire.ErrInvalid, 400, "invalid_request"},
		{fmt.Errorf("private storage mismatch: %w", futuresv2wire.ErrConflict), 409, "conflict"},
		{fmt.Errorf("private owner detail: %w", futuresv2wire.ErrUnfunded), 409, "unfunded"},
		{errors.New("private database unavailable"), 503, "unavailable"},
	} {
		stub.err = tc.err
		w := post()
		if w.Code != tc.status || strings.Contains(w.Body.String(), "private") || strings.TrimSpace(w.Body.String()) != `{"code":"`+tc.code+`"}` {
			t.Fatalf("wrong sanitized response %d %s", w.Code, w.Body.String())
		}
	}
	stub.err = nil
	stub.result.EvidenceID = "mismatched-proof"
	if w := post(); w.Code != 503 || strings.Contains(w.Body.String(), "mismatched") {
		t.Fatalf("incorrect receipt exposed %d", w.Code)
	}
}
