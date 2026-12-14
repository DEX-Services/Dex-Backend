package repo

import (
	"context"
	"fmt"
	"sync"
	"testing"
	"time"
)

func TestDepositAndWithdrawalLifecycle(t *testing.T) {
	pool := testPool(t)
	ledger := NewLedgerRepo(pool)
	user := newTestUser(t, pool)
	ctx := context.Background()
	hash := fmt.Sprintf("test-deposit-%d", time.Now().UnixNano())
	replay := false
	deposit := func(token, amount, tx string) error {
		inserted, err := ledger.InsertDeposit(ctx, user, "0xabc", token, token, amount, tx)
		wantInserted := tx != hash || !replay
		if err == nil && inserted != wantInserted {
			t.Fatalf("deposit %s returned inserted=%t", tx, inserted)
		}
		return err
	}
	if err := deposit("USDC", "100000000", hash); err != nil {
		t.Fatal(err)
	}
	replay = true
	if err := deposit("USDC", "100000000", hash); err != nil {
		t.Fatal(err)
	}
	if got, err := ledger.BalanceFor(ctx, user, "USDC"); err != nil || got != "100000000" {
		t.Fatalf("duplicate deposit balance %q, %v", got, err)
	}
	for _, amount := range []string{"0", "-1", "1.5", "abc"} {
		if err := deposit("USDC", amount, hash+amount); err == nil {
			t.Errorf("accepted deposit amount %q", amount)
		}
	}
	if err := deposit("UNKNOWN", "1", hash+"unknown"); err == nil {
		t.Error("accepted unsupported asset")
	}
	if err := deposit("USDT", "2000000", hash+"usdt"); err != nil {
		t.Fatal(err)
	}
	if got, err := ledger.BalanceFor(ctx, user, "USDT"); err != nil || got != "2000000" {
		t.Fatalf("USDT balance %q, %v", got, err)
	}
	if got, err := ledger.BalanceFor(ctx, user, "BI2XUSD"); err != nil || got != "0" {
		t.Fatalf("deposit changed BI2XUSD %q, %v", got, err)
	}

	id, err := ledger.InsertWithdrawalRequest(ctx, user, "0xabc", "USDC", "70000000")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ledger.InsertWithdrawalRequest(ctx, user, "0xabc", "USDC", "30000001"); err == nil {
		t.Fatal("pending withdrawal did not reserve funds")
	}
	if _, err := ledger.MarkWithdrawalProcessing(ctx, id); err != nil {
		t.Fatal(err)
	}
	if _, err := ledger.MarkWithdrawalConfirmed(ctx, id, hash+"withdrawal"); err != nil {
		t.Fatal(err)
	}
	if _, err := ledger.MarkWithdrawalConfirmed(ctx, id, hash+"withdrawal"); err == nil {
		t.Fatal("confirmed withdrawal debited twice")
	}
	if got, err := ledger.BalanceFor(ctx, user, "USDC"); err != nil || got != "30000000" {
		t.Fatalf("withdrawal balance %q, %v", got, err)
	}
	failedID, err := ledger.InsertWithdrawalRequest(ctx, user, "0xabc", "USDC", "30000000")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ledger.MarkWithdrawalProcessing(ctx, failedID); err != nil {
		t.Fatal(err)
	}
	if err := ledger.MarkWithdrawalFailed(ctx, failedID); err != nil {
		t.Fatal(err)
	}
	if _, err := ledger.InsertWithdrawalRequest(ctx, user, "0xabc", "USDC", "30000000"); err != nil {
		t.Fatalf("failed withdrawal did not release hold: %v", err)
	}
}

func TestConcurrentWithdrawalsCannotOverspend(t *testing.T) {
	pool := testPool(t)
	ledger := NewLedgerRepo(pool)
	user := newTestUser(t, pool)
	ctx := context.Background()
	if err := ledger.CreditBalance(ctx, user, "USDC", "100"); err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	results := make(chan error, 2)
	for i := 0; i < 2; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := ledger.InsertWithdrawalRequest(ctx, user, "0xabc", "USDC", "80")
			results <- err
		}()
	}
	wg.Wait()
	close(results)
	successes := 0
	for err := range results {
		if err == nil {
			successes++
		}
	}
	if successes != 1 {
		t.Fatalf("%d requests succeeded; expected exactly one", successes)
	}
}
