package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const HistoricalReleaseExecutorRoleV1 = "bitdx_futures_v2_historical_release_executor"
const HistoricalReleaseRecoveryRoleV1 = "bitdx_futures_v2_historical_release_recovery_reader"
const HistoricalReleaseModeV1 = "HISTORICAL_RELEASE_ONLY_V1"
const historicalReleaseExecutorProcV1 = "bitdx_v2_authority.execute_historical_release_cancel_v1(bytea,text,bytea,bytea,text,bytea,bytea,text,bytea,bytea,bytea)"
const historicalReleaseRecoveryProcV1 = "bitdx_v2_authority.read_historical_release_original_v1(text,text,bigint,bytea,bytea)"

type HistoricalReleaseExecutorV1 struct {
	client *standardV2AuthorityClient
	pin    w.HistoricalReleasePinV1
}
type HistoricalReleaseResultV1 struct {
	Receipt  w.HistoricalReleaseReceiptV1
	Original []byte
}

func NewHistoricalReleaseExecutorV1(ctx context.Context, dsn string, scope StandardV2WriteScope, pin w.HistoricalReleasePinV1) (*HistoricalReleaseExecutorV1, error) {
	if len(pin.Owner) != 32 || len(pin.Release) != 32 || len(pin.Checkpoint) != 32 {
		return nil, ErrStandardV2WriteInvalid
	}
	pin.Owner = bytes.Clone(pin.Owner)
	pin.Release = bytes.Clone(pin.Release)
	pin.Checkpoint = bytes.Clone(pin.Checkpoint)
	if ctx == nil || ctx.Err() != nil || scope.ReleaseRef != pin.ReleaseRef || scope.Epoch != pin.ReleaseEpoch || scope.SymbolsCSV != pin.Symbol || pin.OwnerID == "" || pin.AuthorityRef == "" || pin.CheckpointRef == "" || pin.LatestExpiryUnix <= time.Now().Unix() || bytes.Equal(pin.Owner, pin.Release) || bytes.Equal(pin.Owner, pin.Checkpoint) || bytes.Equal(pin.Release, pin.Checkpoint) || bytes.Equal(pin.Owner, make([]byte, 32)) || bytes.Equal(pin.Release, make([]byte, 32)) || bytes.Equal(pin.Checkpoint, make([]byte, 32)) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, HistoricalReleaseExecutorRoleV1, "dedicated-historical-release-only", historicalReleaseExecutorProcV1)
	if e != nil {
		return nil, e
	}
	return &HistoricalReleaseExecutorV1{c, pin}, nil
}
func (s *HistoricalReleaseExecutorV1) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *HistoricalReleaseExecutorV1) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *HistoricalReleaseExecutorV1) Execute(ctx context.Context, id StandardV2WriteIdentity, raw []byte, proof w.HistoricalReleaseProofV1) (HistoricalReleaseResultV1, error) {
	var zero HistoricalReleaseResultV1
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != HistoricalReleaseModeV1 || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || id.Generation != s.pin.WriterGeneration || id.WriterID != s.pin.WriterID || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) || len(raw) == 0 || len(raw) > 16384 || len(proof.OwnerSignature) != 64 || len(proof.ReleaseSignature) != 64 || len(proof.CheckpointSignature) != 64 {
		return zero, ErrStandardV2WriteInvalid
	}
	raw = bytes.Clone(raw)
	proof.OwnerSignature = bytes.Clone(proof.OwnerSignature)
	proof.ReleaseSignature = bytes.Clone(proof.ReleaseSignature)
	proof.CheckpointSignature = bytes.Clone(proof.CheckpointSignature)
	p, e := w.VerifyHistoricalReleasePlanV1(raw, proof, s.pin, time.Now().Unix())
	if e != nil || p.Symbol != id.Symbol {
		return zero, ErrStandardV2WriteInvalid
	}
	lease := sha256.Sum256([]byte(id.LeaseToken))
	if p.CancelLeaseSHA256 != digestHexHistoricalV1(lease) {
		return zero, ErrStandardV2WriteInvalid
	}
	ownerKey := sha256.Sum256(s.pin.Owner)
	releaseKey := sha256.Sum256(s.pin.Release)
	checkpointKey := sha256.Sum256(s.pin.Checkpoint)
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadWrite)
	if e != nil {
		return zero, e
	}
	defer tx.Rollback(ctx)
	var original []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_historical_release_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)`, raw, s.pin.OwnerSignerRef, ownerKey[:], proof.OwnerSignature, s.pin.ReleaseSignerRef, releaseKey[:], proof.ReleaseSignature, s.pin.CheckpointSignerRef, checkpointKey[:], proof.CheckpointSignature, lease[:]).Scan(&original)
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
	r, e := w.VerifyHistoricalReleaseReceiptV1(raw, original)
	if e != nil || ctx.Err() != nil || time.Now().Unix() >= p.ExpiresUnix {
		return zero, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return HistoricalReleaseResultV1{r, bytes.Clone(original)}, nil
}

// Original read is not a signed current recovery observation. The caller must
// verify a separately admitted current recovery signer/checkpoint before
// adopting a Book; a missing/uncertain read is not no-effect or retry authority.
type HistoricalReleaseRecoveryReaderV1 struct {
	client             *standardV2AuthorityClient
	lane, authorityRef string
}

func NewHistoricalReleaseRecoveryReaderV1(ctx context.Context, dsn string, scope StandardV2WriteScope, lane, authorityRef string) (*HistoricalReleaseRecoveryReaderV1, error) {
	if ctx == nil || ctx.Err() != nil || !atomicV3ExitID(authorityRef) || !(lane == "BI2X_ONLY" && scope.SymbolsCSV == "BI2X-BI2XUSD" || (lane == "STOCK_ZERO_V3" || lane == "STOCK_FEE_V1") && atomicV3ExitSymbol(scope.SymbolsCSV)) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, HistoricalReleaseRecoveryRoleV1, "dedicated-historical-release-original", historicalReleaseRecoveryProcV1)
	if e != nil {
		return nil, e
	}
	return &HistoricalReleaseRecoveryReaderV1{c, lane, authorityRef}, nil
}
func (s *HistoricalReleaseRecoveryReaderV1) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *HistoricalReleaseRecoveryReaderV1) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *HistoricalReleaseRecoveryReaderV1) ReadOriginal(ctx context.Context, id StandardV2WriteIdentity, planRaw []byte) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != HistoricalReleaseModeV1 || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) || len(planRaw) == 0 || len(planRaw) > 16384 {
		return nil, ErrStandardV2WriteInvalid
	}
	planRaw = bytes.Clone(planRaw)
	p, e := w.DecodeHistoricalReleasePlanV1(planRaw)
	if e != nil || p.ReleaseRef != id.ReleaseRef || p.ReleaseEpoch != id.ReleaseEpoch || p.Symbol != id.Symbol || p.Lane != s.lane {
		return nil, ErrStandardV2WriteInvalid
	}
	planHash := sha256.Sum256(planRaw)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadOnly)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(ctx)
	var raw []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.read_historical_release_original_v1($1,$2,$3,$4,$5)::text`, s.authorityRef, id.WriterID, id.Generation, lease[:], planHash[:]).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 5*1024*1024 || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	var result struct {
		Version                int    `json:"version"`
		Lane                   string `json:"lane"`
		AuthorityRef           string `json:"authorityRef"`
		CancelWriterID         string `json:"cancelWriterId"`
		CancelWriterGeneration int64  `json:"cancelWriterGeneration"`
		PlanSHA256             string `json:"planSha256"`
		ReceiptBytes           []byte `json:"receiptBytes"`
		ReceiptSHA256          string `json:"receiptSha256"`
	}
	if json.Unmarshal(raw, &result) != nil || result.Version != 1 || result.Lane != s.lane || result.AuthorityRef != s.authorityRef || result.CancelWriterID != id.WriterID || result.CancelWriterGeneration != id.Generation || result.PlanSHA256 != digestHexHistoricalV1(planHash) || result.ReceiptSHA256 != digestHexHistoricalV1(sha256.Sum256(result.ReceiptBytes)) {
		return nil, ErrStandardV2WriteUnavailable
	}
	if _, e := w.VerifyHistoricalReleaseReceiptV1(planRaw, result.ReceiptBytes); e != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return bytes.Clone(raw), nil
}
func digestHexHistoricalV1(d [32]byte) string {
	const abc = "0123456789abcdef"
	out := make([]byte, 64)
	for i, b := range d {
		out[2*i] = abc[b>>4]
		out[2*i+1] = abc[b&15]
	}
	return string(out)
}
