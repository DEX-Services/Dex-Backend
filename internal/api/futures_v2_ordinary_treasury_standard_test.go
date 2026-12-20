package api

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/netip"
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

func TestStandardTreasuryAdminDefaultOffAndProxy(t *testing.T) {
	mux := http.NewServeMux()
	if err := RegisterStandardOrdinaryTreasuryAdmin(mux, &AdminServer{}, StandardOrdinaryTreasuryAdminConfig{}); err != nil {
		t.Fatal(err)
	}
	h := CORS("https://admin.example.invalid", mux)
	for _, method := range []string{"GET", "POST", "OPTIONS"} {
		r := httptest.NewRequest(method, StandardOrdinaryClearingTreasuryPath, nil)
		r.Header.Set("Origin", "https://admin.example.invalid")
		rr := httptest.NewRecorder()
		h.ServeHTTP(rr, r)
		if rr.Code != http.StatusNotFound || rr.Header().Get("Access-Control-Allow-Origin") != "" ||
			rr.Header().Get("Access-Control-Allow-Credentials") != "" {
			t.Fatalf("default-off route has response %s %d %v", method, rr.Code, rr.Header())
		}
	}
	proxy := netip.MustParseAddr("127.0.0.2")
	r := httptest.NewRequest("POST", StandardOrdinaryClearingTreasuryPath, nil)
	r.Header.Set("X-Forwarded-Proto", "https")
	r.RemoteAddr = "127.0.0.1:40001"
	if standardTreasurySecureTransport(r, proxy) {
		t.Fatal("direct matching header accepted from wrong peer")
	}
	r.RemoteAddr = "127.0.0.2:40001"
	if !standardTreasurySecureTransport(r, proxy) {
		t.Fatal("exact opted-in immediate TLS terminator not recognized")
	}
	r.Header.Add("X-Forwarded-Proto", "http")
	if standardTreasurySecureTransport(r, proxy) {
		t.Fatal("duplicate proto headers accepted")
	}
	r.Header.Set("X-Forwarded-Proto", "https")
	r.Header.Set("Forwarded", "proto=http")
	if standardTreasurySecureTransport(r, proxy) {
		t.Fatal("alternate forwarded header accepted")
	}
	for input, expected := range map[string]int64{"0.000001": 1, "100000.000001": 100000000001, "25000": 25000000000} {
		if got, ok := ParseStandardOrdinaryTreasuryLimit(input); !ok || got != expected {
			t.Fatalf("incorrect limit atoms for %s: %d", input, got)
		}
	}
	for _, input := range []string{"", "0", "1e5", "1.0000001", " 10", "+10", "9223372036854.775808"} {
		if _, ok := ParseStandardOrdinaryTreasuryLimit(input); ok {
			t.Fatalf("invalid limit accepted %q", input)
		}
	}
}

func TestNativeStandardTreasuryAdminRoute(t *testing.T) {
	if os.Getenv("BITDX_NATIVE_STANDARD_TREASURY_HTTP") != "1" {
		t.Skip("only use the owned canonical Treasury TLS PostgreSQL fixture runner")
	}
	dsn, ownerDSN, dir := os.Getenv("DEX_CANONICAL_TREASURY_TEST_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_OWNER_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_TEST_DIR")
	c, ce := pgxpool.ParseConfig(dsn)
	o, oe := pgxpool.ParseConfig(ownerDSN)
	fi, fe := os.Lstat(dir)
	root, re := filepath.EvalSymlinks(dir)
	const fixtureDB = "bitdx_canonical_treasury_fixture"
	if ce != nil || oe != nil || fe != nil || re != nil || !fi.IsDir() || fi.Mode().Perm() != 0700 ||
		(filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(root), "bitdx-canonical-treasury-native-") ||
		c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.Database != fixtureDB ||
		c.ConnConfig.User != "bitdx_futures_v2_treasury_caller" || c.ConnConfig.TLSConfig == nil ||
		c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 ||
		o.ConnConfig.Host != dir || o.ConnConfig.Database != fixtureDB || o.ConnConfig.User != "bitdx_fixture_owner" ||
		c.ConnConfig.Port != o.ConnConfig.Port || o.ConnConfig.TLSConfig != nil || len(o.ConnConfig.Fallbacks) != 0 {
		t.Fatal("not the owned loopback TLS Treasury fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 35*time.Second)
	defer cancel()
	owner, err := pgxpool.NewWithConfig(ctx, o)
	if err != nil {
		t.Fatal("cannot open owned native fixture")
	}
	defer owner.Close()
	var data string
	if err := owner.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&data); err != nil {
		t.Fatal("cannot verify owned fixture")
	}
	realData, err := filepath.EvalSymlinks(data)
	if err != nil || realData != filepath.Join(root, "data") {
		t.Fatal("not an owned fixture data directory")
	}
	const origin = "https://native-treasury-admin.example.invalid"
	const symbol = "BTC-BI2XUSD"
	a, err := repo.NewStandardOrdinaryTreasuryAuthority(ctx, dsn, repo.StandardV2WriteScope{
		ReleaseRef: "canonical-fixture-release", Epoch: 11, SymbolsCSV: symbol,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer a.Close()
	const pass = "opaque-native-test-password"
	hash, err := bcrypt.GenerateFromPassword([]byte(pass), bcrypt.MinCost)
	if err != nil {
		t.Fatal(err)
	}
	session := &Server{JWT: auth.NewJWTIssuer("native-test-Treasury-JWT-signature-only", 4*time.Minute),
		Log: slog.Default(), TrustedProxy: "127.0.0.2"}
	gateway := &AdminServer{Server: session, Admin: repo.NewAdminRepo(owner), AdminLoginID: "fixture-admin", AdminPassword: string(hash)}
	open := func(enabled bool) (http.Handler, *httptest.Server) {
		mux := http.NewServeMux()
		mux.HandleFunc("/admin/login", gateway.Login)
		if err := RegisterStandardOrdinaryTreasuryAdmin(mux, gateway, StandardOrdinaryTreasuryAdminConfig{
			Enabled: enabled, Authority: a, SymbolsCSV: symbol, Origin: origin, TLSProxyIP: "127.0.0.2", TLSProxyHeaderRewriteVerified: true, OperatorMaxRaw: 25_000_000,
		}); err != nil {
			t.Fatal(err)
		}
		h := CORS(origin+",https://other.example.invalid", MaxBodyLimit(mux))
		srv := httptest.NewTLSServer(h)
		t.Cleanup(srv.Close)
		return h, srv
	}
	_, disabled := open(false)
	handler, srv := open(true)
	plain := httptest.NewServer(handler)
	defer plain.Close()
	do := func(client *http.Client, base, method, path, str string, headers map[string][]string, want int) (*http.Response, []byte) {
		t.Helper()
		var body io.Reader
		if str != "" {
			body = strings.NewReader(str)
		}
		req, err := http.NewRequestWithContext(ctx, method, base+path, body)
		if err != nil {
			t.Fatal(err)
		}
		for name, vals := range headers {
			for _, value := range vals {
				req.Header.Add(name, value)
			}
		}
		resp, err := client.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		buf, err := io.ReadAll(io.LimitReader(resp.Body, 8192))
		if err != nil || resp.StatusCode != want {
			t.Fatalf("%s %s got HTTP %d, expected %d: %s (%v)", method, path, resp.StatusCode, want, buf, err)
		}
		return resp, buf
	}
	_, login := do(srv.Client(), srv.URL, "POST", "/admin/login", `{"loginId":"fixture-admin","password":"`+pass+`"}`,
		map[string][]string{"Content-Type": {"application/json"}}, 200)
	var issued struct {
		Token string `json:"token"`
	}
	if json.Unmarshal(login, &issued) != nil || issued.Token == "" {
		t.Fatal("actual standard admin login did not issue token")
	}
	customer, _, err := session.JWT.Issue("synthetic-customer", "wallet", "")
	if err != nil {
		t.Fatal(err)
	}
	hdr := func(tok string, origins ...string) map[string][]string {
		h := map[string][]string{"Origin": origins, "Content-Type": {"application/json"}}
		if tok != "" {
			h["Authorization"] = []string{"Bearer " + tok}
		}
		return h
	}
	const id = "11111111-1111-4111-8111-111111111111"
	w := func(sym, amt string) string {
		return `{"requestId":"` + id + `","symbol":"` + sym + `","amount":"` + amt + `"}`
	}
	testPath := StandardOrdinaryClearingTreasuryPath
	wantZero := func() {
		t.Helper()
		var cash, pools, receipts, custody int64
		e := owner.QueryRow(ctx, `SELECT
		 (SELECT available_raw FROM public.platform_treasury_balances WHERE asset='BI2XUSD'),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_close_pools_v1),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_treasury_first_transfers_v1),
		 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id='fixture-clearing-btc' AND market_type='FUTURES')`).
			Scan(&cash, &pools, &receipts, &custody)
		if e != nil || cash != 70_000_000 || pools != 0 || receipts != 0 || custody != 0 {
			t.Fatalf("a denied request had financial effects: %d/%d/%d/%d %v", cash, pools, receipts, custody, e)
		}
	}
	for _, method := range []string{"GET", "POST", "OPTIONS"} {
		resp, _ := do(disabled.Client(), disabled.URL, method, testPath, "", hdr(issued.Token, origin), 404)
		if resp.Header.Get("Access-Control-Allow-Origin") != "" || resp.Header.Get("Access-Control-Allow-Credentials") != "" {
			t.Fatal("disabled action leaked global CORS")
		}
	}
	preflight := map[string][]string{"Origin": {origin}, "Access-Control-Request-Method": {"POST"},
		"Access-Control-Request-Headers": {"authorization, content-type"}}
	resp, _ := do(srv.Client(), srv.URL, "OPTIONS", testPath, "", preflight, 204)
	if resp.Header.Get("Access-Control-Allow-Origin") != origin || resp.Header.Get("Access-Control-Allow-Credentials") != "" ||
		resp.Header.Get("Access-Control-Allow-Methods") != "GET, POST" {
		t.Fatalf("unexpected Treasury CORS headers: %v", resp.Header)
	}
	preflight["Origin"] = []string{"https://other.example.invalid"}
	resp, _ = do(srv.Client(), srv.URL, "OPTIONS", testPath, "", preflight, 403)
	if resp.Header.Get("Access-Control-Allow-Origin") != "" {
		t.Fatal("global browser allowlist was accepted by Treasury route")
	}
	for _, neg := range []struct {
		method, token, path, body string
		origins                   []string
		want                      int
	}{
		{"POST", "", testPath, w(symbol, "20.000001"), []string{origin}, 401},
		{"POST", customer, testPath, w(symbol, "20.000001"), []string{origin}, 403},
		{"POST", issued.Token, testPath, w(symbol, "20.000001"), []string{origin, origin}, 403},
		{"GET", issued.Token, testPath + "?symbol=BTC-BI2XUSD", "", []string{origin}, 400},
		{"POST", issued.Token, testPath, w("ETH-BI2XUSD", "20.000001"), []string{origin}, 400},
		{"POST", issued.Token, testPath, w(symbol, "25.000001"), []string{origin}, 409},
		{"POST", issued.Token, testPath, `{"requestId":"` + id + `","symbol":"BTC-BI2XUSD","amount":"1","amount":"2"}`, []string{origin}, 400},
	} {
		do(srv.Client(), srv.URL, neg.method, neg.path, neg.body, hdr(neg.token, neg.origins...), neg.want)
	}
	forged := hdr(issued.Token, origin)
	forged["X-Forwarded-Proto"] = []string{"https"}
	do(plain.Client(), plain.URL, "POST", testPath, w(symbol, "20.000001"), forged, 403)
	if _, err := owner.Exec(ctx, `UPDATE public.admin_profiles SET role='Admin' WHERE login_id='admin'`); err != nil {
		t.Fatal(err)
	}
	do(srv.Client(), srv.URL, "GET", testPath, "", hdr(issued.Token, origin), 403)
	do(srv.Client(), srv.URL, "POST", testPath, w(symbol, "20.000001"), hdr(issued.Token, origin), 403)
	if _, err := owner.Exec(ctx, `UPDATE public.admin_profiles SET role='Super Admin' WHERE login_id='admin'`); err != nil {
		t.Fatal(err)
	}
	wantZero()
	capability := func(isFresh, canRetry bool) {
		t.Helper()
		_, raw := do(srv.Client(), srv.URL, "GET", testPath, "", hdr(issued.Token, origin), 200)
		var cap standardTreasuryStatus
		if err := json.Unmarshal(raw, &cap); err != nil || cap.Currency != "BI2XUSD" ||
			cap.Available != isFresh || cap.RetryAvailable != canRetry || cap.Markets == nil || cap.RetryMarkets == nil ||
			(cap.Available && (len(cap.Markets) != 1 || cap.Markets[0].Symbol != symbol || cap.Markets[0].MaximumAmount != "25.000000")) ||
			(cap.RetryAvailable && (len(cap.RetryMarkets) != 1 || cap.RetryMarkets[0] != symbol)) ||
			(!cap.Available && len(cap.Markets) > 0) || (!cap.RetryAvailable && len(cap.RetryMarkets) > 0) ||
			strings.Contains(string(raw), "fixture-clearing") {
			t.Fatalf("unexpected/leaky Treasury capability %s: %v", raw, err)
		}
	}
	activate := func(on bool) {
		t.Helper()
		if _, err := owner.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_treasury_release_grants_v1 SET active=$1 WHERE symbol='BTC-BI2XUSD'`, on); err != nil {
			t.Fatal(err)
		}
	}
	capability(true, true)
	activate(false)
	capability(false, false)
	do(srv.Client(), srv.URL, "POST", testPath, w(symbol, "20.000001"), hdr(issued.Token, origin), 503)
	wantZero()
	activate(true)
	confirm := func(replayed bool) {
		t.Helper()
		_, raw := do(srv.Client(), srv.URL, "POST", testPath, w(symbol, "20.000001"), hdr(issued.Token, origin), 200)
		var reply struct {
			RequestID string `json:"requestId"`
			Symbol    string `json:"symbol"`
			Amount    string `json:"amount"`
			Status    string `json:"status"`
			Replayed  bool   `json:"replayed"`
		}
		if json.Unmarshal(raw, &reply) != nil || reply.RequestID != id || reply.Amount != "20.000001" ||
			reply.Symbol != symbol || reply.Status != "allocated" || reply.Replayed != replayed {
			t.Fatalf("incorrect Treasury receipt: %s", raw)
		}
	}
	confirm(false)
	capability(false, true)
	confirm(true)
	do(srv.Client(), srv.URL, "POST", testPath, w(symbol, "20.000000"), hdr(issued.Token, origin), 409)
	activate(false)
	capability(false, false)
	do(srv.Client(), srv.URL, "POST", testPath, w(symbol, "20.000001"), hdr(issued.Token, origin), 503)
	// Even a matching grant cannot turn on the route without the approved
	// capability projection's own least-privilege read being present.
	activate(true)
	if _, err := owner.Exec(ctx, `REVOKE SELECT ON bitdx_v2_authority.ordinary_treasury_capabilities_v1 FROM bitdx_futures_v2_treasury_caller`); err != nil {
		t.Fatal(err)
	}
	do(srv.Client(), srv.URL, "GET", testPath, "", hdr(issued.Token, origin), 503)
	do(srv.Client(), srv.URL, "POST", testPath, w(symbol, "20.000001"), hdr(issued.Token, origin), 503)
	var source, dest, lock, fee, count, active int64
	err = owner.QueryRow(ctx, `SELECT
	 (SELECT available_raw FROM public.platform_treasury_balances WHERE asset='BI2XUSD'),
	 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id='fixture-clearing-btc' AND market_type='FUTURES'),
	 (SELECT "BI2XUSD_locked" FROM public.user_balances WHERE user_id='fixture-clearing-btc' AND market_type='FUTURES'),
	 (SELECT credited_raw FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1 WHERE symbol='BTC-BI2XUSD'),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_treasury_first_transfers_v1),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_leases_v1 WHERE active)`).
		Scan(&source, &dest, &lock, &fee, &count, &active)
	if err != nil || source != 49_999_999 || dest != 20_000_001 || lock != dest || count != 1 || fee != 0 || active != 0 {
		t.Fatalf("wrong native ledger after HTTP proof: %d/%d/%d fee=%d receipts=%d active=%d (%v)", source, dest, lock, fee, count, active, err)
	}
	t.Log("native HTTPS admin login, scoped Treasury capability and exact HTTP replay conserved one 20.000001 BI2XUSD allocation")
}
