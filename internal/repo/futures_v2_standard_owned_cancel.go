package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"math"
	"regexp"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	StandardV2OwnedCancelResolverRole = "bitdx_futures_v2_cancel_resolver"
	StandardV2OwnedCancelExecutorRole = "bitdx_futures_v2_cancel_executor"
	standardV2OwnedCancelResolverProc = "bitdx_v2_authority.resolve_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea)"
	standardV2OwnedCancelExecutorProc = "bitdx_v2_authority.execute_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea)"
)

var ownedCancelOrderID = regexp.MustCompile("^v2-[a-f0-9]{64}$")

// StandardFuturesV2CancelInput is an exact reference, not authority. The
// native wallet must find independently pre-staged irrevocable terms.
type StandardFuturesV2CancelInput struct {
	ReleaseRef    string         `json:"releaseRef"`
	ReleaseEpoch  int64          `json:"releaseEpoch"`
	IntentID      string         `json:"intentId"`
	ConsentDigest string         `json:"consentDigest"`
	Command       wallet.Command `json:"command"`
	CommandDigest string         `json:"commandDigest"`
}

func (StandardFuturesV2CancelInput) String() string { return "private standard Futures cancellation" }

type StandardFuturesV2CancelResult struct {
	ReleaseRef            string         `json:"releaseRef"`
	Account               string         `json:"account"`
	OrderID               string         `json:"orderId"`
	IntentID              string         `json:"intentId"`
	ConsentDigest         string         `json:"consentDigest"`
	CommandDigest         string         `json:"commandDigest"`
	ReleaseEpoch          int64          `json:"releaseEpoch"`
	WriterGeneration      int64          `json:"writerGeneration"`
	Receipt               wallet.Receipt `json:"receipt"`
	QtyRaw                int64          `json:"qtyRaw"`
	FilledBeforeRaw       int64          `json:"filledBeforeRaw"`
	FilledAfterRaw        int64          `json:"filledAfterRaw"`
	OpenHoldBeforeRaw     int64          `json:"openHoldBeforeRaw"`
	OpenHoldAfterRaw      int64          `json:"openHoldAfterRaw"`
	ReleasedRaw           int64          `json:"releasedRaw"`
	PositionHoldBeforeRaw int64          `json:"positionHoldBeforeRaw"`
	PositionHoldAfterRaw  int64          `json:"positionHoldAfterRaw"`
	WalletTotalBeforeRaw  int64          `json:"walletTotalBeforeRaw"`
	WalletTotalAfterRaw   int64          `json:"walletTotalAfterRaw"`
}

func ValidOwnedCancelInput(in StandardFuturesV2CancelInput) bool {
	c := in.Command
	if !recoveryID.MatchString(in.ReleaseRef) || in.ReleaseEpoch < 1 || !recoveryID.MatchString(in.IntentID) ||
		!recoveryHex(in.ConsentDigest) || c.ValidateEnvelope() != nil || c.Kind != "cancel" || c.WindowID != "" ||
		c.ExpectedVersion >= math.MaxInt64 || !ownedCancelOrderID.MatchString(c.OrderID) {
		return false
	}
	id, _ := json.Marshal([]any{"futures-v2-cancel-v1", in.ReleaseRef, in.ReleaseEpoch, c.Symbol, c.UserID, c.OrderID,
		c.ExpectedVersion, in.IntentID, in.ConsentDigest})
	effect := sha256.Sum256(id)
	wire, _ := json.Marshal(c)
	command := sha256.Sum256(wire)
	return c.EffectID == "cancel-v2-"+hex.EncodeToString(effect[:]) && in.CommandDigest == hex.EncodeToString(command[:])
}

func ownedCancelCore(in StandardFuturesV2CancelInput, out StandardFuturesV2CancelResult) bool {
	c := in.Command
	return out.ReleaseRef == in.ReleaseRef && out.ReleaseEpoch == in.ReleaseEpoch && out.CommandDigest == in.CommandDigest &&
		out.Account == c.UserID && out.OrderID == c.OrderID && out.IntentID == in.IntentID && out.ConsentDigest == in.ConsentDigest &&
		out.WriterGeneration > 0 && out.QtyRaw > 0 && out.FilledBeforeRaw >= 0 && out.FilledBeforeRaw < out.QtyRaw && out.FilledAfterRaw == out.FilledBeforeRaw &&
		out.OpenHoldBeforeRaw > 0 && out.PositionHoldBeforeRaw >= 0 && out.PositionHoldAfterRaw == out.PositionHoldBeforeRaw &&
		out.WalletTotalBeforeRaw == out.WalletTotalAfterRaw && out.WalletTotalBeforeRaw >= out.OpenHoldBeforeRaw &&
		out.WalletTotalBeforeRaw-out.OpenHoldBeforeRaw >= out.PositionHoldBeforeRaw
}

func ValidOwnedCancelResult(in StandardFuturesV2CancelInput, out StandardFuturesV2CancelResult) bool {
	c, r := in.Command, out.Receipt
	return ownedCancelCore(in, out) && r.EffectID == c.EffectID && r.Kind == "cancel" && r.Symbol == c.Symbol &&
		r.Status == "applied" && r.Version == c.ExpectedVersion+1 && r.EvidenceID == "" && r.WindowID == "" && r.IncidentID == "" &&
		r.TreasuryRaw == 0 && r.UnfundedRaw == 0 && r.RevenueRaw == 0 && r.RecoveredProfitRaw == 0 &&
		out.OpenHoldAfterRaw == 0 && out.ReleasedRaw == out.OpenHoldBeforeRaw
}

func validFreshOwnedCancelResolution(in StandardFuturesV2CancelInput, out StandardFuturesV2CancelResult) bool {
	return ownedCancelCore(in, out) && out.Receipt == (wallet.Receipt{}) && out.OpenHoldAfterRaw == out.OpenHoldBeforeRaw && out.ReleasedRaw == 0
}

type StandardV2OwnedCancelAuthority struct {
	client  *standardV2AuthorityClient
	execute bool
	held    *BI2XHeldCancelPins
}

func NewStandardV2OwnedCancelAuthority(ctx context.Context, dsn string, scope StandardV2WriteScope, execute bool) (*StandardV2OwnedCancelAuthority, error) {
	role, proc := StandardV2OwnedCancelResolverRole, standardV2OwnedCancelResolverProc
	if execute {
		role, proc = StandardV2OwnedCancelExecutorRole, standardV2OwnedCancelExecutorProc
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, role, "owned-cancel", proc)
	if e != nil {
		return nil, e
	}
	return &StandardV2OwnedCancelAuthority{client: c, execute: execute}, nil
}

const (
	BI2XHeldCancelResolverRole = "bitdx_futures_v2_bi2x_cancel_resolver"
	BI2XHeldCancelExecutorRole = "bitdx_futures_v2_bi2x_cancel_executor"
	bi2xCancelResolverProc     = "bitdx_v2_authority.resolve_ordinary_bi2x_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,text,bytea)"
	bi2xCancelExecutorProc     = "bitdx_v2_authority.execute_ordinary_bi2x_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,text,bytea)"
)

type BI2XHeldCancelPins struct {
	HeldOnly                     bool
	CheckpointRef, RuntimeDigest string
}

// NewBI2XHeldCancelAuthority uses different PostgreSQL roles/procedures.
// This does not register either the public or standard private listener.
func NewBI2XHeldCancelAuthority(ctx context.Context, dsn string, scope StandardV2WriteScope, p BI2XHeldCancelPins, execute bool) (*StandardV2OwnedCancelAuthority, error) {
	if !p.HeldOnly || scope.SymbolsCSV != BI2XHeldSymbol || !recoveryHex(p.RuntimeDigest) || !recoveryID.MatchString(p.CheckpointRef) {
		return nil, ErrStandardV2WriteInvalid
	}
	role, proc := BI2XHeldCancelResolverRole, bi2xCancelResolverProc
	if execute {
		role, proc = BI2XHeldCancelExecutorRole, bi2xCancelExecutorProc
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, role, "bi2x-held-owned-cancel", proc)
	if e != nil {
		return nil, e
	}
	return &StandardV2OwnedCancelAuthority{client: c, execute: execute, held: &p}, nil
}

func (s *StandardV2OwnedCancelAuthority) Close() { s.client.pool.Close() }
func (s *StandardV2OwnedCancelAuthority) Check(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadOnly)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}
func (s *StandardV2OwnedCancelAuthority) Apply(ctx context.Context, id StandardV2WriteIdentity, in StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error) {
	var out StandardFuturesV2CancelResult
	c := in.Command
	if s == nil || (s.held == nil && c.Symbol == BI2XHeldSymbol) || !ValidOwnedCancelInput(in) || !s.client.symbols[c.Symbol] || c.Symbol != id.Symbol ||
		id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || in.ReleaseRef != id.ReleaseRef ||
		in.ReleaseEpoch != id.ReleaseEpoch || id.OrderMode != "LIMIT_GTC" || id.Generation < 1 ||
		!standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return out, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	mode, query := pgx.ReadOnly, "SELECT bitdx_v2_authority.resolve_ordinary_owned_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9)"
	if s.execute {
		mode, query = pgx.ReadWrite, "SELECT bitdx_v2_authority.execute_ordinary_owned_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9)"
	}
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, mode)
	if e != nil {
		return out, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	consent, _ := hex.DecodeString(in.ConsentDigest)
	wire, _ := json.Marshal(c)
	var raw []byte
	args := []any{id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.Generation, id.WriterID, lease[:], in.IntentID, consent, wire}
	if s.held != nil {
		query = "SELECT bitdx_v2_authority.resolve_ordinary_bi2x_owned_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)"
		if s.execute {
			query = "SELECT bitdx_v2_authority.execute_ordinary_bi2x_owned_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)"
		}
		digest, _ := hex.DecodeString(s.held.RuntimeDigest)
		args = append(args, s.held.CheckpointRef, digest)
	}
	e = tx.QueryRow(ctx, query, args...).Scan(&raw)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) {
			switch pe.Code {
			case "P8701":
				return out, ErrStandardV2WriteConflict
			case "P8702":
				return out, ErrStandardV2WriteUnfunded
			case "P8703":
				return out, ErrStandardV2WriteInvalid
			}
		}
		return out, ErrStandardV2WriteUnavailable
	}
	var result StandardFuturesV2CancelResult
	if len(raw) == 0 || len(raw) > 12<<10 || !decodeCanonicalRecovery(raw, &result) ||
		!(ValidOwnedCancelResult(in, result) || (!s.execute && validFreshOwnedCancelResolution(in, result))) ||
		result.WriterGeneration > id.Generation || (!result.Receipt.Replayed && result.WriterGeneration != id.Generation) ||
		(!s.execute && result.Receipt.Kind != "" && !result.Receipt.Replayed) || tx.Commit(ctx) != nil {
		return out, ErrStandardV2WriteUnavailable
	}
	return result, nil
}
