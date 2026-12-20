//go:build bitdx_isolated_lab

package repo

import (
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

func TestFuturesV2ReleaseNativeLateProofCannotPoisonFundedRecovery(t *testing.T) {
	f := nativeV2Fixture(t, []int64{100 * rawUSD, 0, 40 * rawUSD, 60 * rawUSD, 25 * rawUSD, 30 * rawUSD})
	incident := f.id + "-tail"
	f.commandOK(f.reserve(0, "independent-reserve", "LONG", 4))
	_, e := f.p.Exec(f.ctx, `INSERT INTO futures_v2_incidents(incident_id,symbol,debtor_user_id,beneficiary_user_id,loss_raw,
   cap_rate_raw,cap_enabled,policy_id,state,version) VALUES($1,$2,$3,$4,20000000,20000000,true,$5,'PENDING',1)`,
		incident, v2TestSymbol, f.users[0], f.users[1], f.policy)
	f2Assert.NoError(t, e)
	source := map[int]string{}
	for i, amount := range []int64{40, 60, 25, 30} {
		pos := i + 2
		donor := f.users[pos]
		id := donor + "-escrow"
		source[pos] = id
		proof := f2FundingEvidence{IncidentID: incident, Symbol: v2TestSymbol, Account: donor, Kind: "profit", SourceRef: id + "-claim",
			FundedRaw: amount * rawUSD, PendingPositiveRealized: true, NotYetCredited: i != 3, IndependentlyExecuted: true}
		f.attest("funding", id, proof)
		tx, e := f.p.Begin(f.ctx)
		f2Assert.NoError(t, e)
		_, e = tx.Exec(f.ctx, `UPDATE user_balances SET "BI2XUSD_locked"=$2 WHERE user_id=$1 AND market_type='FUTURES'`, donor, amount*rawUSD)
		f2Assert.NoError(t, e)
		_, e = tx.Exec(f.ctx, `INSERT INTO futures_v2_funding(source_id,incident_id,user_id,kind,remaining_raw,version,rank) VALUES($1,$2,$3,'profit',$4,1,$5)`, id, incident, donor, amount*rawUSD, i)
		f2Assert.NoError(t, e)
		f2Assert.NoError(t, tx.Commit(f.ctx))
	}
	c := f.command("recover", "covered")
	c.IncidentID = incident
	c.ExpectedVersion = 1
	c.EvidenceID = f.id + "-older-committed"
	f.attest("historical-deficit", c.EvidenceID, f2Historical{IncidentID: incident, Symbol: v2TestSymbol, Debtor: f.users[0], Beneficiary: f.users[1], Side: "LONG",
		ExecutedFillID: f.id + "-unique-actual-fill", QtyRaw: 4 * atom8, PriceRaw: 85 * atom8, EntryNotionalRaw: 400 * rawUSD, RiskRaw: 40 * rawUSD, Committed: true})
	early := f.command("release-unused", "release-late")
	early.IncidentID = incident
	early.EvidenceID = source[4]
	early.ExpectedVersion = 1
	_, e = f.s.Apply(f.ctx, early)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	out := f.commandOK(c)
	f2Assert.Equal(t, 20*rawUSD, out.RecoveredProfitRaw)
	f.balance(f.users[0], 100*rawUSD, 48_180_000)
	f.balance(f.users[1], 20*rawUSD, 0)
	f.balance(f.users[2], 32*rawUSD, 0)
	f.balance(f.users[3], 48*rawUSD, 0)
	// Two late funds were not part of this decision. One proves its owner's
	// refund separately; the unqualified/stale one stays fenced.
	f.balance(f.users[4], 25*rawUSD, 25*rawUSD)
	f.balance(f.users[5], 30*rawUSD, 30*rawUSD)
	if r := f.commandOK(early); r.Replayed {
		t.Fatal("denied early release left a receipt")
	}
	f2Assert.True(t, f.commandOK(early).Replayed)
	f.balance(f.users[4], 25*rawUSD, 0)
	stale := f.command("release-unused", "stale-late")
	stale.IncidentID = incident
	stale.EvidenceID = source[5]
	stale.ExpectedVersion = 1
	_, e = f.s.Apply(f.ctx, stale)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f.balance(f.users[5], 30*rawUSD, 30*rawUSD)
	var n int
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*) FROM futures_v2_executions WHERE effect_id=$1`, c.EffectID).Scan(&n))
	f2Assert.Equal(t, 3, n) // two selected funding claims + original realized loss
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*) FROM futures_v2_cash_audit WHERE effect_id=$1 AND reason='unused-escrow-release'`, early.EffectID).Scan(&n))
	f2Assert.Equal(t, 1, n)
}
