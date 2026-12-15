package repo

import (
	"context"
	"errors"
	"fmt"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/joho/godotenv"
)

// livePool opens a pool without running migrations. db.New executes DDL
// (DROP/ALTER), so it must never be used against a live database. These
// tests run only when DEX_LIVE_SETTLE_TEST=1 is set explicitly.
func livePool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	if os.Getenv("DEX_LIVE_SETTLE_TEST") != "1" {
		t.Skip("set DEX_LIVE_SETTLE_TEST=1 to run against the configured database")
	}
	godotenv.Load("../../.env")
	dsn := os.Getenv("POSTGRES_SERVICE_URI")
	if dsn == "" {
		t.Skip("POSTGRES_SERVICE_URI not set")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatalf("pgxpool.New: %v", err)
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		t.Fatalf("ping: %v", err)
	}
	t.Cleanup(pool.Close)
	return pool
}

// liveFixtureUser creates a dedicated test user and registers cleanup that
// removes only that user's rows. Cleanup failures are reported, not ignored,
// so leftover fixtures are visible.
func liveFixtureUser(t *testing.T, pool *pgxpool.Pool, label string) string {
	t.Helper()
	wallet := fmt.Sprintf("0xlivetest-%s-%d", label, time.Now().UnixNano())
	user, err := NewUserRepo(pool).FindOrCreate(context.Background(), wallet, "test", "")
	if err != nil {
		t.Fatalf("create fixture user: %v", err)
	}
	t.Cleanup(func() {
		cctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		if _, err := pool.Exec(cctx, `DELETE FROM user_balances WHERE user_id = $1`, user.ID); err != nil {
			t.Errorf("cleanup user_balances %s: %v", user.ID, err)
		}
		if _, err := pool.Exec(cctx, `DELETE FROM platform_treasury_entries WHERE account_id = $1`, user.ID); err != nil {
			t.Errorf("cleanup platform_treasury_entries %s: %v", user.ID, err)
		}
		if _, err := pool.Exec(cctx, `DELETE FROM users WHERE id = $1`, user.ID); err != nil {
			t.Errorf("cleanup users %s: %v (fixture left behind)", user.ID, err)
		}
	})
	return user.ID
}

// TestLiveSpotSettleIdempotent_ConcurrentDuplicatesApplyOnce sends concurrent
// duplicates with one key and one payload. Exactly one effect may apply:
// the buyer's quote and seller's base must move once, and each duplicate
// must succeed without error.
func TestLiveSpotSettleIdempotent_ConcurrentDuplicatesApplyOnce(t *testing.T) {
	pool := livePool(t)
	ledger := NewLedgerRepo(pool)
	buyer := liveFixtureUser(t, pool, "buyer")
	seller := liveFixtureUser(t, pool, "seller")
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()

	key := fmt.Sprintf("live-test-%d", time.Now().UnixNano())
	t.Cleanup(func() {
		cctx, ccancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer ccancel()
		if _, err := pool.Exec(cctx, `DELETE FROM internal_idempotency_keys WHERE key LIKE $1`, key+"%"); err != nil {
			t.Errorf("cleanup idempotency keys for %s: %v", key, err)
		}
	})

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

	const n = 4
	var wg sync.WaitGroup
	errs := make([]error, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			errs[i] = ledger.SettleSpotTradeIdempotent(ctx, buyer, seller, "BI2X", "BI2XUSD", "10", "300", "299", key)
		}(i)
	}
	wg.Wait()
	for i, err := range errs {
		if err != nil {
			t.Fatalf("duplicate %d returned error: %v", i, err)
		}
	}

	bals, err := ledger.BalancesFor(ctx, buyer)
	if err != nil {
		t.Fatalf("buyer balances: %v", err)
	}
	if bals["BI2XUSD"] != "700" {
		t.Fatalf("buyer BI2XUSD = %s, want 700 (applied exactly once)", bals["BI2XUSD"])
	}
	sbals, err := ledger.BalancesFor(ctx, seller)
	if err != nil {
		t.Fatalf("seller balances: %v", err)
	}
	if sbals["BI2X"] != "40" {
		t.Fatalf("seller BI2X = %s, want 40 (applied exactly once)", sbals["BI2X"])
	}

	// Same key with a different payload must be rejected, not replayed.
	err = ledger.SettleSpotTradeIdempotent(ctx, buyer, seller, "BI2X", "BI2XUSD", "11", "300", "299", key)
	if !errors.Is(err, ErrIdempotencyKeyReused) {
		t.Fatalf("conflicting payload err = %v, want ErrIdempotencyKeyReused", err)
	}
}
