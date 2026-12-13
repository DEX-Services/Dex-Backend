package api

import (
	"github.com/shopspring/decimal"
	"testing"
	"time"
)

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
