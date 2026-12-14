package api

import (
	"context"
	"github.com/jackc/pgx/v5"
	"github.com/shopspring/decimal"
	"os"
	"testing"
	"time"
)

// REWARDS_TEST_DSN must identify a disposable database.
func TestRewardFillVolumeWithMissingMarketMakerOrder(t *testing.T) {
	dsn := os.Getenv("REWARDS_TEST_DSN")
	if dsn == "" {
		t.Skip("REWARDS_TEST_DSN not set")
	}
	ctx := context.Background()
	conn, err := pgx.Connect(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close(ctx)
	_, err = conn.Exec(ctx, `CREATE TEMP TABLE orders(id text, account_id text);
CREATE TEMP TABLE trades(id text, maker_order_id text, taker_order_id text, market text, price numeric, quantity numeric, executed_at timestamptz);
INSERT INTO orders VALUES ('user-order','user'),('self-order','user'),('other-order','other');
INSERT INTO trades VALUES
 ('mm-fill','missing-mm-order','user-order','FUTURES',10,3,now()-interval '3 minutes'),
 ('self-fill','self-order','user-order','FUTURES',10,100,now()-interval '2 minutes'),
 ('other-fill','other-order','user-order','FUTURES',10,2,now()-interval '1 minute'),
 ('spot-fill','other-order','user-order','SPOT',10,100,now()-interval '1 minute');`)
	if err != nil {
		t.Fatal(err)
	}
	var volume decimal.Decimal
	var reached *time.Time
	err = conn.QueryRow(ctx, fillSQL, "user", time.Now().Add(-time.Hour), time.Now().Add(time.Hour), decimal.NewFromInt(50)).Scan(&volume, &reached)
	if err != nil {
		t.Fatal(err)
	}
	if !volume.Equal(decimal.NewFromInt(50)) || reached == nil {
		t.Fatalf("volume=%s reached=%v, want 50 and completion", volume, reached)
	}
}

func TestRewardTerms(t *testing.T) {
	n := decimal.NewFromInt
	a := rewardTier{n(100), n(500), n(5), n(50000)}
	c := campaign{Title: "Example", Start: "2026-12-15", End: "2026-12-20", ID: "sample", TradeDays: 7, ClaimDays: 7, Asset: "USDC", Tiers: []rewardTier{a}}
	if !c.valid() {
		t.Fatal("valid campaign rejected")
	}
	c.Tiers = append(c.Tiers, a)
	if c.valid() {
		t.Fatal("overlap accepted")
	}
	c.Tiers = nil
	if c.valid() {
		t.Fatal("missing tiers accepted")
	}
	c.Tiers = []rewardTier{a}
	c.ClaimDays = 0
	if c.valid() {
		t.Fatal("invalid deadline accepted")
	}
}

func TestRewardsExpiry(t *testing.T) {
	start := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	p := participation{Activated: start, Offer: campaign{TradeDays: 7, ClaimDays: 7}}
	p.status(start.Add(168 * time.Hour))
	if p.Status != "Trading expired" {
		t.Fatal(p.Status)
	}
	done := start.Add(167 * time.Hour)
	p.Completed = &done
	p.status(done.Add(167 * time.Hour))
	if p.Status != "Ready to claim" {
		t.Fatal(p.Status)
	}
	p.status(done.Add(168 * time.Hour))
	if p.Status != "Voucher expired" {
		t.Fatal(p.Status)
	}
	p.Claimed = &done
	p.status(done.Add(240 * time.Hour))
	if p.Status != "Claimed" {
		t.Fatal(p.Status)
	}
}

func TestConcurrentCampaigns(t *testing.T) {
	n := decimal.NewFromInt
	a := campaign{ID: "first", Title: "First", Published: true, Start: "2026-12-01", End: "2026-12-15", TradeDays: 7, ClaimDays: 7, Asset: "USDC", Tiers: []rewardTier{{n(100), n(500), n(5), n(20000)}}}
	b := a
	b.ID = "second"
	b.Start = "2026-12-15"
	b.End = "2026-12-21"
	if !a.live(b.Start) || !b.live(a.End) || a.live(b.End) || b.live(a.Start) {
		t.Fatal("campaign windows must be independent and inclusive")
	}
	b.Published = false
	if b.live(a.End) || !a.live(a.End) {
		t.Fatal("hiding one offer must not affect others")
	}
}
