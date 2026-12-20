//go:build bitdx_isolated_lab

package repo

import (
	"context"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

type f2Historical struct {
	IncidentID       string `json:"incidentId"`
	Symbol           string `json:"symbol"`
	Debtor           string `json:"debtor"`
	Beneficiary      string `json:"beneficiary"`
	Side             string `json:"side"`
	ExecutedFillID   string `json:"executedFillId"`
	QtyRaw           int64  `json:"qtyRaw"`
	PriceRaw         int64  `json:"priceRaw"`
	EntryNotionalRaw int64  `json:"entryNotionalRaw"`
	RiskRaw          int64  `json:"riskRaw"`
	WindowID         string `json:"windowId,omitempty"`
	EventSequence    int64  `json:"sequence,omitempty"`
	Committed        bool   `json:"committed"`
}
type f2FundingEvidence struct {
	IncidentID              string `json:"incidentId"`
	Symbol                  string `json:"symbol"`
	Account                 string `json:"account"`
	Kind                    string `json:"kind"`
	SourceRef               string `json:"sourceRef"`
	FundedRaw               int64  `json:"fundedRaw"`
	PendingPositiveRealized bool   `json:"pendingPositiveRealized"`
	NotYetCredited          bool   `json:"notYetCredited"`
	IndependentlyExecuted   bool   `json:"independentlyExecuted"`
	TreasuryAllocation      bool   `json:"treasuryAllocation"`
}
type f2Funding struct {
	id, user, kind           string
	remaining, version, take int64
}

func (s *FuturesV2Store) recover(ctx context.Context, tx pgx.Tx, c w.Command, r *w.Receipt) error {
	if !f2NoneMoney(c) || c.ExpectedVersion < 1 || !f2ID.MatchString(c.EvidenceID) || !f2ID.MatchString(c.IncidentID) || c.OrderID != "" || c.UserID != "" || c.PolicyID != "" {
		return w.ErrInvalid
	}
	var h f2Historical
	if e := f2Evidence(ctx, tx, c.EvidenceID, "historical-deficit", &h); e != nil {
		return e
	}
	var symbol, debtor, beneficiary, policy, state string
	var loss, cap, version int64
	var enabled bool
	err := tx.QueryRow(ctx, `SELECT symbol,debtor_user_id,beneficiary_user_id,loss_raw,cap_rate_raw,cap_enabled,policy_id,state,version
   FROM futures_v2_incidents WHERE incident_id=$1 FOR UPDATE`, c.IncidentID).
		Scan(&symbol, &debtor, &beneficiary, &loss, &cap, &enabled, &policy, &state, &version)
	if err != nil {
		return err
	}
	if h.WindowID != "" || h.EventSequence != 0 || state != "PENDING" || version != c.ExpectedVersion || symbol != c.Symbol || h.Symbol != symbol || h.Debtor != debtor || h.Beneficiary != beneficiary ||
		h.IncidentID != c.IncidentID || !h.Committed || !f2ID.MatchString(h.ExecutedFillID) || h.QtyRaw <= 0 || h.PriceRaw <= 0 || h.RiskRaw <= 0 || h.EntryNotionalRaw <= 0 ||
		(h.Side != "LONG" && h.Side != "SHORT") || !s.allowed[debtor] || !s.allowed[beneficiary] || debtor == beneficiary || cap < 0 || cap > f2Rate {
		return w.ErrConflict
	}
	// No public command can supply the loss. Re-evaluate actual committed
	// historical quantity/price and original allocated collateral.
	notional, e := f2MulDiv(h.QtyRaw, h.PriceRaw, f2NotionalDen, false)
	if e != nil {
		return e
	}
	pnl := notional - h.EntryNotionalRaw
	if h.Side == "SHORT" {
		pnl = -pnl
	}
	if pnl >= 0 || -pnl <= h.RiskRaw || -pnl-h.RiskRaw != loss {
		return w.ErrConflict
	}
	// A frozen incident references the exact immutable configured policy.
	p, e := f2LoadPolicy(ctx, tx, policy)
	if e != nil {
		return e
	}
	if p.symbol != c.Symbol || (p.account != "" && p.account != debtor) || p.cap != cap || p.enabled != enabled {
		return w.ErrConflict
	}
	q, e := tx.Query(ctx, `SELECT source_id,user_id,kind,remaining_raw,version FROM futures_v2_funding
   WHERE incident_id=$1 AND remaining_raw>0 ORDER BY (kind='treasury'),rank,source_id FOR UPDATE`, c.IncidentID)
	if e != nil {
		return e
	}
	var rows []f2Funding
	for q.Next() {
		var x f2Funding
		if e = q.Scan(&x.id, &x.user, &x.kind, &x.remaining, &x.version); e != nil {
			q.Close()
			return e
		}
		rows = append(rows, x)
	}
	q.Close()
	if e = q.Err(); e != nil {
		return e
	}
	need := loss
	for i := range rows {
		x := &rows[i]
		if need == 0 {
			break
		}
		if x.kind == "profit" && !enabled {
			continue
		}
		var att f2FundingEvidence
		if e = f2Evidence(ctx, tx, x.id, "funding", &att); e != nil {
			return e
		}
		if !s.allowed[x.user] || x.user == debtor || x.user == beneficiary || x.version != 1 || att.FundedRaw != x.remaining ||
			att.IncidentID != c.IncidentID || att.Symbol != symbol || att.Account != x.user || att.Kind != x.kind || !f2ID.MatchString(att.SourceRef) {
			return w.ErrConflict
		}
		limit := x.remaining
		switch x.kind {
		case "profit":
			if !att.PendingPositiveRealized || !att.NotYetCredited || !att.IndependentlyExecuted || att.TreasuryAllocation {
				return w.ErrConflict
			}
			if !enabled {
				limit = 0
			} else {
				limit, e = f2MulDiv(limit, cap, f2Rate, false)
				if e != nil {
					return e
				}
			}
		case "treasury":
			if !att.TreasuryAllocation || att.PendingPositiveRealized || att.IndependentlyExecuted {
				return w.ErrConflict
			}
		default:
			return w.ErrConflict
		}
		x.take = min(need, limit)
		if x.take == 0 {
			continue
		}
		if x.kind == "profit" {
			r.RecoveredProfitRaw += x.take
		} else {
			r.TreasuryRaw += x.take
		}
		if e = f2Claim(ctx, tx, f2ProofLabel("funding", att.SourceRef), c.EffectID, c.Symbol); e != nil {
			return e
		}
		need -= x.take
	}
	if need > 0 {
		r.UnfundedRaw = need
		return w.ErrUnfunded
	}
	if e = f2Claim(ctx, tx, f2ProofLabel("historical", h.ExecutedFillID), c.EffectID, c.Symbol); e != nil {
		return e
	}
	for _, x := range rows {
		if x.take == 0 {
			continue
		}
		// Unused part of a selected, verified source returns to that owner.
		// Unselected escrow is untouched and requires its own proof and receipt.
		if e = s.wallet(ctx, tx, x.user, -x.take, -x.remaining, "recovery-"+x.kind, x.id); e != nil {
			return e
		}
		_, e = tx.Exec(ctx, `UPDATE futures_v2_funding SET remaining_raw=0,version=version+1 WHERE source_id=$1`, x.id)
		if e != nil {
			return e
		}
	}
	if e = s.wallet(ctx, tx, beneficiary, loss, 0, "historical-benefit", h.ExecutedFillID); e != nil {
		return e
	}
	_, e = tx.Exec(ctx, `UPDATE futures_v2_incidents SET state='APPLIED',version=version+1 WHERE incident_id=$1`, c.IncidentID)
	r.Version = version + 1
	return e
}
