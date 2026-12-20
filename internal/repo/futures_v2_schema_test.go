//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/db"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestFuturesV2LabGuardDeniesOtherDatabases(t *testing.T) {
	for _, raw := range []string{
		"postgres://bitdx_lab_owner@127.0.0.1:5432/bitdx_wallet_v2_test?sslmode=disable",
		"host=/tmp port=5432 user=bitdx_lab_owner dbname=bitdx_wallet_v2_test sslmode=disable",
		"host=/tmp/bitdx-wallet-v2-EXPECTEDMISSING port=5432 user=bitdx_lab_owner dbname=bitdx_wallet_v2_test sslmode=disable",
		"host=/tmp/bitdx-wallet-v2-foo port=5432 user=postgres dbname=dexdb sslmode=disable",
	} {
		c, e := pgx.ParseConfig(raw)
		if e != nil {
			t.Fatal(e)
		}
		if e = ValidateFuturesV2LabDBConfig(c); e == nil {
			t.Fatalf("unexpected allowed PostgreSQL connection for %s", raw)
		}
	}
}

func TestFuturesV2NativeSchemaProtectsRealWalletCustody(t *testing.T) {
	dsn := os.Getenv("DEX_FUTURES_V2_LAB_PG_URL")
	if dsn == "" {
		t.Skip("needs disposable owner-only Unix PostgreSQL (DEX_FUTURES_V2_LAB_PG_URL)")
	}
	cfg, err := pgx.ParseConfig(dsn)
	if err != nil {
		t.Fatal("invalid fixture connection")
	}
	if err = ValidateFuturesV2LabDBConfig(cfg); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	probe, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	err = ValidateFuturesV2LabPool(ctx, probe)
	probe.Close()
	if err != nil {
		t.Fatal(err)
	}
	p, err := db.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	for i := 0; i < 2; i++ {
		if err = InstallFuturesV2LabSchema(ctx, p); err != nil {
			t.Fatal(err)
		}
	}

	id := uniqueFillKey("v2-schema")
	owner, other := id+"-owner", id+"-other"
	for _, u := range []string{owner, other} {
		if _, e := p.Exec(ctx, `INSERT INTO users(id,wallet_address,wallet_type) VALUES($1,$2,'test')`, u, "fixture-"+u); e != nil {
			t.Fatal(e)
		}
	}
	l := NewLedgerRepo(p)
	for _, u := range []string{owner, other} {
		if e := l.CreditBalanceMarketIdempotent(ctx, u, "FUTURES", "BI2XUSD", "100", ""); e != nil {
			t.Fatal(e)
		}
	}
	policy, order, evidence, effect, proof := id+"-policy", id+"-order", id+"-evidence", id+"-effect", id+"-proof"
	if _, e := p.Exec(ctx, `INSERT INTO public.futures_v2_policies VALUES($1,1,2,2000000,2000000,20000000,true,500000,'BTC-BI2XUSD',50,NULL)`, policy); e != nil {
		t.Fatal(e)
	}
	tx, e := p.Begin(ctx)
	if e != nil {
		t.Fatal(e)
	}
	defer tx.Rollback(ctx)
	// Both rows may change independently in a transaction; the native
	// guard checks the final protected amount, not the order of operations.
	if _, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_orders VALUES($1,$2,'BTC-BI2XUSD','LONG',1,60,20,5,100,100,100,10,$3,'OPEN')`, order, owner, policy); e != nil {
		t.Fatal(e)
	}
	if _, e = tx.Exec(ctx, `UPDATE public.user_balances SET "BI2XUSD_locked"=90 WHERE user_id=$1 AND market_type='FUTURES'`, owner); e != nil {
		t.Fatal(e)
	}
	if e = tx.Commit(ctx); e != nil {
		t.Fatal(e)
	}

	// Standard ledger can still release unrelated funds but cannot eat the
	// V2-owned floor on a wallet with both kinds of reservations.
	if e = l.UnlockBalanceMarketIdempotent(ctx, owner, "FUTURES", "BI2XUSD", "5", id+"-legacy"); e != nil {
		t.Fatal(e)
	}
	if e = l.UnlockBalanceMarketIdempotent(ctx, owner, "FUTURES", "BI2XUSD", "1", id+"-protected"); e == nil {
		t.Fatal("standard unlock consumed V2-owned funds")
	}
	var pgerr *pgconn.PgError
	if !errors.As(e, &pgerr) || pgerr.Code != "23514" {
		t.Fatalf("unexpected protected legacy failure: %v", e)
	}
	amount, locked := fillBalances(t, p, owner)
	if amount != "100" || locked != "85" {
		t.Fatalf("unexpected actual owner wallet %s %s", amount, locked)
	}

	// Aggregate funds on a different wallet do not back somebody else's lot.
	_, err = p.Exec(ctx, `INSERT INTO public.futures_v2_lots VALUES($1,$2,'BTC-BI2XUSD','LONG',1,3,1,100,100,$3)`, id+"-lot", other, policy)
	if !errors.As(err, &pgerr) || pgerr.Code != "23514" {
		t.Fatalf("unbacked lot not rejected: %v", err)
	}

	if _, e = p.Exec(ctx, `INSERT INTO public.futures_v2_evidence VALUES($1,'synthetic','{}')`, evidence); e != nil {
		t.Fatal(e)
	}
	if _, e = p.Exec(ctx, `UPDATE public.futures_v2_evidence SET payload='{"changing":true}' WHERE evidence_id=$1`, evidence); !errors.As(e, &pgerr) || pgerr.Code != "23514" {
		t.Fatalf("rewritten evidence not rejected: %v", e)
	}
	for _, kind := range []string{"funding", "historical-deficit"} {
		field := "sourceRef"
		if kind == "historical-deficit" {
			field = "executedFillId"
		}
		if _, e = p.Exec(ctx, `INSERT INTO public.futures_v2_evidence VALUES($1,$2,'{}')`, id+"-invalid-"+kind, kind); !errors.As(e, &pgerr) || pgerr.Code != "23514" {
			t.Fatalf("missing %s accepted: %v", field, e)
		}
		if _, e = p.Exec(ctx, `INSERT INTO public.futures_v2_evidence VALUES($1,$2,jsonb_build_object($3::text,$4::text))`, id+"-original-"+kind, kind, field, id+"-same-proof"); e != nil {
			t.Fatal(e)
		}
		if _, e = p.Exec(ctx, `INSERT INTO public.futures_v2_evidence VALUES($1,$2,jsonb_build_object($3::text,$4::text))`, id+"-duplicate-"+kind, kind, field, id+"-same-proof"); !errors.As(e, &pgerr) || pgerr.Code != "23505" {
			t.Fatalf("duplicate %s from distinct registry row accepted: %v", field, e)
		}
	}

	tx, e = p.Begin(ctx)
	if e != nil {
		t.Fatal(e)
	}
	defer tx.Rollback(ctx)
	if _, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_executions VALUES($1,$2,'BTC-BI2XUSD')`, proof, effect); e != nil {
		t.Fatal(e)
	}
	if _, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_cash_audit VALUES($1,0,$2,0,0,'verified fixture',$3)`, effect, owner, proof); e != nil {
		t.Fatal(e)
	}

	if _, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_receipts VALUES($1,$2,'{}')`, effect, make([]byte, 32)); e != nil {
		t.Fatal(e)
	}
	if e = tx.Commit(ctx); e != nil {
		t.Fatal(e)
	}
	if _, e = p.Exec(ctx, `INSERT INTO public.futures_v2_executions VALUES($1,$2,'BTC-BI2XUSD')`, proof, effect); !errors.As(e, &pgerr) || pgerr.Code != "23505" {
		t.Fatalf("proof consumed twice: %v", e)
	}
	if _, e = p.Exec(ctx, `UPDATE public.futures_v2_receipts SET receipt='{"changing":true}' WHERE effect_id=$1`, effect); !errors.As(e, &pgerr) || pgerr.Code != "23514" {
		t.Fatalf("rewritten receipt not rejected: %v", e)
	}
	for _, mutation := range []string{
		`UPDATE public.futures_v2_cash_audit SET total_delta_raw=1 WHERE effect_id=$1`,
		`DELETE FROM public.futures_v2_cash_audit WHERE effect_id=$1`,
	} {
		if _, e = p.Exec(ctx, mutation, effect); !errors.As(e, &pgerr) || pgerr.Code != "23514" {
			t.Fatalf("cash audit unexpectedly mutable: %v", e)
		}
	}
	tx, e = p.Begin(ctx)
	if e != nil {
		t.Fatal(e)
	}
	defer tx.Rollback(ctx)
	orphan := effect + "-orphan"
	if _, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_cash_audit VALUES($1,0,$2,1,0,'fixture orphan','')`, orphan, owner); e != nil {
		t.Fatal(e)
	}
	if _, e = tx.Exec(ctx, `UPDATE public.user_balances SET "BI2XUSD"="BI2XUSD"+1 WHERE user_id=$1 AND market_type='FUTURES'`, owner); e != nil {
		t.Fatal(e)
	}
	if e = tx.Commit(ctx); !errors.As(e, &pgerr) || pgerr.Code != "23503" {
		t.Fatalf("orphan audit unexpectedly committed: %v", e)
	}
	amount, locked = fillBalances(t, p, owner)
	var auditCount int
	if e = p.QueryRow(ctx, `SELECT count(*) FROM public.futures_v2_cash_audit WHERE effect_id=$1`, orphan).Scan(&auditCount); e != nil {
		t.Fatal(e)
	}
	if auditCount != 0 || amount != "100" || locked != "85" {
		t.Fatalf("missing receipt did not roll back audit and standard wallet together")
	}

	incident, funding := id+"-incident", id+"-funding"
	if _, e = p.Exec(ctx, `INSERT INTO public.futures_v2_incidents VALUES($1,'BTC-BI2XUSD',$2,$3,20,20000000,true,$4,'PENDING',1)`, incident, owner, other, policy); e != nil {
		t.Fatal(e)
	}
	// Snapshotted cap/owner/loss cannot be changed even as it finalizes.
	if _, e = p.Exec(ctx, `UPDATE public.futures_v2_incidents SET cap_rate_raw=30000000,state='APPLIED',version=2 WHERE incident_id=$1`, incident); !errors.As(e, &pgerr) || pgerr.Code != "23514" {
		t.Fatalf("changed incident snapshot not rejected: %v", e)
	}
	tx, e = p.Begin(ctx)
	if e != nil {
		t.Fatal(e)
	}
	defer tx.Rollback(ctx)
	if _, e = tx.Exec(ctx, `UPDATE public.user_balances SET "BI2XUSD_locked"=5 WHERE user_id=$1 AND market_type='FUTURES'`, other); e != nil {
		t.Fatal(e)
	}
	if _, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_funding VALUES($1,$2,$3,'profit',5,1,1)`, funding, incident, other); e != nil {
		t.Fatal(e)
	}
	if e = tx.Commit(ctx); e != nil {
		t.Fatal(e)
	}
	for _, mut := range []string{
		`UPDATE public.futures_v2_funding SET remaining_raw=6,version=2 WHERE source_id=$1`,
		`UPDATE public.futures_v2_funding SET kind='treasury',remaining_raw=4,version=2 WHERE source_id=$1`,
		`DELETE FROM public.futures_v2_funding WHERE source_id=$1`,
	} {
		if _, e = p.Exec(ctx, mut, funding); !errors.As(e, &pgerr) || pgerr.Code != "23514" {
			t.Fatalf("rewritten funding ownership not rejected: %v", e)
		}
	}

}
