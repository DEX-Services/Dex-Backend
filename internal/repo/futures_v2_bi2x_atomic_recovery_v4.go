package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"time"

	"github.com/jackc/pgx/v5"
)

const (
	StandardBI2XAtomicRecoveryRoleV4 = "bitdx_futures_bi2x_atomic_recovery_reader"
	standardBI2XAtomicRecoveryProcV4 = "bitdx_v2_authority.read_bi2x_atomic_v4_outcome_v1(text,bigint,text,text,bigint,bytea,bytea)"
	bi2xAtomicRecoveryReadSQLV4      = "SELECT bitdx_v2_authority.read_bi2x_atomic_v4_outcome_v1($1,$2,$3,$4,$5,$6,$7)::text"
)

type StandardBI2XAtomicRecoveryReaderV4 struct{ c *standardV2AuthorityClient }

func NewStandardBI2XAtomicRecoveryReaderV4(ctx context.Context, dsn string, s StandardV2WriteScope) (*StandardBI2XAtomicRecoveryReaderV4, error) {
	if ctx == nil || ctx.Err() != nil || s.SymbolsCSV != standardBI2XAtomicSymbolV4 {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardBI2XAtomicRecoveryRoleV4, "dedicated-bi2x-original-v4", standardBI2XAtomicRecoveryProcV4)
	if e != nil {
		return nil, e
	}
	return &StandardBI2XAtomicRecoveryReaderV4{c}, nil
}
func (s *StandardBI2XAtomicRecoveryReaderV4) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func (s *StandardBI2XAtomicRecoveryReaderV4) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}
func (s *StandardBI2XAtomicExecutorV4) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}

// Original read-only native bytes, not a current signed authority. The
// separate independently signed verifier consumes the exact result.
func (s *StandardBI2XAtomicRecoveryReaderV4) ReadOriginal(ctx context.Context, id StandardV2WriteIdentity, digest string) ([]byte, error) {
	if s == nil || ctx == nil || ctx.Err() != nil || s.c == nil || s.c.pool == nil {
		return nil, ErrStandardV2WriteInvalid
	}
	c := s.c
	if id.OrderMode != StandardBI2XAtomicOrderModeV4 || id.Symbol != standardBI2XAtomicSymbolV4 || !c.symbols[id.Symbol] || id.ReleaseRef != c.release || id.ReleaseEpoch != c.epoch || c.role != StandardBI2XAtomicRecoveryRoleV4 || c.proc != standardBI2XAtomicRecoveryProcV4 || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) || len(digest) != 64 {
		return nil, ErrStandardV2WriteInvalid
	}
	d, e := hex.DecodeString(digest)
	if e != nil || len(d) != 32 || hex.EncodeToString(d) != digest {
		return nil, ErrStandardV2WriteInvalid
	}
	checked, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(checked, c.pool, c.role, c.proc, pgx.ReadOnly)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(checked)
	h := sha256.Sum256([]byte(id.LeaseToken))
	var raw string
	e = tx.QueryRow(checked, bi2xAtomicRecoveryReadSQLV4, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, h[:], d).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 3<<20 || !json.Valid([]byte(raw)) {
		return nil, ErrStandardV2WriteUnavailable
	}
	var head struct {
		Version          int    `json:"version"`
		CustodyLane      string `json:"custodyLane"`
		ReleaseRef       string `json:"releaseRef"`
		ReleaseEpoch     int64  `json:"releaseEpoch"`
		Symbol           string `json:"symbol"`
		WriterID         string `json:"writerId"`
		WriterGeneration int64  `json:"writerGeneration"`
		PlanSHA256       string `json:"planSha256"`
	}
	if json.Unmarshal([]byte(raw), &head) != nil || head.Version != 4 || head.CustodyLane != "BI2X_ONLY" || head.ReleaseRef != id.ReleaseRef || head.ReleaseEpoch != id.ReleaseEpoch || head.Symbol != id.Symbol || head.WriterID != id.WriterID || head.WriterGeneration != id.Generation || head.PlanSHA256 != digest {
		return nil, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(checked) != nil || checked.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}
