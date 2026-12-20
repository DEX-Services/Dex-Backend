//go:build bitdx_isolated_lab

package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

// FuturesV2BookRestriction proves why the reconstructed book cannot resume
// trading. It is available only on the separate restricted signed transcript.
type FuturesV2BookRestriction struct {
	WindowID      string `json:"windowId"`
	WindowVersion int64  `json:"windowVersion"`
	PendingCount  int64  `json:"pendingCount"`
	LiabilityRaw  int64  `json:"liabilityRaw"`
	EscrowRaw     int64  `json:"escrowRaw"`
	ProofDigest   string `json:"proofDigest"`
}

func (s *FuturesV2Store) readBookRestriction(ctx context.Context, tx pgx.Tx, symbol string) (FuturesV2BookRestriction, error) {
	var out FuturesV2BookRestriction
	on, e := f2GapEnabled(ctx, tx, symbol)
	if e != nil {
		return out, e
	}
	if !on {
		return out, w.ErrConflict
	}
	current, e := f2RestrictedWindow(ctx, tx, symbol)
	if e != nil {
		return out, e
	}
	a := f2Window{ID: current.WindowID}
	e = tx.QueryRow(ctx, `SELECT symbol,first_seq,through_seq,cap_version,cap_raw,state,version,manifest_hash
 FROM futures_v2_windows WHERE window_id=$1`, a.ID).Scan(&a.Symbol, &a.First, &a.Through, &a.CapVersion, &a.Cap, &a.State, &a.Version, &a.Hash)
	if e != nil {
		return out, e
	}
	if a.Symbol != symbol || a.Version != current.Version || (a.State != "OPEN" && a.State != "SEALED") {
		return out, w.ErrConflict
	}
	losses, funds, manifest, e := s.readWindowManifest(ctx, tx, a, false)
	if e != nil {
		return out, e
	}
	if (a.State == "SEALED" && !bytes.Equal(a.Hash, manifest)) || (a.State == "OPEN" && len(a.Hash) != 0) {
		return out, w.ErrConflict
	}
	var allPending int64
	if e = tx.QueryRow(ctx, `SELECT count(*) FROM futures_v2_incidents WHERE symbol=$1 AND state='PENDING'`, symbol).Scan(&allPending); e != nil {
		return out, e
	}
	if len(losses) == 0 || allPending != int64(len(losses)) {
		return out, w.ErrConflict
	}
	var liability, escrow int64
	for _, loss := range losses {
		liability, e = f2Sum(liability, loss.Loss)
		if e != nil {
			return out, e
		}
	}
	for _, fund := range funds {
		if _, e = tx.Exec(ctx, "SELECT futures_v2_check_owned_custody($1)", fund.Owner); e != nil {
			return out, e
		}
		if fund.Kind == "treasury" {
			escrow, e = f2Sum(escrow, fund.Remaining)
			if e != nil {
				return out, e
			}
		}
	}
	// Aggregate same-window cash backing must remain intact. Potential future
	// profit contributions cannot count as reserve or enable cold restart.
	if liability <= 0 || escrow < liability {
		return out, w.ErrUnfunded
	}
	raw, e := json.Marshal(struct {
		Window   f2Window
		Manifest []byte
		Losses   []f2WindowLoss
		Funds    []f2WindowFund
	}{a, manifest, losses, funds})
	if e != nil {
		return out, e
	}
	hash := sha256.Sum256(raw)
	return FuturesV2BookRestriction{a.ID, a.Version, allPending, liability, escrow, hex.EncodeToString(hash[:])}, nil
}

// CheckRestrictedBookRecoveryWatermark rechecks the ledger and the exact
// pending proof under one repeatable-read snapshot before signing the seal.
// As with normal replay, this proves state, not a live singleton lease.
func (s *FuturesV2Store) CheckRestrictedBookRecoveryWatermark(ctx context.Context, symbol string, expected FuturesV2BookWatermark, restriction FuturesV2BookRestriction) error {
	if !f2ID.MatchString(symbol) || expected.ThroughSequence < expected.EventCount || expected.EventCount < 1 || expected.EventCount > 100000 ||
		len(expected.StateDigest) != 64 || !f2ID.MatchString(restriction.WindowID) || restriction.WindowVersion < 1 ||
		restriction.PendingCount < 1 || restriction.LiabilityRaw <= 0 || restriction.EscrowRaw < restriction.LiabilityRaw || len(restriction.ProofDigest) != 64 {
		return w.ErrInvalid
	}
	tx, e := s.pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.RepeatableRead, AccessMode: pgx.ReadOnly})
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if e = f2CheckBookEvidenceMode(ctx, tx, symbol, true); e != nil {
		return e
	}
	m, e := f2ReadBookWatermark(ctx, tx, symbol)
	if e != nil {
		return e
	}
	r, e := s.readBookRestriction(ctx, tx, symbol)
	if e != nil {
		return e
	}
	if m != expected || r != restriction {
		return f2BookConflict("restricted recovery proof changed")
	}
	if e = f2CheckBookWallet(ctx, tx, symbol); e != nil {
		return e
	}
	return tx.Commit(ctx)
}
