package repo

import (
	"context"
	"strings"
	"testing"
)

func TestSpotFreeSettlementRejectsWrongKeyOrWalletBeforeDB(t *testing.T) {
	for _, test := range []struct{ key, market string }{
		{"funding:interval", "SPOT"}, {"spot:", "SPOT"}, {"spot:trade", "FUTURES"}, {"spot:trade", "OPTIONS"},
	} {
		t.Run(test.key+"/"+test.market, func(t *testing.T) {
			var repo ReferralRepo // deliberate nil DB: these must fail validation
			err := repo.SettleFillIdempotent(context.Background(), test.key,
				[]FillLeg{{UserID: "buyer", Market: test.market, Asset: "BI2XUSD", Op: "debit_spot_free", Amount: "1"}}, nil)
			if err == nil || !strings.Contains(err.Error(), "requires a Spot settlement key and Spot wallet") {
				t.Fatalf("unexpected error: %v", err)
			}
		})
	}
}

func TestSpotFreeSettlementProtectsLocksAndWithdrawalAndRollsBack(t *testing.T) {
	pool := tempFillPool(t)
	ctx := context.Background()
	ledger := NewLedgerRepo(pool)
	refs := NewReferralRepo(pool, ledger)
	buyer := liveFixtureUser(t, pool, "spot-free-buyer")
	seller := liveFixtureUser(t, pool, "spot-free-seller")
	fund := func(user, asset, funds, locked string) {
		t.Helper()
		if err := ledger.CreditBalanceMarketIdempotent(ctx, user, "SPOT", asset, funds, ""); err != nil {
			t.Fatal(err)
		}
		if locked != "" {
			if err := ledger.LockBalanceMarket(ctx, user, "SPOT", asset, locked); err != nil {
				t.Fatal(err)
			}
		}
	}
	balance := func(user, asset, wantTotal, wantLocked string) {
		t.Helper()
		var total, locked string
		if err := pool.QueryRow(ctx, `SELECT `+assetColumns[asset]+`::text, `+lockedColumns[asset]+`::text
			FROM user_balances WHERE user_id=$1 AND market_type='SPOT'`, user).Scan(&total, &locked); err != nil {
			t.Fatal(err)
		}
		if total != wantTotal || locked != wantLocked {
			t.Fatalf("%s total=%s locked=%s, want total=%s locked=%s", asset, total, locked, wantTotal, wantLocked)
		}
	}
	fund(buyer, "BI2XUSD", "1000", "600")
	fund(seller, "BI2X", "500", "15")
	if _, err := ledger.InsertWithdrawalRequest(ctx, buyer, "0xsynthetic", "BI2XUSD", "300"); err != nil {
		t.Fatal(err)
	}
	legs := []FillLeg{
		{UserID: seller, Market: "SPOT", Asset: "BI2X", Op: "settle_locked", Amount: "15"},
		{UserID: seller, Market: "SPOT", Asset: "BI2XUSD", Op: "credit", Amount: "100"},
		{UserID: buyer, Market: "SPOT", Asset: "BI2X", Op: "credit", Amount: "15"},
		{UserID: buyer, Market: "SPOT", Asset: "BI2XUSD", Op: "debit_spot_free", Amount: "101"},
	}
	key := "spot:" + uniqueFillKey("budget")
	if err := refs.SettleFillIdempotent(ctx, key, legs, nil); err == nil {
		t.Fatal("debited locked or pending withdrawal funds")
	}
	balance(buyer, "BI2XUSD", "1000", "600")
	balance(seller, "BI2X", "500", "15") // preceding effects rolled back
	balance(buyer, "BI2X", "0", "0")
	balance(seller, "BI2XUSD", "0", "0")
	if n := fillRowCount(t, pool, key); n != 0 {
		t.Fatalf("rejected batch left %d receipts", n)
	}
	legs[3].Amount = "100"
	for range 2 {
		if err := refs.SettleFillIdempotent(ctx, key, legs, nil); err != nil {
			t.Fatal(err)
		}
	}
	balance(buyer, "BI2XUSD", "900", "600")
	balance(seller, "BI2X", "485", "0")
	balance(buyer, "BI2X", "15", "0")
	balance(seller, "BI2XUSD", "100", "0")
	if n := fillRowCount(t, pool, key); n != 1 {
		t.Fatalf("retry left %d receipts", n)
	}
}
