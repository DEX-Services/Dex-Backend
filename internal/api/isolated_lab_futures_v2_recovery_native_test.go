//go:build bitdx_isolated_lab

package api

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/db"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

type v2RecoveryAssert struct{}

func (v2RecoveryAssert) NoError(t *testing.T, err error, context ...any) {
	t.Helper()
	if err != nil {
		t.Fatalf("%v: %v", context, err)
	}
}
func (v2RecoveryAssert) Equal(t *testing.T, want, got any, context ...any) {
	t.Helper()
	if !reflect.DeepEqual(want, got) {
		t.Fatalf("%v: got %#v, want %#v", context, got, want)
	}
}
func (v2RecoveryAssert) Zero(t *testing.T, got int64) {
	t.Helper()
	if got != 0 {
		t.Fatalf("got %d, want 0", got)
	}
}
func (v2RecoveryAssert) JSONEq(t *testing.T, want, got string) {
	t.Helper()
	var a, b any
	if json.Unmarshal([]byte(want), &a) != nil || json.Unmarshal([]byte(got), &b) != nil || !reflect.DeepEqual(a, b) {
		t.Fatalf("got %s, want %s", got, want)
	}
}

func TestFuturesV2NativeHTTPRecoveryWalletCustody(t *testing.T) {
	dsn := os.Getenv("DEX_FUTURES_V2_LAB_PG_URL")
	if dsn == "" {
		t.Skip("explicit disposable Unix PostgreSQL only")
	}
	cfg, e := pgxpool.ParseConfig(dsn)
	if e != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil {
		t.Fatal("disposable PostgreSQL configuration required")
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	probe, e := pgxpool.NewWithConfig(ctx, cfg)
	(v2RecoveryAssert{}).NoError(t, e, "cannot open disposable verification connection")
	e = repo.ValidateFuturesV2LabPool(ctx, probe)
	probe.Close()
	if e != nil {
		t.Fatal("disposable PostgreSQL identity check failed")
	}
	pool, e := db.New(ctx, dsn)
	(v2RecoveryAssert{}).NoError(t, e, "standard synthetic wallet schema")
	defer pool.Close()

	const unit int64 = 1_000_000
	const symbol = "BI2X-BI2XUSD"
	for _, tc := range []struct {
		name     string
		treasury int64
	}{
		{"funded", 8 * unit}, {"unfunded-no-treasury", 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			stem := fmt.Sprintf("v2http-recovery-%d", time.Now().UnixNano())
			key := func(s string) string { return stem + "-" + s }
			debtor, beneficiary, donor, treasury := key("debtor"), key("beneficiary"), key("donor"), key("treasury")
			incident, policy, evidence, effect := key("incident"), key("policy"), key("historical"), key("effect")
			store, e := repo.NewFuturesV2Store(ctx, pool, []string{debtor, beneficiary, donor, treasury})
			(v2RecoveryAssert{}).NoError(t, e)
			mux := http.NewServeMux()
			(v2RecoveryAssert{}).NoError(t, RegisterFuturesV2Wallet(mux, store, v2TestToken))
			srv := httptest.NewServer(mux)
			defer srv.Close()
			tx, e := pool.Begin(ctx)
			(v2RecoveryAssert{}).NoError(t, e)
			defer tx.Rollback(ctx)
			ex := func(sql string, args ...any) {
				t.Helper()
				_, e := tx.Exec(ctx, sql, args...)
				(v2RecoveryAssert{}).NoError(t, e)
			}
			for _, x := range []struct {
				user          string
				total, locked int64
			}{
				{debtor, 48 * unit, 48 * unit}, {beneficiary, 0, 0}, {donor, 60 * unit, 60 * unit}, {treasury, tc.treasury, tc.treasury},
			} {
				ex("INSERT INTO users(id,wallet_address,wallet_type) VALUES($1,$2,'test')", x.user, "fixture-"+x.user)
				ex(`INSERT INTO user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES($1,'FUTURES',$2,$3)`, x.user, x.total, x.locked)
			}
			ex("INSERT INTO futures_v2_policies VALUES ($1,45000,45000,2000000,2000000,20000000,true,500000,'BI2X-BI2XUSD',50,NULL)", policy)
			// A different still-open synthetic lot of the same debtor stays protected.
			ex(`INSERT INTO futures_v2_lots VALUES($1,$2,$3,'LONG',1,$4,$5,400000000,400000000,$6)`, key("protected-lot"), debtor, symbol, 40*unit, 8*unit, policy)
			ex(`INSERT INTO futures_v2_incidents VALUES($1,$2,$3,$4,$5,20000000,true,$6,'PENDING',1)`, incident, symbol, debtor, beneficiary, 20*unit, policy)
			attestation := func(id, kind string, v map[string]any) {
				t.Helper()
				b, e := json.Marshal(v)
				(v2RecoveryAssert{}).NoError(t, e)
				ex("INSERT INTO futures_v2_evidence VALUES($1,$2,$3::jsonb)", id, kind, string(b))
			}
			archived := map[string]any{"incidentId": incident, "symbol": symbol, "debtor": debtor, "beneficiary": beneficiary, "side": "LONG", "executedFillId": key("archived-fill"), "qtyRaw": int64(400_000_000), "priceRaw": int64(8_500_000_000), "entryNotionalRaw": 400 * unit, "riskRaw": 40 * unit, "committed": true}
			attestation(evidence, "historical-deficit", archived)
			fund := func(user, kind string, amount, rank int64) {
				id := key(kind)
				attestation(id, "funding", map[string]any{"incidentId": incident, "symbol": symbol, "account": user, "kind": kind,
					"sourceRef": key("proof-" + kind), "fundedRaw": amount, "pendingPositiveRealized": kind == "profit", "notYetCredited": kind == "profit",
					"independentlyExecuted": kind == "profit", "treasuryAllocation": kind == "treasury"})
				ex("INSERT INTO futures_v2_funding VALUES($1,$2,$3,$4,$5,1,$6)", id, incident, user, kind, amount, rank)
			}
			fund(donor, "profit", 60*unit, 90)
			// Despite its rank being earlier, treasury must be charged after profit.
			if tc.treasury > 0 {
				fund(treasury, "treasury", tc.treasury, 1)
			}
			(v2RecoveryAssert{}).NoError(t, tx.Commit(ctx))

			post := func(c w.Command, want int, secret string) (w.Receipt, []byte) {
				t.Helper()
				b, e := json.Marshal(c)
				(v2RecoveryAssert{}).NoError(t, e)
				req, e := http.NewRequestWithContext(ctx, http.MethodPost, srv.URL+FuturesV2WalletPath, bytes.NewReader(b))
				(v2RecoveryAssert{}).NoError(t, e)
				req.Header.Set("Content-Type", "application/json")
				if secret != "" {
					req.Header.Set("X-Engine-Secret", secret)
				}
				resp, e := srv.Client().Do(req)
				(v2RecoveryAssert{}).NoError(t, e)
				defer resp.Body.Close()
				var raw json.RawMessage
				(v2RecoveryAssert{}).NoError(t, json.NewDecoder(resp.Body).Decode(&raw))
				(v2RecoveryAssert{}).Equal(t, want, resp.StatusCode, "unexpected wallet status: %s", raw)
				var receipt w.Receipt
				if want == 200 {
					(v2RecoveryAssert{}).NoError(t, json.Unmarshal(raw, &receipt))
				}
				return receipt, raw
			}
			c := w.Command{Version: 2, Kind: "recover", EffectID: effect, Symbol: symbol, EvidenceID: evidence, IncidentID: incident, ExpectedVersion: 1}
			post(c, 403, "")
			wrong := c
			wrong.IncidentID = key("different-incident")
			post(wrong, 409, v2TestToken)
			if tc.treasury == 0 {
				for i := 0; i < 2; i++ {
					_, raw := post(c, 409, v2TestToken)
					(v2RecoveryAssert{}).JSONEq(t, `{"code":"unfunded"}`, string(raw))
				}
			} else {
				first, _ := post(c, 200, v2TestToken)
				(v2RecoveryAssert{}).Equal(t, w.Receipt{EffectID: effect, Kind: "recover", Symbol: symbol, EvidenceID: evidence, IncidentID: incident, Version: 2, Status: "applied", RecoveredProfitRaw: 12 * unit, TreasuryRaw: 8 * unit}, first)
				replay, _ := post(c, 200, v2TestToken)
				first.Replayed = true
				(v2RecoveryAssert{}).Equal(t, first, replay)
				// Changed CAS payload may not claim that idempotent receipt.
				changed := c
				changed.ExpectedVersion = 2
				post(changed, 409, v2TestToken)
			}

			wallet := func(user string, total, held int64) {
				t.Helper()
				var got, locked int64
				(v2RecoveryAssert{}).NoError(t, pool.QueryRow(ctx, `SELECT "BI2XUSD"::bigint,"BI2XUSD_locked"::bigint FROM user_balances WHERE user_id=$1 AND market_type='FUTURES'`, user).Scan(&got, &locked))
				(v2RecoveryAssert{}).Equal(t, total, got)
				(v2RecoveryAssert{}).Equal(t, held, locked)
			}
			wallet(debtor, 48*unit, 48*unit)
			wallet(treasury, 0, 0)
			var state string
			var n, claims, version, loss, held, sourceVersion int64
			(v2RecoveryAssert{}).NoError(t, pool.QueryRow(ctx, "SELECT state,version,loss_raw FROM futures_v2_incidents WHERE incident_id=$1", incident).Scan(&state, &version, &loss))
			(v2RecoveryAssert{}).Equal(t, 20*unit, loss)
			(v2RecoveryAssert{}).NoError(t, pool.QueryRow(ctx, "SELECT count(*) FROM futures_v2_receipts WHERE effect_id=$1", effect).Scan(&n))
			(v2RecoveryAssert{}).NoError(t, pool.QueryRow(ctx, "SELECT count(*) FROM futures_v2_executions WHERE effect_id=$1", effect).Scan(&claims))
			(v2RecoveryAssert{}).NoError(t, pool.QueryRow(ctx, "SELECT remaining_raw,version FROM futures_v2_funding WHERE source_id=$1", key("profit")).Scan(&held, &sourceVersion))
			var proof string
			(v2RecoveryAssert{}).NoError(t, pool.QueryRow(ctx, "SELECT payload->>'executedFillId' FROM futures_v2_evidence WHERE evidence_id=$1", evidence).Scan(&proof))
			(v2RecoveryAssert{}).Equal(t, archived["executedFillId"], proof)
			if tc.treasury == 0 {
				(v2RecoveryAssert{}).Equal(t, "PENDING", state)
				(v2RecoveryAssert{}).Equal(t, int64(1), version)
				(v2RecoveryAssert{}).Zero(t, n)
				(v2RecoveryAssert{}).Zero(t, claims)
				(v2RecoveryAssert{}).Equal(t, 60*unit, held)
				(v2RecoveryAssert{}).Equal(t, int64(1), sourceVersion)
				wallet(beneficiary, 0, 0)
				wallet(donor, 60*unit, 60*unit)
				// The response deliberately hides the shortfall. Independently verify
				// that applied cap + backing leave exactly 8 with no transfer.
				(v2RecoveryAssert{}).Equal(t, 8*unit, loss-held*20/100)
			} else {
				(v2RecoveryAssert{}).Equal(t, "APPLIED", state)
				(v2RecoveryAssert{}).Equal(t, int64(2), version)
				(v2RecoveryAssert{}).Equal(t, int64(1), n)
				(v2RecoveryAssert{}).Equal(t, int64(3), claims)
				(v2RecoveryAssert{}).Zero(t, held)
				(v2RecoveryAssert{}).Equal(t, int64(2), sourceVersion)
				wallet(beneficiary, 20*unit, 0)
				wallet(donor, 48*unit, 0)
			}
		})
	}
}
