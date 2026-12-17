package repo

import (
	"context"
	"testing"
)

func TestSpotFOKOwnedReservationRelease(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	wallet := NewReferralRepo(pool, ledger)
	ctx := context.Background()
	owner := liveFixtureUser(t, pool, "owned-spot-fok")
	if err := ledger.CreditBalanceMarketIdempotent(ctx, owner, "SPOT", "BI2XUSD", "1000", ""); err != nil {
		t.Fatal(err)
	}
	if err := ledger.LockBalanceMarket(ctx, owner, "SPOT", "BI2XUSD", "90"); err != nil {
		t.Fatal(err)
	}
	order := uniqueFillKey("owned-spot-fok")
	for i := 0; i < 2; i++ {
		if err := ledger.LockSpotFOKReservation(ctx, owner, "SPOT", "BI2XUSD", "102", order); err != nil {
			t.Fatal(err)
		}
	}
	assertBalance := func(total, locked string) {
		t.Helper()
		var gotTotal, gotLocked string
		err := pool.QueryRow(ctx, `SELECT "BI2XUSD"::text, "BI2XUSD_locked"::text
            FROM user_balances WHERE user_id = $1 AND market_type = 'SPOT'`, owner).
			Scan(&gotTotal, &gotLocked)
		if err != nil || gotTotal != total || gotLocked != locked {
			t.Fatalf("balance total/locked = %s/%s; want %s/%s; err=%v", gotTotal, gotLocked, total, locked, err)
		}
	}
	assertBalance("1000", "192")
	key := "spot-fok-reject:" + order + ":reject-unlock"
	release := func(amt string) error {
		return wallet.SettleFillIdempotent(ctx, key,
			[]FillLeg{{UserID: owner, Market: "SPOT", Asset: "BI2XUSD", Op: "unlock", Amount: amt}}, nil)
	}
	if err := release("100"); err == nil {
		t.Fatal("inexact terminal release accepted")
	}
	if err := ledger.UnlockBalanceMarket(ctx, owner, "SPOT", "BI2XUSD", "91"); err == nil {
		t.Fatal("pooled release exceeded the unowned hold")
	}
	assertBalance("1000", "192")
	if got := fillRowCount(t, pool, key); got != 0 {
		t.Fatalf("failed release created %d receipts", got)
	}
	for i := 0; i < 2; i++ {
		if err := release("102"); err != nil {
			t.Fatal(err)
		}
		assertBalance("1000", "90")
	}
	if got := fillRowCount(t, pool, key); got != 1 {
		t.Fatalf("want one receipt, got %d", got)
	}
	var remains string
	if err := pool.QueryRow(ctx, `SELECT remaining::text FROM spot_fok_reservations WHERE order_id = $1`, order).Scan(&remains); err != nil || remains != "0" {
		t.Fatalf("reservation remains %q, err=%v", remains, err)
	}
}

func TestSpotFOKOwnedReservationNormalSettlement(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	wallet := NewReferralRepo(pool, ledger)
	ctx := context.Background()
	owner := liveFixtureUser(t, pool, "owned-spot-fill")
	if err := ledger.CreditBalanceMarketIdempotent(ctx, owner, "SPOT", "BI2XUSD", "1000", ""); err != nil {
		t.Fatal(err)
	}
	if err := ledger.LockBalanceMarket(ctx, owner, "SPOT", "BI2XUSD", "90"); err != nil {
		t.Fatal(err)
	}
	order := uniqueFillKey("owned-spot-fill")
	if err := ledger.LockSpotFOKReservation(ctx, owner, "SPOT", "BI2XUSD", "102", order); err != nil {
		t.Fatal(err)
	}
	key := uniqueFillKey("owned-spot-settlement")
	legs := []FillLeg{
		{UserID: owner, Market: "SPOT", Asset: "BI2XUSD", Op: "settle_locked", Amount: "95", SpotFOKOrderID: order},
		{UserID: owner, Market: "SPOT", Asset: "BI2XUSD", Op: "unlock", Amount: "7", SpotFOKOrderID: order},
	}
	for i := 0; i < 2; i++ {
		if err := wallet.SettleFillIdempotent(ctx, key, legs, nil); err != nil {
			t.Fatal(err)
		}
	}
	var total, locked string
	err := pool.QueryRow(ctx, `SELECT "BI2XUSD"::text, "BI2XUSD_locked"::text
        FROM user_balances WHERE user_id = $1 AND market_type = 'SPOT'`, owner).Scan(&total, &locked)
	if err != nil || total != "905" || locked != "90" || fillRowCount(t, pool, key) != 1 {
		t.Fatalf("settlement total/locked = %s/%s, err=%v", total, locked, err)
	}
}

func TestSpotFOKOwnedReleaseKeyContract(t *testing.T) {
	leg := FillLeg{UserID: "synthetic-owner", Market: "SPOT", Asset: "BI2XUSD", Op: "unlock", Amount: "102"}
	key := "spot-fok-reject:synthetic-order:reject-unlock"
	if id, err := spotFOKRejectOrderID(key, []FillLeg{leg}, nil); id != "synthetic-order" || err != nil {
		t.Fatalf("valid owned release = %q, %v", id, err)
	}
	if id, err := spotFOKRejectOrderID("regular-settlement", []FillLeg{leg}, nil); id != "" || err != nil {
		t.Fatalf("ordinary settlement = %q, %v", id, err)
	}
	mismatched := leg
	mismatched.SpotFOKOrderID = "other-order"
	if _, err := spotFOKRejectOrderID(key, []FillLeg{mismatched}, nil); err == nil {
		t.Fatal("inconsistent order ownership must be refused")
	}
	if _, err := spotFOKRejectOrderID(key, []FillLeg{leg, leg}, nil); err == nil {
		t.Fatal("owned release must consist of exactly one leg")
	}
}
