//go:build bitdx_isolated_lab

package repo

import (
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

const (
	ordinaryAllocationA = "be43bb10-11bb-4201-82aa-232000000001"
	ordinaryAllocationB = "be43bb10-11bb-4201-82aa-232000000002"
	ordinaryAllocationC = "be43bb10-11bb-4201-82aa-232000000003"
)

func (f *v2Fixture) treasuryTestWalletRole(i int, role string) {
	f.t.Helper()
	_, e := f.p.Exec(f.ctx, "UPDATE public.users SET wallet_type=$2 WHERE id=$1", f.users[i], role)
	f2Assert.NoError(f.t, e)
}

func TestFuturesV2NativeOrdinaryTreasuryAllocationAuthorityAndReplay(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{50*rawUSD + 1, 0, 0, 1})
	grants := []OrdinaryTreasuryGrant{{v2TestSymbol, f.users[1], 30*rawUSD + 1}, {"ETH-BI2XUSD", f.users[2], 30 * rawUSD}, {"XRP-BI2XUSD", f.users[3], rawUSD}}
	alloc, e := NewIsolatedOrdinaryTreasuryAllocator(f.s, f.users[0], grants)
	f2Assert.NoError(t, e)
	if _, e = NewIsolatedOrdinaryTreasuryAllocator(f.s, f.users[0], []OrdinaryTreasuryGrant{{"A", f.users[1], 1}, {"B", f.users[1], 1}}); e == nil {
		t.Fatal("custodian may not be shared across symbols")
	}
	if _, e = NewIsolatedOrdinaryTreasuryAllocator(f.s, f.users[0], []OrdinaryTreasuryGrant{{"A", f.users[0], 1}}); e == nil {
		t.Fatal("Treasury may not be its own custodian")
	}
	if _, e = NewIsolatedOrdinaryTreasuryAllocator(f.s, f.users[0], []OrdinaryTreasuryGrant{{"A", f.users[1], 0}}); e == nil {
		t.Fatal("implicit unlimited capital")
	}
	wantError := func(id, actor, symbol string, amount int64, wanted error) {
		t.Helper()
		out, err := alloc.AllocateOrdinaryClearingFromTreasury(f.ctx, id, actor, symbol, amount)
		f2Assert.ErrorIs(t, err, wanted)
		f2Assert.Equal(t, OrdinaryTreasuryAllocationReceipt{}, out)
	}
	wantError(ordinaryAllocationA, "admin", v2TestSymbol, 1, w.ErrConflict)
	f.treasuryTestWalletRole(0, OrdinaryTreasuryWalletRole)
	wantError(ordinaryAllocationA, "admin", v2TestSymbol, 1, w.ErrConflict)
	f.treasuryTestWalletRole(1, OrdinaryCustodyWalletRole)
	f.treasuryTestWalletRole(2, OrdinaryCustodyWalletRole)
	f.treasuryTestWalletRole(3, OrdinaryCustodyWalletRole)
	for _, i := range []int{0, 1, 2, 3} {
		blocked := f.reserve(i, "unallocated-dedicated-owner", "LONG", 1)
		_, e = f.s.Apply(f.ctx, blocked)
		f2Assert.ErrorIs(t, e, w.ErrConflict)
	}
	wantError(ordinaryAllocationA, "other", v2TestSymbol, 1, w.ErrInvalid)
	wantError(ordinaryAllocationA, "admin", "UNKNOWN", 1, w.ErrInvalid)
	wantError(ordinaryAllocationA, "admin", v2TestSymbol, 30*rawUSD+2, w.ErrConflict)
	// This synthetically tagged custody account already owns unrelated
	// cash. A rejection after attempting a debit still rolls back in full.
	wantError(ordinaryAllocationA, "admin", "XRP-BI2XUSD", rawUSD, w.ErrConflict)
	f.balance(f.users[0], 50*rawUSD+1, 0)
	f.balance(f.users[3], 1, 0)
	var beforeFeeEntries int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, "SELECT count(*) FROM public.platform_treasury_entries").Scan(&beforeFeeEntries))

	a, e := alloc.AllocateOrdinaryClearingFromTreasury(f.ctx, ordinaryAllocationA, "admin", v2TestSymbol, 30*rawUSD+1)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, OrdinaryTreasuryAllocationReceipt{RequestID: ordinaryAllocationA, Symbol: v2TestSymbol, AmountRaw: 30*rawUSD + 1}, a)
	f.balance(f.users[0], 20*rawUSD, 0)
	f.balance(f.users[1], 30*rawUSD+1, 30*rawUSD+1)
	f.assertOrdinaryPocket(v2TestSymbol, 30*rawUSD+1, 1)
	f.assertOrdinarySurplus(v2TestSymbol, 0)
	b, e := alloc.AllocateOrdinaryClearingFromTreasury(f.ctx, ordinaryAllocationA, "admin", v2TestSymbol, 30*rawUSD+1)
	f2Assert.NoError(t, e)
	a.Replayed = true
	f2Assert.Equal(t, a, b)
	wantError(ordinaryAllocationA, "admin", v2TestSymbol, 1, w.ErrConflict)
	wantError(ordinaryAllocationA, "admin", "ETH-BI2XUSD", 30*rawUSD+1, w.ErrConflict)
	wantError(ordinaryAllocationA, "admin", "UNKNOWN", 1, w.ErrConflict)
	wantError(ordinaryAllocationB, "admin", v2TestSymbol, 1, w.ErrConflict)
	wantError(ordinaryAllocationB, "admin", "ETH-BI2XUSD", 20*rawUSD+1, w.ErrUnfunded)
	f.balance(f.users[0], 20*rawUSD, 0)
	f.balance(f.users[2], 0, 0)
	b, e = alloc.AllocateOrdinaryClearingFromTreasury(f.ctx, ordinaryAllocationB, "admin", "ETH-BI2XUSD", 20*rawUSD)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, OrdinaryTreasuryAllocationReceipt{RequestID: ordinaryAllocationB, Symbol: "ETH-BI2XUSD", AmountRaw: 20 * rawUSD}, b)
	f.balance(f.users[0], 0, 0)
	f.balance(f.users[2], 20*rawUSD, 20*rawUSD)
	f.assertOrdinaryPocket("ETH-BI2XUSD", 20*rawUSD, 1)

	for _, i := range []int{0, 1, 2, 3} {
		denied := f.reserve(i, "ordinary-treasury-nontrader", "LONG", 1)
		_, e = f.s.Apply(f.ctx, denied)
		f2Assert.ErrorIs(t, e, w.ErrConflict)
	}
	var n, inflow, outflow, locked, afterFeeEntries int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*),COALESCE(sum(custody_total_delta_raw),0),
	 COALESCE(sum(source_total_delta_raw),0),COALESCE(sum(custody_locked_delta_raw),0) FROM public.futures_v2_ordinary_treasury_allocations`).
		Scan(&n, &inflow, &outflow, &locked))
	f2Assert.Equal(t, int64(2), n)
	f2Assert.Equal(t, 50*rawUSD+1, inflow)
	f2Assert.Equal(t, -inflow, outflow)
	f2Assert.Equal(t, inflow, locked)
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, "SELECT count(*) FROM public.platform_treasury_entries").Scan(&afterFeeEntries))
	f2Assert.Equal(t, beforeFeeEntries, afterFeeEntries)
	_, e = f.p.Exec(f.ctx, "UPDATE public.futures_v2_ordinary_treasury_allocations SET actor='mutated' WHERE request_id=$1::uuid", ordinaryAllocationA)
	f2Assert.Error(t, e)
}

func TestFuturesV2NativeOrdinaryTreasuryAllocationConcurrentDebit(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{50 * rawUSD, 0, 0})
	f.treasuryTestWalletRole(0, OrdinaryTreasuryWalletRole)
	f.treasuryTestWalletRole(1, OrdinaryCustodyWalletRole)
	f.treasuryTestWalletRole(2, OrdinaryCustodyWalletRole)
	grants := []OrdinaryTreasuryGrant{{v2TestSymbol, f.users[1], 40 * rawUSD}, {"ETH-BI2XUSD", f.users[2], 40 * rawUSD}}
	alloc, e := NewIsolatedOrdinaryTreasuryAllocator(f.s, f.users[0], grants)
	f2Assert.NoError(t, e)
	ids := []string{ordinaryAllocationA, ordinaryAllocationB}
	type outcome struct {
		i   int
		err error
	}
	result := make(chan outcome, 2)
	start := make(chan struct{})
	for i := range grants {
		go func(i int) {
			<-start
			_, err := alloc.AllocateOrdinaryClearingFromTreasury(f.ctx, ids[i], "admin", grants[i].Symbol, 40*rawUSD)
			result <- outcome{i, err}
		}(i)
	}
	close(start)
	a, b := <-result, <-result
	if a.err != nil {
		a, b = b, a
	}
	f2Assert.NoError(t, a.err)
	f2Assert.ErrorIs(t, b.err, w.ErrUnfunded)
	f.balance(f.users[0], 10*rawUSD, 0)
	f.balance(f.users[a.i+1], 40*rawUSD, 40*rawUSD)
	f.balance(f.users[b.i+1], 0, 0)
	var n int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, "SELECT count(*) FROM public.futures_v2_ordinary_treasury_allocations").Scan(&n))
	f2Assert.Equal(t, int64(1), n)
	// Both duplicate responders may arrive later, but neither spends again.
	result = make(chan outcome, 2)
	for j := 0; j < 2; j++ {
		go func() {
			r, err := alloc.AllocateOrdinaryClearingFromTreasury(f.ctx, ids[a.i], "admin", grants[a.i].Symbol, 40*rawUSD)
			if err == nil && !r.Replayed {
				err = w.ErrConflict
			}
			result <- outcome{a.i, err}
		}()
	}
	f2Assert.NoError(t, (<-result).err)
	f2Assert.NoError(t, (<-result).err)
	f.balance(f.users[0], 10*rawUSD, 0)
	rows, e := f.s.OrdinaryClearingAdminSnapshots(f.ctx, []string{grants[a.i].Symbol, grants[b.i].Symbol})
	f2Assert.NoError(t, e)
	f2Assert.True(t, rows[0].Configured && rows[0].InitialRaw == 40*rawUSD && !rows[1].Configured)
}

func TestFuturesV2NativeOrdinaryTreasuryRejectsRecoveryFundingRole(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 0, 100 * rawUSD, 100 * rawUSD})
	f.treasuryTestWalletRole(2, OrdinaryTreasuryWalletRole)
	f.treasuryTestWalletRole(3, OrdinaryCustodyWalletRole)
	for i := 2; i < 4; i++ {
		symbol, window := f.makeWindow(string(rune('A' + i)))
		f.addWindowLoss(symbol, window, "a-"+string(rune('A'+i)), 0, 1, 10*rawUSD, 101)
		// Inject an otherwise well-formed recovery funding candidate in
		// the isolated DB; protection must also reject it during sealing,
		// even before any ordinary pocket allocation is configured.
		f.addWindowFund(symbol, window, "disallowed-payer-"+symbol, "treasury", "", i, 10*rawUSD, 105, false)
		f2Assert.ErrorIs(t, f.s.SealWindow(f.ctx, window), w.ErrConflict)
		f.balance(f.users[i], 100*rawUSD, 10*rawUSD)
		f.balance(f.users[1], 0, 0)
	}
}
