//go:build bitdx_isolated_lab

package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/db"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

type ordinaryAdminFixtureReader struct {
	calls atomic.Int32
	snap  []repo.OrdinaryClearingAdminSnapshot
	err   error
}

func (s *ordinaryAdminFixtureReader) OrdinaryClearingAdminSnapshots(_ context.Context, _ []string) ([]repo.OrdinaryClearingAdminSnapshot, error) {
	s.calls.Add(1)
	return s.snap, s.err
}

func TestIsolatedOrdinaryClearingAdminAuthAndExactRead(t *testing.T) {
	at := time.Date(2026, 12, 20, 11, 0, 0, 123450000, time.FixedZone("test", 3600))
	rows := &ordinaryAdminFixtureReader{snap: []repo.OrdinaryClearingAdminSnapshot{
		{Symbol: "BTC-BI2XUSD", Configured: true, InitialRaw: 40_000_001, RemainingRaw: 0, SurplusRaw: 0,
			TotalAdvancedRaw: "9223372036894775808", TotalRepaidRaw: "9223372036854775807", LastActivityAt: &at},
		{Symbol: "ETH-BI2XUSD"},
	}}
	jwt := auth.NewJWTIssuer("ordinary-clearing-read-synthetic-session", time.Minute)
	session := &Server{JWT: jwt}
	role := labTestRoles{role: "Super Admin", login: "admin"}
	mux := http.NewServeMux()
	scope := []string{"BTC-BI2XUSD", "ETH-BI2XUSD"}
	if err := RegisterIsolatedLabFuturesV2OrdinaryClearingAdmin(mux, session, role, testLabOrigin, scope, rows); err != nil {
		t.Fatal(err)
	}
	if err := RegisterIsolatedLabFuturesV2OrdinaryClearingAdmin(http.NewServeMux(), session, role, testLabOrigin, []string{"BTC-BI2XUSD", "BTC-BI2XUSD"}, rows); err == nil {
		t.Fatal("duplicate contract allowed")
	}
	// The caller's slice is not a runtime authority.
	scope[0] = "OTHER"
	u := httptest.NewServer(mux)
	defer u.Close()
	url := u.URL + IsolatedOrdinaryClearingAdminPath
	admin := tokenFor(t, jwt, "admin", "admin")
	customer := tokenFor(t, jwt, "customer", "wallet")
	claimed := tokenFor(t, jwt, "admin", "wallet")
	for _, c := range []struct {
		method, token, origin, suffix, body string
		extras                              map[string]string
		want                                int
	}{
		{"GET", "", "", "", "", nil, 401},
		{"GET", customer, testLabOrigin, "", "", nil, 403},
		{"GET", claimed, testLabOrigin, "", "", nil, 403},
		{"GET", admin, "https://unapproved.example", "", "", nil, 403},
		{"GET", admin, testLabOrigin, "?symbol=BTC-BI2XUSD", "", nil, 400},
		{"GET", admin, testLabOrigin, "", "{}", nil, 400},
		{"GET", admin, testLabOrigin, "", "", map[string]string{"Cookie": "bitdx_session=" + admin}, 401},
		{"POST", admin, testLabOrigin, "", "{}", nil, 405},
		{"PATCH", admin, testLabOrigin, "", "{}", nil, 405},
		{"PUT", admin, testLabOrigin, "", "{}", nil, 405},
		{"DELETE", admin, testLabOrigin, "", "", nil, 405},
		{"OPTIONS", "", testLabOrigin, "", "", map[string]string{"Access-Control-Request-Method": "POST"}, 403},
		{"OPTIONS", "", testLabOrigin, "", "", map[string]string{"Access-Control-Request-Method": "GET", "Access-Control-Request-Headers": "Authorization"}, 204},
	} {
		code, headers, body := testLabCall(t, url+c.suffix, c.method, c.token, c.origin, c.body, c.extras)
		if code != c.want || headers.Get("Cache-Control") != "private, no-store" {
			t.Fatalf("%s: status %d want %d, %s", c.method, code, c.want, body)
		}
	}
	if rows.calls.Load() != 0 {
		t.Fatal("unauthorized or non-GET reached reader")
	}
	code, headers, body := testLabCall(t, url, "GET", admin, testLabOrigin, "", nil)
	for _, value := range []string{`"currency":"BI2XUSD"`, `"status":"configured"`, `"status":"unconfigured"`, `"prefundedPrincipal":"40.000001"`,
		`"remainingPrincipal":"0.000000"`, `"remainingPrincipal":null`, `"outstandingAdvance":"40.000001"`,
		`"heldSurplus":"0.000000"`, `"totalAdvanced":"9223372036894.775808"`, `"totalRepaid":"9223372036854.775807"`,
		`"totalAdvanced":null`, `"lastActivityAt":"2026-12-20T10:00:00.12345Z"`, `"lastActivityAt":null`} {
		if !strings.Contains(body, value) {
			t.Fatalf("missing %s: %s", value, body)
		}
	}
	if code != 200 || headers.Get("Access-Control-Allow-Origin") != testLabOrigin || rows.calls.Load() != 1 ||
		strings.Contains(body, "custodian") || strings.Contains(body, "sourceRef") || strings.Contains(body, "userId") {
		t.Fatalf("valid admin response %d, %s", code, body)
	}
	for _, bad := range []string{"-1", "", "01", "1e100", strings.Repeat("9", 39)} {
		if ordinaryClearingPostingTotal(bad) != nil {
			t.Fatalf("invalid money accepted %q", bad)
		}
	}
	muxDenied := http.NewServeMux()
	if err := RegisterIsolatedLabFuturesV2OrdinaryClearingAdmin(muxDenied, session, labTestRoles{role: "Viewer", login: "admin"}, testLabOrigin, []string{"BTC-BI2XUSD"}, rows); err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest("GET", IsolatedOrdinaryClearingAdminPath, nil)
	req.Header.Set("Authorization", "Bearer "+admin)
	rec := httptest.NewRecorder()
	muxDenied.ServeHTTP(rec, req)
	if rec.Code != 403 || rows.calls.Load() != 1 {
		t.Fatal("unenrolled admin role read data")
	}
	readerErr := &ordinaryAdminFixtureReader{err: errors.New("do-not-return-sensitive-upstream-detail")}
	notReady := http.NewServeMux()
	if err := RegisterIsolatedLabFuturesV2OrdinaryClearingAdmin(notReady, session, role, testLabOrigin, []string{"BTC-BI2XUSD"}, readerErr); err != nil {
		t.Fatal(err)
	}
	rec = httptest.NewRecorder()
	notReady.ServeHTTP(rec, req)
	if rec.Code != 503 || strings.Contains(rec.Body.String(), "sensitive") {
		t.Fatal("backend error was not safely redacted")
	}
}

func TestFuturesV2NativeOrdinaryClearingAdminHTTP(t *testing.T) {
	dsn := os.Getenv("DEX_FUTURES_V2_LAB_PG_URL")
	if dsn == "" {
		t.Skip("native disposable PostgreSQL harness required")
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil {
		t.Fatal("requires isolated PostgreSQL")
	}
	ctx, stop := context.WithTimeout(context.Background(), 15*time.Second)
	defer stop()
	p, err := db.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	if err = repo.ValidateFuturesV2LabPool(ctx, p); err != nil {
		t.Fatal(err)
	}
	owner := fmt.Sprintf("synthetic-ordinary-hidden-%d", time.Now().UnixNano())
	ref := owner + "-private-origin"
	symbol := "BTC-" + fmt.Sprint(time.Now().UnixNano())
	if err = repo.NewLedgerRepo(p).CreditBalanceMarketIdempotent(ctx, owner, "FUTURES", "BI2XUSD", "50000001", owner+"-wallet"); err != nil {
		t.Fatal(err)
	}
	store, err := repo.NewFuturesV2Store(ctx, p, []string{owner, "synthetic-ordinary-browser-counterparty"})
	if err != nil {
		t.Fatal(err)
	}
	if err = store.AllocateOrdinaryClearingWithSurplusLiability(ctx, symbol, owner, ref, 40_000_001); err != nil {
		t.Fatal(err)
	}
	jwt := auth.NewJWTIssuer("native-ordinary-clearing-synthetic-admin", time.Minute)
	mux := http.NewServeMux()
	if err = RegisterIsolatedLabFuturesV2OrdinaryClearingAdmin(mux, &Server{JWT: jwt}, repo.NewAdminRepo(p), testLabOrigin, []string{symbol, "ETH-NO-POCKET"}, store); err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(mux)
	defer srv.Close()
	link := srv.URL + IsolatedOrdinaryClearingAdminPath
	tok := tokenFor(t, jwt, "admin", "admin")
	code, _, body := testLabCall(t, link, "GET", tok, testLabOrigin, "", nil)
	data := isolatedOrdinaryClearingAdminResponse{}
	if code != 200 || json.Unmarshal([]byte(body), &data) != nil || len(data.Rows) != 2 || data.Currency != "BI2XUSD" ||
		strings.Contains(body, owner) || strings.Contains(body, ref) {
		t.Fatalf("unexpected native data %d %s", code, body)
	}
	yes, no := data.Rows[0], data.Rows[1]
	if yes.Symbol != symbol || yes.Status != "configured" || yes.PrefundedPrincipal == nil || *yes.PrefundedPrincipal != "40.000001" ||
		yes.TotalAvailable == nil || *yes.TotalAvailable != "40.000001" || yes.TotalAdvanced == nil || *yes.TotalAdvanced != "0.000000" ||
		yes.LastActivityAt == nil || no.Status != "unconfigured" || no.PrefundedPrincipal != nil || no.TotalRepaid != nil || no.LastActivityAt != nil {
		t.Fatalf("unexpected native amounts, configured zero, or absence %s", body)
	}
	if _, err = time.Parse(time.RFC3339Nano, *yes.LastActivityAt); err != nil {
		t.Fatal(err)
	}
	if code, _, _ = testLabCall(t, link, "POST", tok, testLabOrigin, "{}", nil); code != 405 {
		t.Fatalf("write status %d", code)
	}
	code, _, after := testLabCall(t, link, "GET", tok, testLabOrigin, "", nil)
	if code != 200 || after != body {
		t.Fatal("read or prohibited write changed snapshot")
	}
}
