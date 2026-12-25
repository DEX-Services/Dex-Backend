package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"time"
)

const (
	StandardCrossV6CurrentReadRole  = "bitdx_futures_v6_cross_checkpoint_reader"
	StandardCrossV6OriginalReadRole = "bitdx_futures_v6_cross_recovery_reader"
	StandardCrossV6CurrentReadMode  = "STOCK_CROSS_V6_CURRENT_READ"
	StandardCrossV6OriginalReadMode = "STOCK_CROSS_V6_ORIGINAL_READ"
	crossV6CurrentProc              = "bitdx_v2_authority.read_atomic_cross_v1_current(text,bigint,text,text,text,bigint,bytea)"
	crossV6OriginalProc             = "bitdx_v2_authority.read_atomic_cross_v1_original(text,bigint,text,text,bigint,bytea,text,bytea)"
)

// Single fixed protected role per reader. Current-only requires no effective
// pending/safety-pending function EXECUTE; existing role checker denies overlap.
type StandardCrossV6CurrentReader struct {
	c     *standardV2AuthorityClient
	scope w.CrossV6ReadScope
}
type StandardCrossV6OriginalReader struct {
	c            *standardV2AuthorityClient
	scope        w.CrossV6ReadScope
	action, plan string
}

func crossV6RepoScope(s StandardV2WriteScope, p w.CrossV6ReadScope) bool {
	return p.Valid() && s.ReleaseRef == p.ReleaseRef && s.Epoch == p.ReleaseEpoch && s.SymbolsCSV == p.Symbol
}
func NewStandardCrossV6CurrentReader(ctx context.Context, dsn string, s StandardV2WriteScope, p w.CrossV6ReadScope) (*StandardCrossV6CurrentReader, error) {
	if ctx == nil || ctx.Err() != nil || !crossV6RepoScope(s, p) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardCrossV6CurrentReadRole, "dedicated-cross-v6-current", crossV6CurrentProc)
	if e != nil {
		return nil, e
	}
	return &StandardCrossV6CurrentReader{c, p}, nil
}
func NewStandardCrossV6OriginalReader(ctx context.Context, dsn string, s StandardV2WriteScope, p w.CrossV6ReadScope, action, plan string) (*StandardCrossV6OriginalReader, error) {
	if ctx == nil || ctx.Err() != nil || !crossV6RepoScope(s, p) || !atomicV3ExitID(action) || len(plan) != 64 {
		return nil, ErrStandardV2WriteInvalid
	}
	d, e := hex.DecodeString(plan)
	if e != nil || hex.EncodeToString(d) != plan {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardCrossV6OriginalReadRole, "dedicated-cross-v6-original", crossV6OriginalProc)
	if e != nil {
		return nil, e
	}
	return &StandardCrossV6OriginalReader{c, p, action, plan}, nil
}
func (s *StandardCrossV6CurrentReader) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func (s *StandardCrossV6OriginalReader) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func (s *StandardCrossV6CurrentReader) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}
func (s *StandardCrossV6OriginalReader) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}
func crossV6Identity(id StandardV2WriteIdentity, p w.CrossV6ReadScope, mode string) bool {
	return id.OrderMode == mode && id.ReleaseRef == p.ReleaseRef && id.ReleaseEpoch == p.ReleaseEpoch && id.Symbol == p.Symbol && standardV2WriterID.MatchString(id.WriterID) && standardV2WriterLeaseToken.MatchString(id.LeaseToken) && id.Generation > 0
}
func (s *StandardCrossV6CurrentReader) ReadCurrent(ctx context.Context, id StandardV2WriteIdentity, owner string) (w.CrossV6CurrentReadReply, error) {
	var z w.CrossV6CurrentReadReply
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil || owner != s.scope.OwnerID || !crossV6Identity(id, s.scope, StandardCrossV6CurrentReadMode) {
		return z, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.c.pool, s.c.role, s.c.proc, pgx.ReadOnly)
	if e != nil {
		return z, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw w.CrossV6CurrentReadReply
	e = tx.QueryRow(ctx, "SELECT roster_bytes,head_bytes FROM bitdx_v2_authority.read_atomic_cross_v1_current($1,$2,$3,$4,$5,$6,$7)", id.ReleaseRef, id.ReleaseEpoch, owner, id.Symbol, id.WriterID, id.Generation, lease[:]).Scan(&raw.RosterBytes, &raw.HeadBytes)
	if e != nil || ctx.Err() != nil || !w.ValidateCrossV6CurrentReadScope(raw, s.scope, id.WriterID, hex.EncodeToString(lease[:]), id.Generation) {
		return z, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	return w.CrossV6CurrentReadReply{RosterBytes: bytes.Clone(raw.RosterBytes), HeadBytes: bytes.Clone(raw.HeadBytes)}, nil
}
func (s *StandardCrossV6OriginalReader) ReadOriginal(ctx context.Context, id StandardV2WriteIdentity, owner, action, plan string) (w.CrossV6OriginalReadReply, error) {
	var z w.CrossV6OriginalReadReply
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil || owner != s.scope.OwnerID || action != s.action || plan != s.plan || !crossV6Identity(id, s.scope, StandardCrossV6OriginalReadMode) {
		return z, ErrStandardV2WriteInvalid
	}
	digest, e := hex.DecodeString(plan)
	if e != nil || len(digest) != 32 {
		return z, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.c.pool, s.c.role, s.c.proc, pgx.ReadOnly)
	if e != nil {
		return z, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw w.CrossV6OriginalReadReply
	e = tx.QueryRow(ctx, "SELECT original_bytes,before_roster,after_roster,before_heads,after_heads FROM bitdx_v2_authority.read_atomic_cross_v1_original($1,$2,$3,$4,$5,$6,$7,$8)", id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], action, digest).Scan(&raw.OriginalBytes, &raw.BeforeRoster, &raw.AfterRoster, &raw.BeforeHeads, &raw.AfterHeads)
	if e != nil || ctx.Err() != nil || !w.ValidateCrossV6OriginalReadScope(raw, s.scope, action, plan) {
		return z, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	return w.CrossV6OriginalReadReply{OriginalBytes: bytes.Clone(raw.OriginalBytes), BeforeRoster: bytes.Clone(raw.BeforeRoster), AfterRoster: bytes.Clone(raw.AfterRoster), BeforeHeads: bytes.Clone(raw.BeforeHeads), AfterHeads: bytes.Clone(raw.AfterHeads)}, nil
}
