package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	StandardV3AtomicExecutorRole = "bitdx_futures_v2_atomic_plan_executor"
	standardV3AtomicExecutorProc = "bitdx_v2_authority.execute_atomic_owner_mode_v3(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea)"
	StandardV3AtomicOrderMode    = "ATOMIC_OWNER_V3"
)

// AtomicV3SignerPins are supplied by a separately admitted protected
// operator configuration. No signer keys are generated or trusted from a
// request; this adapter supplies neither funding, checkpoint nor authority.
type AtomicV3SignerPin struct {
	Ref       string
	PublicKey ed25519.PublicKey
}
type AtomicV3SignerPins struct {
	Owners     map[string]AtomicV3SignerPin
	Policy     AtomicV3SignerPin
	Checkpoint AtomicV3SignerPin
}
type AtomicV3MakerConsent struct {
	EffectID  string
	Signature []byte
}
type AtomicV3PlanProof struct {
	OwnerSignature, PolicySignature         []byte
	CheckpointManifest, CheckpointSignature []byte
	Makers                                  []AtomicV3MakerConsent
}

// The independent pre-checkpoint signer signs these exact ordered bytes
// under the fixed checkpoint domain. This is not the later post-image
// recovery signature, and this package never issues it.
type AtomicV3CheckpointManifest struct {
	Version          int    `json:"version"`
	CheckpointRef    string `json:"checkpointRef"`
	ReleaseRef       string `json:"releaseRef"`
	ReleaseEpoch     int64  `json:"releaseEpoch"`
	Symbol           string `json:"symbol"`
	WriterID         string `json:"writerId"`
	WriterGeneration int64  `json:"writerGeneration"`
	SourceSequence   int64  `json:"sourceSequence"`
	BookSequence     int64  `json:"bookSequence"`
	SourceSHA256     string `json:"sourceSha256"`
	BookSHA256       string `json:"bookSha256"`
	ObservedUnix     int64  `json:"observedUnix"`
	ExpiresUnix      int64  `json:"expiresUnix"`
}
type atomicV3MakerProof struct {
	EffectID        string `json:"effectId"`
	MakerOwnerID    string `json:"makerOwnerId"`
	SignerRef       string `json:"signerRef"`
	KeySHA256       string `json:"keySha256"`
	SignatureSHA256 string `json:"signatureSha256"`
}
type atomicV3VerifiedProof struct {
	raw, makers                                                                                      []byte
	owner, policy, checkpoint                                                                        AtomicV3SignerPin
	plan                                                                                             w.OwnerModePlanV3
	ownerKey, policyKey, ownerSig, policySig, checkpointKey, checkpointManifest, checkpointSignature [32]byte
}

// StandardV3AtomicExecutor is an explicit, unmounted, role-bound native
// transaction adapter. Only the existing trusted protected registration
// path may supply its expected scope/connection/pins. Constructor success
// is not activation or proof of the current database authority.
type StandardV3AtomicExecutor struct {
	client *standardV2AuthorityClient
	pins   AtomicV3SignerPins
}

func cloneAtomicV3Pins(p AtomicV3SignerPins) (AtomicV3SignerPins, bool) {
	good := func(x AtomicV3SignerPin) bool {
		return ordinaryReleaseReference.MatchString(x.Ref) && len(x.PublicKey) == ed25519.PublicKeySize && !bytes.Equal(x.PublicKey, make([]byte, ed25519.PublicKeySize))
	}
	if !good(p.Policy) || !good(p.Checkpoint) || p.Policy.Ref == p.Checkpoint.Ref || bytes.Equal(p.Policy.PublicKey, p.Checkpoint.PublicKey) || len(p.Owners) == 0 || len(p.Owners) > 4096 {
		return AtomicV3SignerPins{}, false
	}
	out := AtomicV3SignerPins{Owners: make(map[string]AtomicV3SignerPin, len(p.Owners)), Policy: AtomicV3SignerPin{p.Policy.Ref, append(ed25519.PublicKey(nil), p.Policy.PublicKey...)}, Checkpoint: AtomicV3SignerPin{p.Checkpoint.Ref, append(ed25519.PublicKey(nil), p.Checkpoint.PublicKey...)}}
	keys := map[string]bool{string(p.Policy.PublicKey): true, string(p.Checkpoint.PublicKey): true}
	refs := map[string]bool{p.Policy.Ref: true, p.Checkpoint.Ref: true}
	for owner, pin := range p.Owners {
		if !ordinaryReleaseReference.MatchString(owner) || !good(pin) || keys[string(pin.PublicKey)] || refs[pin.Ref] {
			return AtomicV3SignerPins{}, false
		}
		keys[string(pin.PublicKey)] = true
		refs[pin.Ref] = true
		out.Owners[owner] = AtomicV3SignerPin{pin.Ref, append(ed25519.PublicKey(nil), pin.PublicKey...)}
	}
	return out, true
}
func NewStandardV3AtomicExecutor(ctx context.Context, dsn string, scope StandardV2WriteScope, pins AtomicV3SignerPins) (*StandardV3AtomicExecutor, error) {
	if ctx == nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneAtomicV3Pins(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	c, err := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV3AtomicExecutorRole, "dedicated-atomic-owner-v3", standardV3AtomicExecutorProc)
	if err != nil {
		return nil, err
	}
	return &StandardV3AtomicExecutor{client: c, pins: p}, nil
}
func (s *StandardV3AtomicExecutor) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}

// Proofs are role/owner scoped exact original V3 plan signatures. Signature
// success is necessary, not sufficient: the protected native function
// independently binds exact admitted bytes, consent, policy and live state.
func verifyAtomicV3Proof(pins AtomicV3SignerPins, plan w.OwnerModePlanV3, proof AtomicV3PlanProof) (atomicV3VerifiedProof, error) {
	var out atomicV3VerifiedProof
	raw, err := w.EncodeOwnerModePlanV3(plan)
	if err != nil {
		return out, ErrStandardV2WriteInvalid
	}
	plan, err = w.DecodeOwnerModePlanV3(raw)
	if err != nil || plan.Intent.ReduceOnly || len(proof.Makers) != len(plan.Fills) || len(proof.OwnerSignature) != ed25519.SignatureSize || len(proof.PolicySignature) != ed25519.SignatureSize || len(proof.CheckpointSignature) != ed25519.SignatureSize || len(proof.CheckpointManifest) == 0 || len(proof.CheckpointManifest) > 8192 {
		return out, ErrStandardV2WriteInvalid
	}
	// Copy bounded inputs before verifying or retaining hashes. As usual,
	// caller-owned slices must not be concurrently modified during capture.
	ownerSignature := append([]byte(nil), proof.OwnerSignature...)
	policySignature := append([]byte(nil), proof.PolicySignature...)
	checkpointSignature := append([]byte(nil), proof.CheckpointSignature...)
	checkpointRaw := append([]byte(nil), proof.CheckpointManifest...)
	var checkpoint AtomicV3CheckpointManifest
	if json.Unmarshal(checkpointRaw, &checkpoint) != nil {
		return out, ErrStandardV2WriteInvalid
	}
	canonical, err := json.Marshal(checkpoint)
	if err != nil || !bytes.Equal(canonical, checkpointRaw) || checkpoint.Version != 3 ||
		checkpoint.CheckpointRef != plan.CheckpointRef || checkpoint.ReleaseRef != plan.Intent.ReleaseRef || checkpoint.ReleaseEpoch != plan.Intent.ReleaseEpoch ||
		checkpoint.Symbol != plan.Intent.Symbol || checkpoint.WriterID != plan.WriterID || checkpoint.WriterGeneration != plan.WriterGeneration ||
		checkpoint.SourceSequence != plan.CheckpointSequence || checkpoint.BookSequence != plan.BookSequence ||
		checkpoint.SourceSHA256 != plan.SourceHeadSHA256 || checkpoint.BookSHA256 != plan.BookHeadSHA256 ||
		checkpoint.ObservedUnix < 1 || checkpoint.ObservedUnix > plan.ObservedUnix || checkpoint.ExpiresUnix < plan.ExpiresUnix || checkpoint.ExpiresUnix > 999999999999 {
		return out, ErrStandardV2WriteConflict
	}
	if len(pins.Checkpoint.PublicKey) != ed25519.PublicKeySize || !ed25519.Verify(pins.Checkpoint.PublicKey, append([]byte("BITDX_FUTURES_V3_CHECKPOINT_V1\n"), checkpointRaw...), checkpointSignature) {
		return out, ErrStandardV2WriteConflict
	}
	owner, ok := pins.Owners[plan.Intent.OwnerID]
	if !ok || len(owner.PublicKey) != ed25519.PublicKeySize || len(pins.Policy.PublicKey) != ed25519.PublicKeySize {
		return out, ErrStandardV2WriteUnavailable
	}
	if !ed25519.Verify(owner.PublicKey, append([]byte("BITDX_FUTURES_V3_OWNER_PLAN_V1\n"), raw...), ownerSignature) ||
		!ed25519.Verify(pins.Policy.PublicKey, append([]byte("BITDX_FUTURES_V3_POLICY_PLAN_V1\n"), raw...), policySignature) {
		return out, ErrStandardV2WriteConflict
	}
	rows := make([]atomicV3MakerProof, 0, len(plan.Fills))
	for n, f := range plan.Fills {
		p := proof.Makers[n]
		pin, found := pins.Owners[f.MakerOwnerID]
		if len(p.Signature) != ed25519.SignatureSize {
			return out, ErrStandardV2WriteConflict
		}
		signature := append([]byte(nil), p.Signature...)
		if !found || len(pin.PublicKey) != ed25519.PublicKeySize || p.EffectID != f.Effect.EffectID || !ed25519.Verify(pin.PublicKey, append([]byte("BITDX_FUTURES_V3_MAKER_PLAN_V1\n"+f.Effect.EffectID+"\n"+f.MakerOwnerID+"\n"), raw...), signature) {
			return out, ErrStandardV2WriteConflict
		}
		k, h := sha256.Sum256(pin.PublicKey), sha256.Sum256(signature)
		rows = append(rows, atomicV3MakerProof{p.EffectID, f.MakerOwnerID, pin.Ref, hex.EncodeToString(k[:]), hex.EncodeToString(h[:])})
	}
	makerBytes, err := json.Marshal(rows)
	if err != nil {
		return out, ErrStandardV2WriteInvalid
	}
	out = atomicV3VerifiedProof{raw: raw, makers: makerBytes, plan: plan, owner: owner, policy: pins.Policy, checkpoint: pins.Checkpoint, ownerKey: sha256.Sum256(owner.PublicKey), policyKey: sha256.Sum256(pins.Policy.PublicKey), ownerSig: sha256.Sum256(ownerSignature), policySig: sha256.Sum256(policySignature), checkpointKey: sha256.Sum256(pins.Checkpoint.PublicKey), checkpointManifest: sha256.Sum256(checkpointRaw), checkpointSignature: sha256.Sum256(checkpointSignature)}
	return out, nil
}

type AtomicV3ExecutionResult struct {
	Outcome  w.OwnerModeOutcomeV3
	Original []byte
}

// Execute verifies immutable signatures and consumes exactly one protected
// native transaction. A lost commit acknowledgement is unknown; callers
// must reconcile/retry the SAME plan, never make another economic command.
func (s *StandardV3AtomicExecutor) Execute(ctx context.Context, id StandardV2WriteIdentity, p w.OwnerModePlanV3, proof AtomicV3PlanProof) (AtomicV3ExecutionResult, error) {
	var zero AtomicV3ExecutionResult
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardV3AtomicOrderMode || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch ||
		!s.client.symbols[id.Symbol] || p.Intent.Symbol != id.Symbol || p.Intent.ReleaseRef != id.ReleaseRef || p.Intent.ReleaseEpoch != id.ReleaseEpoch ||
		id.Generation < 1 || p.WriterGeneration > id.Generation || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return zero, ErrStandardV2WriteInvalid
	}
	v, err := verifyAtomicV3Proof(s.pins, p, proof)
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
	err = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_atomic_owner_mode_v3($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], v.raw, v.owner.Ref, v.policy.Ref,
		v.ownerKey[:], v.policyKey[:], v.ownerSig[:], v.policySig[:], v.makers, v.checkpoint.Ref, v.checkpointKey[:], v.checkpointManifest[:], v.checkpointSignature[:]).Scan(&raw)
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
