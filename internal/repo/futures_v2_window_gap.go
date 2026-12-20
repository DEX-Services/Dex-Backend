//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

// A booked deficit records a pending payout only. The covered matching P&L is
// realized in the original transaction; this residual cannot be withdrawn until
// separately settled via the exact window's funded waterfall.
type f2GapBooking struct {
	window, policy, evidence string
	seq, cap, residual       int64
	historical               f2Historical
}

// EnableWindowGapBridge is a deliberately separate disposable-lab opt-in.
// It requires trusted fixture ownership, a prior contract scope and a durable
// journal. It has no ordinary startup, remote admin or live activation path.
func (s *FuturesV2Store) EnableWindowGapBridge(ctx context.Context, symbol string) error {
	if !f2ID.MatchString(symbol) {
		return w.ErrInvalid
	}
	return s.windowTx(ctx, func(tx pgx.Tx) error {
		var journal bool
		if e := tx.QueryRow(ctx, "SELECT to_regclass('public.futures_v2_book_events') IS NOT NULL").Scan(&journal); e != nil {
			return e
		}
		if !journal {
			return w.ErrConflict
		}
		_, e := tx.Exec(ctx, "INSERT INTO futures_v2_window_gap_scopes(symbol) VALUES($1)", symbol)
		return e
	})
}

func f2GapEnabled(ctx context.Context, tx pgx.Tx, symbol string) (bool, error) {
	var ok bool
	e := tx.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM futures_v2_window_gap_scopes WHERE symbol=$1)", symbol).Scan(&ok)
	return ok, e
}

// Mark input supplied by the trusted matcher is separately checked against
// the wallet-owned lot's maintenance tier. Actual committed fill PnL and
// gap are never calculated from this reference mark.
func f2CheckGapMark(ctx context.Context, tx pgx.Tx, m f2Match, d *f2ExecutionLeg) error {
	if !d.force || m.PolicyID != d.lot.policy {
		return w.ErrConflict
	}
	p, e := f2LoadPolicy(ctx, tx, d.lot.policy)
	if e != nil {
		return e
	}
	n, e := f2MulDiv(m.QtyRaw, m.MarkPriceRaw, f2NotionalDen, false)
	if e != nil || n <= 0 {
		return w.ErrInvalid
	}
	req, e := f2MulDiv(n, p.maintenance, f2Rate, true)
	if e != nil {
		return e
	}
	pnl := n - d.opening
	if d.lot.side == "SHORT" {
		pnl = -pnl
	}
	// Overflow-free version of risk+pnl <= required maintenance.
	if pnl > req-d.risk {
		return w.ErrConflict
	}
	return nil
}

func f2PrepareGap(ctx context.Context, tx pgx.Tx, c w.Command, m f2Match, debtor, winner *f2ExecutionLeg) (f2GapBooking, error) {
	var g f2GapBooking
	if debtor.pnl >= 0 || -debtor.pnl <= debtor.risk || winner.pnl != -debtor.pnl {
		return g, w.ErrUnfunded
	}
	if c.EffectID != "v2-fill:"+c.EvidenceID {
		return g, w.ErrInvalid
	}
	on, e := f2GapEnabled(ctx, tx, c.Symbol)
	if e != nil {
		return g, e
	}
	if !on {
		return g, w.ErrConflict
	}
	if e = tx.QueryRow(ctx,
		"SELECT nextval(pg_get_serial_sequence('public.futures_v2_book_events','sequence'))").Scan(&g.seq); e != nil {
		return g, e
	}
	if e = tx.QueryRow(ctx, "SELECT window_id,cap_raw FROM futures_v2_windows WHERE symbol=$1 AND state='OPEN' AND $2 BETWEEN first_seq AND through_seq FOR UPDATE", c.Symbol, g.seq).Scan(&g.window, &g.cap); e != nil {
		return g, e
	}
	g.historical = f2Historical{
		IncidentID: c.IncidentID, Symbol: c.Symbol, Debtor: debtor.owner, Beneficiary: winner.owner,
		Side: debtor.lot.side, ExecutedFillID: c.EvidenceID, QtyRaw: m.QtyRaw, PriceRaw: m.PriceRaw,
		EntryNotionalRaw: debtor.opening, RiskRaw: debtor.risk, WindowID: g.window, EventSequence: g.seq, Committed: true,
	}
	h := sha256.Sum256([]byte(c.EffectID))
	g.evidence = "gap:" + hex.EncodeToString(h[:])
	g.policy, g.residual = debtor.lot.policy, -debtor.pnl-debtor.risk
	// Conservation: clip the equal/opposite trading P&L symmetrically. The
	// gap is a funded pending payable, never a cash credit or auto-charge
	// against the owner's unrelated funds. The fee path remains separate.
	debtor.pnl, winner.pnl = -debtor.risk, debtor.risk
	return g, nil
}

// publishGap runs in the existing wallet transaction after inserting the
// original execution claim, receipt and book event. Any failure rolls back
// the original fill, all money, fees, and the entire proposed archive.
func (s *FuturesV2Store) publishGap(ctx context.Context, tx pgx.Tx, c w.Command, g f2GapBooking) error {
	h := g.historical
	b, e := json.Marshal(h)
	if e != nil {
		return e
	}
	if _, e = tx.Exec(ctx, `INSERT INTO futures_v2_evidence(evidence_id,kind,payload) VALUES($1,'historical-deficit',$2)`, g.evidence, b); e != nil {
		return e
	}
	if _, e = tx.Exec(ctx, `INSERT INTO futures_v2_incidents(incident_id,symbol,debtor_user_id,beneficiary_user_id,loss_raw,cap_rate_raw,cap_enabled,policy_id,state,version)
	  VALUES($1,$2,$3,$4,$5,$6,true,$7,'PENDING',1)`,
		c.IncidentID, c.Symbol, h.Debtor, h.Beneficiary, g.residual, g.cap, g.policy); e != nil {
		return e
	}
	if _, e = tx.Exec(ctx, `INSERT INTO futures_v2_window_losses(window_id,incident_id,evidence_id,event_seq) VALUES($1,$2,$3,$4)`,
		g.window, c.IncidentID, g.evidence, g.seq); e != nil {
		return e
	}
	if _, e = tx.Exec(ctx, `INSERT INTO futures_v2_window_gap_origins(evidence_id,effect_id,execution_id) VALUES($1,$2,$3)`,
		g.evidence, c.EffectID, f2ProofLabel("execution", c.EvidenceID)); e != nil {
		return e
	}
	a, e := f2LoadWindow(ctx, tx, g.window)
	if e != nil {
		return e
	}
	losses, funding, _, e := s.windowManifest(ctx, tx, a)
	if e != nil {
		return e
	}
	var liab, reserved int64
	for _, x := range losses {
		liab, e = f2Sum(liab, x.Loss)
		if e != nil {
			return e
		}
	}
	for _, x := range funding {
		if x.Kind != "treasury" {
			continue
		}
		// Lock and reconcile the full owned-cash invariant against the
		// shared wallet before counting this segregated, attested source.
		if _, e = tx.Exec(ctx, `SELECT 1 FROM user_balances WHERE user_id=$1 AND market_type='FUTURES' FOR UPDATE`, x.Owner); e != nil {
			return e
		}
		if _, e = tx.Exec(ctx, `SELECT futures_v2_check_owned_custody($1)`, x.Owner); e != nil {
			return e
		}
		reserved, e = f2Sum(reserved, x.Remaining)
		if e != nil {
			return e
		}
	}
	if reserved < liab {
		return w.ErrUnfunded
	}
	return nil
}

// Fixture-provided historical booleans cannot validate an opted-in bridge
// symbol. The archive must point to actual execution evidence consumed by the
// authoritative wallet, the exact authenticated wallet receipt, and the
// immutable book event from the same atomic transaction.
func f2VerifyGapOrigin(ctx context.Context, tx pgx.Tx, x f2WindowLoss) error {
	h := x.Proof
	var valid bool
	e := tx.QueryRow(ctx, `SELECT EXISTS (
	  SELECT 1 FROM futures_v2_window_gap_origins a
	  JOIN futures_v2_executions j ON j.proof_id=a.execution_id AND j.effect_id=a.effect_id
	  JOIN futures_v2_receipts r ON r.effect_id=a.effect_id
	  JOIN futures_v2_book_events b ON b.effect_id=a.effect_id
	  JOIN futures_v2_evidence m ON m.evidence_id=$2 AND m.kind='matching'
	  WHERE a.evidence_id=$1 AND a.execution_id=$3 AND a.effect_id=$4 AND j.symbol=$5 AND b.symbol=$5 AND b.sequence=$6
	  AND r.receipt->>'status'='applied' AND r.receipt->>'kind'='execute' AND r.receipt->>'symbol'=$5
	  AND r.receipt->>'evidenceId'=$2 AND r.receipt->>'incidentId'=$7 AND b.command->>'kind'='execute'
	  AND b.command->>'symbol'=$5 AND b.command->>'evidenceId'=$2 AND b.command->>'incidentId'=$7
	  AND m.payload->>'mode'='bankruptcy-gap' AND m.payload->>'symbol'=$5 AND m.payload->>'incidentId'=$7
	  AND m.payload->>'qtyRaw'=($8::bigint)::text AND m.payload->>'priceRaw'=($9::bigint)::text
	  AND m.payload->>'forcedSide'=$10
	)`, x.Evidence, h.ExecutedFillID, f2ProofLabel("execution", h.ExecutedFillID), "v2-fill:"+h.ExecutedFillID,
		h.Symbol, h.EventSequence, x.Incident, h.QtyRaw, h.PriceRaw, map[string]string{"LONG": "SELL", "SHORT": "BUY"}[h.Side]).Scan(&valid)
	if e != nil {
		return e
	}
	if !valid {
		return w.ErrConflict
	}
	return nil
}

func f2MatchAttemptHash(c w.Command) ([32]byte, error) {
	b, e := json.Marshal(c)
	return sha256.Sum256(b), e
}

// recordGapRejection is best-effort evidence after an economically unfunded
// transaction has been explicitly rolled back. It is not a financial receipt
// and does not prevent a later exact retry. The same wallet lock closes a race
// with another process committing between rollback and recording.
func (s *FuturesV2Store) recordGapRejection(ctx context.Context, c w.Command, hash [32]byte) {
	_ = s.windowTx(ctx, func(tx pgx.Tx) error {
		if _, e := f2RequireWriterLease(ctx, tx, c.Symbol); e != nil {
			return e
		}
		_, e := tx.Exec(ctx, `INSERT INTO futures_v2_window_gap_rejections(evidence_id,effect_id,symbol,request_hash)
		 SELECT $1,$2,$3,$4 WHERE NOT EXISTS(
		  SELECT 1 FROM futures_v2_receipts WHERE effect_id=$2)
		 AND NOT EXISTS(SELECT 1 FROM futures_v2_executions WHERE proof_id=$5)
		 ON CONFLICT(evidence_id) DO NOTHING`, c.EvidenceID, c.EffectID, c.Symbol, hash[:], f2ProofLabel("execution", c.EvidenceID))
		return e
	})
}

// AbandonRejectedGap is a deliberately local, operator/fixture-controlled
// terminal fence. A valid persisted server-known unfunded attempt must exist.
// A timeout, missing ACK, uncommitted proposal by itself, or previously
// executed fill is never enough. No withdrawal, trade or money is changed.
func (s *FuturesV2Store) AbandonRejectedGap(ctx context.Context, c w.Command) error {
	if c.ValidateEnvelope() != nil || c.Kind != "execute" || c.WindowVersion != 0 || c.IncidentID == "" ||
		c.EffectID != "v2-fill:"+c.EvidenceID || !f2ID.MatchString(c.EffectID) {
		return w.ErrInvalid
	}
	hash, e := f2MatchAttemptHash(c)
	if e != nil {
		return w.ErrInvalid
	}
	return s.windowTx(ctx, func(tx pgx.Tx) error {
		tag, e := tx.Exec(ctx, `INSERT INTO futures_v2_window_gap_abandoned(evidence_id)
		  SELECT a.evidence_id FROM futures_v2_window_gap_rejections a
		  JOIN futures_v2_evidence p ON p.evidence_id=a.evidence_id AND p.kind='matching'
		  WHERE a.evidence_id=$1 AND a.effect_id=$2 AND a.symbol=$3 AND a.request_hash=$4
		    AND p.payload->>'symbol'=$3 AND p.payload->>'incidentId'=$5 AND p.payload->>'mode'='bankruptcy-gap'
		    AND NOT EXISTS (SELECT 1 FROM futures_v2_receipts WHERE effect_id=$2)
		    AND NOT EXISTS (SELECT 1 FROM futures_v2_executions WHERE proof_id=$6)`,
			c.EvidenceID, c.EffectID, c.Symbol, hash[:], c.IncidentID, f2ProofLabel("execution", c.EvidenceID))
		if e != nil {
			return e
		}
		if tag.RowsAffected() != 1 {
			return w.ErrConflict
		}
		return nil
	})
}
