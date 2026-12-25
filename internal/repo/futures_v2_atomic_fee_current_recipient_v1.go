package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"time"
)

const StandardFeeAtomicCurrentModeV1 = "STOCK_FEE_ATOMIC_CURRENT_RECIPIENT_V1"
const standardFeeAtomicCurrentProcV1 = "bitdx_v2_authority.execute_atomic_fee_owner_mode_current_v1(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea)"

type StandardFeeAtomicCurrentExecutorV1 struct {
	client *standardV2AuthorityClient
	pins   AtomicV3SignerPins
	signer w.OwnerFeeSignerPinV1
}

func NewStandardFeeAtomicCurrentExecutorV1(ctx context.Context, dsn string, scope StandardV2WriteScope, pins AtomicV3SignerPins, signer AtomicV3SignerPin) (*StandardFeeAtomicCurrentExecutorV1, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(scope) || len(signer.PublicKey) != 32 || !atomicV3ExitID(signer.Ref) {
		return nil, ErrStandardV2WriteInvalid
	}
	signer.PublicKey = bytes.Clone(signer.PublicKey)
	if bytes.Equal(signer.PublicKey, make([]byte, 32)) {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneAtomicV3Pins(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	distinct := func(k AtomicV3SignerPin) bool {
		return k.Ref != signer.Ref && !bytes.Equal(k.PublicKey, signer.PublicKey)
	}
	if !distinct(p.Policy) || !distinct(p.Checkpoint) {
		return nil, ErrStandardV2WriteInvalid
	}
	for _, k := range p.Owners {
		if !distinct(k) {
			return nil, ErrStandardV2WriteInvalid
		}
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardFeeAtomicExecutorRoleV1, "dedicated-stock-fee-current-recipient-v1", standardFeeAtomicCurrentProcV1)
	if e != nil {
		return nil, e
	}
	return &StandardFeeAtomicCurrentExecutorV1{c, p, w.OwnerFeeSignerPinV1{Ref: signer.Ref, Key: signer.PublicKey}}, nil
}
func (s *StandardFeeAtomicCurrentExecutorV1) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardFeeAtomicCurrentExecutorV1) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardFeeAtomicCurrentExecutorV1) Execute(ctx context.Context, id StandardV2WriteIdentity, raw []byte, proof FeeAtomicPlanProofV1, currentRaw, currentSignature []byte) (AtomicFeeExecutionResultV1, error) {
	var zero AtomicFeeExecutionResultV1
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardFeeAtomicCurrentModeV1 || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) || len(raw) == 0 || len(raw) > 1<<20 || len(currentRaw) == 0 || len(currentRaw) > 262144 || len(currentSignature) != 64 {
		return zero, ErrStandardV2WriteInvalid
	}
	raw, currentRaw, currentSignature = bytes.Clone(raw), bytes.Clone(currentRaw), bytes.Clone(currentSignature)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	now := time.Now().Unix()
	current, e := w.VerifyOwnerFeeCurrentRecipientProofV1(raw, currentRaw, currentSignature, s.signer, hex.EncodeToString(lease[:]), now)
	if e != nil {
		return zero, ErrStandardV2WriteConflict
	}
	v, e := verifyFeeAtomicProofCurrentV1(s.pins, raw, proof, now, &current)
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
	i := v.inner
	currentKey := sha256.Sum256(s.signer.Key)
	var original []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_atomic_fee_owner_mode_current_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$25,$26,$27)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], i.raw, i.owner.Ref, i.policy.Ref, i.ownerKey[:], i.policyKey[:], i.ownerSig[:], i.policySig[:], i.makers, i.checkpoint.Ref, i.checkpointKey[:], i.checkpointManifest[:], i.checkpointSignature[:], v.outerRaw, v.ownerSignature[:], v.policySignature[:], v.takerTermsSignature[:], v.makers, currentRaw, s.signer.Ref, currentKey[:], currentSignature).Scan(&original)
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
	o, e := current.DecodeOutcome(original)
	if e != nil || ctx.Err() != nil || time.Now().Unix() >= current.ExpiryUnix() {
		return zero, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return AtomicFeeExecutionResultV1{o, bytes.Clone(original)}, nil
}
