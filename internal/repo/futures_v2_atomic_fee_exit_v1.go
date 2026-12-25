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

const StandardFeeExitRoleV1 = "bitdx_futures_v3_fee_exit_executor"
const StandardFeeExitRecoveryRoleV1 = "bitdx_futures_v3_fee_exit_recovery_reader"
const StandardFeeExitModeV1 = "STOCK_FEE_EXIT_V1"
const standardFeeExitProcV1 = "bitdx_v2_authority.execute_atomic_fee_exit_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea)"
const standardFeeExitRecoveryProcV1 = "bitdx_v2_authority.read_atomic_fee_v1_exit(text,bigint,text,text,bigint,bytea,bytea)"

func verifyAtomicFeeExitInnerV1(pins AtomicV3ExitPins, p AtomicV3ExitPlan, proof AtomicV3ExitProof) (atomicV3ExitVerified, error) {
	var out atomicV3ExitVerified
	raw, err := EncodeAtomicV3ExitPlan(p)
	if err != nil {
		return out, err
	}
	// Snapshot original canonical plan and bounded signatures before DB await.
	// Caller-owned inputs must not be concurrently modified during capture.
	var owned AtomicV3ExitPlan
	if json.Unmarshal(raw, &owned) != nil {
		return out, ErrStandardV2WriteInvalid
	}
	p = owned
	if len(proof.CheckpointManifest) == 0 || len(proof.CheckpointManifest) > 8192 || len(proof.CheckpointSignature) != ed25519.SignatureSize {
		return out, ErrStandardV2WriteInvalid
	}
	cmRaw := append([]byte(nil), proof.CheckpointManifest...)
	cmSig := append([]byte(nil), proof.CheckpointSignature...)
	var cm w.OwnerFeeCheckpointManifestV5
	if json.Unmarshal(cmRaw, &cm) != nil {
		return out, ErrStandardV2WriteInvalid
	}
	canonical, err := json.Marshal(cm)
	if err != nil || !bytes.Equal(canonical, cmRaw) || cm.Version != 5 || cm.Lane != w.OwnerFeeLaneV1 || cm.CheckpointRef != p.CheckpointRef || cm.ReleaseRef != p.ReleaseRef || cm.ReleaseEpoch != p.ReleaseEpoch || cm.Symbol != p.Symbol ||
		cm.WriterID != p.WriterID || cm.WriterGeneration != p.WriterGeneration || cm.SourceSequence != p.SourceSequence || cm.BookSequence != p.BookSequence || cm.SourceSHA256 != p.SourceSHA256 || cm.BookSHA256 != p.BookSHA256 ||
		cm.ObservedUnix < 1 || cm.ObservedUnix > p.ObservedUnix || cm.ExpiresUnix < p.ExpiresUnix || cm.ExpiresUnix > 999999999999 || len(pins.Plan.Checkpoint.PublicKey) != ed25519.PublicKeySize ||
		!ed25519.Verify(pins.Plan.Checkpoint.PublicKey, append([]byte(w.OwnerFeeCheckpointDomainV5), cmRaw...), cmSig) {
		return out, ErrStandardV2WriteConflict
	}
	rows := make([]atomicV3ExitProofRow, 0, 5)
	add := func(role, owner string, pin AtomicV3SignerPin, sig []byte) bool {
		if len(pin.PublicKey) != ed25519.PublicKeySize || len(sig) != ed25519.SignatureSize {
			return false
		}
		copySig := append([]byte(nil), sig...)
		if !ed25519.Verify(pin.PublicKey, append([]byte("BITDX_FUTURES_V3_EXIT_V1/"+role+"\n"), raw...), copySig) {
			return false
		}
		h := sha256.Sum256(pin.PublicKey)
		rows = append(rows, atomicV3ExitProofRow{role, owner, pin.Ref, hex.EncodeToString(h[:]), copySig})
		return true
	}
	if p.Kind == "CANCEL" {
		if len(proof.SecondSignature) != 0 || len(proof.ClearingSignature) != 0 || len(proof.MatchSignature) != 0 || !add("OWNER", p.First.OwnerID, pins.Plan.Owners[p.First.OwnerID], proof.FirstSignature) || !add("POLICY", "", pins.Plan.Policy, proof.PolicySignature) {
			return out, ErrStandardV2WriteConflict
		}
	} else {
		if !add("LONG", p.First.OwnerID, pins.Plan.Owners[p.First.OwnerID], proof.FirstSignature) || !add("SHORT", p.Second.OwnerID, pins.Plan.Owners[p.Second.OwnerID], proof.SecondSignature) ||
			!add("POLICY", "", pins.Plan.Policy, proof.PolicySignature) || !add("CLEARING", p.Clearing.OwnerID, pins.Clearing[p.Clearing.OwnerID], proof.ClearingSignature) || !add("MATCH", "", pins.Match, proof.MatchSignature) {
			return out, ErrStandardV2WriteConflict
		}
	}
	proofRaw, err := json.Marshal(rows)
	if err != nil {
		return out, ErrStandardV2WriteInvalid
	}
	return atomicV3ExitVerified{plan: p, raw: raw, proof: proofRaw, checkpointKey: sha256.Sum256(pins.Plan.Checkpoint.PublicKey), checkpointManifest: sha256.Sum256(cmRaw), checkpointSignature: sha256.Sum256(cmSig)}, nil
}

type FeeAtomicExitProofV1 struct {
	Inner                                            AtomicV3ExitProof
	Outer                                            w.OwnerFeeExitProofV1
	CurrentRecipientBytes, CurrentRecipientSignature []byte
}
type StandardFeeExitExecutorV1 struct {
	client    *standardV2AuthorityClient
	pins      AtomicV3ExitPins
	recipient w.OwnerFeeSignerPinV1
}
type AtomicFeeExitResultV1 struct {
	Receipt  w.OwnerFeeExitReceiptV1
	Original []byte
}

func NewStandardFeeExitExecutorV1(ctx context.Context, dsn string, scope StandardV2WriteScope, pins AtomicV3ExitPins, currentSigner AtomicV3SignerPin) (*StandardFeeExitExecutorV1, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(scope) {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneAtomicV3ExitPins(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	if currentSigner.Ref != "" || len(currentSigner.PublicKey) > 0 {
		if len(currentSigner.PublicKey) != 32 || !atomicV3ExitID(currentSigner.Ref) {
			return nil, ErrStandardV2WriteInvalid
		}
		currentSigner.PublicKey = bytes.Clone(currentSigner.PublicKey)
		distinct := func(x AtomicV3SignerPin) bool {
			return x.Ref != currentSigner.Ref && !bytes.Equal(x.PublicKey, currentSigner.PublicKey)
		}
		if bytes.Equal(currentSigner.PublicKey, make([]byte, 32)) || !distinct(p.Plan.Policy) || !distinct(p.Plan.Checkpoint) || !distinct(p.Match) {
			return nil, ErrStandardV2WriteInvalid
		}
		for _, x := range p.Plan.Owners {
			if !distinct(x) {
				return nil, ErrStandardV2WriteInvalid
			}
		}
		for _, x := range p.Clearing {
			if !distinct(x) {
				return nil, ErrStandardV2WriteInvalid
			}
		}
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardFeeExitRoleV1, "dedicated-stock-fee-exit", standardFeeExitProcV1)
	if e != nil {
		return nil, e
	}
	return &StandardFeeExitExecutorV1{c, p, w.OwnerFeeSignerPinV1{Ref: currentSigner.Ref, Key: currentSigner.PublicKey}}, nil
}
func (s *StandardFeeExitExecutorV1) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardFeeExitExecutorV1) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardFeeExitExecutorV1) Execute(ctx context.Context, id StandardV2WriteIdentity, raw []byte, proof FeeAtomicExitProofV1) (AtomicFeeExitResultV1, error) {
	var z AtomicFeeExitResultV1
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardFeeExitModeV1 || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) || len(raw) == 0 || len(raw) > 65536 {
		return z, ErrStandardV2WriteInvalid
	}
	raw = bytes.Clone(raw)
	p, e := w.DecodeOwnerFeeExitPlanV1(raw)
	if e != nil {
		return z, ErrStandardV2WriteInvalid
	}
	var i AtomicV3ExitPlan
	if json.Unmarshal(p.InnerExitPlan, &i) != nil {
		return z, ErrStandardV2WriteInvalid
	}
	if i.ReleaseRef != id.ReleaseRef || i.ReleaseEpoch != id.ReleaseEpoch || i.Symbol != id.Symbol || i.WriterID != id.WriterID || i.WriterGeneration != id.Generation {
		return z, ErrStandardV2WriteConflict
	}
	inner, e := verifyAtomicFeeExitInnerV1(s.pins, i, proof.Inner)
	if e != nil || !bytes.Equal(inner.raw, p.InnerExitPlan) {
		return z, ErrStandardV2WriteConflict
	}
	now := time.Now().Unix()
	outer := proof.Outer
	if len(outer.FirstSignature) != 64 || len(outer.PolicySignature) != 64 {
		return z, ErrStandardV2WriteInvalid
	}
	outer.FirstSignature = bytes.Clone(outer.FirstSignature)
	outer.PolicySignature = bytes.Clone(outer.PolicySignature)
	for _, k := range [][]byte{outer.SecondSignature, outer.MatchSignature, outer.ClearingSignature, outer.FirstTermsSignature, outer.SecondTermsSignature} {
		if k != nil && len(k) != 64 {
			return z, ErrStandardV2WriteInvalid
		}
	}
	outer.SecondSignature = bytes.Clone(outer.SecondSignature)
	outer.MatchSignature = bytes.Clone(outer.MatchSignature)
	outer.ClearingSignature = bytes.Clone(outer.ClearingSignature)
	outer.FirstTermsSignature = bytes.Clone(outer.FirstTermsSignature)
	outer.SecondTermsSignature = bytes.Clone(outer.SecondTermsSignature)
	ps := w.OwnerFeeExitPinsV1{Owners: map[string]w.OwnerFeeSignerPinV1{}, Policy: w.OwnerFeeSignerPinV1{Ref: s.pins.Plan.Policy.Ref, Key: s.pins.Plan.Policy.PublicKey}, Clearing: map[string]w.OwnerFeeSignerPinV1{}, Match: w.OwnerFeeSignerPinV1{Ref: s.pins.Match.Ref, Key: s.pins.Match.PublicKey}}
	for k, v := range s.pins.Plan.Owners {
		ps.Owners[k] = w.OwnerFeeSignerPinV1{Ref: v.Ref, Key: v.PublicKey}
	}
	for k, v := range s.pins.Clearing {
		ps.Clearing[k] = w.OwnerFeeSignerPinV1{Ref: v.Ref, Key: v.PublicKey}
	}
	if !w.VerifyOwnerFeeExitProofV1(raw, outer, ps, now) {
		return z, ErrStandardV2WriteConflict
	}
	var rows []atomicV3ExitProofRow
	if json.Unmarshal(inner.proof, &rows) != nil {
		return z, ErrStandardV2WriteInvalid
	}
	for j := range rows {
		switch rows[j].Role {
		case "OWNER", "LONG":
			rows[j].Signature = outer.FirstSignature
		case "SHORT":
			rows[j].Signature = outer.SecondSignature
		case "POLICY":
			rows[j].Signature = outer.PolicySignature
		case "CLEARING":
			rows[j].Signature = outer.ClearingSignature
		case "MATCH":
			rows[j].Signature = outer.MatchSignature
		default:
			return z, ErrStandardV2WriteInvalid
		}
	}
	outerRows, e := json.Marshal(rows)
	if e != nil {
		return z, ErrStandardV2WriteInvalid
	}
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var current *w.VerifiedOwnerFeeExitRecipientsV1
	var t1, t2, currentKey, rawCurrent, signature []byte
	var signer *string
	if i.Kind == "CANCEL" {
		if proof.CurrentRecipientBytes != nil || proof.CurrentRecipientSignature != nil {
			return z, ErrStandardV2WriteInvalid
		}
	} else {
		if len(proof.CurrentRecipientBytes) == 0 || len(proof.CurrentRecipientBytes) > 262144 || len(proof.CurrentRecipientSignature) != 64 {
			return z, ErrStandardV2WriteInvalid
		}
		rawCurrent = bytes.Clone(proof.CurrentRecipientBytes)
		signature = bytes.Clone(proof.CurrentRecipientSignature)
		q, e := w.VerifyOwnerFeeExitCurrentRecipientsV1(raw, rawCurrent, signature, s.recipient, hex.EncodeToString(lease[:]), now)
		if e != nil {
			return z, ErrStandardV2WriteConflict
		}
		current = &q
		h1, h2, ck := sha256.Sum256(outer.FirstTermsSignature), sha256.Sum256(outer.SecondTermsSignature), sha256.Sum256(s.recipient.Key)
		t1, t2, currentKey = h1[:], h2[:], ck[:]
		r := s.recipient.Ref
		signer = &r
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadWrite)
	if e != nil {
		return z, e
	}
	defer tx.Rollback(ctx)
	var original []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_atomic_fee_exit_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], inner.raw, inner.proof, s.pins.Plan.Checkpoint.Ref, inner.checkpointKey[:], inner.checkpointManifest[:], inner.checkpointSignature[:], raw, outerRows, t1, t2, rawCurrent, signer, currentKey, signature).Scan(&original)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) {
			switch pe.Code {
			case "P8701":
				return z, ErrStandardV2WriteConflict
			case "P8702":
				return z, ErrStandardV2WriteUnfunded
			case "P8703":
				return z, ErrStandardV2WriteInvalid
			}
		}
		return z, ErrStandardV2WriteUnavailable
	}
	r, e := w.DecodeOwnerFeeExitReceiptV1(original, raw, current)
	if e != nil || ctx.Err() != nil || time.Now().Unix() >= i.ExpiresUnix || current != nil && time.Now().Unix() >= current.ExpiryUnix() {
		return z, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	return AtomicFeeExitResultV1{r, bytes.Clone(original)}, nil
}

type StandardFeeExitRecoveryReaderV1 struct{ client *standardV2AuthorityClient }

func NewStandardFeeExitRecoveryReaderV1(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardFeeExitRecoveryReaderV1, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(scope) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardFeeExitRecoveryRoleV1, "dedicated-stock-fee-exit-read", standardFeeExitRecoveryProcV1)
	if e != nil {
		return nil, e
	}
	return &StandardFeeExitRecoveryReaderV1{c}, nil
}
func (s *StandardFeeExitRecoveryReaderV1) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardFeeExitRecoveryReaderV1) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardFeeExitRecoveryReaderV1) ReadOriginal(ctx context.Context, id StandardV2WriteIdentity, digest string) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardFeeExitModeV1 || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) || !atomicV3ExitDigest(digest) {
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
	var raw []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.read_atomic_fee_v1_exit($1,$2,$3,$4,$5,$6,$7)::text`, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], d).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 5*1024*1024 || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	// Raw original is not an independently signed current observation.
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return bytes.Clone(raw), nil
}
