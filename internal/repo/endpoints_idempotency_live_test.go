package repo

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// These tests write to the live dexdb through dedicated 0xlivetest-* users and
// live-endpt-* idempotency keys. They are gated by DEX_LIVE_SETTLE_TEST=1 via
// livePool, and they never run db.New (no migrations).

func TestLiveLockIdempotent_ConcurrentSameKeyAppliesOnce(t *testing.T) {
	pool := livePool(t)
	ledger := NewLedgerRepo(pool)
	user := liveFixtureUser(t, pool, "lock-same")
	key := fmt.Sprintf("live-endpt-lock-same-%d", time.Now().UnixNano())
	cleanupEndptKey(t, pool, key)

	ctx := liveCtx(t)
	if err := ledger.CreditBalance(ctx, user, "BI2XUSD", "1000"); err != nil {
		t.Fatalf("credit: %v", err)
	}

	const workers = 8
	var wg sync.WaitGroup
	errs := make([]error, workers)
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			errs[i] = ledger.LockBalanceIdempotent(ctx, user, "BI2XUSD", "100", key)
		}(i)
	}
	wg.Wait()
	for i, err := range errs {
		if err != nil {
			t.Fatalf("worker %d: identical payload returned %v, want nil (replay)", i, err)
		}
	}
	locked, err := ledger.LockedBalancesFor(ctx, user)
	if err != nil {
		t.Fatalf("read locked: %v", err)
	}
	if locked["BI2XUSD"] != "100" {
		t.Fatalf("locked BI2XUSD = %s after %d identical requests, want 100 (applied once)", locked["BI2XUSD"], workers)
	}
}

func TestLiveLockIdempotent_ConflictingPayloadOneWinner(t *testing.T) {
	pool := livePool(t)
	ledger := NewLedgerRepo(pool)
	user := liveFixtureUser(t, pool, "lock-conflict")
	key := fmt.Sprintf("live-endpt-lock-conflict-%d", time.Now().UnixNano())
	cleanupEndptKey(t, pool, key)

	ctx := liveCtx(t)
	if err := ledger.CreditBalance(ctx, user, "BI2XUSD", "1000"); err != nil {
		t.Fatalf("credit: %v", err)
	}

	amounts := []string{"100", "200"}
	var wg sync.WaitGroup
	errs := make([]error, len(amounts))
	for i, amt := range amounts {
		wg.Add(1)
		go func(i int, amt string) {
			defer wg.Done()
			errs[i] = ledger.LockBalanceIdempotent(ctx, user, "BI2XUSD", amt, key)
		}(i, amt)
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
			t.Fatalf("unexpected error: %v", err)
		}
	}
	if wins != 1 || conflicts != 1 {
		t.Fatalf("wins=%d conflicts=%d, want 1 and 1", wins, conflicts)
	}
	locked, err := ledger.LockedBalancesFor(ctx, user)
	if err != nil {
		t.Fatalf("read locked: %v", err)
	}
	if locked["BI2XUSD"] != "100" && locked["BI2XUSD"] != "200" {
		t.Fatalf("locked BI2XUSD = %s, want exactly the winning amount", locked["BI2XUSD"])
	}
}

func TestLiveLockIdempotent_FailureRollsBackKeyThenRetryApplies(t *testing.T) {
	pool := livePool(t)
	ledger := NewLedgerRepo(pool)
	user := liveFixtureUser(t, pool, "lock-rollback")
	key := fmt.Sprintf("live-endpt-lock-rollback-%d", time.Now().UnixNano())
	cleanupEndptKey(t, pool, key)

	ctx := liveCtx(t)
	if err := ledger.CreditBalance(ctx, user, "BI2XUSD", "100"); err != nil {
		t.Fatalf("credit: %v", err)
	}

	// Insufficient funds: the mutation fails, so the claimed key must roll back.
	if err := ledger.LockBalanceIdempotent(ctx, user, "BI2XUSD", "500", key); err == nil {
		t.Fatal("lock of 500 with 100 available succeeded")
	}
	if n := countEndptKey(t, pool, key); n != 0 {
		t.Fatalf("failed lock left %d key rows, want 0", n)
	}

	// Retry with the same key and the same payload after funding: it must apply.
	if err := ledger.CreditBalance(ctx, user, "BI2XUSD", "1000"); err != nil {
		t.Fatalf("top up: %v", err)
	}
	if err := ledger.LockBalanceIdempotent(ctx, user, "BI2XUSD", "500", key); err != nil {
		t.Fatalf("retry after rollback: %v", err)
	}
	locked, err := ledger.LockedBalancesFor(ctx, user)
	if err != nil {
		t.Fatalf("read locked: %v", err)
	}
	if locked["BI2XUSD"] != "500" {
		t.Fatalf("locked BI2XUSD = %s after retry, want 500", locked["BI2XUSD"])
	}
}

func TestLiveCreditMarketIdempotent_LostResponseRetryAndConflict(t *testing.T) {
	pool := livePool(t)
	ledger := NewLedgerRepo(pool)
	user := liveFixtureUser(t, pool, "credit-retry")
	key := fmt.Sprintf("live-endpt-credit-%d", time.Now().UnixNano())
	cleanupEndptKey(t, pool, key)

	ctx := liveCtx(t)
	// First attempt applies, but imagine the response was lost.
	if err := ledger.CreditBalanceMarketIdempotent(ctx, user, "SPOT", "BI2XUSD", "50", key); err != nil {
		t.Fatalf("first credit: %v", err)
	}
	// Retry with the identical payload must replay and not credit again.
	if err := ledger.CreditBalanceMarketIdempotent(ctx, user, "SPOT", "BI2XUSD", "50", key); err != nil {
		t.Fatalf("retry: %v", err)
	}
	// Same key, different amount must be rejected and not applied.
	if err := ledger.CreditBalanceMarketIdempotent(ctx, user, "SPOT", "BI2XUSD", "70", key); !errors.Is(err, ErrIdempotencyKeyReused) {
		t.Fatalf("conflicting payload err = %v, want ErrIdempotencyKeyReused", err)
	}
	bals, err := ledger.BalancesFor(ctx, user)
	if err != nil {
		t.Fatalf("read balances: %v", err)
	}
	if bals["BI2XUSD"] != "50" {
		t.Fatalf("BI2XUSD = %s, want 50 (credited once)", bals["BI2XUSD"])
	}
}

// cleanupEndptKey deletes this test's idempotency rows (exact key match) on cleanup.
func cleanupEndptKey(t *testing.T, pool *pgxpool.Pool, key string) {
	t.Helper()
	t.Cleanup(func() {
		cctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		if _, err := pool.Exec(cctx, `DELETE FROM internal_idempotency_keys WHERE key = $1`, key); err != nil {
			t.Errorf("cleanup idempotency key %s: %v", key, err)
		}
	})
}

// countEndptKey counts idempotency rows for key.
func countEndptKey(t *testing.T, pool *pgxpool.Pool, key string) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(liveCtx(t), `SELECT count(*) FROM internal_idempotency_keys WHERE key = $1`, key).Scan(&n); err != nil {
		t.Fatalf("count idempotency key: %v", err)
	}
	return n
}
