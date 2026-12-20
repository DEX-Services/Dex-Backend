//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

func releaseLegacySource(t *testing.T, f *v2Fixture) {
	t.Helper()
	for _, file := range []string{"statestore/store.go", "settlejournal/journal.go", "clientorder/postgres.go"} {
		raw, e := os.ReadFile(filepath.Join("..", "..", "..", "matching-engine", "internal", file))
		f2Assert.NoError(t, e)
		_, s, found := strings.Cut(string(raw), "const Schema = `")
		if !found {
			t.Fatalf("legacy native schema unavailable in %s", file)
		}
		ddl, _, found := strings.Cut(s, "`")
		if !found {
			t.Fatal("invalid legacy schema fixture")
		}
		_, e = f.p.Exec(f.ctx, ddl, pgx.QueryExecModeSimpleProtocol)
		f2Assert.NoError(t, e)
	}
	_, e := f.p.Exec(f.ctx, `INSERT INTO engine_state_meta(id,generation,last_flush_at) VALUES(1,7,now())
    ON CONFLICT (id) DO UPDATE SET generation=7,last_flush_at=now()`)
	f2Assert.NoError(t, e)
	f2Assert.NoError(t, InstallFuturesV2ReleaseRehearsal(f.ctx, f.p))
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
}
func releasePlan(f *v2Fixture, accounts []string, id string, epoch int64) FuturesV2ReleasePlan {
	return FuturesV2ReleasePlan{Enabled: true, ManifestID: f.id + id, Symbol: v2TestSymbol, PolicyID: f.policy, Mode: "ISOLATED_LIMIT",
		Operator: "synthetic-operator", ApprovalRef: "synthetic-approval", LegacyGeneration: 7, PolicyEpoch: epoch,
		ExpiresAt: time.Now().Add(time.Minute), Accounts: accounts}
}
func releaseAdmit(f *v2Fixture, user, symbol, policy string) error {
	tx, e := f.p.Begin(f.ctx)
	if e != nil {
		return e
	}
	defer tx.Rollback(f.ctx)
	return RequireFuturesV2ReleaseAdmission(f.ctx, tx, user, symbol, policy)
}
func releaseReplayProof(ctx context.Context, tx pgx.Tx, manifest string) error {
	// Fixture lease/fence acknowledgment only; not a production matcher verifier.
	var state string
	if e := tx.QueryRow(ctx, `SELECT state FROM futures_v2_release_manifest WHERE id=$1`, manifest).Scan(&state); e != nil {
		return e
	}
	if state != "DRAINING" {
		return errors.New("synthetic matcher has not handed off")
	}
	return nil
}
func TestFuturesV2ReleaseNativeGrandfathersAndGuardsDrain(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD})
	releaseLegacySource(t, f)
	u := f.users
	f2Assert.ErrorIs(t, releaseAdmit(f, u[0], v2TestSymbol, f.policy), ErrFuturesV2ReleaseOff)
	_, e := f.p.Exec(f.ctx, `INSERT INTO engine_state_orders VALUES($1,'BTC-BI2XUSD','FUTURES',$2,true,'{"reduceOnly":true}',1)`, f.id+"-old-order", u[1])
	f2Assert.NoError(t, e)
	_, e = f.p.Exec(f.ctx, `INSERT INTO engine_state_positions VALUES($1,false,jsonb_build_object('AccountID',$2::text,'Symbol','BTC-BI2XUSD'),1)`, f.id+"-old-position", u[2])
	f2Assert.NoError(t, e)
	_, e = f.p.Exec(f.ctx, `INSERT INTO settlement_journal(effect_id,account_ids,fingerprint,payload,state) VALUES($1,ARRAY[$2::text],'fixture','{}','blocked')`, f.id+"-uncertain", u[3])
	f2Assert.NoError(t, e)
	_, e = f.p.Exec(f.ctx, `INSERT INTO client_order_reservations(account_id,client_order_id,fingerprint,state) VALUES($1,$2,'fixture','pending')`, u[4], f.id+"-flight")
	f2Assert.NoError(t, e)
	f2Assert.NoError(t, NewLedgerRepo(f.p).LockBalanceMarketIdempotent(f.ctx, u[5], "FUTURES", "BI2XUSD", "2000000", f.id+"-forgotten-lock"))
	p := releasePlan(f, u, "-manifest", 1)
	off := p
	off.Enabled = false
	_, e = ActivateFuturesV2ReleaseRehearsal(f.ctx, f.p, off)
	f2Assert.ErrorIs(t, e, ErrFuturesV2ReleaseOff)
	bad := p
	bad.LegacyGeneration = 8
	_, e = ActivateFuturesV2ReleaseRehearsal(f.ctx, f.p, bad)
	f2Assert.ErrorIs(t, e, ErrFuturesV2ReleaseOff)
	out, e := ActivateFuturesV2ReleaseRehearsal(f.ctx, f.p, p)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, []string{u[0]}, out.Eligible)
	f2Assert.True(t, slices.Equal(u[1:], out.Grandfathered))
	for _, a := range u[1:] {
		f2Assert.ErrorIs(t, releaseAdmit(f, a, v2TestSymbol, f.policy), ErrFuturesV2ReleaseOff)
	}
	f2Assert.NoError(t, releaseAdmit(f, u[0], v2TestSymbol, f.policy))
	f2Assert.ErrorIs(t, releaseAdmit(f, u[0], "OTHER-BI2XUSD", f.policy), ErrFuturesV2ReleaseOff)
	var reduceOnly bool
	e = f.p.QueryRow(f.ctx, `SELECT (order_json->>'reduceOnly')::boolean FROM engine_state_orders WHERE order_id=$1`, f.id+"-old-order").Scan(&reduceOnly)
	f2Assert.NoError(t, e)
	f2Assert.True(t, reduceOnly)
	f.balance(u[5], 100*rawUSD, 2*rawUSD)
	// Manifest does not defeat a still-active legacy writer.
	writer, e := f.p.Begin(f.ctx)
	f2Assert.NoError(t, e)
	_, e = writer.Exec(f.ctx, `LOCK TABLE engine_state_orders IN ROW EXCLUSIVE MODE`)
	f2Assert.NoError(t, e)
	f2Assert.Error(t, releaseAdmit(f, u[0], v2TestSymbol, f.policy))
	f2Assert.NoError(t, writer.Rollback(f.ctx))
	f2Assert.NoError(t, releaseAdmit(f, u[0], v2TestSymbol, f.policy))
	c := f.reserve(0, "drain-hold", "LONG", 4)
	c.TimeInForce = "GTC"
	f.commandOK(c)
	f2Assert.NoError(t, AdvanceFuturesV2ReleaseRehearsal(f.ctx, f.p, p.ManifestID, 1, p.Operator, "stop new reservations", false, nil))
	f2Assert.ErrorIs(t, releaseAdmit(f, u[0], v2TestSymbol, f.policy), ErrFuturesV2ReleaseOff)
	e = AdvanceFuturesV2ReleaseRehearsal(f.ctx, f.p, p.ManifestID, 2, p.Operator, "not empty", true, releaseReplayProof)
	f2Assert.ErrorIs(t, e, ErrFuturesV2DrainIncomplete)
	cancel := f.command("cancel", "release-drained")
	cancel.OrderID = c.OrderID
	cancel.UserID = u[0]
	cancel.ExpectedVersion = 1
	f.commandOK(cancel)
	e = AdvanceFuturesV2ReleaseRehearsal(f.ctx, f.p, p.ManifestID, 2, p.Operator, "must verify matcher", true, nil)
	f2Assert.ErrorIs(t, e, ErrFuturesV2DrainIncomplete)
	f2Assert.NoError(t, AdvanceFuturesV2ReleaseRehearsal(f.ctx, f.p, p.ManifestID, 2, p.Operator, "reconciled fixture", true, releaseReplayProof))
	f2Assert.True(t, f.commandOK(c).Replayed)
	f2Assert.True(t, f.commandOK(cancel).Replayed)
	f2Assert.ErrorIs(t, releaseAdmit(f, u[0], v2TestSymbol, f.policy), ErrFuturesV2ReleaseOff)
	old := releasePlan(f, []string{u[0]}, "-old-epoch", 1)
	_, e = ActivateFuturesV2ReleaseRehearsal(f.ctx, f.p, old)
	f2Assert.ErrorIs(t, e, ErrFuturesV2ReleaseOff)
	fresh := releasePlan(f, []string{u[0]}, "-new-epoch", 2)
	rotated := f.policy + "-next"
	_, e = f.p.Exec(f.ctx, `INSERT INTO futures_v2_policies
      (policy_id,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,profit_enabled,maintenance_rate,symbol,max_leverage)
      SELECT $2,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,profit_enabled,maintenance_rate,symbol,max_leverage
      FROM futures_v2_policies WHERE policy_id=$1`, f.policy, rotated)
	f2Assert.NoError(t, e)
	fresh.PolicyID = rotated
	fresh.ExpiresAt = time.Now().Add(1300 * time.Millisecond)
	_, e = ActivateFuturesV2ReleaseRehearsal(f.ctx, f.p, fresh)
	f2Assert.NoError(t, e)
	f2Assert.ErrorIs(t, releaseAdmit(f, u[0], v2TestSymbol, f.policy), ErrFuturesV2ReleaseOff)
	f2Assert.NoError(t, releaseAdmit(f, u[0], v2TestSymbol, rotated))
	<-time.After(time.Until(fresh.ExpiresAt) + 30*time.Millisecond)
	f2Assert.ErrorIs(t, releaseAdmit(f, u[0], v2TestSymbol, rotated), ErrFuturesV2ReleaseOff)

}

func TestFuturesV2ReleaseNativeRefusesUnmatchedProofDespiteCallback(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	releaseLegacySource(t, f)
	p := releasePlan(f, f.users, "-ambiguous", 1)
	_, e := ActivateFuturesV2ReleaseRehearsal(f.ctx, f.p, p)
	f2Assert.NoError(t, e)
	f2Assert.NoError(t, releaseAdmit(f, f.users[0], v2TestSymbol, f.policy))
	_, e = f.p.Exec(f.ctx, `UPDATE engine_state_meta SET generation=generation+1,last_flush_at=clock_timestamp() WHERE id=1`)
	f2Assert.NoError(t, e)
	f2Assert.ErrorIs(t, releaseAdmit(f, f.users[0], v2TestSymbol, f.policy), ErrFuturesV2ReleaseOff)
	f2Assert.NoError(t, AdvanceFuturesV2ReleaseRehearsal(f.ctx, f.p, p.ManifestID, 1, p.Operator, "stop new orders", false, nil))
	f.attest("matching", f.id+"-orphan", map[string]any{"symbol": v2TestSymbol})
	e = AdvanceFuturesV2ReleaseRehearsal(f.ctx, f.p, p.ManifestID, 2, p.Operator, "unmatched evidence", true, releaseReplayProof)
	f2Assert.ErrorIs(t, e, ErrFuturesV2DrainIncomplete)
	var state string
	e = f.p.QueryRow(f.ctx, `SELECT state FROM futures_v2_release_manifest WHERE id=$1`, p.ManifestID).Scan(&state)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, "DRAINING", state)
}
