//go:build bitdx_isolated_lab

package repo

import (
	"errors"
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

func (f *v2Fixture) gapMatch(suffix string, m f2Match) w.Command {
	f.t.Helper()
	m.IncidentID = f.id + "-inc-" + suffix
	m.Mode = "bankruptcy-gap"
	c := f.match(suffix, m)
	c.EffectID = "v2-fill:" + c.EvidenceID
	return c
}

func (f *v2Fixture) openGapPair(buyer, seller int, key string, qty int64) (long, short string) {
	f.t.Helper()
	b := f.reserve(buyer, key+"-buy", "LONG", qty)
	a := f.reserve(seller, key+"-sell", "SHORT", qty)
	b.TimeInForce, a.TimeInForce = "GTC", "GTC"
	f.commandOK(b)
	f.commandOK(a)
	long, short = f.id+"-"+key+"-long", f.id+"-"+key+"-short"
	f.commandOK(f.match("join-"+key, f2Match{BuyOrderID: b.OrderID, SellOrderID: a.OrderID,
		BuyLotID: long, SellLotID: short, QtyRaw: qty * atom8, PriceRaw: 100 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1}))
	return
}

func TestFuturesV2NativeGapPartialArchiveEscrowRaceAndRecovery(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	f2Assert.NoError(t, f.s.EnableWindowScope(f.ctx, v2TestSymbol))
	f2Assert.NoError(t, f.s.EnableWindowGapBridge(f.ctx, v2TestSymbol))
	win := f.id + "-gap-window"
	f2Assert.NoError(t, f.s.OpenWindow(f.ctx, win, v2TestSymbol, 1, 199))
	// Opening fees, payable and bridge reserve are real standard-wallet state.
	l1, s1 := f.openGapPair(0, 1, "one", 6)
	l2, s2 := f.openGapPair(2, 3, "two", 2)
	l3, s3 := f.openGapPair(4, 5, "three", 2)
	f.addWindowFund(v2TestSymbol, win, "bridge-reserve", "treasury", "", 6, 30*rawUSD, 111, false)

	c := f.gapMatch("gap-first", f2Match{BuyLotID: s1, SellLotID: l1, QtyRaw: 4 * atom8, PriceRaw: 85 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1,
		BuyReduce: true, SellReduce: true, ForcedSide: "SELL"})
	r := f.commandOK(c)
	f2Assert.Equal(t, 8*rawUSD, r.RevenueRaw)
	f2Assert.Equal(t, int64(0), r.TreasuryRaw)
	f.balance(f.users[0], 51_730_000, 24*rawUSD)
	f.balance(f.users[1], 139_730_000, 24*rawUSD)
	f.balance(f.users[6], 100*rawUSD, 30*rawUSD)
	var qty, seq, gap int64
	var archived []byte
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT o.qty_raw,b.sequence,i.loss_raw,e.payload
	FROM futures_v2_window_gap_origins a JOIN futures_v2_evidence e USING(evidence_id)
	JOIN futures_v2_window_losses l USING(evidence_id)
	JOIN futures_v2_incidents i USING(incident_id)
	JOIN futures_v2_book_events b ON b.effect_id=a.effect_id
	JOIN futures_v2_lots o ON o.lot_id=$2 WHERE a.effect_id=$1`, c.EffectID, l1).Scan(&qty, &seq, &gap, &archived))
	f2Assert.Equal(t, 2*atom8, qty)
	f2Assert.Equal(t, int64(10), seq)
	f2Assert.Equal(t, 20*rawUSD, gap)
	f2Assert.True(t, len(archived) > 0)
	f2Assert.True(t, f.commandOK(c).Replayed)

	// Both native settlement attempts are valid, disjoint lots at the same
	// gap, but can compete only for the unused $10 of one window escrow.
	g2 := f.gapMatch("gap-second", f2Match{BuyLotID: s2, SellLotID: l2, QtyRaw: 2 * atom8, PriceRaw: 85 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1,
		BuyReduce: true, SellReduce: true, ForcedSide: "SELL"})
	g3 := f.gapMatch("gap-third", f2Match{BuyLotID: s3, SellLotID: l3, QtyRaw: 2 * atom8, PriceRaw: 85 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1,
		BuyReduce: true, SellReduce: true, ForcedSide: "SELL"})
	type outcome struct {
		i int
		c w.Command
		e error
	}
	out := make(chan outcome, 2)
	start := make(chan struct{})
	go func() { <-start; _, e := f.s.Apply(f.ctx, g2); out <- outcome{2, g2, e} }()
	go func() { <-start; _, e := f.s.Apply(f.ctx, g3); out <- outcome{4, g3, e} }()
	close(start)
	a, b := <-out, <-out
	if a.e != nil {
		a, b = b, a
	}
	f2Assert.NoError(t, a.e)
	f2Assert.ErrorIs(t, b.e, w.ErrUnfunded)
	f.balance(f.users[a.i], 75_910_000, 0)
	f.balance(f.users[a.i+1], 119_910_000, 0)
	f.balance(f.users[b.i], 99_910_000, 24*rawUSD)
	f.balance(f.users[b.i+1], 99_910_000, 24*rawUSD)
	var artifacts int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT
	 (SELECT count(*) FROM futures_v2_receipts WHERE effect_id=$1) +
	 (SELECT count(*) FROM futures_v2_book_events WHERE effect_id=$1) +
	 (SELECT count(*) FROM futures_v2_cash_audit WHERE effect_id=$1) +
	 (SELECT count(*) FROM futures_v2_incidents WHERE incident_id=$2) +
	 (SELECT count(*) FROM futures_v2_window_gap_origins WHERE effect_id=$1)`, b.c.EffectID, b.c.IncidentID).Scan(&artifacts))
	f2Assert.Equal(t, int64(0), artifacts)
	if _, err := f.s.Apply(f.ctx, b.c); !errors.Is(err, w.ErrUnfunded) {
		t.Fatalf("losing retry unexpectedly posted: %v", err)
	}

	// Both exact prior closes now settle their pending claims. Fee revenue
	// is distinct and treasury was never counted as available profit.
	f2Assert.NoError(t, f.s.SealWindow(f.ctx, win))
	recovery := f.windowCommand(v2TestSymbol, win)
	r = f.commandOK(recovery)
	f2Assert.Equal(t, 30*rawUSD, r.TreasuryRaw)
	f2Assert.Equal(t, int64(0), r.RecoveredProfitRaw)
	f.balance(f.users[1], 159_730_000, 24*rawUSD)
	f.balance(f.users[a.i+1], 129_910_000, 0)
	f.balance(f.users[6], 70*rawUSD, 0)
	f2Assert.True(t, f.commandOK(recovery).Replayed)
	// Pending orphan hides this exact book until vetted terminal abandonment.
	_, err := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	f2Assert.ErrorIs(t, f.s.AbandonRejectedGap(f.ctx, c), w.ErrConflict)
	f2Assert.NoError(t, f.s.AbandonRejectedGap(f.ctx, b.c))
	_, err = f.s.Apply(f.ctx, b.c)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	verified, err := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, err)
	f2Assert.Equal(t, v2TestSymbol, verified.Symbol)
}

func TestFuturesV2NativeGapMirroredShortAndRestrictedTransactions(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	f2Assert.NoError(t, f.s.EnableWindowScope(f.ctx, v2TestSymbol))
	f2Assert.NoError(t, f.s.EnableWindowGapBridge(f.ctx, v2TestSymbol))
	id := f.id + "-scope"
	f2Assert.NoError(t, f.s.OpenWindow(f.ctx, id, v2TestSymbol, 1, 199))
	x, e := f.s.GetRestrictedWindow(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f2Assert.Equal(t, RestrictedWindowInfo{}, x)
	l, s := f.openGapPair(0, 1, "mirror", 1)
	l2, s2 := f.openGapPair(2, 3, "safe", 1)
	rest := f.reserve(4, "old-resting", "LONG", 1)
	rest.TimeInForce = "GTC"
	f.commandOK(rest)
	f.addWindowFund(v2TestSymbol, id, "dedicated-reserve", "treasury", "", 5, 5*rawUSD, 110, false)
	f.balance(f.users[4], 100*rawUSD, 12_045_000)

	checkedAt := int64(1) // synthetic monotonic source; matching layer owns mark age validation
	gap := f.gapMatch("short-gap", f2Match{BuyLotID: s, SellLotID: l, QtyRaw: atom8, PriceRaw: 115 * atom8, MakerSide: "SELL",
		BuyVersion: 1, SellVersion: 1, BuyReduce: true, SellReduce: true, ForcedSide: "BUY",
		MarkPriceRaw: 115 * atom8, ObservedAtUnixNano: checkedAt, PolicyID: f.policy})
	// The matcher mark and proposal alone cannot create a payout or restriction.
	_, e = f.s.GetRestrictedWindow(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f2Assert.Equal(t, 2*rawUSD, f.commandOK(gap).RevenueRaw)
	f.balance(f.users[0], 109_955_000, 0)
	f.balance(f.users[1], 87_955_000, 0)
	x, e = f.s.GetRestrictedWindow(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, RestrictedWindowInfo{Symbol: v2TestSymbol, WindowID: id, Version: 1}, x)

	sweep := f.command("cancel", "safe-window-sweep")
	sweep.OrderID, sweep.UserID, sweep.ExpectedVersion = rest.OrderID, rest.UserID, 1
	sweep.WindowID, sweep.WindowVersion = id, 2
	_, e = f.s.Apply(f.ctx, sweep)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f.balance(f.users[4], 100*rawUSD, 12_045_000)
	sweep.WindowVersion = x.Version
	f2Assert.Equal(t, id, f.commandOK(sweep).WindowID)
	f.balance(f.users[4], 100*rawUSD, 0)

	reduce := f.match("safe-both-reduce", f2Match{BuyLotID: s2, SellLotID: l2, QtyRaw: atom8, PriceRaw: 101 * atom8, MakerSide: "BUY",
		BuyVersion: 1, SellVersion: 1, BuyReduce: true, SellReduce: true})
	_, e = f.s.Apply(f.ctx, reduce)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	reduce.WindowID, reduce.WindowVersion = id, 1
	f2Assert.Equal(t, id, f.commandOK(reduce).WindowID)
	f2Assert.True(t, f.commandOK(reduce).Replayed)
	f.balance(f.users[2], 100_909_550, 0)
	f.balance(f.users[3], 98_909_550, 0)

	f2Assert.NoError(t, f.s.SealWindow(f.ctx, id))
	sameSweep := sweep
	sameSweep.EffectID += "-stale"
	_, e = f.s.Apply(f.ctx, sameSweep)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	// Exact prior receipt replays across window version changes without debit.
	f2Assert.True(t, f.commandOK(sweep).Replayed)
	f2Assert.Equal(t, 5*rawUSD, f.commandOK(f.windowCommand(v2TestSymbol, id)).TreasuryRaw)
	_, e = f.s.GetRestrictedWindow(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f.balance(f.users[0], 114_955_000, 0)
	f.balance(f.users[5], 95*rawUSD, 0)
}
