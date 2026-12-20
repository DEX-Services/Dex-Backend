//go:build bitdx_isolated_lab

package repo

import (
	"fmt"
	"strings"
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

func (f *v2Fixture) makeWindow(suffix string) (symbol, id string) {
	f.t.Helper()
	symbol = "BTC-" + strings.ToUpper(f.id) + "-" + suffix
	id = f.id + "-window-" + suffix
	f2Assert.NoError(f.t, f.s.EnableWindowScope(f.ctx, symbol))
	f2Assert.NoError(f.t, f.s.OpenWindow(f.ctx, id, symbol, 100, 199))
	return
}

func (f *v2Fixture) addWindowLoss(symbol, id, suffix string, debtor, payee int, loss, seq int64) (incident, evidence string) {
	f.t.Helper()
	incident, evidence = f.id+"-inc-"+suffix, f.id+"-loss-"+suffix
	_, e := f.p.Exec(f.ctx, `INSERT INTO futures_v2_incidents(incident_id,symbol,debtor_user_id,beneficiary_user_id,loss_raw,cap_rate_raw,cap_enabled,policy_id,state,version)
 VALUES($1,$2,$3,$4,$5,20000000,true,$6,'PENDING',1)`, incident, symbol, f.users[debtor], f.users[payee], loss, f.policy)
	f2Assert.NoError(f.t, e)
	side := "LONG"
	actual, entry := 85*atom8, 185*rawUSD+loss
	if suffix == "b" {
		// Mirror the first incident: SHORT entered at $100, bankruptcy
		// $200, executed above that level. The two losses share one window.
		side, actual, entry = "SHORT", (200*rawUSD+loss)*(atom8/rawUSD), 100*rawUSD
	}
	f.attest("historical-deficit", evidence, f2Historical{IncidentID: incident, Symbol: symbol, Debtor: f.users[debtor], Beneficiary: f.users[payee], Side: side,
		ExecutedFillID: f.id + "-fill-" + suffix, QtyRaw: atom8, PriceRaw: actual, EntryNotionalRaw: entry, RiskRaw: 100 * rawUSD, WindowID: id, EventSequence: seq, Committed: true})
	_, e = f.p.Exec(f.ctx, `INSERT INTO futures_v2_window_losses(window_id,incident_id,evidence_id,event_seq) VALUES($1,$2,$3,$4)`, id, incident, evidence, seq)
	f2Assert.NoError(f.t, e)
	return
}
func (f *v2Fixture) addWindowFund(symbol, id, suffix, kind, netID string, owner int, amount, seq int64, supp bool) {
	f.t.Helper()
	source := f.id + "-claim-" + suffix
	f.attest("window-funding", source, f2WindowFundingProof{WindowID: id, Symbol: symbol, Account: f.users[owner], Kind: kind,
		SourceRef: f.id + "-fund-origin-" + suffix, NetProofID: netID, Sequence: seq, FundedRaw: amount, PendingPositiveRealized: kind == "profit",
		NotYetCredited: kind == "profit", IndependentlyExecuted: kind == "profit", TreasuryAllocation: kind == "treasury", PostSealAllocation: supp})
	tx, e := f.p.Begin(f.ctx)
	f2Assert.NoError(f.t, e)
	defer tx.Rollback(f.ctx)
	_, e = tx.Exec(f.ctx, `UPDATE user_balances SET "BI2XUSD_locked"="BI2XUSD_locked"+$2 WHERE user_id=$1 AND market_type='FUTURES'`, f.users[owner], amount)
	f2Assert.NoError(f.t, e)
	_, e = tx.Exec(f.ctx, `INSERT INTO futures_v2_window_funds(window_id,source_id,user_id,kind,event_seq,funded_raw,remaining_raw,post_seal) VALUES($1,$2,$3,$4,$5,$6,$6,$7)`,
		id, source, f.users[owner], kind, seq, amount, supp)
	f2Assert.NoError(f.t, e)
	f2Assert.NoError(f.t, tx.Commit(f.ctx))
}
func (f *v2Fixture) addWindowNet(symbol, id, suffix string, owner int, gross, debited int64) string {
	f.t.Helper()
	source := f.id + "-net-" + suffix
	f.attest("window-net", source, f2WindowNetProof{WindowID: id, Symbol: symbol, Account: f.users[owner], First: 100, Through: 199, CreditRaw: gross, LossRaw: debited, Finalized: true})
	return source
}
func (f *v2Fixture) windowCommand(symbol, id string) w.Command {
	f.t.Helper()
	c := f.command("recover-window", "recover-window")
	c.Symbol, c.WindowID, c.ExpectedVersion = symbol, id, 2
	return c
}

func TestFuturesV2WindowNativeScopeCapReplayAndTreasuryTopup(t *testing.T) {
	f := nativeV2Fixture(t, []int64{100 * rawUSD, 0, 100 * rawUSD, 0, 30 * rawUSD, 20 * rawUSD, 10 * rawUSD})
	sym, id := f.makeWindow("RISK")
	first, e := f.s.GetWindowCap(f.ctx, sym)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, WindowCap{Symbol: sym, Version: 1, CapRaw: 20_000_000, ChangedBy: "system-default"}, first)
	f2Assert.ErrorIs(t, f.s.OpenWindow(f.ctx, f.id+"-overlap", sym, 199, 200), w.ErrConflict)
	v, e := f.s.UpdateWindowCap(f.ctx, sym, f.users[0], 1, 30_000_000)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, int64(2), v.Version)
	_, e = f.s.UpdateWindowCap(f.ctx, sym, f.users[0], 1, 40_000_000)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	_, e = f.s.UpdateWindowCap(f.ctx, sym, f.users[0], 2, 100_000_001)
	f2Assert.ErrorIs(t, e, w.ErrInvalid)
	a, evidence := f.addWindowLoss(sym, id, "a", 0, 1, 15*rawUSD, 101)
	f.addWindowLoss(sym, id, "b", 2, 3, 15*rawUSD, 102)

	// The one donor has two independently held profits. His full settled
	// net is 100 after other losses; cap 20% = 20, not gross or per-event.
	net := f.addWindowNet(sym, id, "donor", 4, 130*rawUSD, 30*rawUSD)
	f.addWindowFund(sym, id, "d1", "profit", net, 4, 10*rawUSD, 110, false)
	f.addWindowFund(sym, id, "d2", "profit", net, 4, 20*rawUSD, 111, false)
	f.addWindowFund(sym, id, "r1", "treasury", "", 5, 7*rawUSD, 112, false)
	risk, e := f.s.GetWindowRisk(f.ctx, sym)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, WindowRisk{Symbol: sym, Enabled: true, Restricted: true, PendingWindows: 1}, risk)
	legacy := f.command("recover", "no-legacy")
	legacy.Symbol, legacy.IncidentID, legacy.EvidenceID, legacy.ExpectedVersion = sym, a, evidence, 1
	_, e = f.s.Apply(f.ctx, legacy)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	release := legacy
	release.Kind, release.EffectID = "release-unused", f.id+"-no-legacy-release"
	_, e = f.s.Apply(f.ctx, release)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	c := f.windowCommand(sym, id)
	_, e = f.s.Apply(f.ctx, c)
	f2Assert.ErrorIs(t, e, w.ErrConflict) // not sealed
	f2Assert.NoError(t, f.s.SealWindow(f.ctx, id))
	r, e := f.s.Apply(f.ctx, c)
	f2Assert.ErrorIs(t, e, w.ErrUnfunded)
	f2Assert.Equal(t, 3*rawUSD, r.UnfundedRaw)
	f.balance(f.users[1], 0, 0)
	f.balance(f.users[3], 0, 0)
	f.balance(f.users[4], 30*rawUSD, 30*rawUSD)
	f.balance(f.users[5], 20*rawUSD, 7*rawUSD)
	var n int
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*) FROM futures_v2_receipts WHERE effect_id=$1`, c.EffectID).Scan(&n))
	f2Assert.Equal(t, 0, n)
	// Exact-contract, independently owned reserve proof appended after seal.
	// The original certified profit/loss manifest and cap cannot change.
	f.addWindowFund(sym, id, "r2", "treasury", "", 6, 3*rawUSD, 200, true)
	r = f.commandOK(c)
	f2Assert.Equal(t, 20*rawUSD, r.RecoveredProfitRaw)
	f2Assert.Equal(t, 10*rawUSD, r.TreasuryRaw)
	f.balance(f.users[1], 15*rawUSD, 0)
	f.balance(f.users[3], 15*rawUSD, 0)
	f.balance(f.users[4], 10*rawUSD, 0)
	f.balance(f.users[5], 13*rawUSD, 0)
	f.balance(f.users[6], 7*rawUSD, 0)
	f2Assert.True(t, f.commandOK(c).Replayed)
	risk, e = f.s.GetWindowRisk(f.ctx, sym)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, false, risk.Restricted)
	c2 := c
	c2.EffectID += "-new"
	_, e = f.s.Apply(f.ctx, c2)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f2Assert.NoError(t, f.s.OpenWindow(f.ctx, f.id+"-next", sym, 200, 299))
	var cap int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT cap_raw FROM futures_v2_windows WHERE window_id=$1`, f.id+"-next").Scan(&cap))
	f2Assert.Equal(t, int64(30_000_000), cap)
}

func TestFuturesV2WindowNativeThirtyDonorsProRataAndExactContract(t *testing.T) {
	funds := []int64{100 * rawUSD, 0, 100 * rawUSD}
	for i := 0; i < 30; i++ {
		funds = append(funds, 20*rawUSD)
	}
	f := nativeV2Fixture(t, funds)
	sym, id := f.makeWindow("POOL")
	f.addWindowLoss(sym, id, "pool", 0, 1, 100*rawUSD, 101)
	// An unrelated ETH wallet is not read by this allocation.
	eth := "ETH-" + strings.ToUpper(f.id)
	f2Assert.NoError(t, f.s.EnableWindowScope(f.ctx, eth))
	f2Assert.NoError(t, f.s.OpenWindow(f.ctx, f.id+"-eth", eth, 100, 199))
	net := f.addWindowNet(eth, f.id+"-eth", "eth", 2, 100*rawUSD, 0)
	f.addWindowFund(eth, f.id+"-eth", "excluded", "profit", net, 2, 100*rawUSD, 110, false)
	for i := 3; i < len(f.users); i++ {
		key := fmt.Sprint(i)
		n := f.addWindowNet(sym, id, key, i, 20*rawUSD, 0)
		f.addWindowFund(sym, id, key, "profit", n, i, 20*rawUSD, 120+int64(i), false)
	}
	f2Assert.NoError(t, f.s.SealWindow(f.ctx, id))
	c := f.windowCommand(sym, id)
	r := f.commandOK(c)
	f2Assert.Equal(t, 100*rawUSD, r.RecoveredProfitRaw)
	f2Assert.Equal(t, int64(0), r.TreasuryRaw)
	f.balance(f.users[1], 100*rawUSD, 0)
	f.balance(f.users[2], 100*rawUSD, 100*rawUSD)
	var sum string
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT sum(-total_delta_raw)::text FROM futures_v2_cash_audit
 WHERE effect_id=$1 AND reason='window-profit'`, c.EffectID).Scan(&sum))
	f2Assert.Equal(t, "100000000", sum)
	for _, u := range f.users[3:] {
		var total, locked int64
		f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT "BI2XUSD"::bigint,"BI2XUSD_locked"::bigint FROM user_balances WHERE market_type='FUTURES' AND user_id=$1`, u).Scan(&total, &locked))
		f2Assert.True(t, total == 16_666_666 || total == 16_666_667)
		f2Assert.Equal(t, int64(0), locked)
	}
}
func TestFuturesV2WindowNativeRejectsWrongProofScope(t *testing.T) {
	f := nativeV2Fixture(t, []int64{100 * rawUSD, 0, 30 * rawUSD})
	sym, id := f.makeWindow("WRONG")
	f.addWindowLoss(sym, id, "wrong", 0, 1, 20*rawUSD, 100)
	badNet := f.addWindowNet("ETH-"+strings.ToUpper(f.id), id, "bad-net", 2, 30*rawUSD, 0)
	f.addWindowFund(sym, id, "bad-fund", "profit", badNet, 2, 30*rawUSD, 101, false)
	f2Assert.ErrorIs(t, f.s.SealWindow(f.ctx, id), w.ErrConflict)
	_, e := f.s.Apply(f.ctx, f.windowCommand(sym, id))
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f.balance(f.users[1], 0, 0)
	f.balance(f.users[2], 30*rawUSD, 30*rawUSD)
}
func TestFuturesV2WindowNetThenCustodyCap(t *testing.T) {
	cases := []struct {
		name                   string
		fs                     []f2WindowFund
		due, profit, remainder int64
	}{
		{"net below funded", []f2WindowFund{{Owner: "a", Kind: "profit", Funded: 100, net: 60}}, 20, 12, 8},
		{"funded below net cap", []f2WindowFund{{Owner: "a", Kind: "profit", Funded: 4, net: 60}}, 20, 4, 16},
		{"aggregate before atom rounding", []f2WindowFund{{Owner: "a", Kind: "profit", Funded: 3, net: 5}, {Owner: "a", Kind: "profit", Funded: 2, net: 5}}, 1, 1, 0},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			p, _, u, e := f2WindowAlloc(c.fs, c.due, 20_000_000)
			f2Assert.NoError(t, e)
			f2Assert.Equal(t, c.profit, p)
			f2Assert.Equal(t, c.remainder, u)
		})
	}
}
