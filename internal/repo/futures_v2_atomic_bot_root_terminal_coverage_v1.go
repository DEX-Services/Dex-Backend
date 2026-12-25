package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/hex"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"time"
)

const StandardV3BotRootTerminalReaderRole = "bitdx_futures_v2_atomic_bot_root_coverage_reader"
const standardBotRootTerminalProcV1 = "bitdx_v2_authority.read_atomic_v3_bot_root_terminal_coverage_v1(text,bigint,text,text,bigint,bytea,text,text,text,bytea,bytea,bytea)"
const botRootTerminalProcSourceSHA256V1 = "bd46493470272965c5ad32c9d6639c4eb2bbbf39b69814b0443a2beac1084b09"
const botRootTerminalReadSQLV1 = "SELECT bitdx_v2_authority.read_atomic_v3_bot_root_terminal_coverage_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)::text"

type StandardV3BotRootTerminalReader struct {
	c     *standardV2AuthorityClient
	scope w.BotRootTerminalScopeV1
}

func NewStandardV3BotRootTerminalReader(ctx context.Context, dsn string, s StandardV2WriteScope, b w.BotRootTerminalScopeV1) (*StandardV3BotRootTerminalReader, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(s) || !b.Valid() || b.ReleaseRef != s.ReleaseRef || b.ReleaseEpoch != s.Epoch {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardV3BotRootTerminalReaderRole, "dedicated-atomic-bot-root-terminal-v1", standardBotRootTerminalProcV1)
	if e != nil {
		return nil, e
	}
	if !c.symbols[b.Symbol] {
		c.pool.Close()
		return nil, ErrStandardV2WriteInvalid
	}
	return &StandardV3BotRootTerminalReader{c, b}, nil
}
func (s *StandardV3BotRootTerminalReader) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func (s *StandardV3BotRootTerminalReader) Check(ctx context.Context) error {
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}

// Fixed native full qualifying bot-scope terminal inventory. No arbitrary
// query, claim, worker status or proof of older/legacy scope.
func (s *StandardV3BotRootTerminalReader) ReadCoverage(ctx context.Context) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil || s.c.pool == nil || !s.scope.Valid() || s.c.role != StandardV3BotRootTerminalReaderRole ||
		s.c.proc != standardBotRootTerminalProcV1 || s.scope.ReleaseRef != s.c.release || s.scope.ReleaseEpoch != s.c.epoch || !s.c.symbols[s.scope.Symbol] {
		return nil, ErrStandardV2WriteInvalid
	}
	b := s.scope
	lease, _ := hex.DecodeString(b.LeaseSHA256)
	spec, _ := hex.DecodeString(b.BotSpecSHA256)
	root, _ := hex.DecodeString(b.RootSHA256)
	roster, _ := hex.DecodeString(b.RootRosterSHA256)
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.c.pool, s.c.role, s.c.proc, pgx.ReadOnly)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(ctx)
	var exact bool
	e = tx.QueryRow(ctx, "SELECT sha256(convert_to(prosrc,'UTF8'))=decode($2,'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure($1)", standardBotRootTerminalProcV1, botRootTerminalProcSourceSHA256V1).Scan(&exact)
	if e != nil || !exact {
		return nil, ErrStandardV2WriteUnavailable
	}
	var raw string
	e = tx.QueryRow(ctx, botRootTerminalReadSQLV1, b.ReleaseRef, b.ReleaseEpoch, b.Symbol, b.WriterID, b.WriterGeneration, lease, b.ReaderApprovalRef, b.BotID, b.OwnerID, spec, root, roster).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 2<<20 {
		return nil, ErrStandardV2WriteUnavailable
	}
	r, e := w.DecodeBotRootTerminalReadV1([]byte(raw))
	if e != nil || r.Scope() != b || r.ReadExpiresUnix <= time.Now().Unix() ||
		tx.Commit(ctx) != nil || ctx.Err() != nil || r.ReadExpiresUnix <= time.Now().Unix() {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}

type StandardV3BotRootTerminalCoverageSigner struct {
	reader *StandardV3BotRootTerminalReader
	key    ed25519.PrivateKey
	pin    w.BotRootTerminalCoveragePinV1
}
type BotRootTerminalSignedCoverageV1 struct{ Reader, Manifest, Signature []byte }

// Preexisting independent coverage signing custody, not key generation,
// no generic signing operation and no worker TERMINAL permission.
func NewStandardV3BotRootTerminalCoverageSigner(reader *StandardV3BotRootTerminalReader, key ed25519.PrivateKey, p w.BotRootTerminalCoveragePinV1) (*StandardV3BotRootTerminalCoverageSigner, error) {
	if reader == nil || reader.c == nil || len(key) != 64 || p.Scope != reader.scope {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := w.OwnBotRootTerminalCoveragePinV1(p)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	key = bytes.Clone(key)
	if !bytes.Equal(ed25519.NewKeyFromSeed(key[:32]), key) || !bytes.Equal(key[32:], p.CoverageKey) {
		return nil, ErrStandardV2WriteInvalid
	}
	return &StandardV3BotRootTerminalCoverageSigner{reader, key, p}, nil
}
func (s *StandardV3BotRootTerminalCoverageSigner) SignCoverage(ctx context.Context, in w.BotRootTerminalCoverageInputsV1) (BotRootTerminalSignedCoverageV1, error) {
	var z BotRootTerminalSignedCoverageV1
	if ctx == nil || ctx.Err() != nil || s == nil || s.reader == nil || len(s.key) != 64 {
		return z, ErrStandardV2WriteInvalid
	}
	p, in, ok := w.SnapshotBotRootTerminalSigningInputsV1(s.pin, in)
	if !ok {
		return z, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	first, e := s.reader.ReadCoverage(ctx)
	if e != nil {
		return z, e
	}
	in.Reader = first
	manifest, e := w.PrepareBotRootTerminalManifestV1(p, in, time.Now().Unix())
	if e != nil || ctx.Err() != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	sig := ed25519.Sign(s.key, append([]byte(w.BotRootTerminalCoverageDomainV1), manifest...))
	second, e := s.reader.ReadCoverage(ctx)
	if e != nil || !bytes.Equal(first, second) {
		return z, ErrStandardV2WriteUnavailable
	}
	v, e := w.VerifyBotRootTerminalCoverageV1(p, in, manifest, sig, time.Now().Unix())
	if e != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	_, exp, ok := v.Reader()
	z = BotRootTerminalSignedCoverageV1{bytes.Clone(first), bytes.Clone(manifest), bytes.Clone(sig)}
	if !ok || ctx.Err() != nil || time.Now().Unix() >= exp {
		return BotRootTerminalSignedCoverageV1{}, ErrStandardV2WriteUnavailable
	}
	return z, nil
}
