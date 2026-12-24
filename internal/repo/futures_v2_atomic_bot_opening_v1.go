package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	// Proposed dedicated role; no role is created, granted or mounted by this source.
	StandardV3AtomicBotExecutorRole = "bitdx_futures_v2_atomic_bot_executor"
	standardV3AtomicBotExecutorProc = "bitdx_v2_authority.execute_atomic_bot_mode_v3(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea)"
)

// AtomicV3BotIssuerPin comes only from independently admitted bot issuer
// configuration. Distinct key material is necessary but not actual role
// independence. This source does not create an issuer or approval.
type AtomicV3BotIssuerPin struct {
	Ref, KeyRef, Role string
	PublicKey         ed25519.PublicKey
}

// AtomicV3BotBinding is the expected independently admitted bot-specific
// identity derived by the protected future registration path; not a
// browser/user-gateway claim or general signer callback.
type AtomicV3BotBinding struct {
	BotID, OwnerID, BotSpecSHA256, BotPlanID string
}

type AtomicV3BotGrantProof struct {
	GrantBytes, Signature []byte
}

type StandardV3AtomicBotExecutor struct {
	client *standardV2AuthorityClient
	pins   AtomicV3SignerPins
	bot    AtomicV3BotIssuerPin
}

func cloneAtomicV3BotPin(pins AtomicV3SignerPins, bot AtomicV3BotIssuerPin) (AtomicV3BotIssuerPin, bool) {
	if bot.Role != w.OpeningGrantIssuerRoleV1 || !ordinaryReleaseReference.MatchString(bot.Ref) ||
		!ordinaryReleaseReference.MatchString(bot.KeyRef) || len(bot.PublicKey) != ed25519.PublicKeySize ||
		bytes.Equal(bot.PublicKey, make([]byte, ed25519.PublicKeySize)) {
		return AtomicV3BotIssuerPin{}, false
	}
	separate := func(p AtomicV3SignerPin) bool {
		return bot.Ref != p.Ref && bot.KeyRef != p.Ref && !bytes.Equal(bot.PublicKey, p.PublicKey)
	}
	if !separate(pins.Policy) || !separate(pins.Checkpoint) {
		return AtomicV3BotIssuerPin{}, false
	}
	for _, p := range pins.Owners {
		if !separate(p) {
			return AtomicV3BotIssuerPin{}, false
		}
	}
	bot.PublicKey = append(ed25519.PublicKey(nil), bot.PublicKey...)
	return bot, true
}

// Constructor is not a registration, grant or live activation. The role
// must actually be separately approved and have only the exact protected
// bot function privilege; current shared owner executor role is not reused.
func NewStandardV3AtomicBotExecutor(ctx context.Context, dsn string, scope StandardV2WriteScope, pins AtomicV3SignerPins, bot AtomicV3BotIssuerPin) (*StandardV3AtomicBotExecutor, error) {
	if ctx == nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneAtomicV3Pins(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	b, ok := cloneAtomicV3BotPin(p, bot)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	c, err := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV3AtomicBotExecutorRole, "dedicated-atomic-bot-v3", standardV3AtomicBotExecutorProc)
	if err != nil {
		return nil, err
	}
	return &StandardV3AtomicBotExecutor{client: c, pins: p, bot: b}, nil
}

func (s *StandardV3AtomicBotExecutor) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}

type atomicV3VerifiedBotGrant struct {
	raw            []byte
	key, signature [sha256.Size]byte
}

// verifyAtomicV3BotGrant adds the exact independent bot signature and local
// identity binding. Existing verifyAtomicV3Proof must still succeed. The
// native function independently compares the protected admitted grant row
// and actual lease/Book/custody/policy before consuming it in the same Tx.
func verifyAtomicV3BotGrant(bot AtomicV3BotIssuerPin, binding AtomicV3BotBinding, id StandardV2WriteIdentity,
	v atomicV3VerifiedProof, proof AtomicV3BotGrantProof, now time.Time) (atomicV3VerifiedBotGrant, error) {
	var zero atomicV3VerifiedBotGrant
	if len(proof.GrantBytes) == 0 || len(proof.GrantBytes) > 8192 || len(proof.Signature) != ed25519.SignatureSize ||
		len(bot.PublicKey) != ed25519.PublicKeySize || bot.Role != w.OpeningGrantIssuerRoleV1 {
		return zero, ErrStandardV2WriteInvalid
	}
	raw, sig := append([]byte(nil), proof.GrantBytes...), append([]byte(nil), proof.Signature...)
	g, err := w.DecodeOpeningGrantV1(raw)
	msg := append([]byte(w.OpeningGrantDomainV1), raw...)
	if err != nil || g.IssuerRef != bot.Ref || g.IssuerKeyRef != bot.KeyRef || !ed25519.Verify(bot.PublicKey, msg, sig) {
		return zero, ErrStandardV2WriteConflict
	}
	p := v.plan
	i := p.Intent
	lease := sha256.Sum256([]byte(id.LeaseToken))
	ph := sha256.Sum256(v.raw)
	current := now.UTC().Unix()
	if i.ReduceOnly || current < 1 || current < g.IssuedUnix || current >= g.ExpiresUnix ||
		g.IssuedUnix < p.ObservedUnix || g.IssuedUnix < i.NotBeforeUnix || g.ExpiresUnix > p.ExpiresUnix || g.ExpiresUnix > i.ExpiresUnix ||
		g.BotID != binding.BotID || g.OwnerID != binding.OwnerID || g.BotSpecSHA256 != binding.BotSpecSHA256 || g.BotPlanID != binding.BotPlanID ||
		g.OwnerID != i.OwnerID || g.ClientID != i.ClientID || g.OrderID != i.OrderID ||
		g.Symbol != i.Symbol || g.ReleaseRef != i.ReleaseRef || g.ReleaseEpoch != i.ReleaseEpoch ||
		g.Symbol != id.Symbol || g.ReleaseRef != id.ReleaseRef || g.ReleaseEpoch != id.ReleaseEpoch ||
		g.WriterID != id.WriterID || g.WriterGeneration != id.Generation || g.WriterID != p.WriterID || g.WriterGeneration != p.WriterGeneration ||
		g.WriterLeaseSHA256 != hex.EncodeToString(lease[:]) ||
		g.SourceHeadSHA256 != p.SourceHeadSHA256 || g.BookHeadSHA256 != p.BookHeadSHA256 || g.BookSequence != p.BookSequence ||
		g.CheckpointRef != p.CheckpointRef || g.CheckpointSequence != p.CheckpointSequence ||
		g.IntentSHA256 != p.IntentSHA256 || g.PlanSHA256 != hex.EncodeToString(ph[:]) {
		return zero, ErrStandardV2WriteConflict
	}
	return atomicV3VerifiedBotGrant{raw: raw, key: sha256.Sum256(bot.PublicKey), signature: sha256.Sum256(sig)}, nil
}

// Execute verifies exact owner, policy, checkpoint and maker signatures
// AND the additional bot grant. No generic user-token substitution.
// Fresh native execution/nonce consumption and original-result read play
// occur only in the exact protected transaction; unknown commit is unknown.
// Expired or rotated grants cannot execute again; distinct independently
// authorized current recovery is required and is not supplied here.
func (s *StandardV3AtomicBotExecutor) Execute(ctx context.Context, id StandardV2WriteIdentity, p w.OwnerModePlanV3,
	proof AtomicV3PlanProof, botBinding AtomicV3BotBinding, grantProof AtomicV3BotGrantProof) (AtomicV3ExecutionResult, error) {
	var zero AtomicV3ExecutionResult
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardV3AtomicOrderMode || id.ReleaseRef != s.client.release ||
		id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || p.Intent.Symbol != id.Symbol || p.Intent.ReleaseRef != id.ReleaseRef ||
		p.Intent.ReleaseEpoch != id.ReleaseEpoch || id.Generation < 1 || p.WriterGeneration != id.Generation ||
		!standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) ||
		len(grantProof.GrantBytes) == 0 || len(grantProof.GrantBytes) > 8192 || len(grantProof.Signature) != ed25519.SignatureSize {
		return zero, ErrStandardV2WriteInvalid
	}
	// Snapshot exact bounded grant bytes before any other validation or lock wait.
	grantProof = AtomicV3BotGrantProof{GrantBytes: append([]byte(nil), grantProof.GrantBytes...), Signature: append([]byte(nil), grantProof.Signature...)}
	v, err := verifyAtomicV3Proof(s.pins, p, proof)
	if err != nil {
		return zero, err
	}
	g, err := verifyAtomicV3BotGrant(s.bot, botBinding, id, v, grantProof, time.Now().UTC())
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
	err = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_atomic_bot_mode_v3($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], v.raw, v.owner.Ref, v.policy.Ref,
		v.ownerKey[:], v.policyKey[:], v.ownerSig[:], v.policySig[:], v.makers, v.checkpoint.Ref, v.checkpointKey[:], v.checkpointManifest[:], v.checkpointSignature[:],
		g.raw, g.key[:], g.signature[:]).Scan(&raw)
	if err != nil {
		var e *pgconn.PgError
		if errors.As(err, &e) {
			switch e.Code {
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
	parsed, err := w.DecodeOwnerModeOutcomeV3(raw, v.plan)
	if err != nil {
		return zero, ErrStandardV2WriteConflict
	}
	if tx.Commit(ctx) != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return AtomicV3ExecutionResult{Outcome: parsed, Original: append([]byte(nil), raw...)}, nil
}
