package partialpairmodel

import (
	"errors"
	"math"
	"testing"
)

const unit int64 = 1_000_000
const px int64 = 100_000_000
const qty int64 = 100_000_000

func testcase(m string) Request {
	return Request{Market: m, MarginMode: "ISOLATED", OrderType: "LIMIT", TimeInForce: "GTC", MakerSide: "LONG",
		QuantityRaw: qty / 2, PriceRaw: 110 * px, LongLimitRaw: 110 * px, ShortLimitRaw: 112 * px,
		Long: Lot{Contract: m, Side: "LONG", ID: "long:demo", Owner: "demo-A", Version: 1, QuantityRaw: qty, EntryPriceRaw: 80 * px,
			EntryBasisRaw: 80 * unit, RiskRaw: 20 * unit, FeeReserveRaw: 2 * unit, WalletTotalRaw: 50 * unit, WalletLockedRaw: 22 * unit},
		Short: Lot{Contract: m, Side: "SHORT", ID: "short:demo", Owner: "demo-B", Version: 1, QuantityRaw: qty, EntryPriceRaw: 100 * px,
			EntryBasisRaw: 100 * unit, RiskRaw: 20 * unit, FeeReserveRaw: 2 * unit, WalletTotalRaw: 50 * unit, WalletLockedRaw: 22 * unit},
		Pool: Pool{Contract: m, FundedRaw: 40 * unit, PrincipalRaw: 40 * unit, WalletTotalRaw: 40 * unit, WalletLockedRaw: 40 * unit},
	}
}
func TestExactHalfPairProof(t *testing.T) {
	for _, m := range []string{"BI2X-BI2XUSD", "BTC-BI2XUSD"} {
		q := testcase(m)
		p, e := Evaluate(q)
		if e != nil {
			t.Fatal(m, e)
		}
		if p.Long.PnLRaw != 15*unit || p.Short.PnLRaw != -5*unit || p.PoolAfter.WalletTotalRaw != 30*unit ||
			p.Long.Residual.WalletTotalRaw != 65*unit || p.Short.Residual.WalletTotalRaw != 45*unit ||
			p.Long.ReleasedBasisRaw != 40*unit || p.Short.ReleasedBasisRaw != 50*unit || p.ExitNotionalRaw != 55*unit {
			t.Fatal("cash or P&L mismatch")
		}
		for _, leg := range []LegProof{p.Long, p.Short} {
			if leg.Residual.ID != leg.Before.ID || leg.Residual.Owner != leg.Before.Owner || leg.Residual.Contract != m ||
				leg.Residual.Version != 2 || leg.Residual.QuantityRaw != qty/2 || leg.ReleasedRiskRaw != 10*unit || leg.ReleasedFeeReserveRaw != unit ||
				leg.Residual.RiskRaw != 10*unit || leg.Residual.FeeReserveRaw != unit || leg.Residual.WalletLockedRaw != 11*unit {
				t.Fatal("lost residual ownership, collateral or revision")
			}
		}
		if a, e := Evaluate(q); e != nil || a != p {
			t.Fatal("pure comparison not deterministic")
		}
	}
}
func TestResidualBasisConservationOnTwoDistinctSlices(t *testing.T) {
	q := testcase("BI2X-BI2XUSD")
	p, e := Evaluate(q)
	if e != nil {
		t.Fatal(e)
	}
	old := q.Long
	q.Long, q.Short, q.Pool = p.Long.Residual, p.Short.Residual, p.PoolAfter
	q.QuantityRaw = qty / 4
	p2, e := Evaluate(q)
	if e != nil {
		t.Fatal(e)
	}
	if p2.Long.Before.Version != 2 || p2.Long.Residual.Version != 3 || p2.Long.Residual.QuantityRaw != qty/4 ||
		p.Long.ReleasedBasisRaw+p2.Long.ReleasedBasisRaw+p2.Long.Residual.EntryBasisRaw != old.EntryBasisRaw ||
		p.Long.ReleasedRiskRaw+p2.Long.ReleasedRiskRaw+p2.Long.Residual.RiskRaw != old.RiskRaw ||
		p.Long.ReleasedFeeReserveRaw+p2.Long.ReleasedFeeReserveRaw+p2.Long.Residual.FeeReserveRaw != old.FeeReserveRaw {
		t.Fatal("position basis or hold cannot be independently reconstructed")
	}
}
func TestSameContractPoolUsesKnownPrincipalAndSurplusOrder(t *testing.T) {
	q := testcase("BI2X-BI2XUSD")
	q.Long.EntryPriceRaw, q.Short.EntryPriceRaw = 100*px, 80*px
	q.Long.EntryBasisRaw, q.Short.EntryBasisRaw = 100*unit, 80*unit
	q.Short.RiskRaw, q.Short.WalletLockedRaw = 40*unit, 42*unit
	q.Pool = Pool{Contract: q.Market, FundedRaw: 100 * unit, PrincipalRaw: 95 * unit, WalletTotalRaw: 95 * unit, WalletLockedRaw: 95 * unit}
	p, e := Evaluate(q)
	if e != nil {
		t.Fatal(e)
	}
	if p.Long.PnLRaw != 5*unit || p.Short.PnLRaw != -15*unit || p.PoolAfter.PrincipalRaw != 100*unit ||
		p.PoolAfter.SurplusRaw != 5*unit || p.PoolAfter.WalletLockedRaw != 105*unit ||
		p.Short.Residual.RiskRaw != 20*unit || p.Short.Residual.WalletLockedRaw != 21*unit || p.Short.Residual.WalletTotalRaw != 35*unit {
		t.Fatal("positive cash returned to the wrong backing bucket")
	}
}
func TestPartialModelFailsClosedOnDustFundingAndScope(t *testing.T) {
	cases := []struct {
		name     string
		edit     func(*Request)
		expected error
	}{
		{"entry basis dust", func(q *Request) { q.Long.EntryPriceRaw = 1_000_000_100; q.Long.EntryBasisRaw = 10_000_001 }, ErrInexact},
		{"locked risk dust", func(q *Request) { q.Long.RiskRaw++; q.Long.WalletLockedRaw++ }, ErrInexact},
		{"locked fee dust", func(q *Request) { q.Short.FeeReserveRaw++; q.Short.WalletLockedRaw++ }, ErrInexact},
		{"one atom short", func(q *Request) {
			q.Pool.PrincipalRaw = 10*unit - 1
			q.Pool.WalletTotalRaw = 10*unit - 1
			q.Pool.WalletLockedRaw = 10*unit - 1
		}, ErrFunding},
		{"per leg loss outside released risk", func(q *Request) { q.Short.RiskRaw = 8 * unit; q.Short.WalletLockedRaw = 10 * unit }, ErrFunding},
		{"unsupported full position", func(q *Request) { q.QuantityRaw = qty }, ErrScope},
		{"wrong contract clearing", func(q *Request) { q.Pool.Contract = "BTC-BI2XUSD" }, ErrScope},
		{"wrong owner pairing", func(q *Request) { q.Short.Owner = q.Long.Owner }, ErrScope},
		{"bad lot version", func(q *Request) { q.Long.Version = math.MaxInt64 }, ErrScope},
		{"nonzero fee", func(q *Request) { q.ShortClosingFeeRaw = 1 }, ErrScope},
		{"wrong maker price", func(q *Request) { q.LongLimitRaw-- }, ErrScope},
		{"cross margin", func(q *Request) { q.MarginMode = "CROSS" }, ErrScope},
		{"market order", func(q *Request) { q.OrderType = "MARKET" }, ErrScope},
		{"result overflow", func(q *Request) {
			q.PriceRaw = math.MaxInt64
			q.LongLimitRaw = math.MaxInt64
			q.ShortLimitRaw = math.MaxInt64
			q.QuantityRaw = 9_000_000_000_000_000_000
		}, ErrRange},
	}
	for _, a := range cases {
		t.Run(a.name, func(t *testing.T) {
			q := testcase("BI2X-BI2XUSD")
			a.edit(&q)
			p, e := Evaluate(q)
			if !errors.Is(e, a.expected) || p != (Proof{}) {
				t.Fatalf("wanted no proof and %v, got %v", a.expected, e)
			}
		})
	}
}
