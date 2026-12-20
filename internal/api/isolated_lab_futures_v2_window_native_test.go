//go:build bitdx_isolated_lab

package api

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/db"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestFuturesV2WindowNativeAuthenticatedWalletRaceAndReopen(t *testing.T) {
	dsn := os.Getenv("DEX_FUTURES_V2_LAB_PG_URL")
	if dsn == "" {
		t.Skip("disposable Unix-socket PostgreSQL harness required")
	}
	ctx, stop := context.WithTimeout(context.Background(), 20*time.Second)
	defer stop()
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	must(err)
	must(repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig))
	probe, err := pgxpool.NewWithConfig(ctx, cfg)
	must(err)
	must(repo.ValidateFuturesV2LabPool(ctx, probe))
	probe.Close()
	pool, err := db.New(ctx, dsn)
	must(err)
	defer pool.Close()

	id := "window-http-" + strconv.FormatInt(time.Now().UnixNano(), 10)
	symbol, wid := "BTC-"+strings.ToUpper(id), id+"-scope"
	users := []string{id + "-debtor", id + "-payee", id + "-reserve"}
	exec := func(statement string, args ...any) {
		t.Helper()
		_, err := pool.Exec(ctx, statement, args...)
		must(err)
	}
	for _, a := range users {
		exec("INSERT INTO users(id,wallet_address,wallet_type) VALUES($1,$2,'test')", a, "fixture-"+a)
		exec(`INSERT INTO user_balances(user_id,market_type,"BI2XUSD") VALUES($1,'FUTURES',$2)`, a, 0)
	}
	store, err := repo.NewFuturesV2Store(ctx, pool, users)
	must(err)
	must(store.EnableWindowScope(ctx, symbol))
	must(store.OpenWindow(ctx, wid, symbol, 100, 109))
	policy, incident := id+"-policy", id+"-incident"
	exec(`INSERT INTO futures_v2_policies(policy_id,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,profit_enabled,maintenance_rate,symbol,max_leverage) VALUES($1,45000,45000,2000000,2000000,20000000,true,500000,$2,50)`, policy, symbol)
	exec(`INSERT INTO futures_v2_incidents(incident_id,symbol,debtor_user_id,beneficiary_user_id,loss_raw,cap_rate_raw,cap_enabled,policy_id,state,version) VALUES($1,$2,$3,$4,5000000,20000000,true,$5,'PENDING',1)`, incident, symbol, users[0], users[1], policy)
	lossClaim, source := id+"-loss", id+"-reserve-proof"
	attest := func(evidence, kind string, proof map[string]any) {
		t.Helper()
		b, err := json.Marshal(proof)
		must(err)
		exec("INSERT INTO futures_v2_evidence(evidence_id,kind,payload) VALUES($1,$2,$3)", evidence, kind, b)
	}
	attest(lossClaim, "historical-deficit", map[string]any{"incidentId": incident, "symbol": symbol, "debtor": users[0], "beneficiary": users[1], "side": "LONG", "executedFillId": id + "-closed-fill", "qtyRaw": 100_000_000, "priceRaw": int64(8_500_000_000), "entryNotionalRaw": 100_000_000, "riskRaw": 10_000_000, "windowId": wid, "sequence": 101, "committed": true})
	exec("INSERT INTO futures_v2_window_losses(window_id,incident_id,evidence_id,event_seq) VALUES($1,$2,$3,101)", wid, incident, lossClaim)
	must(store.SealWindow(ctx, wid))

	const secret = "test-only-wallet-window-native-loopback-credential"
	start := func(s *repo.FuturesV2Store) *httptest.Server {
		t.Helper()
		mux := http.NewServeMux()
		must(RegisterFuturesV2Wallet(mux, s, secret))
		return httptest.NewServer(mux)
	}
	s1 := start(store)
	defer s1.Close()
	type result struct {
		status int
		out    w.Receipt
		body   []byte
		err    error
	}
	call := func(s *httptest.Server, c w.Command, token string) result {
		var out result
		b, e := json.Marshal(c)
		if e != nil {
			out.err = e
			return out
		}
		req, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+FuturesV2WalletPath, bytes.NewReader(b))
		if e != nil {
			out.err = e
			return out
		}
		req.Header.Set("Content-Type", "application/json")
		if token != "" {
			req.Header.Set("X-Engine-Secret", token)
		}
		res, e := s.Client().Do(req)
		if e != nil {
			out.err = e
			return out
		}
		defer res.Body.Close()
		out.status = res.StatusCode
		out.body, out.err = io.ReadAll(io.LimitReader(res.Body, 2048))
		if out.err == nil && out.status == 200 {
			out.err = json.Unmarshal(out.body, &out.out)
		}
		return out
	}
	c := w.Command{Version: 2, Kind: "recover-window", EffectID: id + "-first", Symbol: symbol, WindowID: wid, ExpectedVersion: 2}
	if r := call(s1, c, ""); r.err != nil || r.status != 403 {
		t.Fatalf("unauthed: %+v", r)
	}
	if r := call(s1, c, secret); r.err != nil || r.status != 409 || !bytes.Contains(r.body, []byte(`"code":"unfunded"`)) {
		t.Fatalf("empty reserve: %+v %s", r, r.body)
	}
	stale := c
	stale.ExpectedVersion = 1
	if r := call(s1, stale, secret); r.err != nil || r.status != 409 || !bytes.Contains(r.body, []byte(`"code":"conflict"`)) {
		t.Fatalf("stale: %+v %s", r, r.body)
	}
	forged := c
	forged.RiskRaw = 1
	if r := call(s1, forged, secret); r.err != nil || r.status != 400 {
		t.Fatalf("caller amount: %+v", r)
	}
	var lost int64
	var state string
	must(pool.QueryRow(ctx, "SELECT loss_raw,state FROM futures_v2_incidents WHERE incident_id=$1", incident).Scan(&lost, &state))
	if lost != 5_000_000 || state != "PENDING" {
		t.Fatalf("unfunded loss changed: %d %s", lost, state)
	}

	attest(source, "window-funding", map[string]any{"windowId": wid, "symbol": symbol, "account": users[2], "kind": "treasury", "sourceRef": id + "-independent-reserve", "sequence": 110, "fundedRaw": 5_000_000, "treasuryAllocation": true, "postSealAllocation": true})
	tx, err := pool.Begin(ctx)
	must(err)
	defer tx.Rollback(ctx)
	_, err = tx.Exec(ctx, `UPDATE user_balances SET "BI2XUSD"=5000000,"BI2XUSD_locked"=5000000 WHERE user_id=$1 AND market_type='FUTURES'`, users[2])
	must(err)
	_, err = tx.Exec(ctx, `INSERT INTO futures_v2_window_funds(window_id,source_id,user_id,kind,event_seq,funded_raw,remaining_raw,post_seal) VALUES($1,$2,$3,'treasury',110,5000000,5000000,true)`, wid, source, users[2])
	must(err)
	must(tx.Commit(ctx))

	// Separate service instance and PG pool race two valid effect IDs.
	p2, err := pgxpool.NewWithConfig(ctx, cfg.Copy())
	must(err)
	defer p2.Close()
	store2, err := repo.NewFuturesV2Store(ctx, p2, users)
	must(err)
	s2 := start(store2)
	defer s2.Close()
	c2 := c
	c2.EffectID = id + "-second"
	type attempted struct {
		cmd    w.Command
		result result
	}
	results := make(chan attempted, 2)
	begin := make(chan struct{})
	go func() { <-begin; results <- attempted{c, call(s1, c, secret)} }()
	go func() { <-begin; results <- attempted{c2, call(s2, c2, secret)} }()
	close(begin)
	win, single, conflicts := c, 0, 0
	for i := 0; i < 2; i++ {
		a := <-results
		r := a.result
		must(r.err)
		switch r.status {
		case 200:
			single++
			win = a.cmd
			if r.out.Replayed || r.out.Version != 3 || r.out.Symbol != symbol || r.out.WindowID != wid || r.out.TreasuryRaw != 5_000_000 || r.out.RecoveredProfitRaw != 0 {
				t.Fatalf("winner: %+v", r.out)
			}
		case 409:
			conflicts++
		default:
			t.Fatalf("unexpected concurrent status %d %s", r.status, r.body)
		}
	}
	if single != 1 || conflicts != 1 {
		t.Fatalf("wanted single financial posting, got %d successes and %d conflicts", single, conflicts)
	}
	s1.Close()
	s2.Close()
	p2.Close()

	// Reopen fresh wallet service+pool (not a database/process crash).
	p3, err := pgxpool.NewWithConfig(ctx, cfg.Copy())
	must(err)
	defer p3.Close()
	store3, err := repo.NewFuturesV2Store(ctx, p3, users)
	must(err)
	s3 := start(store3)
	defer s3.Close()
	if r := call(s3, win, secret); r.err != nil || r.status != 200 || !r.out.Replayed || r.out.TreasuryRaw != 5_000_000 || r.out.WindowID != wid {
		t.Fatalf("reopened retry: %+v", r)
	}
	win.Symbol = "ETH-" + strings.ToUpper(id)
	if r := call(s3, win, secret); r.err != nil || r.status != 409 {
		t.Fatalf("mutated replay: %+v", r)
	}
	var taken, moved, receipts, events int64
	must(pool.QueryRow(ctx, `SELECT
 (SELECT "BI2XUSD"::bigint FROM user_balances WHERE user_id=$1 AND market_type='FUTURES'),
 (SELECT "BI2XUSD"::bigint FROM user_balances WHERE user_id=$2 AND market_type='FUTURES'),
 (SELECT count(*) FROM futures_v2_receipts WHERE effect_id IN ($3,$4)),
 (SELECT count(*) FROM futures_v2_cash_audit WHERE effect_id IN ($3,$4))`, users[2], users[1], c.EffectID, c2.EffectID).Scan(&taken, &moved, &receipts, &events))
	if taken != 0 || moved != 5_000_000 || receipts != 1 || events != 2 {
		t.Fatalf("cash/receipt exactly once: reserve=%d payee=%d receipts=%d audit=%d", taken, moved, receipts, events)
	}
}
