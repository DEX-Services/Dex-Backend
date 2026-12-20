package api

import (
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"
)

func TestStandardOrdinaryClearingAdminDefaultOff(t *testing.T) {
	mux := http.NewServeMux()
	if err := RegisterStandardOrdinaryClearingAdmin(mux, &AdminServer{}, StandardOrdinaryClearingAdminConfig{}); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct{ method, p string }{{"GET", OrdinaryClearingAdminPath}, {"POST", OrdinaryClearingAdminPath + "/treasury-allocations"}} {
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, httptest.NewRequest(c.method, c.p, nil))
		if w.Code != 404 {
			t.Fatalf("%s %s was not disabled: %d", c.method, c.p, w.Code)
		}
	}
	if _, err := repo.ParseOrdinaryClearingAdminScope("BTC-BI2XUSD,BTC-BI2XUSD"); err == nil {
		t.Fatal("duplicate scope")
	}
	if !StandardOrdinaryClearingAdminOrigin("https://standard-admin.fixture.invalid") || StandardOrdinaryClearingAdminOrigin("https://*.invalid") {
		t.Fatal("unsafe origin rules")
	}
}

func TestNativeStandardOrdinaryClearingAdmin(t *testing.T) {
	dsn, owner, dir := os.Getenv("DEX_STANDARD_ORDINARY_READER_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_OWNER_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_TEST_DIR")
	if dsn == "" || owner == "" || dir == "" {
		t.Skip("explicit local disposable TLS fixture required")
	}
	x, ex := pgxpool.ParseConfig(owner)
	y, ey := pgxpool.ParseConfig(dsn)
	if ex != nil || ey != nil || x.ConnConfig.Host != dir || filepath.Dir(dir) != "/tmp" ||
		!strings.HasPrefix(filepath.Base(dir), "bitdx-ordinary-standard-read-") ||
		x.ConnConfig.User != "bitdx_fixture_owner" || x.ConnConfig.Database != "bitdx_standard_read_fixture" ||
		y.ConnConfig.Host != "127.0.0.1" || y.ConnConfig.Port != x.ConnConfig.Port || y.ConnConfig.Database != x.ConnConfig.Database {
		t.Fatal("invalid disposable standard fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	p, e := pgxpool.NewWithConfig(ctx, x)
	if e != nil {
		t.Fatal(e)
	}
	defer p.Close()
	const ref = "fixture-approved-standard-v1"
	const csv = "BTC-BI2XUSD,ETH-BI2XUSD"
	projection, e := repo.NewStandardOrdinaryClearingReader(ctx, dsn, csv, ref)
	if e != nil {
		t.Fatal(e)
	}
	defer projection.Close()
	state, e := projection.ReadOrdinaryClearingAdmin(ctx)
	if e != nil || len(state) != 2 || state[0].InitialRaw != 40_000_001 || state[0].SurplusRaw != 10_000_001 ||
		state[0].TotalAdvancedRaw != "9223372036854775808" || state[1].Configured {
		t.Fatalf("verified TLS projection mismatch %+v (%v)", state, e)
	}
	for _, symbol := range []string{"DOGE-BI2XUSD", "TAO-BI2XUSD", "AVAX-BI2XUSD", "SOL-BI2XUSD", "LINK-BI2XUSD", "XRP-BI2XUSD", "ADA-BI2XUSD"} {
		invalid, e := repo.NewStandardOrdinaryClearingReader(ctx, dsn, symbol, ref)
		if e != nil {
			t.Fatal(e)
		}
		rows, e := invalid.ReadOrdinaryClearingAdmin(ctx)
		invalid.Close()
		if e == nil || rows != nil {
			t.Fatalf("unsafe authoritative row for %s", symbol)
		}
	}
	const origin = "https://standard-admin.fixture.invalid"
	const pass = "synthetic-login-only"
	hash, e := bcrypt.GenerateFromPassword([]byte(pass), bcrypt.MinCost)
	if e != nil {
		t.Fatal(e)
	}
	session := &Server{JWT: auth.NewJWTIssuer("isolated-standard-admin-synthetic-session", 4*time.Minute), Log: slog.Default()}
	gateway := &AdminServer{Server: session, Admin: repo.NewAdminRepo(p), AdminLoginID: "admin", AdminPassword: string(hash)}
	mux := http.NewServeMux()
	mux.HandleFunc("/admin/login", gateway.Login)
	if e = RegisterStandardOrdinaryClearingAdmin(mux, gateway, StandardOrdinaryClearingAdminConfig{Enabled: true, Origin: origin, SymbolsCSV: csv, Reader: projection}); e != nil {
		t.Fatal(e)
	}
	srv := httptest.NewServer(CORS(origin, mux))
	defer srv.Close()
	response, e := http.Post(srv.URL+"/admin/login", "application/json", strings.NewReader(`{"loginId":"admin","password":"`+pass+`"}`))
	if e != nil {
		t.Fatal(e)
	}
	var issued struct {
		Token string `json:"token"`
	}
	e = json.NewDecoder(response.Body).Decode(&issued)
	response.Body.Close()
	if e != nil || response.StatusCode != 200 || issued.Token == "" {
		t.Fatal("native standard admin login failed")
	}
	customer, _, e := session.JWT.Issue("synthetic-customer", "wallet", "")
	if e != nil {
		t.Fatal(e)
	}
	for _, c := range []struct {
		method, path, token, from string
		status                    int
	}{
		{"GET", OrdinaryClearingAdminPath, "", origin, 401},
		{"GET", OrdinaryClearingAdminPath, customer, origin, 403},
		{"GET", OrdinaryClearingAdminPath, issued.Token, "https://wrong.invalid", 403},
		{"GET", OrdinaryClearingAdminPath + "?symbol=BTC-BI2XUSD", issued.Token, origin, 400},
		{"POST", OrdinaryClearingAdminPath + "/treasury-allocations", issued.Token, origin, 404},
		{"GET", OrdinaryClearingAdminPath, issued.Token, origin, 200},
	} {
		req, e := http.NewRequest(c.method, srv.URL+c.path, nil)
		if e != nil {
			t.Fatal(e)
		}
		req.Header.Set("Origin", c.from)
		if c.token != "" {
			req.Header.Set("Authorization", "Bearer "+c.token)
		}
		res, e := http.DefaultClient.Do(req)
		if e != nil {
			t.Fatal(e)
		}
		if res.StatusCode != c.status {
			res.Body.Close()
			t.Fatalf("%s %s status %d want %d", c.method, c.path, res.StatusCode, c.status)
		}
		if c.status == 200 {
			var actual isolatedOrdinaryClearingAdminResponse
			if e = json.NewDecoder(res.Body).Decode(&actual); e != nil || len(actual.Rows) != 2 || actual.Rows[0].TotalAvailable == nil ||
				*actual.Rows[0].TotalAvailable != "50.000002" || actual.Rows[1].Status != "unconfigured" {
				res.Body.Close()
				t.Fatalf("native exact wire mismatch %+v %v", actual, e)
			}
		}
		res.Body.Close()
	}
	// Rollback rehearsal: losing the dedicated reader grant immediately
	// closes read access, with no changes to pool balances or source rows.
	if _, e = p.Exec(ctx, `REVOKE SELECT ON public.bitdx_futures_v2_ordinary_admin_v1 FROM bitdx_futures_v2_ordinary_admin_reader`); e != nil {
		t.Fatal(e)
	}
	if rows, err := projection.ReadOrdinaryClearingAdmin(ctx); err == nil || rows != nil {
		t.Fatal("reader continued after privilege revocation")
	}
	if _, e = p.Exec(ctx, `GRANT SELECT ON public.bitdx_futures_v2_ordinary_admin_v1 TO bitdx_futures_v2_ordinary_admin_reader`); e != nil {
		t.Fatal(e)
	}
	if rows, err := projection.ReadOrdinaryClearingAdmin(ctx); err != nil || len(rows) != 2 {
		t.Fatal("explicit fixture grant did not restore the approved read")
	}
	if os.Getenv("BITDX_STANDARD_ORDINARY_BROWSER_RUN") != "1" {
		return
	}
	target := filepath.Join(dir, "standard-ordinary-admin-browser.json")
	done := filepath.Join(dir, "standard-ordinary-admin-browser-done")
	f, e := os.OpenFile(target, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if e != nil {
		t.Fatal(e)
	}
	e = json.NewEncoder(f).Encode(map[string]string{"apiOrigin": srv.URL, "appOrigin": origin, "adminToken": issued.Token, "walletToken": customer})
	closeErr := f.Close()
	if e != nil || closeErr != nil {
		t.Fatal("cannot publish private fixture")
	}
	defer os.Remove(target)
	t.Logf("Private standard browser fixture ready at %s", target)
	deadline := time.After(120 * time.Second)
	ticker := time.NewTicker(125 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-deadline:
			t.Fatal("standard browser verification timed out")
		case <-ticker.C:
			i, e := os.Lstat(done)
			if os.IsNotExist(e) {
				continue
			}
			if e != nil || !i.Mode().IsRegular() || i.Size() > 10 {
				t.Fatal("invalid browser marker")
			}
			m, e := os.ReadFile(done)
			if e != nil || strings.TrimSpace(string(m)) != "PASS" {
				t.Fatal("standard browser failed")
			}
			return
		}
	}
}
