package repo

import (
	"context"
	"testing"
)

func TestFundingBatchGuards(t *testing.T) {
	a := FillLeg{UserID: "a", Market: "FUTURES", Asset: "BI2XUSD", Op: "debit", Amount: "10"}
	b := FillLeg{UserID: "b", Market: "FUTURES", Asset: "BI2XUSD", Op: "credit", Amount: "10"}
	if err := validateFundingBatch([]FillLeg{a, b}, nil); err != nil {
		t.Fatal(err)
	}
	for _, leg := range []FillLeg{
		{UserID: "a", Market: "FUTURES", Asset: "BI2XUSD", Op: "credit", Amount: "10"},
		{UserID: "b", Market: "SPOT", Asset: "BI2XUSD", Op: "credit", Amount: "10"},
		{UserID: "b", Market: "FUTURES", Asset: "USDC", Op: "credit", Amount: "10"},
		{UserID: "b", Market: "FUTURES", Asset: "BI2XUSD", Op: "credit", Amount: "11"},
		{UserID: "b", Market: "FUTURES", Asset: "BI2XUSD", Op: "unlock", Amount: "10"},
	} {
		if validateFundingBatch([]FillLeg{a, leg}, nil) == nil {
			t.Fatalf("accepted %+v", leg)
		}
	}
	if validateFundingBatch([]FillLeg{a, b}, []FillFee{{}}) == nil {
		t.Fatal("accepted fee")
	}
}

func TestFundingBatchAtomicReplayAndBackfill(t *testing.T) {
	pool := tempFillPool(t)
	ledger := NewLedgerRepo(pool)
	refs := NewReferralRepo(pool, ledger)
	ctx := context.Background()
	payer := fillUser(t, pool, ledger, "fundpayer", "1000")
	recipient := fillUser(t, pool, ledger, "fundrecipient", "250")
	lockFunds(t, pool, ledger, payer, "900")
	if err := ledger.RecordBackfillFailure(ctx, payer, "FUTURES", "BI2XUSD", "0.001", "test"); err != nil {
		t.Fatal(err)
	}
	key := "funding:" + uniqueFillKey("once")
	pay := func(amount string) error {
		return refs.SettleFillIdempotent(ctx, key, []FillLeg{
			{UserID: recipient, Market: "FUTURES", Asset: "BI2XUSD", Op: "credit", Amount: amount},
			{UserID: payer, Market: "FUTURES", Asset: "BI2XUSD", Op: "debit", Amount: amount},
		}, nil)
	}
	if pay("101") == nil || fillRowCount(t, pool, key) != 0 {
		t.Fatal("charged reserved funds")
	}
	if got, _ := fillBalances(t, pool, recipient); got != "250" {
		t.Fatal("partial credit", got)
	}
	for i := 0; i < 2; i++ {
		if err := pay("100"); err != nil {
			t.Fatal(err)
		}
	}
	if pay("99") == nil {
		t.Fatal("accepted conflicting retry")
	}
	if total, locked := fillBalances(t, pool, payer); total != "900" || locked != "900" {
		t.Fatal(total, locked)
	}
	if got, _ := fillBalances(t, pool, recipient); got != "350" {
		t.Fatal(got)
	}
	pending, err := ledger.PendingBackfillFailures(ctx)
	if err != nil {
		t.Fatal(err)
	}
	for _, v := range pending {
		if v.UserID == payer {
			t.Fatal("stale payer snapshot")
		}
	}
	restored, err := ledger.AllNonzeroBalances(ctx)
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, v := range restored {
		if v.Market != "FUTURES" || v.Asset != "BI2XUSD" {
			continue
		}
		if v.UserID == payer {
			t.Fatal("reserved funds in backfill")
		}
		if v.UserID == recipient && v.Amount == "350" {
			found = true
		}
	}
	if !found {
		t.Fatal("funded recipient missing from backfill")
	}
}
