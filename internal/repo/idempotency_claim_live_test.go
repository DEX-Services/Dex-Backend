package repo

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"
)

// liveCtx returns a bounded context for live-database calls.
func liveCtx(t *testing.T) context.Context {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	t.Cleanup(cancel)
	return ctx
}

// fundSpotPair gives buyer BI2XUSD (available and locked) and seller BI2X
// (available and locked) for a 10 BI2X @ 300 BI2XUSD trade.
func fundSpotPair(t *testing.T, ledger *LedgerRepo, buyer, seller string) {
	t.Helper()
	ctx := liveCtx(t)
	if err := ledger.CreditBalance(ctx, buyer, "BI2XUSD", "1000"); err != nil {
		t.Fatalf("credit buyer: %v", err)
	}
	if err := ledger.LockBalance(ctx, buyer, "BI2XUSD", "300"); err != nil {
		t.Fatalf("lock buyer: %v", err)
	}
	if err := ledger.CreditBalance(ctx, seller, "BI2X", "50"); err != nil {
		t.Fatalf("credit seller: %v", err)
	}
	if err := ledger.LockBalance(ctx, seller, "BI2X", "10"); err != nil {
		t.Fatalf("lock seller: %v", err)
	}
}

// TestLiveSpotSettle_SameKeyDifferentAccountsOneWinner sends one key with two
// different buyer/seller pairs at the same time. The pairs touch disjoint
// balance rows, so they do not contend on locks. Exactly one may apply. The
// other must receive ErrIdempotencyKeyReused, not a raw unique violation, and
// its balances must not move.
func TestLiveSpotSettle_SameKeyDifferentAccountsOneWinner(t *testing.T) {
	pool := livePool(t)
	ledger := NewLedgerRepo(pool)
	b1 := liveFixtureUser(t, pool, "sk-b1")
	s1 := liveFixtureUser(t, pool, "sk-s1")
	b2 := liveFixtureUser(t, pool, "sk-b2")
	s2 := liveFixtureUser(t, pool, "sk-s2")
	fundSpotPair(t, ledger, b1, s1)
	fundSpotPair(t, ledger, b2, s2)
	key := fmt.Sprintf("live-sk-%d", time.Now().UnixNano())
	t.Cleanup(func() {
		if _, err := pool.Exec(context.Background(), `DELETE FROM internal_idempotency_keys WHERE key = $1`, key); err != nil {
			t.Errorf("cleanup key %s: %v", key, err)
		}
	})
	ctx := liveCtx(t)

	pairs := [][2]string{{b1, s1}, {b2, s2}}
	errs := make([]error, len(pairs))
	var wg sync.WaitGroup
	for i, p := range pairs {
		wg.Add(1)
		go func(i int, p [2]string) {
			defer wg.Done()
			errs[i] = ledger.SettleSpotTradeIdempotent(ctx, p[0], p[1], "BI2X", "BI2XUSD", "10", "300", "299", key)
		}(i, p)
	}
	wg.Wait()

	wins, conflicts := 0, 0
	for _, err := range errs {
		switch {
		case err == nil:
			wins++
		case errors.Is(err, ErrIdempotencyKeyReused):
			conflicts++
		default:
			t.Fatalf("unexpected error (raw DB error leaked?): %v", err)
		}
	}
	if wins != 1 || conflicts != 1 {
		t.Fatalf("wins=%d conflicts=%d, want 1 and 1", wins, conflicts)
	}
	// Exactly one pair moved: buyer quote 1000→700, seller base 50→40.
	moved := 0
	for _, b := range []string{b1, b2} {
		bals, err := ledger.BalancesFor(ctx, b)
		if err != nil {
			t.Fatalf("balances %s: %v", b, err)
		}
		if bals["BI2XUSD"] == "700" {
			moved++
		} else if bals["BI2XUSD"] != "1000" {
			t.Fatalf("buyer %s BI2XUSD = %s, want 700 or 1000", b, bals["BI2XUSD"])
		}
	}
	if moved != 1 {
		t.Fatalf("buyers moved = %d, want exactly 1", moved)
	}
}

// TestLiveSpotSettle_FailureRollsBackKeyThenRetryApplies makes the settlement
// fail (buyer lock too small). The key must not be recorded, so the same key
// can be retried after funding is fixed, and it applies exactly once.
func TestLiveSpotSettle_FailureRollsBackKeyThenRetryApplies(t *testing.T) {
	pool := livePool(t)
	ledger := NewLedgerRepo(pool)
	buyer := liveFixtureUser(t, pool, "rb")
	seller := liveFixtureUser(t, pool, "rs")
	ctx := liveCtx(t)
	if err := ledger.CreditBalance(ctx, buyer, "BI2XUSD", "1000"); err != nil {
		t.Fatalf("credit buyer: %v", err)
	}
	if err := ledger.LockBalance(ctx, buyer, "BI2XUSD", "100"); err != nil {
		t.Fatalf("lock buyer short: %v", err)
	}
	if err := ledger.CreditBalance(ctx, seller, "BI2X", "50"); err != nil {
		t.Fatalf("credit seller: %v", err)
	}
	if err := ledger.LockBalance(ctx, seller, "BI2X", "10"); err != nil {
		t.Fatalf("lock seller: %v", err)
	}
	key := fmt.Sprintf("live-rb-%d", time.Now().UnixNano())
	t.Cleanup(func() {
		if _, err := pool.Exec(context.Background(), `DELETE FROM internal_idempotency_keys WHERE key = $1`, key); err != nil {
			t.Errorf("cleanup key: %v", err)
		}
	})

	if err := ledger.SettleSpotTradeIdempotent(ctx, buyer, seller, "BI2X", "BI2XUSD", "10", "300", "299", key); err == nil {
		t.Fatal("settle with short lock succeeded, want failure")
	}
	var n int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM internal_idempotency_keys WHERE key = $1`, key).Scan(&n); err != nil {
		t.Fatalf("count key: %v", err)
	}
	if n != 0 {
		t.Fatalf("failed settle left %d idempotency rows, want 0", n)
	}
	bals, _ := ledger.BalancesFor(ctx, buyer)
	if bals["BI2XUSD"] != "1000" {
		t.Fatalf("failed settle changed buyer BI2XUSD to %s", bals["BI2XUSD"])
	}

	if err := ledger.LockBalance(ctx, buyer, "BI2XUSD", "200"); err != nil {
		t.Fatalf("top up lock: %v", err)
	}
	if err := ledger.SettleSpotTradeIdempotent(ctx, buyer, seller, "BI2X", "BI2XUSD", "10", "300", "299", key); err != nil {
		t.Fatalf("retry after fix: %v", err)
	}
	// Lost-response replay: the same request again must be a no-op.
	if err := ledger.SettleSpotTradeIdempotent(ctx, buyer, seller, "BI2X", "BI2XUSD", "10", "300", "299", key); err != nil {
		t.Fatalf("replay: %v", err)
	}
	bals, _ = ledger.BalancesFor(ctx, buyer)
	if bals["BI2XUSD"] != "700" {
		t.Fatalf("buyer BI2XUSD = %s after retry+replay, want 700 (once)", bals["BI2XUSD"])
	}
}

// TestLiveFeeRoute_FailureThenRetryConverges settles the spot leg, then routes
// its futures-category fee with a payer that has no FUTURES balance, so the
// fee fails. The fee key must be unrecorded. After funding, the retry applies
// the debit exactly once, and a further replay changes nothing.
func TestLiveFeeRoute_FailureThenRetryConverges(t *testing.T) {
	pool := livePool(t)
	ledger := NewLedgerRepo(pool)
	referrals := NewReferralRepo(pool, ledger)
	buyer := liveFixtureUser(t, pool, "fb")
	seller := liveFixtureUser(t, pool, "fs")
	fundSpotPair(t, ledger, buyer, seller)
	ctx := liveCtx(t)

	settleKey := fmt.Sprintf("live-fee-%d", time.Now().UnixNano())
	feeKey := settleKey + ":fee:buyer"
	tradeRef := "live-fee-ref-" + settleKey
	t.Cleanup(func() {
		cctx := context.Background()
		if _, err := pool.Exec(cctx, `DELETE FROM internal_idempotency_keys WHERE key LIKE $1`, settleKey+"%"); err != nil {
			t.Errorf("cleanup keys: %v", err)
		}
		if _, err := pool.Exec(cctx, `DELETE FROM platform_treasury_entries WHERE trade_ref = $1`, tradeRef); err != nil {
			t.Errorf("cleanup treasury entries for %s: %v", tradeRef, err)
		}
	})

	// Step 1: the spot leg settles and commits.
	if err := ledger.SettleSpotTradeIdempotent(ctx, buyer, seller, "BI2X", "BI2XUSD", "10", "300", "299", settleKey); err != nil {
		t.Fatalf("spot settle: %v", err)
	}

	// Step 2: fee fails because the payer has no FUTURES balance.
	if err := referrals.SettleFeeIdempotent(ctx, buyer, "BI2XUSD", "5", tradeRef, "futures", feeKey); err == nil {
		t.Fatal("fee without FUTURES balance succeeded, want failure")
	}
	var n int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM internal_idempotency_keys WHERE key = $1`, feeKey).Scan(&n); err != nil {
		t.Fatalf("count fee key: %v", err)
	}
	if n != 0 {
		t.Fatalf("failed fee left %d key rows", n)
	}

	// Step 3: fund FUTURES, retry the same fee key, then replay it.
	if err := ledger.CreditBalanceMarketIdempotent(ctx, buyer, "FUTURES", "BI2XUSD", "10", settleKey+":fund"); err != nil {
		t.Fatalf("fund futures: %v", err)
	}
	if err := referrals.SettleFeeIdempotent(ctx, buyer, "BI2XUSD", "5", tradeRef, "futures", feeKey); err != nil {
		t.Fatalf("fee retry: %v", err)
	}
	if err := referrals.SettleFeeIdempotent(ctx, buyer, "BI2XUSD", "5", tradeRef, "futures", feeKey); err != nil {
		t.Fatalf("fee replay: %v", err)
	}

	_, futuresColumn, err := normalizeAsset("BI2XUSD")
	if err != nil {
		t.Fatalf("normalize asset: %v", err)
	}
	var futures string
	if err := pool.QueryRow(ctx, `SELECT COALESCE(`+futuresColumn+`::text,'0') FROM user_balances WHERE user_id=$1 AND market_type='FUTURES'`, buyer).Scan(&futures); err != nil {
		t.Fatalf("read futures balance: %v", err)
	}
	if futures != "5" {
		t.Fatalf("FUTURES BI2XUSD = %s, want 5 (debited once)", futures)
	}
	var treasury int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM platform_treasury_entries WHERE trade_ref = $1`, tradeRef).Scan(&treasury); err != nil {
		t.Fatalf("count treasury: %v", err)
	}
	if treasury != 1 {
		t.Fatalf("treasury entries for ref = %d, want 1", treasury)
	}
}
