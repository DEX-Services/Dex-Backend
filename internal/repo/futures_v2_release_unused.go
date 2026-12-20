//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"math"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

// releaseUnused is a separate effect, never part of incident recovery's
// funding decision. It may only free verified escrow to the same source
// wallet after a satisfied incident. No principal, fee reserve, donor debit
// or beneficiary credit is authorized by this command.
func (s *FuturesV2Store) releaseUnused(ctx context.Context, tx pgx.Tx, c w.Command, r *w.Receipt) error {
	if !f2NoneMoney(c) || !f2ID.MatchString(c.EvidenceID) || !f2ID.MatchString(c.IncidentID) || c.ExpectedVersion < 1 || c.ExpectedVersion == math.MaxInt64 ||
		c.OrderID != "" || c.UserID != "" || c.PolicyID != "" {
		return w.ErrInvalid
	}
	var symbol, state, debtor, beneficiary string
	e := tx.QueryRow(ctx, `SELECT symbol,state,debtor_user_id,beneficiary_user_id FROM futures_v2_incidents WHERE incident_id=$1 FOR UPDATE`, c.IncidentID).
		Scan(&symbol, &state, &debtor, &beneficiary)
	if e != nil {
		return e
	}
	if state != "APPLIED" || symbol != c.Symbol {
		return w.ErrConflict
	}
	var owner, kind, incident string
	var remaining, version int64
	e = tx.QueryRow(ctx, `SELECT user_id,kind,incident_id,remaining_raw,version FROM futures_v2_funding WHERE source_id=$1 FOR UPDATE`, c.EvidenceID).
		Scan(&owner, &kind, &incident, &remaining, &version)
	if e != nil {
		return e
	}
	if incident != c.IncidentID || version != c.ExpectedVersion || remaining <= 0 || !s.allowed[owner] || owner == debtor || owner == beneficiary {
		return w.ErrConflict
	}
	var a f2FundingEvidence
	if e = f2Evidence(ctx, tx, c.EvidenceID, "funding", &a); e != nil {
		return e
	}
	if a.IncidentID != incident || a.Symbol != symbol || a.Account != owner || a.Kind != kind || a.FundedRaw != remaining || !f2ID.MatchString(a.SourceRef) {
		return w.ErrConflict
	}
	switch kind {
	case "profit":
		if !a.PendingPositiveRealized || !a.NotYetCredited || !a.IndependentlyExecuted || a.TreasuryAllocation {
			return w.ErrConflict
		}
	case "treasury":
		if !a.TreasuryAllocation || a.PendingPositiveRealized || a.IndependentlyExecuted {
			return w.ErrConflict
		}
	default:
		return w.ErrConflict
	}
	if e = f2Claim(ctx, tx, f2ProofLabel("funding", a.SourceRef), c.EffectID, c.Symbol); e != nil {
		return e
	}
	if e = s.wallet(ctx, tx, owner, 0, -remaining, "unused-escrow-release", c.EvidenceID); e != nil {
		return e
	}
	_, e = tx.Exec(ctx, `UPDATE futures_v2_funding SET remaining_raw=0,version=version+1 WHERE source_id=$1`, c.EvidenceID)
	r.Version = version + 1
	return e
}
