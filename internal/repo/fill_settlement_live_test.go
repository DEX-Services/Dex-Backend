package repo

import (
	"context"
	"fmt"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/dex/dex-backend/internal/db"
)

// tempFillPool connects to a disposable PostgreSQL cluster named by
// DEX_TEMP_PG_URL. It refuses the live dexdb database and never runs against
// the configured production DSN, because db.New applies migrations.
func tempFillPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("DEX_TEMP_PG_URL")
	if dsn == "" {
		t.Skip("DEX_TEMP_PG_URL not set; needs a temporary isolated PostgreSQL cluster")
	}
	if strings.Contains(dsn, "/dexdb") {
		t.Fatalf("DEX_TEMP_PG_URL points at dexdb; refusing to run fill settlement tests against it")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	pool, err := db.New(ctx, dsn)
	if err != nil {
		t.Fatalf("migrate temp db: %v", err)
	}
	t.Cleanup(pool.Close)
	return pool
}

func fillUser(t *testing.T, pool *pgxpool.Pool, ledger *LedgerRepo, label string, funds string) string {
	t.Helper()
	user := liveFixtureUser(t, pool, label)
	if err := ledger.CreditBalanceMarketIdempotent(context.Background(), user, "FUTURES", "BI2XUSD", funds, ""); err != nil {
		t.Fatalf("fund %s: %v", label, err)
	}
	return user
}

// fillBalances returns available and locked BI2XUSD in FUTURES for a user.
func fillBalances(t *testing.T, pool *pgxpool.Pool, user string) (avail, locked string) {
	t.Helper()
	col := assetColumns["BI2XUSD"]
	lck := lockedColumns["BI2XUSD"]
	if err := pool.QueryRow(context.Background(),
		`SELECT `+col+`::text, `+lck+`::text FROM user_balances WHERE user_id=$1 AND market_type='FUTURES'`,
		user).Scan(&avail, &locked); err != nil {
		t.Fatalf("read balances for %s: %v", user, err)
	}
	return avail, locked
}

func fillRowCount(t *testing.T, pool *pgxpool.Pool, key string) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(context.Background(),
		`SELECT count(*) FROM internal_idempotency_keys WHERE endpoint=$1 AND key=$2`,
		fillSettleEndpoint, key).Scan(&n); err != nil {
		t.Fatalf("count idempotency rows: %v", err)
	}
	return n
}

// lockFills locks funds for a buyer and seller as the engine would have
// reserved them: available is reduced and locked is increased.
func lockFunds(t *testing.T, pool *pgxpool.Pool, ledger *LedgerRepo, user, amount string) {
	t.Helper()
	if err := ledger.LockBalanceMarket(context.Background(), user, "FUTURES", "BI2XUSD", amount); err != nil {
		t.Fatalf("lock %s: %v", user, err)
	}
}

func uniqueFillKey(label string) string {
	return fmt.Sprintf("test-fill-%s-%d", label, time.Now().UnixNano())
}

// TestFillSettlementAtomicAndReplayOnce settles a two-leg fill with a fee in one
// call, then replays the same key. Balances must change exactly once.
func TestFillSettlementAtomicAndReplayOnce(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	refs := NewReferralRepo(pool, ledger)
	ctx := context.Background()

	buyer := fillUser(t, pool, ledger, "buyer", "1000")
	seller := fillUser(t, pool, ledger, "seller", "1000")
	lockFunds(t, pool, ledger, buyer, "100")
	lockFunds(t, pool, ledger, seller, "100")
	key := uniqueFillKey("replay")

	legs := []FillLeg{
		{UserID: buyer, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "100"},
		{UserID: seller, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "100"},
		{UserID: seller, Market: "FUTURES", Asset: "BI2XUSD", Op: "credit", Amount: "99"},
	}
	fees := []FillFee{{PayerUserID: buyer, Asset: "BI2XUSD", Amount: "1", Category: "futures", TradeRef: key}}

	if err := refs.SettleFillIdempotent(ctx, key, legs, fees); err != nil {
		t.Fatalf("first settle: %v", err)
	}
	bAvail1, bLocked1 := fillBalances(t, pool, buyer)
	sAvail1, _ := fillBalances(t, pool, seller)
	if bLocked1 != "0" {
		t.Fatalf("buyer locked = %s, want 0", bLocked1)
	}
	// Replay must not apply anything again.
	if err := refs.SettleFillIdempotent(ctx, key, legs, fees); err != nil {
		t.Fatalf("replay: %v", err)
	}
	bAvail2, _ := fillBalances(t, pool, buyer)
	sAvail2, _ := fillBalances(t, pool, seller)
	if bAvail1 != bAvail2 || sAvail1 != sAvail2 {
		t.Fatalf("replay changed balances: buyer %s->%s seller %s->%s", bAvail1, bAvail2, sAvail1, sAvail2)
	}
	if n := fillRowCount(t, pool, key); n != 1 {
		t.Fatalf("idempotency rows = %d, want 1", n)
	}
}

// TestFillSettlementRollsBackWholeFillOnLegFailure makes the last leg fail
// (insufficient locked funds). The earlier legs and the fee must not persist,
// and no idempotency record may exist, so the fill can be retried later.
func TestFillSettlementRollsBackWholeFillOnLegFailure(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	refs := NewReferralRepo(pool, ledger)
	ctx := context.Background()

	buyer := fillUser(t, pool, ledger, "rb-buyer", "1000")
	seller := fillUser(t, pool, ledger, "rb-seller", "1000")
	lockFunds(t, pool, ledger, buyer, "100")
	lockFunds(t, pool, ledger, seller, "10") // too little locked for the seller leg
	bAvailBefore, bLockedBefore := fillBalances(t, pool, buyer)
	sAvailBefore, sLockedBefore := fillBalances(t, pool, seller)
	key := uniqueFillKey("rollback")

	legs := []FillLeg{
		{UserID: buyer, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "100"},
		{UserID: seller, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "100"},
	}
	fees := []FillFee{{PayerUserID: buyer, Asset: "BI2XUSD", Amount: "1", Category: "futures", TradeRef: key}}

	if err := refs.SettleFillIdempotent(ctx, key, legs, fees); err == nil {
		t.Fatal("expected failure for seller leg")
	}
	bAvail, bLocked := fillBalances(t, pool, buyer)
	sAvail, sLocked := fillBalances(t, pool, seller)
	if bAvail != bAvailBefore || bLocked != bLockedBefore || sAvail != sAvailBefore || sLocked != sLockedBefore {
		t.Fatalf("partial effects persisted: buyer %s/%s->%s/%s seller %s/%s->%s/%s",
			bAvailBefore, bLockedBefore, bAvail, bLocked, sAvailBefore, sLockedBefore, sAvail, sLocked)
	}
	if n := fillRowCount(t, pool, key); n != 0 {
		t.Fatalf("idempotency row persisted after failure: %d", n)
	}
}

// TestFillSettlementFeeFailureRollsBackLegs makes the fee debit fail after the
// legs succeeded. The legs must roll back with it.
func TestFillSettlementFeeFailureRollsBackLegs(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	refs := NewReferralRepo(pool, ledger)
	ctx := context.Background()

	buyer := fillUser(t, pool, ledger, "fee-buyer", "1000")
	seller := fillUser(t, pool, ledger, "fee-seller", "1000")
	lockFunds(t, pool, ledger, buyer, "100")
	lockFunds(t, pool, ledger, seller, "100")
	bAvailBefore, bLockedBefore := fillBalances(t, pool, buyer)
	key := uniqueFillKey("feefail")

	legs := []FillLeg{
		{UserID: buyer, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "100"},
		{UserID: seller, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "100"},
	}
	// The fee exceeds the buyer's remaining FUTURES balance, so the futures debit fails.
	fees := []FillFee{{PayerUserID: buyer, Asset: "BI2XUSD", Amount: "999999", Category: "futures", TradeRef: key}}

	if err := refs.SettleFillIdempotent(ctx, key, legs, fees); err == nil {
		t.Fatal("expected fee failure")
	}
	bAvail, bLocked := fillBalances(t, pool, buyer)
	if bAvail != bAvailBefore || bLocked != bLockedBefore {
		t.Fatalf("buyer legs persisted despite fee failure: %s/%s -> %s/%s", bAvailBefore, bLockedBefore, bAvail, bLocked)
	}
	if n := fillRowCount(t, pool, key); n != 0 {
		t.Fatalf("idempotency row persisted after fee failure")
	}
}

// TestFillSettlementSameKeyDifferentPayloadRejected verifies a key cannot be
// reused for different effects.
func TestFillSettlementSameKeyDifferentPayloadRejected(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	refs := NewReferralRepo(pool, ledger)
	ctx := context.Background()

	buyer := fillUser(t, pool, ledger, "pl-buyer", "1000")
	lockFunds(t, pool, ledger, buyer, "100")
	key := uniqueFillKey("payload")
	first := []FillLeg{{UserID: buyer, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "50"}}
	if err := refs.SettleFillIdempotent(ctx, key, first, nil); err != nil {
		t.Fatalf("first: %v", err)
	}
	second := []FillLeg{{UserID: buyer, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "60"}}
	if err := refs.SettleFillIdempotent(ctx, key, second, nil); err == nil {
		t.Fatal("expected conflict for reused key with different payload")
	}
	_, locked := fillBalances(t, pool, buyer)
	if locked != "50" {
		t.Fatalf("locked = %s after rejected reuse, want 50", locked)
	}
}

// TestFillSettlementConcurrentDuplicatesApplyOnce fires the same fill from
// several goroutines. Exactly one may apply effects.
func TestFillSettlementConcurrentDuplicatesApplyOnce(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	refs := NewReferralRepo(pool, ledger)
	ctx := context.Background()

	buyer := fillUser(t, pool, ledger, "cc-buyer", "1000")
	lockFunds(t, pool, ledger, buyer, "100")
	key := uniqueFillKey("concurrent")
	legs := []FillLeg{{UserID: buyer, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "100"}}

	var wg sync.WaitGroup
	errs := make(chan error, 8)
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			errs <- refs.SettleFillIdempotent(ctx, key, legs, nil)
		}()
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil {
			t.Fatalf("duplicate returned error: %v", err)
		}
	}
	avail, locked := fillBalances(t, pool, buyer)
	if locked != "0" {
		t.Fatalf("locked = %s, want 0 (applied more than once?)", locked)
	}
	if avail != "900" {
		t.Fatalf("available = %s, want 900", avail)
	}
}

func TestFillSettlementAvailableOnlyFeeKeepsExistingLock(t *testing.T) {
	pool := tempFillPool(t) // explicit disposable DEX_TEMP_PG_URL only
	ledger := NewLedgerRepo(pool)
	refs := NewReferralRepo(pool, ledger)
	ctx := context.Background()
	user := fillUser(t, pool, ledger, "available-fee", "100")
	lockFunds(t, pool, ledger, user, "100")
	fee := FillFee{PayerUserID: user, Asset: "BI2XUSD", Amount: "1",
		Category: "futures", TradeRef: uniqueFillKey("fee-ref"), FromAvailable: true}
	if err := refs.SettleFillIdempotent(ctx, uniqueFillKey("fee-insufficient"), nil, []FillFee{fee}); err == nil {
		t.Fatal("fee must not take from the unrelated lock")
	}
	if err := refs.SettleFillIdempotent(ctx, uniqueFillKey("loss-insufficient"), []FillLeg{
		{UserID: user, Market: "FUTURES", Asset: "BI2XUSD", Op: "debit_free", Amount: "1"},
	}, nil); err == nil {
		t.Fatal("net closing loss must not take from the unrelated lock")
	}
	key := uniqueFillKey("close-pays-fee")
	legs := []FillLeg{{UserID: user, Market: "FUTURES", Asset: "BI2XUSD", Op: "credit", Amount: "1"}}
	for i := 0; i < 2; i++ {
		if err := refs.SettleFillIdempotent(ctx, key, legs, []FillFee{fee}); err != nil {
			t.Fatal(err)
		}
	}
	if balance, locked := fillBalances(t, pool, user); balance != "100" || locked != "100" {
		t.Fatalf("the fee must consume only the released equity, exactly once: balance=%s locked=%s", balance, locked)
	}
	if count := fillRowCount(t, pool, key); count != 1 {
		t.Fatalf("idempotency receipts = %d; want one", count)
	}
}
