//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"math"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

// The HTTP caller refers to this scope by ID, but cannot construct it or
// choose ledger deltas. Only the separate trusted synthetic matching writer
// records execution evidence. Real matching-service write authority and
// authenticated durable provenance remain rollout gates.
type f2Match struct {
	Symbol                   string `json:"symbol"`
	BuyOrderID               string `json:"buyOrderId"`
	SellOrderID              string `json:"sellOrderId"`
	BuyLotID                 string `json:"buyLotId"`
	SellLotID                string `json:"sellLotId"`
	QtyRaw                   int64  `json:"qtyRaw"`
	PriceRaw                 int64  `json:"priceRaw"`
	MakerSide                string `json:"makerSide"`
	BuyVersion               int64  `json:"buyVersion"`
	SellVersion              int64  `json:"sellVersion"`
	BuyReduce                bool   `json:"buyReduce"`
	SellReduce               bool   `json:"sellReduce"`
	Mode                     string `json:"mode,omitempty"`
	ForcedSide               string `json:"forcedSide,omitempty"`
	IncidentID               string `json:"incidentId,omitempty"`
	NormalExecutionExhausted bool   `json:"normalExecutionExhausted,omitempty"`
	MarkPriceRaw             int64  `json:"markPriceRaw,omitempty"`
	ObservedAtUnixNano       int64  `json:"observedAtUnixNano,omitempty"`
	PolicyID                 string `json:"policyId,omitempty"`
}
type f2ExecutionLeg struct {
	order                                                       f2Order
	lot                                                         f2Lot
	owner, side, lotID                                          string
	reduce, force                                               bool
	version, quantity, price, notional, risk, fee, opening, pnl int64
	roleFee, forceFee, leftRisk, leftFee, leftOpening           int64
}

func (s *FuturesV2Store) checkOpening(ctx context.Context, tx pgx.Tx, x *f2ExecutionLeg, market string, isMaker bool) error {
	o := x.order
	if o.symbol != market || o.state != "OPEN" || o.version != x.version || o.version == math.MaxInt64 || o.side != x.side || x.quantity > o.qty ||
		x.price > o.ceiling || (o.side == "LONG" && x.price > o.limit) || (o.side == "SHORT" && x.price < o.limit) || !s.allowed[o.user] {
		return w.ErrConflict
	}
	p, e := f2LoadPolicy(ctx, tx, o.policy)
	if e != nil {
		return e
	}
	if p.symbol != market || (p.account != "" && p.account != o.user) {
		return w.ErrConflict
	}
	x.risk, e = f2MulDiv(x.notional, 1, o.leverage, true)
	if e != nil || x.risk <= 0 {
		return w.ErrInvalid
	}
	x.fee, e = f2MulDiv(x.notional, p.reserve, f2Rate, true)
	if e != nil {
		return e
	}
	rate := p.taker
	if isMaker {
		rate = p.maker
	}
	x.roleFee, e = f2MulDiv(x.notional, rate, f2Rate, true)
	if e != nil {
		return e
	}
	remain := o.qty - x.quantity
	if remain > 0 {
		x.leftRisk, x.leftFee, x.leftOpening, e = f2Bound(remain, o.ceiling, o.leverage, p)
		if e != nil {
			return e
		}
	}
	if x.risk > o.risk || x.leftRisk > o.risk-x.risk || x.fee > o.fee || x.leftFee > o.fee-x.fee ||
		x.roleFee > o.opening || x.leftOpening > o.opening-x.roleFee {
		return w.ErrUnfunded
	}
	return nil
}
func f2CheckReduction(ctx context.Context, tx pgx.Tx, x *f2ExecutionLeg, market string, isMaker, forcedMatch, actualGap bool) error {
	l := x.lot
	if l.symbol != market || l.version != x.version || l.version == math.MaxInt64 || x.side == l.side || x.quantity > l.qty || l.qty <= 0 {
		return w.ErrConflict
	}
	p, e := f2LoadPolicy(ctx, tx, l.policy)
	if e != nil {
		return e
	}
	if p.symbol != market || (p.account != "" && p.account != l.user) {
		return w.ErrConflict
	}
	// Floor partial allocations and carry the final exact residual with the
	// lot. A leg that cannot represent a nonzero risk amount at wallet precision
	// is refused rather than borrowing the other side's dust.
	x.risk, e = f2MulDiv(l.risk, x.quantity, l.qty, false)
	if e != nil || x.risk <= 0 {
		return w.ErrInvalid
	}
	x.fee, e = f2MulDiv(l.fee, x.quantity, l.qty, false)
	if e != nil {
		return e
	}
	entry, e := f2MulDiv(l.entry, x.quantity, l.qty, false)
	if e != nil || entry <= 0 {
		return w.ErrInvalid
	}
	x.opening = entry // allocated original entry notional; never mark in fee basis
	x.pnl = x.notional - entry
	if l.side == "SHORT" {
		x.pnl = -x.pnl
	}
	if x.pnl < 0 && -x.pnl > x.risk && !(x.force && actualGap) {
		return w.ErrUnfunded
	}
	if x.force {
		if x.pnl >= 0 || (!actualGap && -x.pnl != x.risk) || (actualGap && -x.pnl <= x.risk) {
			return w.ErrConflict
		}
		x.forceFee, e = f2MulDiv(entry, p.bankruptcy, f2Rate, false)
		if e != nil || x.forceFee > x.fee {
			return w.ErrUnfunded
		}
	} else if !forcedMatch {
		rate := p.taker
		if isMaker {
			rate = p.maker
		}
		x.roleFee, e = f2MulDiv(x.notional, rate, f2Rate, true)
		if e != nil {
			return e
		}
	}
	return nil
}
func (s *FuturesV2Store) applyOpening(ctx context.Context, tx pgx.Tx, x *f2ExecutionLeg, effect string) error {
	o := x.order
	release, e := f2Sum(o.risk-x.risk-x.leftRisk, o.fee-x.fee-x.leftFee, o.opening-x.roleFee-x.leftOpening, x.roleFee)
	if e != nil {
		return e
	}
	if e = s.wallet(ctx, tx, o.user, -x.roleFee, -release, "opening-fee-and-slack", o.id); e != nil {
		return e
	}
	if e = s.feeOnly(ctx, tx, o.user, effect, "futures", x.roleFee); e != nil {
		return e
	}
	state := "OPEN"
	if o.qty == x.quantity {
		state = "FILLED"
	}
	if _, e = tx.Exec(ctx, `UPDATE futures_v2_orders SET version=version+1,risk_raw=$2,fee_raw=$3,opening_raw=$4,qty_raw=$5,state=$6 WHERE order_id=$1`,
		o.id, x.leftRisk, x.leftFee, x.leftOpening, o.qty-x.quantity, state); e != nil {
		return e
	}
	_, e = tx.Exec(ctx, `INSERT INTO futures_v2_lots(lot_id,user_id,symbol,side,version,risk_raw,fee_raw,qty_raw,entry_notional_raw,policy_id)
 VALUES($1,$2,$3,$4,1,$5,$6,$7,$8,$9)`, x.lotID, o.user, o.symbol, o.side, x.risk, x.fee, x.quantity, x.notional, o.policy)
	return e
}
func (s *FuturesV2Store) applyReduction(ctx context.Context, tx pgx.Tx, x *f2ExecutionLeg, effect string) error {
	l := x.lot
	// Trading PnL has already been limited to the risk-bearing principal.
	// In a voluntary close, release only this lot's allocated fee reserve
	// first; the ordinary charge comes from the resulting available cash.
	// Forced fees instead pay directly from this isolated reserve.
	if e := s.wallet(ctx, tx, l.user, x.pnl, -x.risk, "close-risk-and-pnl", l.id); e != nil {
		return e
	}
	if x.fee > 0 {
		if e := s.wallet(ctx, tx, l.user, -x.forceFee, -x.fee, "fee-reserve-disposition", l.id); e != nil {
			return e
		}
	}
	if x.roleFee > 0 {
		if e := s.wallet(ctx, tx, l.user, -x.roleFee, 0, "ordinary-closing-fee", l.id); e != nil {
			return e
		}
		if e := s.feeOnly(ctx, tx, l.user, effect, "futures", x.roleFee); e != nil {
			return e
		}
	}
	if x.forceFee > 0 {
		if e := s.feeOnly(ctx, tx, l.user, effect, "liquidation", x.forceFee); e != nil {
			return e
		}
	}

	_, e := tx.Exec(ctx, `UPDATE futures_v2_lots SET version=version+1,risk_raw=risk_raw-$2,fee_raw=fee_raw-$3,qty_raw=qty_raw-$4,
 entry_notional_raw=entry_notional_raw-$5 WHERE lot_id=$1`, l.id, x.risk, x.fee, x.quantity, x.opening)
	return e
}
func (s *FuturesV2Store) execute(ctx context.Context, tx pgx.Tx, c w.Command, r *w.Receipt, gap *f2GapBooking) error {
	if !f2NoneMoney(c) || !f2ID.MatchString(c.EvidenceID) || c.ExpectedVersion != 0 || c.UserID != "" || c.OrderID != "" || c.PolicyID != "" {
		return w.ErrInvalid
	}
	var m f2Match
	if e := f2Evidence(ctx, tx, c.EvidenceID, "matching", &m); e != nil {
		return e
	}
	if m.Symbol != c.Symbol || m.QtyRaw <= 0 || m.PriceRaw <= 0 || m.BuyVersion < 1 || m.SellVersion < 1 ||
		!f2ID.MatchString(m.BuyLotID) || !f2ID.MatchString(m.SellLotID) || m.BuyLotID == m.SellLotID ||
		(m.MakerSide != "BUY" && m.MakerSide != "SELL") {
		return w.ErrInvalid
	}
	gate, e := f2WindowRisk(ctx, tx, c.Symbol)
	if e != nil {
		return e
	}
	if gate.Restricted && (!m.BuyReduce || !m.SellReduce) {
		return w.ErrConflict
	}
	actualGap := m.Mode == "bankruptcy-gap"
	if actualGap {
		var abandoned bool
		if e = tx.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM futures_v2_window_gap_abandoned WHERE evidence_id=$1)", c.EvidenceID).Scan(&abandoned); e != nil {
			return e
		}
		if abandoned {
			return w.ErrConflict
		}
	}
	if c.WindowVersion > 0 && (!gate.Restricted || !m.BuyReduce || !m.SellReduce || actualGap) {
		return w.ErrConflict
	}
	if gate.Restricted && !actualGap && c.WindowVersion == 0 {
		strict, e := f2GapEnabled(ctx, tx, c.Symbol)
		if e != nil {
			return e
		}
		if strict {
			return w.ErrConflict
		}
	}
	forced := m.Mode == "bankruptcy-adl" || actualGap
	if forced {
		if !m.BuyReduce || !m.SellReduce || m.NormalExecutionExhausted == actualGap ||
			(m.ForcedSide != "BUY" && m.ForcedSide != "SELL") || !f2ID.MatchString(c.IncidentID) || m.IncidentID != c.IncidentID {
			return w.ErrInvalid
		}
	} else if (m.Mode != "" && m.Mode != "voluntary") || m.ForcedSide != "" || c.IncidentID != "" || m.IncidentID != "" {
		return w.ErrInvalid
	}
	mark := m.MarkPriceRaw != 0 || m.ObservedAtUnixNano != 0 || m.PolicyID != ""
	if mark && (!forced || m.MarkPriceRaw <= 0 || m.ObservedAtUnixNano <= 0 || !f2ID.MatchString(m.PolicyID)) {
		return w.ErrInvalid
	}
	n, e := f2MulDiv(m.QtyRaw, m.PriceRaw, f2NotionalDen, false)
	if e != nil || n <= 0 {
		return w.ErrInvalid
	}
	// Amounts converted once for both matching sides. At nonrepresentable
	// price/qty the identical floored notional feeds both roles.
	buy := f2ExecutionLeg{side: "LONG", lotID: m.BuyLotID, reduce: m.BuyReduce, force: m.ForcedSide == "BUY", version: m.BuyVersion, quantity: m.QtyRaw, price: m.PriceRaw, notional: n}
	sell := f2ExecutionLeg{side: "SHORT", lotID: m.SellLotID, reduce: m.SellReduce, force: m.ForcedSide == "SELL", version: m.SellVersion, quantity: m.QtyRaw, price: m.PriceRaw, notional: n}
	legs := []*f2ExecutionLeg{&buy, &sell}
	for i, x := range legs {
		id, role := m.BuyOrderID, "BUY"
		if i == 1 {
			id, role = m.SellOrderID, "SELL"
		}
		if x.reduce {
			if id != "" {
				return w.ErrInvalid
			}
			x.lot, e = f2LoadLot(ctx, tx, x.lotID)
			if e != nil {
				return e
			}
			x.owner = x.lot.user
			if !s.allowed[x.owner] {
				return w.ErrConflict
			}
			e = f2CheckReduction(ctx, tx, x, m.Symbol, m.MakerSide == role, forced, actualGap)
		} else {
			if !f2ID.MatchString(id) {
				return w.ErrInvalid
			}
			x.order, e = f2LoadOrder(ctx, tx, id)
			if e != nil {
				return e
			}
			x.owner = x.order.user
			e = s.checkOpening(ctx, tx, x, m.Symbol, m.MakerSide == role)
		}
		if e != nil {
			return e
		}
	}
	if buy.owner == sell.owner {
		return w.ErrConflict
	}
	if mark {
		d := &buy
		if sell.force {
			d = &sell
		}
		if e = f2CheckGapMark(ctx, tx, m, d); e != nil {
			return e
		}
	}
	// Ordinary clearing is separately opted-in custody, not the bankruptcy
	// or window backstop. Forced fills remain strictly equal and opposite.
	if buy.pnl != -sell.pnl {
		if forced {
			return w.ErrUnfunded
		}
		if e = s.applyOrdinaryClearing(ctx, tx, c, &buy, &sell); e != nil {
			return e
		}
	}
	if actualGap {
		debtor, winner := &buy, &sell
		if sell.force {
			debtor, winner = &sell, &buy
		}
		*gap, e = f2PrepareGap(ctx, tx, c, m, debtor, winner)
		if e != nil {
			return e
		}
	}
	for _, x := range legs {
		if x.reduce {
			e = s.applyReduction(ctx, tx, x, c.EffectID)
		} else {
			e = s.applyOpening(ctx, tx, x, c.EffectID)
		}
		if e != nil {
			return e
		}
	}
	if e = f2Claim(ctx, tx, f2ProofLabel("execution", c.EvidenceID), c.EffectID, c.Symbol); e != nil {
		return e
	}
	r.Version = max(buy.version, sell.version) + 1
	r.RevenueRaw, e = f2Sum(buy.roleFee, buy.forceFee, sell.roleFee, sell.forceFee)
	return e
}
