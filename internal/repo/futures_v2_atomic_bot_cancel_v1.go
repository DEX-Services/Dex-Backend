package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"time"
)

const (
	// Proposed fixed separate native CANCEL-only role; not provisioned here.
	StandardV3AtomicBotCancelRole = "bitdx_futures_v2_atomic_bot_cancel_executor"
	standardV3AtomicBotCancelProc = "bitdx_v2_authority.execute_atomic_v3_bot_cancel_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea)"
)

type AtomicV3BotCancelIssuerPin struct {
	Ref, KeyRef, Role string
	PublicKey         ed25519.PublicKey
}
type AtomicV3BotCancelBinding struct {
	Bot                                                                              AtomicV3BotBinding
	ClientID, OrderID                                                                string
	OpeningIntentSHA256, OpeningPlanSHA256, OpeningGrantSHA256, OpeningOutcomeSHA256 string
}
type AtomicV3BotCancelGrantProof struct{ GrantBytes, Signature []byte }
type StandardV3AtomicBotCancelExecutor struct {
	client *standardV2AuthorityClient
	pins   AtomicV3ExitPins
	bot    AtomicV3BotCancelIssuerPin
}

// Only independently admitted protected configuration may construct these
// role-specific pins. Distinct keys do not themselves establish separation
// of real authority. SQL additionally checks the actual original opening
// issuer key/ref, including if that opening pin has since rotated.
func cloneAtomicV3BotCancelPin(p AtomicV3ExitPins, opening AtomicV3BotIssuerPin, stop AtomicV3BotCancelIssuerPin) (AtomicV3BotCancelIssuerPin, bool) {
	op, ok := cloneAtomicV3BotPin(p.Plan, opening)
	if !ok || stop.Role != w.CancelGrantIssuerRoleV1 || !ordinaryReleaseReference.MatchString(stop.Ref) ||
		!ordinaryReleaseReference.MatchString(stop.KeyRef) || len(stop.PublicKey) != ed25519.PublicKeySize ||
		bytes.Equal(stop.PublicKey, make([]byte, ed25519.PublicKeySize)) || bytes.Equal(stop.PublicKey, op.PublicKey) ||
		(stop.Ref == op.Ref && stop.KeyRef == op.KeyRef) {
		return AtomicV3BotCancelIssuerPin{}, false
	}
	separate := func(x AtomicV3SignerPin) bool {
		if x.Ref == "" && len(x.PublicKey) == 0 {
			return true
		}
		return stop.Ref != x.Ref && stop.KeyRef != x.Ref && !bytes.Equal(stop.PublicKey, x.PublicKey)
	}
	if !separate(p.Plan.Policy) || !separate(p.Plan.Checkpoint) || !separate(p.Match) {
		return AtomicV3BotCancelIssuerPin{}, false
	}
	for _, x := range p.Plan.Owners {
		if !separate(x) {
			return AtomicV3BotCancelIssuerPin{}, false
		}
	}
	for _, x := range p.Clearing {
		if !separate(x) {
			return AtomicV3BotCancelIssuerPin{}, false
		}
	}
	stop.PublicKey = append(ed25519.PublicKey(nil), stop.PublicKey...)
	return stop, true
}
func NewStandardV3AtomicBotCancelExecutor(ctx context.Context, dsn string, scope StandardV2WriteScope, pins AtomicV3ExitPins,
	opening AtomicV3BotIssuerPin, stop AtomicV3BotCancelIssuerPin) (*StandardV3AtomicBotCancelExecutor, error) {
	if ctx == nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneAtomicV3ExitPins(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	bp, ok := cloneAtomicV3BotCancelPin(p, opening, stop)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	c, err := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV3AtomicBotCancelRole, "dedicated-atomic-bot-cancel-v3", standardV3AtomicBotCancelProc)
	if err != nil {
		return nil, err
	}
	return &StandardV3AtomicBotCancelExecutor{client: c, pins: p, bot: bp}, nil
}
func (s *StandardV3AtomicBotCancelExecutor) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}

type atomicV3VerifiedBotCancelGrant struct {
	raw            []byte
	key, signature [sha256.Size]byte
}

// Exact additional bot cancel signature and identity. Existing independent
// native exit owner/policy/checkpoint proof remains mandatory. Actual stored
// original opening grant/outcome and globally consumed nonce are compared
// by the native protected transaction, not inferred from these hash inputs.
func verifyAtomicV3BotCancelGrant(pin AtomicV3BotCancelIssuerPin, binding AtomicV3BotCancelBinding, id StandardV2WriteIdentity,
	v atomicV3ExitVerified, proof AtomicV3BotCancelGrantProof, now time.Time) (atomicV3VerifiedBotCancelGrant, error) {
	var zero atomicV3VerifiedBotCancelGrant
	if len(proof.GrantBytes) == 0 || len(proof.GrantBytes) > 8192 || len(proof.Signature) != ed25519.SignatureSize ||
		len(pin.PublicKey) != ed25519.PublicKeySize || pin.Role != w.CancelGrantIssuerRoleV1 {
		return zero, ErrStandardV2WriteInvalid
	}
	raw, sig := append([]byte(nil), proof.GrantBytes...), append([]byte(nil), proof.Signature...)
	g, err := w.DecodeCancelGrantV1(raw)
	if err != nil || g.IssuerRef != pin.Ref || g.IssuerKeyRef != pin.KeyRef ||
		!ed25519.Verify(pin.PublicKey, append([]byte(w.CancelGrantDomainV1), raw...), sig) {
		return zero, ErrStandardV2WriteConflict
	}
	p, leg := v.plan, v.plan.First
	lease := sha256.Sum256([]byte(id.LeaseToken))
	ph := sha256.Sum256(v.raw)
	current := now.UTC().Unix()
	if p.Kind != "CANCEL" || current < 1 || current < g.IssuedUnix || current >= g.ExpiresUnix || g.IssuedUnix < p.ObservedUnix || g.ExpiresUnix > p.ExpiresUnix ||
		g.BotID != binding.Bot.BotID || g.OwnerID != binding.Bot.OwnerID || g.BotSpecSHA256 != binding.Bot.BotSpecSHA256 || g.BotPlanID != binding.Bot.BotPlanID ||
		g.ClientID != binding.ClientID || g.OrderID != binding.OrderID || g.OpeningIntentSHA256 != binding.OpeningIntentSHA256 ||
		g.OpeningPlanSHA256 != binding.OpeningPlanSHA256 || g.OpeningGrantSHA256 != binding.OpeningGrantSHA256 || g.OpeningOutcomeSHA256 != binding.OpeningOutcomeSHA256 ||
		g.OwnerID != leg.OwnerID || g.OrderID != leg.OrderID || g.ExpectedOrderVersion != leg.Version || g.RemainingQtyRaw != leg.QtyRaw ||
		g.RemainingRiskRaw != leg.RiskRaw || g.RemainingFeeRaw != leg.FeeRaw || g.ExitActionRef != p.ActionRef || g.ExitEffectID != p.EffectID ||
		g.ExitPlanSHA256 != hex.EncodeToString(ph[:]) || g.Symbol != p.Symbol || g.ReleaseRef != p.ReleaseRef || g.ReleaseEpoch != p.ReleaseEpoch ||
		g.Symbol != id.Symbol || g.ReleaseRef != id.ReleaseRef || g.ReleaseEpoch != id.ReleaseEpoch || g.WriterID != id.WriterID || g.WriterGeneration != id.Generation ||
		g.WriterID != p.WriterID || g.WriterGeneration != p.WriterGeneration || g.WriterLeaseSHA256 != hex.EncodeToString(lease[:]) ||
		g.SourceSHA256 != p.SourceSHA256 || g.BookSHA256 != p.BookSHA256 || g.SourceSequence != p.SourceSequence || g.BookSequence != p.BookSequence ||
		g.CheckpointRef != p.CheckpointRef {
		return zero, ErrStandardV2WriteConflict
	}
	return atomicV3VerifiedBotCancelGrant{raw: raw, key: sha256.Sum256(pin.PublicKey), signature: sha256.Sum256(sig)}, nil
}

// Execute is CANCEL-only. Exact user owner/policy/current checkpoint proof
// is still verified by the existing native proof adapter; bot authorization
// is additional and cannot substitute. Original native receipt returned
// only after successful transaction commit. It is not separately signed
// current terminal state or clearance to delete a bot. An expired/rotated
// grant or unknown transaction needs dedicated independent reconciliation.
func (s *StandardV3AtomicBotCancelExecutor) Execute(ctx context.Context, id StandardV2WriteIdentity, p AtomicV3ExitPlan, proof AtomicV3ExitProof,
	binding AtomicV3BotCancelBinding, grant AtomicV3BotCancelGrantProof) (AtomicV3ExitResult, error) {
	var zero AtomicV3ExitResult
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || p.Kind != "CANCEL" || id.OrderMode != StandardV3AtomicExitMode ||
		id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] ||
		p.Symbol != id.Symbol || p.ReleaseRef != id.ReleaseRef || p.ReleaseEpoch != id.ReleaseEpoch || id.Generation < 1 || p.WriterGeneration != id.Generation ||
		!standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) ||
		len(grant.GrantBytes) == 0 || len(grant.GrantBytes) > 8192 || len(grant.Signature) != ed25519.SignatureSize {
		return zero, ErrStandardV2WriteInvalid
	}
	grant = AtomicV3BotCancelGrantProof{append([]byte(nil), grant.GrantBytes...), append([]byte(nil), grant.Signature...)}
	v, err := verifyAtomicV3ExitProof(s.pins, p, proof)
	if err != nil {
		return zero, err
	}
	g, err := verifyAtomicV3BotCancelGrant(s.bot, binding, id, v, grant, time.Now().UTC())
	if err != nil {
		return zero, err
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	tx, err := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadWrite)
	if err != nil {
		return zero, err
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw []byte
	err = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_atomic_v3_bot_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], v.raw, v.proof, s.pins.Plan.Checkpoint.Ref, v.checkpointKey[:], v.checkpointManifest[:], v.checkpointSignature[:],
		g.raw, g.key[:], g.signature[:]).Scan(&raw)
	if err != nil {
		var pe *pgconn.PgError
		if errors.As(err, &pe) {
			switch pe.Code {
			case "P8701":
				return zero, ErrStandardV2WriteConflict
			case "P8702":
				return zero, ErrStandardV2WriteUnfunded
			case "P8703":
				return zero, ErrStandardV2WriteInvalid
			}
		}
		return zero, ErrStandardV2WriteUnavailable
	}
	r, err := decodeAtomicV3ExitReceipt(raw, v.raw, v.plan)
	if err != nil {
		return zero, err
	}
	if tx.Commit(ctx) != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return AtomicV3ExitResult{r, append([]byte(nil), raw...)}, nil
}
