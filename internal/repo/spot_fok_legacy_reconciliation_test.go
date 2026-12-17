package repo

import (
	"context"
	"errors"
	"testing"
)

func TestLegacySpotFOKAcquisitionReceiptIsDiagnosticOnly(t *testing.T) {
	leg := FillLeg{UserID: "fixture-owner", Market: "SPOT", Asset: "BI2XUSD", Amount: "102", Op: "unlock"}
	matching := walletLockFingerprint(leg.UserID, leg.Market, leg.Asset, leg.Amount)
	different := walletLockFingerprint(leg.UserID, leg.Market, leg.Asset, "101")
	if err := classifyLegacySpotFOKProof(leg, &matching); !errors.Is(err, errSpotFOKLegacyReceipt) {
		t.Fatalf("matching original receipt must remain blocked for independent reconciliation, got %v", err)
	}
	for _, receipt := range []*string{nil, &different} {
		if err := classifyLegacySpotFOKProof(leg, receipt); !errors.Is(err, errSpotFOKLegacyUnknown) {
			t.Fatalf("missing/mixed evidence must remain blocked, got %v", err)
		}
	}
}

func TestLegacySpotFOKReconciliationLeavesUnprovenHoldsIntact(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	wallet := NewReferralRepo(pool, ledger)
	ctx := context.Background()
	owner := liveFixtureUser(t, pool, "legacy-spot-reconciliation")
	if err := ledger.CreditBalanceMarketIdempotent(ctx, owner, "SPOT", "BI2XUSD", "1000", ""); err != nil {
		t.Fatal(err)
	}
	legacyOrder := uniqueFillKey("legacy-order")
	if err := ledger.LockBalanceMarketIdempotent(ctx, owner, "SPOT", "BI2XUSD", "102", legacyOrder); err != nil {
		t.Fatal(err)
	}
	otherOrder := uniqueFillKey("independent-order")
	if err := ledger.LockSpotFOKReservation(ctx, owner, "SPOT", "BI2XUSD", "90", otherOrder); err != nil {
		t.Fatal(err)
	}
	release := []FillLeg{{UserID: owner, Market: "SPOT", Asset: "BI2XUSD", Amount: "102", Op: "unlock"}}
	for _, tc := range []struct {
		orderID string
		want    error
	}{
		{legacyOrder, errSpotFOKLegacyReceipt},
		{uniqueFillKey("missing-old-order"), errSpotFOKLegacyUnknown},
	} {
		key := "spot-fok-reject:" + tc.orderID + ":reject-unlock"
		for i := 0; i < 2; i++ {
			if err := wallet.SettleFillIdempotent(ctx, key, release, nil); !errors.Is(err, tc.want) {
				t.Fatalf("attempt %d: want %v, got %v", i, tc.want, err)
			}
		}
		if count := fillRowCount(t, pool, key); count != 0 {
			t.Fatalf("blocked release has %d applied receipts", count)
		}
	}
	var total, locked, otherRemaining string
	var createdLegacyProof bool
	err := pool.QueryRow(ctx, `SELECT b."BI2XUSD"::text, b."BI2XUSD_locked"::text, other.remaining::text,
        EXISTS(SELECT 1 FROM spot_fok_reservations WHERE order_id=$3)
        FROM user_balances b JOIN spot_fok_reservations other ON other.order_id=$2
        WHERE b.user_id=$1 AND b.market_type='SPOT'`, owner, otherOrder, legacyOrder).
		Scan(&total, &locked, &otherRemaining, &createdLegacyProof)
	if err != nil || total != "1000" || locked != "192" || otherRemaining != "90" || createdLegacyProof {
		t.Fatalf("blocked releases changed custody: %s/%s, other %s, created proof %v; err=%v", total, locked, otherRemaining, createdLegacyProof, err)
	}
}
