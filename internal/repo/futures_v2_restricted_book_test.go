//go:build bitdx_isolated_lab

package repo

import (
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

func TestFuturesV2NativeRestrictedRestartUsesOnlyCommittedGap(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	f2Assert.NoError(t, f.s.EnableWindowScope(f.ctx, v2TestSymbol))
	f2Assert.NoError(t, f.s.EnableWindowGapBridge(f.ctx, v2TestSymbol))
	win := f.id + "-restart"
	f2Assert.NoError(t, f.s.OpenWindow(f.ctx, win, v2TestSymbol, 1, 199))
	_, e := f.s.LoadRestrictedBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	l, s := f.openGapPair(0, 1, "pending-held", 6)
	rest := f.reserve(3, "still-resting", "LONG", 1)
	rest.TimeInForce = "GTC"
	f.commandOK(rest)
	f.addWindowFund(v2TestSymbol, win, "restart-fund", "treasury", "", 2, 30*rawUSD, 101, false)
	c := f.gapMatch("restart-origin", f2Match{BuyLotID: s, SellLotID: l, QtyRaw: 4 * atom8, PriceRaw: 85 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1, BuyReduce: true, SellReduce: true, ForcedSide: "SELL"})
	f.commandOK(c)
	_, e = f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	got, e := f.s.LoadRestrictedBookRecovery(f.ctx, v2TestSymbol)
	if e != nil || got.Restriction == nil {
		t.Fatalf("genuine pending restart: %+v %v", got, e)
	}
	r := *got.Restriction
	f2Assert.Equal(t, win, r.WindowID)
	f2Assert.Equal(t, int64(1), r.WindowVersion)
	f2Assert.Equal(t, int64(1), r.PendingCount)
	f2Assert.Equal(t, 20*rawUSD, r.LiabilityRaw)
	f2Assert.Equal(t, 30*rawUSD, r.EscrowRaw)
	f2Assert.Equal(t, 1, len(got.Orders))
	f2Assert.Equal(t, 2, len(got.Lots))
	f2Assert.Equal(t, rest.OrderID, got.Orders[0].OrderID)
	for _, lot := range got.Lots {
		f2Assert.Equal(t, 2*atom8, lot.QuantityRaw)
	}
	f2Assert.NoError(t, f.s.CheckRestrictedBookRecoveryWatermark(f.ctx, v2TestSymbol, got.Watermark, r))
	f2Assert.ErrorIs(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, got.Watermark), w.ErrConflict)
	f2Assert.NoError(t, f.s.SealWindow(f.ctx, win))
	f2Assert.ErrorIs(t, f.s.CheckRestrictedBookRecoveryWatermark(f.ctx, v2TestSymbol, got.Watermark, r), w.ErrConflict)
	final, e := f.s.LoadRestrictedBookRecovery(f.ctx, v2TestSymbol)
	if e != nil || final.Restriction == nil {
		t.Fatalf("sealed pending recovery: %v", e)
	}
	f2Assert.Equal(t, int64(2), final.Restriction.WindowVersion)
	f2Assert.True(t, r.ProofDigest != final.Restriction.ProofDigest)
	f2Assert.NoError(t, f.s.CheckRestrictedBookRecoveryWatermark(f.ctx, v2TestSymbol, final.Watermark, *final.Restriction))
	f.balance(f.users[2], 100*rawUSD, 30*rawUSD)
	rec := f.windowCommand(v2TestSymbol, win)
	f2Assert.Equal(t, 20*rawUSD, f.commandOK(rec).TreasuryRaw)
	f2Assert.ErrorIs(t, f.s.CheckRestrictedBookRecoveryWatermark(f.ctx, v2TestSymbol, final.Watermark, *final.Restriction), w.ErrConflict)
	book, e := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.True(t, book.Restriction == nil)
	f2Assert.Equal(t, rest.OrderID, book.Orders[0].OrderID)
}

func TestFuturesV2NativeRestrictedRestartRefusesUnprovenPending(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 0, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	f2Assert.NoError(t, f.s.EnableWindowScope(f.ctx, v2TestSymbol))
	f2Assert.NoError(t, f.s.EnableWindowGapBridge(f.ctx, v2TestSymbol))
	win := f.id + "-not-real"
	f2Assert.NoError(t, f.s.OpenWindow(f.ctx, win, v2TestSymbol, 1, 199))
	f.addWindowLoss(v2TestSymbol, win, "not-published", 0, 1, 20*rawUSD, 101)
	f.addWindowFund(v2TestSymbol, win, "just-escrow", "treasury", "", 2, 30*rawUSD, 111, false)
	_, e := f.s.LoadRestrictedBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
}
