package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"time"
)

const StandardFeeAtomicExecutorRoleV1 = "bitdx_futures_v3_fee_atomic_executor"
const StandardFeeAtomicRecoveryRoleV1 = "bitdx_futures_v3_fee_recovery_reader"
const StandardFeeAtomicOrderModeV1 = "STOCK_FEE_ATOMIC_V1"
const standardFeeAtomicProcV1 = "bitdx_v2_authority.execute_atomic_fee_owner_mode_v1(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea)"
const standardFeeRecoveryProcV1 = "bitdx_v2_authority.read_atomic_fee_v1_outcome(text,bigint,text,text,bigint,bytea,bytea)"

type FeeAtomicPlanProofV1 struct {
	// Inner exact original ordinary order owner/maker/policy signatures. The
	// checkpoint fields carry the new V5 fee-domain signed checkpoint instead
	// of a version3 zero-fee checkpoint.
	Inner AtomicV3PlanProof
	Outer w.OwnerFeePlanProofV1
}
type feeNativeMakerProofV1 struct {
	EffectID               string `json:"effectId"`
	KeySHA256              string `json:"keySha256"`
	ConsentSignatureSHA256 string `json:"consentSignatureSha256"`
	TermsSignatureSHA256   string `json:"termsSignatureSha256"`
}
type feeVerifiedProofV1 struct {
	inner                                                atomicV3VerifiedProof
	outerRaw, makers                                     []byte
	ownerSignature, policySignature, takerTermsSignature [32]byte
	plan                                                 w.OwnerFeePlanV1
}

func verifyFeeAtomicProofV1(pins AtomicV3SignerPins, raw []byte, proof FeeAtomicPlanProofV1, now int64) (feeVerifiedProofV1, error) {
	return verifyFeeAtomicProofCurrentV1(pins, raw, proof, now, nil)
}
func verifyFeeAtomicProofCurrentV1(pins AtomicV3SignerPins, raw []byte, proof FeeAtomicPlanProofV1, now int64, current *w.VerifiedOwnerFeeCurrentRecipientsV1) (feeVerifiedProofV1, error) {
	var zero feeVerifiedProofV1
	if len(raw) == 0 || len(raw) > 1<<20 || len(proof.Inner.OwnerSignature) != 64 || len(proof.Inner.PolicySignature) != 64 || len(proof.Inner.CheckpointSignature) != 64 || len(proof.Inner.CheckpointManifest) == 0 || len(proof.Inner.CheckpointManifest) > 8192 ||
		len(proof.Inner.Makers) > 64 || len(proof.Outer.Makers) > 64 || len(proof.Outer.PolicySignature) != 64 || len(proof.Outer.OwnerSignature) != 64 || len(proof.Outer.TakerTermsSignature) != 64 {
		return zero, ErrStandardV2WriteInvalid
	}
	raw = bytes.Clone(raw)
	ip := proof.Inner
	ip.OwnerSignature = bytes.Clone(ip.OwnerSignature)
	ip.PolicySignature = bytes.Clone(ip.PolicySignature)
	ip.CheckpointSignature = bytes.Clone(ip.CheckpointSignature)
	ip.CheckpointManifest = bytes.Clone(ip.CheckpointManifest)
	ip.Makers = make([]AtomicV3MakerConsent, len(proof.Inner.Makers))
	for i, m := range proof.Inner.Makers {
		if len(m.Signature) != 64 {
			return zero, ErrStandardV2WriteInvalid
		}
		ip.Makers[i] = AtomicV3MakerConsent{EffectID: m.EffectID, Signature: bytes.Clone(m.Signature)}
	}
	op := proof.Outer
	op.PolicySignature = bytes.Clone(op.PolicySignature)
	op.OwnerSignature = bytes.Clone(op.OwnerSignature)
	op.TakerTermsSignature = bytes.Clone(op.TakerTermsSignature)
	op.Makers = make([]w.OwnerFeeMakerProofV1, len(proof.Outer.Makers))
	for i, m := range proof.Outer.Makers {
		if len(m.ConsentSignature) != 64 || len(m.TermsSignature) != 64 {
			return zero, ErrStandardV2WriteInvalid
		}
		op.Makers[i] = w.OwnerFeeMakerProofV1{EffectID: m.EffectID, ConsentSignature: bytes.Clone(m.ConsentSignature), TermsSignature: bytes.Clone(m.TermsSignature)}
	}
	var p w.OwnerFeePlanV1
	var e error
	if current == nil {
		p, e = w.DecodeOwnerFeePlanV1(raw)
	} else {
		p, e = current.Plan()
		if e == nil {
			b, er := w.EncodeOwnerFeeCurrentRecipientPlanProposalV1(p)
			if er != nil || !bytes.Equal(b, raw) {
				return zero, ErrStandardV2WriteInvalid
			}
		}
	}
	if e != nil {
		return zero, ErrStandardV2WriteInvalid
	}
	plan, e := w.DecodeOwnerModePlanV3(p.InnerPlan)
	if e != nil || plan.Intent.ReduceOnly || len(plan.Fills) != len(ip.Makers) || len(plan.Fills) != len(op.Makers) {
		return zero, ErrStandardV2WriteInvalid
	}
	owners := map[string]w.OwnerFeeSignerPinV1{}
	for ref, pin := range pins.Owners {
		owners[ref] = w.OwnerFeeSignerPinV1{Ref: pin.Ref, Key: pin.PublicKey}
	}
	policyPin := w.OwnerFeeSignerPinV1{Ref: pins.Policy.Ref, Key: pins.Policy.PublicKey}
	if current == nil {
		if !w.VerifyOwnerFeePlanProofV1(raw, op, policyPin, owners, now) {
			return zero, ErrStandardV2WriteConflict
		}
		_, e = w.DecodeOwnerFeeCheckpointV5(ip.CheckpointManifest, p)
	} else {
		if !current.VerifyPlanProof(op, policyPin, w.OwnerFeeSignerPinV1{Ref: pins.Checkpoint.Ref, Key: pins.Checkpoint.PublicKey}, owners, now) {
			return zero, ErrStandardV2WriteConflict
		}
		_, e = current.DecodeCheckpoint(ip.CheckpointManifest)
	}
	if e != nil || !ed25519.Verify(pins.Checkpoint.PublicKey, append([]byte(w.OwnerFeeCheckpointDomainV5), ip.CheckpointManifest...), ip.CheckpointSignature) {
		return zero, ErrStandardV2WriteConflict
	}
	owner, ok := pins.Owners[plan.Intent.OwnerID]
	if !ok || !ed25519.Verify(owner.PublicKey, append([]byte("BITDX_FUTURES_V3_OWNER_PLAN_V1\n"), p.InnerPlan...), ip.OwnerSignature) ||
		!ed25519.Verify(pins.Policy.PublicKey, append([]byte("BITDX_FUTURES_V3_POLICY_PLAN_V1\n"), p.InnerPlan...), ip.PolicySignature) {
		return zero, ErrStandardV2WriteConflict
	}
	innerRows := make([]atomicV3MakerProof, 0, len(plan.Fills))
	feeRows := make([]feeNativeMakerProofV1, 0, len(plan.Fills))
	for i, f := range plan.Fills {
		pin, ok := pins.Owners[f.MakerOwnerID]
		m := ip.Makers[i]
		fm := op.Makers[i]
		if !ok || m.EffectID != f.Effect.EffectID || fm.EffectID != f.Effect.EffectID || !ed25519.Verify(pin.PublicKey, append([]byte("BITDX_FUTURES_V3_MAKER_PLAN_V1\n"+f.Effect.EffectID+"\n"+f.MakerOwnerID+"\n"), p.InnerPlan...), m.Signature) {
			return zero, ErrStandardV2WriteConflict
		}
		key, h, consent, terms := sha256.Sum256(pin.PublicKey), sha256.Sum256(m.Signature), sha256.Sum256(fm.ConsentSignature), sha256.Sum256(fm.TermsSignature)
		innerRows = append(innerRows, atomicV3MakerProof{f.Effect.EffectID, f.MakerOwnerID, pin.Ref, hex.EncodeToString(key[:]), hex.EncodeToString(h[:])})
		feeRows = append(feeRows, feeNativeMakerProofV1{f.Effect.EffectID, hex.EncodeToString(key[:]), hex.EncodeToString(consent[:]), hex.EncodeToString(terms[:])})
	}
	rows, e := json.Marshal(innerRows)
	if e != nil {
		return zero, ErrStandardV2WriteInvalid
	}
	feeRowsRaw, e := json.Marshal(feeRows)
	if e != nil {
		return zero, ErrStandardV2WriteInvalid
	}
	v := atomicV3VerifiedProof{raw: bytes.Clone(p.InnerPlan), makers: rows, plan: plan, owner: owner, policy: pins.Policy, checkpoint: pins.Checkpoint,
		ownerKey: sha256.Sum256(owner.PublicKey), policyKey: sha256.Sum256(pins.Policy.PublicKey), ownerSig: sha256.Sum256(ip.OwnerSignature), policySig: sha256.Sum256(ip.PolicySignature),
		checkpointKey: sha256.Sum256(pins.Checkpoint.PublicKey), checkpointManifest: sha256.Sum256(ip.CheckpointManifest), checkpointSignature: sha256.Sum256(ip.CheckpointSignature)}
	return feeVerifiedProofV1{inner: v, outerRaw: raw, makers: feeRowsRaw, ownerSignature: sha256.Sum256(op.OwnerSignature), policySignature: sha256.Sum256(op.PolicySignature), takerTermsSignature: sha256.Sum256(op.TakerTermsSignature), plan: p}, nil
}

// Unmounted: distinct fixed fee role and no existing zero-fee handler,
// generic SQL or signer authority. Native source retains hard install stop.
type StandardFeeAtomicExecutorV1 struct {
	client *standardV2AuthorityClient
	pins   AtomicV3SignerPins
}

func NewStandardFeeAtomicExecutorV1(ctx context.Context, dsn string, scope StandardV2WriteScope, pins AtomicV3SignerPins) (*StandardFeeAtomicExecutorV1, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(scope) {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneAtomicV3Pins(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardFeeAtomicExecutorRoleV1, "dedicated-stock-fee-v1", standardFeeAtomicProcV1)
	if e != nil {
		return nil, e
	}
	return &StandardFeeAtomicExecutorV1{c, p}, nil
}
func (s *StandardFeeAtomicExecutorV1) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardFeeAtomicExecutorV1) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}

type AtomicFeeExecutionResultV1 struct {
	Outcome  w.OwnerFeeOutcomeV1
	Original []byte
}

func (s *StandardFeeAtomicExecutorV1) Execute(ctx context.Context, id StandardV2WriteIdentity, raw []byte, proof FeeAtomicPlanProofV1) (AtomicFeeExecutionResultV1, error) {
	var zero AtomicFeeExecutionResultV1
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardFeeAtomicOrderModeV1 || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return zero, ErrStandardV2WriteInvalid
	}
	v, e := verifyFeeAtomicProofV1(s.pins, raw, proof, time.Now().Unix())
	if e != nil {
		return zero, e
	}
	p := v.inner.plan
	if p.Intent.Symbol != id.Symbol || p.Intent.ReleaseRef != id.ReleaseRef || p.Intent.ReleaseEpoch != id.ReleaseEpoch || p.WriterGeneration != id.Generation || p.WriterID != id.WriterID {
		return zero, ErrStandardV2WriteConflict
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadWrite)
	if e != nil {
		return zero, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	i := v.inner
	var original []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_atomic_fee_owner_mode_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], i.raw, i.owner.Ref, i.policy.Ref, i.ownerKey[:], i.policyKey[:], i.ownerSig[:], i.policySig[:], i.makers, i.checkpoint.Ref, i.checkpointKey[:], i.checkpointManifest[:], i.checkpointSignature[:],
		v.outerRaw, v.ownerSignature[:], v.policySignature[:], v.takerTermsSignature[:], v.makers).Scan(&original)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) {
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
	result, e := w.DecodeOwnerFeeOutcomeV1(original, v.outerRaw)
	if e != nil || ctx.Err() != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return AtomicFeeExecutionResultV1{result, bytes.Clone(original)}, nil
}

type StandardFeeAtomicRecoveryReaderV1 struct{ client *standardV2AuthorityClient }

func NewStandardFeeAtomicRecoveryReaderV1(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardFeeAtomicRecoveryReaderV1, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(scope) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardFeeAtomicRecoveryRoleV1, "dedicated-stock-fee-read-v1", standardFeeRecoveryProcV1)
	if e != nil {
		return nil, e
	}
	return &StandardFeeAtomicRecoveryReaderV1{c}, nil
}
func (s *StandardFeeAtomicRecoveryReaderV1) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardFeeAtomicRecoveryReaderV1) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardFeeAtomicRecoveryReaderV1) ReadOriginal(ctx context.Context, id StandardV2WriteIdentity, digest string) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardFeeAtomicOrderModeV1 || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) || !atomicV3ExitDigest(digest) {
		return nil, ErrStandardV2WriteInvalid
	}
	d, e := hex.DecodeString(digest)
	if e != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadOnly)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw string
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.read_atomic_fee_v1_outcome($1,$2,$3,$4,$5,$6,$7)::text`, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], d).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 10<<20 {
		return nil, ErrStandardV2WriteUnavailable
	}
	var head struct {
		Version          int    `json:"version"`
		Lane             string `json:"lane"`
		ReleaseRef       string `json:"releaseRef"`
		ReleaseEpoch     int64  `json:"releaseEpoch"`
		Symbol           string `json:"symbol"`
		WriterID         string `json:"writerId"`
		WriterGeneration int64  `json:"writerGeneration"`
		OuterPlanSHA256  string `json:"outerPlanSha256"`
	}
	if json.Unmarshal([]byte(raw), &head) != nil || head.Version != 5 || head.Lane != w.OwnerFeeLaneV1 || head.ReleaseRef != id.ReleaseRef || head.ReleaseEpoch != id.ReleaseEpoch || head.Symbol != id.Symbol || head.WriterID != id.WriterID || head.WriterGeneration != id.Generation || head.OuterPlanSHA256 != digest || tx.Commit(ctx) != nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}
