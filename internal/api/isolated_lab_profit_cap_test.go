//go:build bitdx_isolated_lab

package api

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/models"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

const testLabOrigin = "http://127.0.0.1:4180"
const testLabServiceToken = "standalone-lab-bridge-secret-generated-test"

type labTestRoles struct {
	role, login string
	err         error
}

func (r labTestRoles) Profile(context.Context, string) (models.AdminProfile, error) {
	return models.AdminProfile{LoginID: r.login, Role: r.role}, r.err
}

func testLabCall(t *testing.T, url, method, jwt, origin, body string, extras map[string]string) (int, http.Header, string) {
	t.Helper()
	req, err := http.NewRequest(method, url, strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	if method == http.MethodPut {
		req.Header.Set("Content-Type", "application/json")
	}
	if jwt != "" {
		req.Header.Set("Authorization", "Bearer "+jwt)
	}
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	for k, v := range extras {
		req.Header.Set(k, v)
	}
	c := http.Client{Timeout: 3 * time.Second}
	res, err := c.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	b, err := io.ReadAll(res.Body)
	if err != nil {
		t.Fatal(err)
	}
	return res.StatusCode, res.Header, string(b)
}

func makeSyntheticLabServer(t *testing.T, roles IsolatedLabAdminProfileLookup, socket, serviceToken string) (string, *auth.JWTIssuer) {
	t.Helper()
	jwt := auth.NewJWTIssuer("test-only-generated-gateway-jwt-not-used-elsewhere", time.Minute)
	mux := http.NewServeMux()
	err := RegisterIsolatedLabProfitCap(mux, &Server{JWT: jwt}, roles, IsolatedLabProfitCapConfig{testLabOrigin, socket, serviceToken})
	if err != nil {
		t.Fatal(err)
	}
	httpSrv := httptest.NewServer(mux)
	t.Cleanup(httpSrv.Close)
	return httpSrv.URL + IsolatedLabProfitCapPath, jwt
}

func tokenFor(t *testing.T, jwt *auth.JWTIssuer, login, address string) string {
	t.Helper()
	token, _, err := jwt.Issue(login, address, "synthetic-token-id")
	if err != nil {
		t.Fatal(err)
	}
	return token
}

func TestIsolatedLabProfitCapPrivateSocketAndBearer(t *testing.T) {
	dir, err := os.MkdirTemp("/tmp", "bitdx-isolated-lab-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(dir) })
	path := filepath.Join(dir, "profit-cap.sock")
	listener, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	if err := os.Chmod(path, 0600); err != nil {
		t.Fatal(err)
	}
	var bridged atomic.Int32
	fmtError := make(chan string, 3)
	s := &http.Server{ReadHeaderTimeout: 2 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		bridged.Add(1)
		if r.URL.Path != "/internal/isolated-lab/profit-cap" || r.Header.Get("Authorization") != "Lab-Service "+testLabServiceToken ||
			r.Header.Get("X-BitDx-Lab-Actor") != "admin" || r.Header.Get("Origin") != "" || r.Header.Get("Cookie") != "" {
			fmtError <- "unexpected bridge forwarding"
			w.WriteHeader(500)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{"version": 2, "enabled": false, "capRate": "0.24"})
	})}
	go func() { _ = s.Serve(listener) }()
	t.Cleanup(func() { _ = s.Close() })
	url, jwt := makeSyntheticLabServer(t, labTestRoles{login: "admin", role: "Super Admin"}, path, testLabServiceToken)
	admin := tokenFor(t, jwt, "admin", "admin")
	user := tokenFor(t, jwt, "wallet", "0x123")
	for _, tc := range []struct {
		method, jwt, origin, suffix string
		h                           map[string]string
		status                      int
	}{
		{"GET", "", "", "", nil, 401}, {"GET", "malformed", "", "", nil, 401},
		{"GET", user, "", "", map[string]string{"X-BitDx-Lab-Actor": "admin"}, 403},
		{"PUT", admin, "", "", nil, 403}, {"PUT", admin, "http://evil.invalid", "", nil, 403},
		{"GET", admin, testLabOrigin, "?actor=admin", nil, 400},
		{"GET", admin, testLabOrigin, "", map[string]string{"Cookie": "dex_session=shadow"}, 401},
		{"PUT", admin, testLabOrigin, "", map[string]string{"Content-Type": "text/plain"}, 415},
		{"OPTIONS", "", testLabOrigin, "", map[string]string{"Access-Control-Request-Method": "PUT", "Access-Control-Request-Headers": "authorization, content-type"}, 204},
		{"OPTIONS", "", testLabOrigin, "", map[string]string{"Access-Control-Request-Method": "DELETE"}, 403},
	} {
		status, h, _ := testLabCall(t, url+tc.suffix, tc.method, tc.jwt, tc.origin, "{}", tc.h)
		if status != tc.status || h.Get("Cache-Control") != "private, no-store" {
			t.Fatalf("wrong status for %+v: %d", tc, status)
		}
	}
	if bridged.Load() != 0 {
		t.Fatal("unauthorized requests crossed the bridge")
	}
	status, h, out := testLabCall(t, url, "PUT", admin, testLabOrigin, `{"expectedVersion":1,"capRate":"0.24","requestId":"new-edit"}`,
		map[string]string{"X-BitDx-Lab-Actor": "forged", "X-BitDx-Lab-Role": "else", "X-Forwarded-Host": "some-proxy"})
	if status != 200 || h.Get("Access-Control-Allow-Origin") != testLabOrigin || !strings.Contains(out, `"capRate":"0.24"`) || bridged.Load() != 1 {
		t.Fatalf("unexpected bridge response: %d %s", status, out)
	}
	select {
	case msg := <-fmtError:
		t.Fatal(msg)
	default:
	}
	for _, roles := range []labTestRoles{{login: "admin", role: "Operator"}, {login: "different", role: "Super Admin"}, {err: errors.New("profile unavailable")}} {
		url, issuer := makeSyntheticLabServer(t, roles, path, testLabServiceToken)
		code, _, _ := testLabCall(t, url, "GET", tokenFor(t, issuer, "admin", "admin"), "", "", nil)
		if code != 403 && code != 503 {
			t.Fatalf("role guard returned %d", code)
		}
	}
	if bridged.Load() != 1 {
		t.Fatal("profile guard not applied")
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	code, _, _ := testLabCall(t, url, "GET", admin, "", "", nil)
	if code != 503 {
		t.Fatalf("missing Unix socket did not fail closed: %d", code)
	}
}

func TestIsolatedLabProfitCapExternalNativeFixture(t *testing.T) {
	socket, dsn, key := os.Getenv("BITDX_BRIDGE_TEST_SOCKET"), os.Getenv("DEX_ISOLATED_LAB_PG_URL"), os.Getenv("BITDX_BRIDGE_TEST_TOKEN")
	if socket == "" || dsn == "" || key == "" {
		t.Skip("requires matching-engine dedicated native lab harness")
	}
	if !localLabSocket(socket) {
		t.Fatal("invalid private socket")
	}
	ctx := context.Background()
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		t.Fatal("native test DSN invalid")
	}
	host, db := cfg.ConnConfig.Host, cfg.ConnConfig.Database
	if filepath.Clean(host) != filepath.Dir(socket) || len(cfg.ConnConfig.Fallbacks) != 0 || !strings.HasPrefix(db, "bitdx_isolated_lab_") {
		t.Fatal("refusing a non-disposable database")
	}
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	var actual string
	if err = pool.QueryRow(ctx, "SELECT current_database()").Scan(&actual); err != nil || actual != db {
		t.Fatal("unexpected database")
	}
	_, err = pool.Exec(ctx, `CREATE TABLE IF NOT EXISTS admin_profiles(login_id text PRIMARY KEY,name text NOT NULL,email text NOT NULL,phone text NOT NULL,role text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());`)
	if err != nil {
		t.Fatal(err)
	}
	_, err = pool.Exec(ctx, `INSERT INTO admin_profiles(login_id,name,email,phone,role) VALUES('admin','Synthetic lab','','','Super Admin') ON CONFLICT(login_id) DO UPDATE SET role='Super Admin'`)
	if err != nil {
		t.Fatal(err)
	}
	url, jwt := makeSyntheticLabServer(t, repo.NewAdminRepo(pool), socket, key)
	admin := tokenFor(t, jwt, "admin", "admin")
	code, _, out := testLabCall(t, url, "GET", admin, "", "", nil)
	if code != 200 || !strings.Contains(out, `"capRate":"0.20"`) {
		t.Fatalf("native read %d %s", code, out)
	}
	edit := `{"expectedVersion":1,"capRate":"0.27","requestId":"native-bridge"}`
	code, _, out = testLabCall(t, url, "PUT", admin, testLabOrigin, edit, nil)
	if code != 200 || !strings.Contains(out, `"capRate":"0.27"`) {
		t.Fatalf("native edit %d %s", code, out)
	}
	code, _, repeat := testLabCall(t, url, "PUT", admin, testLabOrigin, edit, nil)
	if code != 200 || repeat != out {
		t.Fatalf("native replay %d %s", code, repeat)
	}
	_, err = pool.Exec(ctx, `UPDATE admin_profiles SET role='Operator' WHERE login_id='admin'`)
	if err != nil {
		t.Fatal(err)
	}
	code, _, _ = testLabCall(t, url, "GET", admin, "", "", nil)
	if code != 403 {
		t.Fatalf("fresh DB role change not enforced: %d", code)
	}
}
