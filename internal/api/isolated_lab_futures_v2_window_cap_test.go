//go:build bitdx_isolated_lab

package api

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

type testWindowCap struct {
	mu     sync.Mutex
	policy repo.WindowCap
	writes int
}

func (m *testWindowCap) GetWindowCap(_ context.Context, symbol string) (repo.WindowCap, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if symbol != m.policy.Symbol {
		return repo.WindowCap{}, w.ErrConflict
	}
	return m.policy, nil
}
func (m *testWindowCap) UpdateWindowCap(_ context.Context, symbol, actor string, version, raw int64) (repo.WindowCap, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if symbol != m.policy.Symbol || actor != "admin" || m.policy.Version != version {
		return repo.WindowCap{}, w.ErrConflict
	}
	m.policy.Version++
	m.policy.CapRaw = raw
	m.policy.ChangedBy = actor
	m.writes++
	return m.policy, nil
}
func (m *testWindowCap) GetWindowRisk(_ context.Context, symbol string) (repo.WindowRisk, error) {
	return repo.WindowRisk{Symbol: symbol, Enabled: false}, nil
}
func TestFuturesV2WindowCapAdminHTTP(t *testing.T) {
	store := &testWindowCap{policy: repo.WindowCap{Symbol: "BTC-PERP", Version: 1, CapRaw: 20_000_000}}
	jwt := auth.NewJWTIssuer("test-only-exact-window-cap-jwt-generated-value", time.Minute)
	mux := http.NewServeMux()
	if err := RegisterIsolatedLabFuturesV2WindowCap(mux, &Server{JWT: jwt}, labTestRoles{role: "Super Admin", login: "admin"}, testLabOrigin, "BTC-PERP", store); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(mux)
	defer server.Close()
	url := server.URL + IsolatedLabProfitCapPath
	admin := tokenFor(t, jwt, "admin", "admin")
	user := tokenFor(t, jwt, "user", "wallet")
	valid := `{"expectedVersion":1,"capRate":"0.25","requestId":"fixture-edit"}`
	for _, c := range []struct {
		method, token, origin, suffix, body string
		want                                int
	}{
		{"GET", "", "", "", "", 401},
		{"PUT", user, testLabOrigin, "", valid, 403},
		{"PUT", admin, "", "", valid, 403},
		{"PUT", admin, testLabOrigin, "?symbol=ETH-PERP", valid, 400},
		{"PUT", admin, testLabOrigin, "", `{"expectedVersion":1,"capRate":"0.25","requestId":"x","symbol":"ETH-PERP"}`, 400},
		{"PUT", admin, testLabOrigin, "", `{"expectedVersion":1,"capRate":"0.25","requestId":"x","actor":"other"}`, 400},
		{"PUT", admin, testLabOrigin, "", valid + `{}`, 400},
		{"PUT", admin, testLabOrigin, "", `{"expectedVersion":1,"capRate":"0.3","capRate":"0.25","requestId":"x"}`, 400},
		{"PUT", admin, testLabOrigin, "", `{"expectedVersion":1,"capRate":"1.00000001","requestId":"x"}`, 400},
	} {
		code, _, body := testLabCall(t, url+c.suffix, c.method, c.token, c.origin, c.body, nil)
		if code != c.want {
			t.Fatalf("%s %s: got %d want %d: %s", c.method, c.suffix, code, c.want, body)
		}
	}
	code, _, before := testLabCall(t, url, "GET", admin, testLabOrigin, "", nil)
	if code != 200 || !strings.Contains(before, `"capRate":"0.2"`) || !strings.Contains(before, `"symbol":"BTC-PERP"`) || !strings.Contains(before, `"enabled":false`) {
		t.Fatalf("default: %d %s", code, before)
	}
	code, _, after := testLabCall(t, url, "PUT", admin, testLabOrigin, valid, map[string]string{"X-BitDx-Lab-Actor": "forged"})
	if code != 200 || !strings.Contains(after, `"version":2`) || !strings.Contains(after, `"capRate":"0.25"`) || !strings.Contains(after, `"enabled":false`) {
		t.Fatalf("update: %d %s", code, after)
	}
	code, _, _ = testLabCall(t, url, "PUT", admin, testLabOrigin, valid, nil)
	store.mu.Lock()
	defer store.mu.Unlock()
	if code != 409 || store.writes != 1 || store.policy.ChangedBy != "admin" {
		t.Fatalf("stale update code=%d writes=%d actor=%s", code, store.writes, store.policy.ChangedBy)
	}
}

func TestFuturesV2NativeWindowCapAdminHTTP(t *testing.T) {
	dsn := os.Getenv("DEX_FUTURES_V2_LAB_PG_URL")
	if dsn == "" {
		t.Skip("native disposable PostgreSQL harness required")
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil {
		t.Fatal("native cap test requires isolated PostgreSQL")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err = repo.ValidateFuturesV2LabPool(ctx, pool); err != nil {
		t.Fatal(err)
	}
	store, err := repo.NewFuturesV2Store(ctx, pool, []string{"synthetic-cap-admin-a", "synthetic-cap-admin-b"})
	if err != nil {
		t.Fatal(err)
	}
	symbol := "CAP-TEST-" + strconv.FormatInt(time.Now().UnixNano(), 10)
	jwt := auth.NewJWTIssuer("native-btc-clearing-cap-admin-fixture", time.Minute)
	mux := http.NewServeMux()
	if err = RegisterIsolatedLabFuturesV2WindowCap(mux, &Server{JWT: jwt}, labTestRoles{role: "Super Admin", login: "admin"}, testLabOrigin, symbol, store); err != nil {
		t.Fatal(err)
	}
	riskSecret := "isolated-window-risk-native-generated-secret"
	if err = RegisterFuturesV2WindowRisk(mux, store, riskSecret, symbol); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(mux)
	defer server.Close()
	url := server.URL + IsolatedLabProfitCapPath
	admin := tokenFor(t, jwt, "admin", "admin")
	riskURL := server.URL + FuturesV2WindowRiskPath + "?symbol=" + symbol
	for _, c := range []struct {
		url, secret, origin string
		status              int
	}{
		{riskURL, "", "", 403},
		{riskURL, riskSecret, testLabOrigin, 403},
		{riskURL + "&symbol=ETH-PERP", riskSecret, "", 400},
		{riskURL, riskSecret, "", 200},
	} {
		httpCode, _, payload := testLabCall(t, c.url, "GET", "", c.origin, "", map[string]string{"X-Engine-Secret": c.secret})
		if httpCode != c.status || (httpCode == 200 && (!strings.Contains(payload, `"enabled":false`) || !strings.Contains(payload, `"restricted":false`))) {
			t.Fatalf("risk status: %d want %d: %s", httpCode, c.status, payload)
		}
	}

	code, _, before := testLabCall(t, url, "GET", admin, testLabOrigin, "", nil)
	if code != 200 || !strings.Contains(before, `"capRate":"0.2"`) {
		t.Fatalf("default native cap: %d %s", code, before)
	}
	body := `{"expectedVersion":1,"capRate":"0.25000001","requestId":"native-exact-edit"}`
	code, _, after := testLabCall(t, url, "PUT", admin, testLabOrigin, body, nil)
	if code != 200 || !strings.Contains(after, `"capRate":"0.25000001"`) || !strings.Contains(after, `"enabled":false`) {
		t.Fatalf("native update: %d %s", code, after)
	}
	second, err := repo.NewFuturesV2Store(ctx, pool, []string{"synthetic-cap-admin-a", "synthetic-cap-admin-b"})
	if err != nil {
		t.Fatal(err)
	}
	got, err := second.GetWindowCap(ctx, symbol)
	if err != nil || got.Version != 2 || got.CapRaw != 25_000_001 || got.ChangedBy != "admin" {
		t.Fatalf("stored cap or audit: %+v %v", got, err)
	}
	code, _, _ = testLabCall(t, url, "PUT", admin, testLabOrigin, body, nil)
	if code != 409 {
		t.Fatalf("expected stale native CAS, got %d", code)
	}
}
