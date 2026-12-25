package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"github.com/jackc/pgx/v5"
	"time"
)

const (
	StandardV3AtomicRecoveryRole     = "bitdx_futures_v2_atomic_recovery_reader"
	StandardV3AtomicExitRecoveryRole = "bitdx_futures_v2_atomic_exit_recovery_reader"
	standardAtomicV3RecoveryProc     = "bitdx_v2_authority.read_atomic_v3_outcome_v1(text,bigint,text,text,bigint,bytea,bytea)"
	standardAtomicV3ExitRecoveryProc = "bitdx_v2_authority.read_atomic_v3_exit_v1(text,bigint,text,text,bigint,bytea,bytea)"
	atomicV3RecoveryReadSQL          = "SELECT bitdx_v2_authority.read_atomic_v3_outcome_v1($1,$2,$3,$4,$5,$6,$7)::text"
	atomicV3ExitRecoveryReadSQL      = "SELECT bitdx_v2_authority.read_atomic_v3_exit_v1($1,$2,$3,$4,$5,$6,$7)::text"
)

type StandardV3AtomicRecoveryReader struct{ c *standardV2AuthorityClient }
type StandardV3AtomicExitRecoveryReader struct{ c *standardV2AuthorityClient }

func NewStandardV3AtomicRecoveryReader(ctx context.Context, dsn string, s StandardV2WriteScope) (*StandardV3AtomicRecoveryReader, error) {
	if ctx == nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	if !stockAtomicV3Scope(s) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardV3AtomicRecoveryRole, "dedicated-atomic-original-v3", standardAtomicV3RecoveryProc)
	if e != nil {
		return nil, e
	}
	return &StandardV3AtomicRecoveryReader{c}, nil
}
func NewStandardV3AtomicExitRecoveryReader(ctx context.Context, dsn string, s StandardV2WriteScope) (*StandardV3AtomicExitRecoveryReader, error) {
	if ctx == nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	if !stockAtomicV3Scope(s) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardV3AtomicExitRecoveryRole, "dedicated-atomic-exit-original-v3", standardAtomicV3ExitRecoveryProc)
	if e != nil {
		return nil, e
	}
	return &StandardV3AtomicExitRecoveryReader{c}, nil
}
func (s *StandardV3AtomicRecoveryReader) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func (s *StandardV3AtomicExitRecoveryReader) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func verifyAtomicV3NativeRole(ctx context.Context, c *standardV2AuthorityClient, mode pgx.TxAccessMode) error {
	if ctx == nil || ctx.Err() != nil || c == nil || c.pool == nil {
		return ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, c.pool, c.role, c.proc, mode)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}

// Startup Check says restricted database role/procedure only, not activation.
func (s *StandardV3AtomicRecoveryReader) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}
func (s *StandardV3AtomicExitRecoveryReader) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}

// Role checks never invoke native executor.
func (s *StandardV3AtomicExecutor) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardV3AtomicExitExecutor) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardV3AtomicBotExecutor) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardV3AtomicBotCancelExecutor) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardV3AtomicRecoveryReader) ReadOriginal(ctx context.Context, id StandardV2WriteIdentity, planDigest string) ([]byte, error) {
	if s == nil {
		return nil, ErrStandardV2WriteInvalid
	}
	return readAtomicV3Original(ctx, s.c, id, planDigest, false)
}
func (s *StandardV3AtomicExitRecoveryReader) ReadOriginal(ctx context.Context, id StandardV2WriteIdentity, planDigest string) ([]byte, error) {
	if s == nil {
		return nil, ErrStandardV2WriteInvalid
	}
	return readAtomicV3Original(ctx, s.c, id, planDigest, true)
}
func readAtomicV3Original(ctx context.Context, c *standardV2AuthorityClient, id StandardV2WriteIdentity, digest string, exit bool) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || c == nil || c.pool == nil ||
		id.ReleaseRef != c.release || id.ReleaseEpoch != c.epoch || !c.symbols[id.Symbol] || !atomicV3ExitSymbol(id.Symbol) ||
		id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) ||
		!standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return nil, ErrStandardV2WriteInvalid
	}
	if len(digest) != 64 {
		return nil, ErrStandardV2WriteInvalid
	}
	d, e := hex.DecodeString(digest)
	if e != nil || len(d) != 32 || hex.EncodeToString(d) != digest {
		return nil, ErrStandardV2WriteInvalid
	}
	q := atomicV3RecoveryReadSQL
	if exit {
		if id.OrderMode != StandardV3AtomicExitMode || c.role != StandardV3AtomicExitRecoveryRole || c.proc != standardAtomicV3ExitRecoveryProc {
			return nil, ErrStandardV2WriteInvalid
		}
		q = atomicV3ExitRecoveryReadSQL
	} else if id.OrderMode != StandardV3AtomicOrderMode || c.role != StandardV3AtomicRecoveryRole || c.proc != standardAtomicV3RecoveryProc {
		return nil, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, c.pool, c.role, c.proc, pgx.ReadOnly)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(ctx)
	h := sha256.Sum256([]byte(id.LeaseToken))
	var raw string
	e = tx.QueryRow(ctx, q, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, h[:], d).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 3<<20 || !json.Valid([]byte(raw)) {
		return nil, ErrStandardV2WriteUnavailable
	}
	// This is raw untrusted reader material, never a signed witness. Validate the
	// exact authenticated scope before returning; matcher verifies full closed
	// shape, original canonical plan and independent peer signature separately.
	var head struct {
		Version          int    `json:"version"`
		ReleaseRef       string `json:"releaseRef"`
		ReleaseEpoch     int64  `json:"releaseEpoch"`
		Symbol           string `json:"symbol"`
		WriterID         string `json:"writerId"`
		WriterGeneration int64  `json:"writerGeneration"`
		PlanSHA256       string `json:"planSha256"`
	}
	if json.Unmarshal([]byte(raw), &head) != nil || head.Version != 3 || head.ReleaseRef != id.ReleaseRef || head.ReleaseEpoch != id.ReleaseEpoch || head.Symbol != id.Symbol || head.WriterID != id.WriterID || head.WriterGeneration != id.Generation || head.PlanSHA256 != digest {
		return nil, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}
func stockAtomicV3Scope(s StandardV2WriteScope) bool {
	names, e := ParseOrdinaryClearingAdminScope(s.SymbolsCSV)
	if e != nil || len(names) == 0 || len(names) > 9 {
		return false
	}
	for _, n := range names {
		if !atomicV3ExitSymbol(n) {
			return false
		}
	}
	return true
}
