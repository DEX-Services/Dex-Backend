// Package partialpairmodel describes only the arithmetic proof obligation
// for a future versioned partial paired close. It has no runtime callers,
// database adapter, authorizations, order/funds mutations or release switch.
package partialpairmodel

import (
	"errors"
	"math"
	"math/big"
)

var (
	ErrScope   = errors.New("partial paired-close request shape not supported")
	ErrInexact = errors.New("partial paired-close cannot be represented without rounding")
	ErrFunding = errors.New("partial paired-close loss, cash or its own clearing is insufficient")
	ErrRange   = errors.New("partial paired-close outside exact model bounds")
)

const notionalDivisor int64 = 10_000_000_000

type Lot struct {
	Contract, Side, Owner, ID                                                  string
	Version, QuantityRaw, EntryPriceRaw, EntryBasisRaw, RiskRaw, FeeReserveRaw int64
	WalletTotalRaw, WalletLockedRaw                                            int64
}
type Pool struct {
	Contract                                                             string
	FundedRaw, PrincipalRaw, SurplusRaw, WalletTotalRaw, WalletLockedRaw int64
}
type Request struct {
	Market, MarginMode, OrderType, TimeInForce, MakerSide                                     string
	QuantityRaw, PriceRaw, LongLimitRaw, ShortLimitRaw, LongClosingFeeRaw, ShortClosingFeeRaw int64
	Long, Short                                                                               Lot
	Pool                                                                                      Pool
}
type LegProof struct {
	Before, Residual                                                 Lot
	ReleasedBasisRaw, ReleasedRiskRaw, ReleasedFeeReserveRaw, PnLRaw int64
}
type Proof struct {
	Long, Short           LegProof
	PoolBefore, PoolAfter Pool
	ExitNotionalRaw       int64
}

func z(x int64) *big.Int { return big.NewInt(x) }
func checked(x *big.Int) (int64, error) {
	if !x.IsInt64() {
		return 0, ErrRange
	}
	return x.Int64(), nil
}
func add(xs ...int64) (int64, error) {
	n := z(0)
	for _, x := range xs {
		n.Add(n, z(x))
	}
	return checked(n)
}
func sub(x, y int64) (int64, error) { return checked(new(big.Int).Sub(z(x), z(y))) }
func exact(x, m, d int64) (int64, error) {
	if x < 0 || m < 0 || d <= 0 {
		return 0, ErrRange
	}
	n := new(big.Int).Mul(z(x), z(m))
	rem := new(big.Int)
	n.QuoRem(n, z(d), rem)
	if rem.Sign() != 0 {
		return 0, ErrInexact
	}
	return checked(n)
}
func sameSum(x, y []int64) bool {
	a, b := z(0), z(0)
	for _, v := range x {
		a.Add(a, z(v))
	}
	for _, v := range y {
		b.Add(b, z(v))
	}
	return a.Cmp(b) == 0
}
func ratio(old, size, current int64) (released, remaining int64, e error) {
	released, e = exact(old, size, current)
	if e != nil {
		return 0, 0, e
	}
	if released < 0 || released > old {
		return 0, 0, ErrRange
	}
	return released, old - released, nil
}
func verifyLeg(old Lot, size, exitNotional int64) (LegProof, error) {
	var p LegProof
	if old.Version <= 0 || old.Version == math.MaxInt64 || old.QuantityRaw <= size || old.EntryPriceRaw <= 0 ||
		old.EntryBasisRaw <= 0 || old.RiskRaw <= 0 || old.FeeReserveRaw < 0 || old.WalletLockedRaw < 0 || old.WalletTotalRaw < old.WalletLockedRaw {
		return p, ErrScope
	}
	full, e := exact(old.QuantityRaw, old.EntryPriceRaw, notionalDivisor)
	if e != nil {
		return p, e
	}
	if full != old.EntryBasisRaw {
		return p, ErrScope
	}
	releasedBasis, residualBasis, e := ratio(full, size, old.QuantityRaw)
	if e != nil || releasedBasis <= 0 || residualBasis <= 0 {
		if e != nil {
			return p, e
		}
		return p, ErrRange
	}
	exactResidual, e := exact(old.QuantityRaw-size, old.EntryPriceRaw, notionalDivisor)
	if e != nil {
		return p, e
	}
	if exactResidual != residualBasis {
		return p, ErrInexact
	}
	releasedRisk, residualRisk, e := ratio(old.RiskRaw, size, old.QuantityRaw)
	if e != nil || releasedRisk <= 0 || residualRisk <= 0 {
		if e != nil {
			return p, e
		}
		return p, ErrRange
	}
	releasedFee, residualFee, e := ratio(old.FeeReserveRaw, size, old.QuantityRaw)
	if e != nil {
		return p, e
	}
	priorHold, e := add(old.RiskRaw, old.FeeReserveRaw)
	if e != nil {
		return p, e
	}
	releaseHold, e := add(releasedRisk, releasedFee)
	if e != nil {
		return p, e
	}
	if old.WalletLockedRaw < priorHold || releaseHold > priorHold {
		return p, ErrFunding
	}
	pnl, e := sub(exitNotional, releasedBasis)
	if old.Side == "SHORT" {
		pnl, e = sub(releasedBasis, exitNotional)
	}
	if e != nil {
		return p, e
	}
	if pnl < 0 && new(big.Int).Neg(z(pnl)).Cmp(z(releasedRisk)) > 0 {
		return p, ErrFunding
	}
	total, e := add(old.WalletTotalRaw, pnl)
	if e != nil {
		return p, e
	}
	held := old.WalletLockedRaw - releaseHold
	if total < held {
		return p, ErrFunding
	}
	residual := old
	residual.Version++
	residual.QuantityRaw -= size
	residual.EntryBasisRaw = residualBasis
	residual.RiskRaw = residualRisk
	residual.FeeReserveRaw = residualFee
	residual.WalletLockedRaw = held
	residual.WalletTotalRaw = total
	return LegProof{Before: old, Residual: residual, ReleasedBasisRaw: releasedBasis, ReleasedRiskRaw: releasedRisk, ReleasedFeeReserveRaw: releasedFee, PnLRaw: pnl}, nil
}

// Evaluate computes a proof-model comparison vector, not consent, an audit
// posting, a signed quote, a wallet command or an activation decision.
// Market identifiers here deliberately cover only the two rehearsal lanes.
func Evaluate(q Request) (Proof, error) {
	var p Proof
	if (q.Market != "BI2X-BI2XUSD" && q.Market != "BTC-BI2XUSD") ||
		q.MarginMode != "ISOLATED" || q.OrderType != "LIMIT" || q.TimeInForce != "GTC" || q.LongClosingFeeRaw != 0 || q.ShortClosingFeeRaw != 0 ||
		q.Long.Contract != q.Market || q.Short.Contract != q.Market || q.Pool.Contract != q.Market || q.Long.Side != "LONG" || q.Short.Side != "SHORT" ||
		q.Long.Owner == "" || q.Short.Owner == "" || q.Long.Owner == q.Short.Owner || q.Long.ID == "" || q.Short.ID == "" || q.Long.ID == q.Short.ID ||
		q.QuantityRaw <= 0 || q.PriceRaw <= 0 || q.LongLimitRaw <= 0 || q.ShortLimitRaw <= 0 ||
		q.LongLimitRaw > q.PriceRaw || q.ShortLimitRaw < q.PriceRaw ||
		((q.MakerSide != "LONG" || q.LongLimitRaw != q.PriceRaw) && (q.MakerSide != "SHORT" || q.ShortLimitRaw != q.PriceRaw)) {
		return p, ErrScope
	}
	x, e := exact(q.QuantityRaw, q.PriceRaw, notionalDivisor)
	if e != nil || x <= 0 {
		if e != nil {
			return p, e
		}
		return p, ErrRange
	}
	l, e := verifyLeg(q.Long, q.QuantityRaw, x)
	if e != nil {
		return p, e
	}
	s, e := verifyLeg(q.Short, q.QuantityRaw, x)
	if e != nil {
		return p, e
	}
	pool := q.Pool
	if pool.FundedRaw <= 0 || pool.PrincipalRaw < 0 || pool.PrincipalRaw > pool.FundedRaw || pool.SurplusRaw < 0 {
		return p, ErrScope
	}
	prior, e := add(pool.PrincipalRaw, pool.SurplusRaw)
	if e != nil {
		return p, e
	}
	if prior != pool.WalletTotalRaw || prior != pool.WalletLockedRaw {
		return p, ErrFunding
	}
	net, e := add(l.PnLRaw, s.PnLRaw)
	if e != nil {
		return p, e
	}
	if net > prior {
		return p, ErrFunding
	}
	if net >= 0 {
		spendSurplus := min(pool.SurplusRaw, net)
		pool.SurplusRaw -= spendSurplus
		pool.PrincipalRaw -= net - spendSurplus
	} else {
		reclaim, e := sub(0, net)
		if e != nil {
			return p, e
		}
		restorePrincipal := min(pool.FundedRaw-pool.PrincipalRaw, reclaim)
		pool.PrincipalRaw += restorePrincipal
		pool.SurplusRaw, e = add(pool.SurplusRaw, reclaim-restorePrincipal)
		if e != nil {
			return p, e
		}
	}
	amount, e := add(pool.PrincipalRaw, pool.SurplusRaw)
	if e != nil {
		return p, e
	}
	pool.WalletTotalRaw, pool.WalletLockedRaw = amount, amount
	if !sameSum([]int64{q.Long.WalletTotalRaw, q.Short.WalletTotalRaw, q.Pool.WalletTotalRaw},
		[]int64{l.Residual.WalletTotalRaw, s.Residual.WalletTotalRaw, pool.WalletTotalRaw}) {
		return p, ErrRange
	}
	return Proof{Long: l, Short: s, PoolBefore: q.Pool, PoolAfter: pool, ExitNotionalRaw: x}, nil
}
