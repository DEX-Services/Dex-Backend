package repo

import (
	"context"
	"testing"
)

func TestAllLockedBalancesListsOnlyPositiveLocks(t *testing.T) {
	pool := tempFillPool(t)
	ctx := context.Background()
	ledger := NewLedgerRepo(pool)

	locked := fillUser(t, pool, ledger, "lockedA", "1000000")
	free := fillUser(t, pool, ledger, "lockedB", "1000000")
	if err := ledger.LockBalanceMarketIdempotent(ctx, locked, "FUTURES", "BI2XUSD", "250000", "locked-bal-test-1"); err != nil {
		t.Fatalf("lock: %v", err)
	}

	got, err := ledger.AllLockedBalances(ctx)
	if err != nil {
		t.Fatalf("AllLockedBalances: %v", err)
	}
	var found bool
	for _, b := range got {
		if b.UserID == free {
			t.Fatalf("user with no lock listed: %+v", b)
		}
		if b.UserID == locked {
			found = true
			if b.Market != "FUTURES" || b.Asset != "BI2XUSD" || b.Locked != "250000" {
				t.Fatalf("lock row = %+v", b)
			}
		}
	}
	if !found {
		t.Fatalf("locked user missing from %+v", got)
	}

	if err := ledger.UnlockBalanceMarketIdempotent(ctx, locked, "FUTURES", "BI2XUSD", "250000", "locked-bal-test-2"); err != nil {
		t.Fatalf("unlock: %v", err)
	}
	got, err = ledger.AllLockedBalances(ctx)
	if err != nil {
		t.Fatal(err)
	}
	for _, b := range got {
		if b.UserID == locked {
			t.Fatalf("released lock still listed: %+v", b)
		}
	}
}
