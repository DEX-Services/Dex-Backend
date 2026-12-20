//go:build bitdx_isolated_lab

package api

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const apiSyntheticOrdinaryTreasuryRequest = "2be43a10-11bc-4201-82aa-232000000001"

type treasuryAllocationFixtureWriter struct {
	calls atomic.Int32
	err   error
}

func (f *treasuryAllocationFixtureWriter) AllocateOrdinaryClearingFromTreasury(_ context.Context, id, actor, symbol string, raw int64) (repo.OrdinaryTreasuryAllocationReceipt, error) {
	n := f.calls.Add(1)
	if actor != "admin" || id != apiSyntheticOrdinaryTreasuryRequest || symbol != "ETH-BI2XUSD" || raw != 20_000_001 {
		return repo.OrdinaryTreasuryAllocationReceipt{}, w.ErrInvalid
	}
	if f.err != nil {
		return repo.OrdinaryTreasuryAllocationReceipt{}, f.err
	}
	return repo.OrdinaryTreasuryAllocationReceipt{RequestID: id, Symbol: symbol, AmountRaw: raw, Replayed: n > 1}, nil
}

func TestIsolatedOrdinaryTreasuryAdminHTTP(t *testing.T) {
	back := &treasuryAllocationFixtureWriter{}
	jwt := auth.NewJWTIssuer("synthetic-treasury-admin-gateway", time.Minute)
	session := &Server{JWT: jwt}
	roles := labTestRoles{role: "Super Admin", login: "admin"}
	mux := http.NewServeMux()
	if e := RegisterIsolatedLabFuturesV2OrdinaryTreasury(mux, session, roles, testLabOrigin, back); e != nil {
		t.Fatal(e)
	}
	srv := httptest.NewServer(mux)
	defer srv.Close()
	url := srv.URL + IsolatedOrdinaryClearingTreasuryPath
	admin := tokenFor(t, jwt, "admin", "admin")
	notAdmin := tokenFor(t, jwt, "plain-wallet", "wallet")
	nominal := `{"requestId":"` + apiSyntheticOrdinaryTreasuryRequest + `","symbol":"ETH-BI2XUSD","amount":"20.000001"}`
	content := map[string]string{"Content-Type": "application/json"}
	for _, c := range []struct {
		method, token, origin, query, body string
		headers                            map[string]string
		want                               int
	}{
		{"GET", admin, testLabOrigin, "", "", nil, 405},
		{"PUT", admin, testLabOrigin, "", nominal, content, 405},
		{"POST", admin, "", "", nominal, content, 403},
		{"POST", admin, "https://external.example", "", nominal, content, 403},
		{"POST", "", testLabOrigin, "", nominal, content, 401},
		{"POST", notAdmin, testLabOrigin, "", nominal, content, 403},
		{"POST", admin, testLabOrigin, "", nominal, nil, 415},
		{"POST", admin, testLabOrigin, "?sourceWallet=not-allowed", nominal, content, 400},
		{"POST", admin, testLabOrigin, "", nominal + `{}`, content, 400},
		{"POST", admin, testLabOrigin, "", strings.TrimSuffix(nominal, "}") + `,"source":"a"}`, content, 400},
		{"POST", admin, testLabOrigin, "", strings.TrimSuffix(nominal, "}") + `,"custodyOwner":"a"}`, content, 400},
		{"POST", admin, testLabOrigin, "", strings.TrimSuffix(nominal, "}") + `,"amount":"20"}`, content, 400},
		{"POST", admin, testLabOrigin, "", strings.ReplaceAll(nominal, `"20.000001"`, `20.000001`), content, 400},
		{"POST", admin, testLabOrigin, "", strings.ReplaceAll(nominal, "20.000001", "20.0000001"), content, 400},
		{"POST", admin, testLabOrigin, "", strings.ReplaceAll(nominal, "20.000001", "0"), content, 400},
		{"POST", admin, testLabOrigin, "", strings.ReplaceAll(nominal, "20.000001", "9223372036854.775808"), content, 400},
		{"POST", admin, testLabOrigin, "", strings.ReplaceAll(nominal, apiSyntheticOrdinaryTreasuryRequest, "bad"), content, 400},
		{"OPTIONS", "", testLabOrigin, "", "", map[string]string{"Access-Control-Request-Method": "POST", "Access-Control-Request-Headers": "authorization, content-type"}, 204},
		{"OPTIONS", "", testLabOrigin, "", "", map[string]string{"Access-Control-Request-Method": "GET"}, 403},
		{"OPTIONS", "", testLabOrigin, "", "", map[string]string{"Access-Control-Request-Method": "POST", "Access-Control-Request-Headers": "X-Untrusted"}, 403},
	} {
		code, headers, body := testLabCall(t, url+c.query, c.method, c.token, c.origin, c.body, c.headers)
		if code != c.want || headers.Get("Cache-Control") != "private, no-store" {
			t.Fatalf("%s got %d want %d: %s", c.method, code, c.want, body)
		}
	}
	if back.calls.Load() != 0 {
		t.Fatal("untrusted or malformed request reached Treasury")
	}
	for i := 0; i < 2; i++ {
		code, _, body := testLabCall(t, url, "POST", admin, testLabOrigin, nominal, content)
		wantReplay := `"replayed":false`
		if i == 1 {
			wantReplay = `"replayed":true`
		}
		if code != 200 || !strings.Contains(body, `"amount":"20.000001"`) || !strings.Contains(body, wantReplay) ||
			!strings.Contains(body, `"status":"allocated"`) || strings.Contains(body, "source") {
			t.Fatalf("unexpected success shape %d %s", code, body)
		}
	}
	for _, a := range []struct {
		in       string
		expected int64
		ok       bool
	}{
		{"1", 1_000_000, true}, {"0.000001", 1, true}, {"9223372036854.775807", 9223372036854775807, true},
		{"1.", 0, false}, {"01", 0, false}, {"1e2", 0, false}, {"1,500", 0, false}, {" 1", 0, false}, {"-1", 0, false}, {"1.0000000", 0, false},
	} {
		got, ok := parseOrdinaryTreasuryAmount(a.in)
		if ok != a.ok || (ok && got != a.expected) {
			t.Fatalf("amount syntax/canonicalization %q", a.in)
		}
	}
	for _, outcome := range []struct {
		err  error
		code int
	}{{w.ErrUnfunded, 409}, {w.ErrConflict, 409}, {errors.New("secret fixture detail"), 503}} {
		d := http.NewServeMux()
		wr := &treasuryAllocationFixtureWriter{err: outcome.err}
		if e := RegisterIsolatedLabFuturesV2OrdinaryTreasury(d, session, roles, testLabOrigin, wr); e != nil {
			t.Fatal(e)
		}
		req := httptest.NewRequest("POST", IsolatedOrdinaryClearingTreasuryPath, strings.NewReader(nominal))
		req.Header.Set("Origin", testLabOrigin)
		req.Header.Set("Authorization", "Bearer "+admin)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		d.ServeHTTP(rec, req)
		if rec.Code != outcome.code || strings.Contains(rec.Body.String(), "secret") {
			t.Fatalf("unsafe failure %d %s", rec.Code, rec.Body.String())
		}
	}
}
