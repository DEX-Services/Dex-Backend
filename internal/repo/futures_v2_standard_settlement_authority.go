package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"regexp"
	"slices"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

var (
	standardV2WriterID         = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.:-]{0,95}$`)
	standardV2WriterLeaseToken = regexp.MustCompile(`^[A-Za-z0-9_-]{32,256}$`)
)

// StandardV2WriteIdentity must come from the authenticated internal transport
// and explicit operator scope. Do not bind it from command JSON or log the token.
// ReleaseEpoch identifies release authorization; Generation fences one writer.
type StandardV2WriteIdentity struct {
	WriterID, Symbol, ReleaseRef, OrderMode, LeaseToken string
	ReleaseEpoch, Generation                            int64
}

// StandardV2SettlementResult contains only immutable effect evidence. WriterEpoch
// is the generation that originally committed the effect, not ReleaseEpoch.
// An earlier generation is never a fresh application; only exact replay can
// carry it after the caller proves a currently valid higher-generation lease.
type StandardV2SettlementResult struct {
	Receipt       w.Receipt
	CommandDigest string
	WriterEpoch   int64
}

type standardSettlementEffect struct {
	id, release, symbol, writerID, orderMode, approval string
	releaseEpoch, generation                           int64
	commandDigest                                      []byte
	receipt                                            w.Receipt
	sealed, authorityAudited                           bool
}

func standardV2CommandScope(id StandardV2WriteIdentity, c w.Command) bool {
	if c.ValidateEnvelope() != nil || c.Symbol != id.Symbol || c.IncidentID != "" {
		return false
	}
	switch id.OrderMode {
	case "LIMIT_GTC":
		if c.WindowID != "" {
			return false
		}
		switch c.Kind {
		case "reserve":
			return c.TimeInForce == "GTC"
		case "cancel", "execute":
			return true
		}
	case "LIMIT_GTC_REDUCE_ONLY":
		// The canonical authority must additionally prove matched owned
		// reductions in this exact still-restricted window and policy version.
		return c.WindowID != "" && c.WindowVersion > 0 && (c.Kind == "execute" || c.Kind == "cancel")
	}
	return false
}

func (s *standardV2AuthorityClient) isStandardV2Fenced(ctx context.Context, tx pgx.Tx, id StandardV2WriteIdentity, tokenSHA []byte) (bool, error) {
	var active, exact int64
	e := tx.QueryRow(ctx, `SELECT count(*),count(*) FILTER(WHERE writer_generation=$4 AND writer_id=$5
	  AND approved_order_mode=$6 AND lease_token_sha256=$7)
	FROM bitdx_v2_authority.`+s.writeViews()[1]+`
	WHERE release_ref=$1 AND symbol=$2 AND release_epoch=$3 AND active
	  AND lease_issued_at<=clock_timestamp() AND lease_expires_at>clock_timestamp()`,
		id.ReleaseRef, id.Symbol, id.ReleaseEpoch, id.Generation, id.WriterID, id.OrderMode, tokenSHA).Scan(&active, &exact)
	return active == 1 && exact == 1, e
}

func (s *standardV2AuthorityClient) readStandardV2Effect(ctx context.Context, tx pgx.Tx, effect string) (standardSettlementEffect, bool, error) {
	rows, e := tx.Query(ctx, `SELECT effect_id,release_ref,symbol,writer_id,order_mode,approval_ref,release_epoch,
	writer_generation,command_sha256,receipt,sealed,authority_audited
	FROM bitdx_v2_authority.`+s.writeViews()[2]+` WHERE effect_id=$1`, effect)
	if e != nil {
		return standardSettlementEffect{}, false, e
	}
	defer rows.Close()
	var found standardSettlementEffect
	if !rows.Next() {
		return found, false, rows.Err()
	}
	var raw []byte
	e = rows.Scan(&found.id, &found.release, &found.symbol, &found.writerID, &found.orderMode, &found.approval,
		&found.releaseEpoch, &found.generation, &found.commandDigest, &raw, &found.sealed, &found.authorityAudited)
	if e != nil || rows.Next() || rows.Err() != nil || len(raw) == 0 || len(raw) > 8192 {
		return standardSettlementEffect{}, false, w.ErrUnavailable
	}
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	if e = d.Decode(&found.receipt); e != nil || d.Decode(new(any)) != io.EOF {
		return standardSettlementEffect{}, false, w.ErrUnavailable
	}
	return found, true, nil
}

func (a standardSettlementEffect) boundTo(id StandardV2WriteIdentity, c w.Command, approval string, digest []byte, replay bool) bool {
	if a.id != c.EffectID || a.release != id.ReleaseRef || a.releaseEpoch != id.ReleaseEpoch || a.symbol != id.Symbol ||
		a.orderMode != id.OrderMode || a.approval != approval || !a.sealed || !a.authorityAudited ||
		!bytes.Equal(a.commandDigest, digest) || a.generation <= 0 || a.generation > id.Generation || !standardV2WriterID.MatchString(a.writerID) {
		return false
	}
	if !replay || a.generation == id.Generation {
		return a.generation == id.Generation && a.writerID == id.WriterID
	}
	return true
}

func validStandardV2EffectReceipt(c w.Command, r w.Receipt) bool {
	return r.EffectID == c.EffectID && r.Kind == c.Kind && r.Symbol == c.Symbol && r.EvidenceID == c.EvidenceID &&
		r.IncidentID == c.IncidentID && r.WindowID == c.WindowID && r.Version > 0 && r.Status == "applied" &&
		!r.Replayed && r.RevenueRaw >= 0 && r.RecoveredProfitRaw == 0 && r.TreasuryRaw == 0 && r.UnfundedRaw == 0
}

// ExecuteStandardFuturesV2 calls a separately installed canonical wallet
// procedure, never the disposable lab store. It verifies the current grant and
// fenced generation even when returning a replay. The authority owns order
// proof, wallet math, effect uniqueness and a binding immutable audited receipt.
// Return success only once Commit confirms. On uncertainty return no receipt;
// retry the same canonical command/effect after reconciling.
func (s *StandardV2SettlementReleaseReader) ExecuteStandardFuturesV2(ctx context.Context, id StandardV2WriteIdentity, c w.Command) (StandardV2SettlementResult, error) {
	var out StandardV2SettlementResult
	if s == nil || s.client == nil {
		return out, w.ErrUnavailable
	}
	if !s.client.symbols[id.Symbol] || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || id.Generation <= 0 ||
		!standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) || !standardV2CommandScope(id, c) ||
		(s.client.ownedOpeningOnly() && (c.Kind != "execute" || id.OrderMode != "LIMIT_GTC")) {
		return out, w.ErrInvalid
	}
	raw, e := json.Marshal(c)
	if e != nil {
		return out, w.ErrInvalid
	}
	commandSHA, tokenSHA := sha256.Sum256(raw), sha256.Sum256([]byte(id.LeaseToken))
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	tx, e := s.client.begin(ctx, pgx.ReadWrite)
	if e != nil {
		return out, w.ErrUnavailable
	}
	defer tx.Rollback(ctx)
	g, e := s.client.grant(ctx, tx, id.Symbol)
	if e != nil || !slices.Contains(g.modes, id.OrderMode) {
		return out, w.ErrUnavailable
	}
	ok, e := s.client.isStandardV2Fenced(ctx, tx, id, tokenSHA[:])
	if e != nil {
		return out, w.ErrUnavailable
	}
	if !ok {
		return out, w.ErrConflict
	}
	actual, replay, e := s.client.readStandardV2Effect(ctx, tx, c.EffectID)
	if e != nil {
		return out, w.ErrUnavailable
	}
	if replay {
		if !actual.boundTo(id, c, g.approval, commandSHA[:], true) {
			return out, w.ErrConflict
		}
	} else {
		var applied bool
		// The separate authority checks the canonical proof and locks
		// the active fence, scoped order/lot, wallet and immutable effect.
		// The token itself never crosses the PostgreSQL adapter.
		applySQL := `SELECT bitdx_v2_authority.apply_proven_settlement_v2($1,$2,$3,$4,$5,$6,$7,$8,$9)`
		if s.client.ownedOpeningOnly() {
			applySQL = `SELECT bitdx_v2_authority.apply_owned_opening_settlement_v1($1,$2,$3,$4,$5,$6,$7,$8,$9)`
		}
		e = tx.QueryRow(ctx, applySQL,
			id.ReleaseRef, id.Symbol, id.ReleaseEpoch, id.Generation, id.WriterID, id.OrderMode, c.EffectID, raw, tokenSHA[:]).Scan(&applied)
		if e != nil {
			var pgErr *pgconn.PgError
			if errors.As(e, &pgErr) {
				switch pgErr.Code {
				case "P8701":
					return out, w.ErrConflict
				case "P8702":
					return out, w.ErrUnfunded
				case "P8703":
					return out, w.ErrInvalid
				}
			}
			return out, w.ErrUnavailable
		}
		if !applied {
			return out, w.ErrUnavailable
		}
		var exists bool
		actual, exists, e = s.client.readStandardV2Effect(ctx, tx, c.EffectID)
		if e != nil || !exists || !actual.boundTo(id, c, g.approval, commandSHA[:], false) {
			return out, w.ErrUnavailable
		}
	}
	if !validStandardV2EffectReceipt(c, actual.receipt) {
		return out, w.ErrUnavailable
	}
	g2, e := s.client.grant(ctx, tx, id.Symbol)
	if e != nil || g2.approval != g.approval || !slices.Contains(g2.modes, id.OrderMode) {
		return out, w.ErrUnavailable
	}
	ok, e = s.client.isStandardV2Fenced(ctx, tx, id, tokenSHA[:])
	if e != nil {
		return out, w.ErrUnavailable
	}
	if !ok {
		return out, w.ErrConflict
	}
	if e = tx.Commit(ctx); e != nil {
		return out, w.ErrUnavailable
	}
	actual.receipt.Replayed = replay
	return StandardV2SettlementResult{Receipt: actual.receipt, CommandDigest: hex.EncodeToString(commandSHA[:]), WriterEpoch: actual.generation}, nil
}
