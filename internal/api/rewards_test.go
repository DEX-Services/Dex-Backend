package api

import (
	"github.com/shopspring/decimal"
	"testing"
)

func TestRewardTerms(t *testing.T) {
	n := decimal.NewFromInt
	a := rewardTier{n(100), n(500), n(5), n(50000)}
	c := campaign{Title: "Example", Start: "2026-12-15", End: "2026-12-20", Deadline: "2027-01-20", Asset: "USDC", Tiers: []rewardTier{a}}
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
	c.Deadline = "2026-12-19"
	if c.valid() {
		t.Fatal("invalid deadline accepted")
	}
}
