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

const StandardV3BotMakerRosterReaderRole = "bitdx_futures_v2_atomic_bot_maker_roster_reader"
const standardBotMakerRosterProcV1 = "bitdx_v2_authority.read_atomic_v3_bot_maker_roster_v1(text,bigint,text,text,bigint,bytea,text,text,text,bytea,bytea,bytea)"
const botMakerRosterProcSourceSHA256V1 = "8db1f5d9bd5d06f4a1b33b987456e8e343f3ba828ee8c885104eca25a07c191f"
const botMakerRosterSQLV1 = "SELECT bitdx_v2_authority.read_atomic_v3_bot_maker_roster_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)::text"

// Independently approved exact immutable local journal roster; no raw lease
// token, arbitrarily selected order ID or general query is accepted.
type StandardV3BotMakerRosterReader struct {
	c     *standardV2AuthorityClient
	scope w.BotMakerRosterScopeV1
}

func NewStandardV3BotMakerRosterReader(ctx context.Context, dsn string, s StandardV2WriteScope, b w.BotMakerRosterScopeV1) (*StandardV3BotMakerRosterReader, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(s) || !b.Valid() || b.ReleaseRef != s.ReleaseRef || b.ReleaseEpoch != s.Epoch {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardV3BotMakerRosterReaderRole, "dedicated-atomic-bot-maker-roster-v1", standardBotMakerRosterProcV1)
	if e != nil {
		return nil, e
	}
	if !c.symbols[b.Symbol] {
		c.pool.Close()
		return nil, ErrStandardV2WriteInvalid
	}
	return &StandardV3BotMakerRosterReader{c, b}, nil
}
func (s *StandardV3BotMakerRosterReader) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func (s *StandardV3BotMakerRosterReader) Check(ctx context.Context) error {
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}

// ReadRoster is a positive scoped native observation only. It is not
// independently signed recovery, permission to submit, or proof of
// physical worker drain. Absence/error is unknown; never retry an effect.
func (s *StandardV3BotMakerRosterReader) ReadRoster(ctx context.Context) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil || s.c.pool == nil || !s.scope.Valid() ||
		s.c.role != StandardV3BotMakerRosterReaderRole || s.c.proc != standardBotMakerRosterProcV1 ||
		s.scope.ReleaseRef != s.c.release || s.scope.ReleaseEpoch != s.c.epoch || !s.c.symbols[s.scope.Symbol] {
		return nil, ErrStandardV2WriteInvalid
	}
	b := s.scope
	lease, _ := hex.DecodeString(b.LeaseSHA256)
	spec, _ := hex.DecodeString(b.BotSpecSHA256)
	root, _ := hex.DecodeString(b.RootSHA256)
	roster, _ := hex.DecodeString(b.RosterSHA256)
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.c.pool, s.c.role, s.c.proc, pgx.ReadOnly)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(ctx)
	var exact bool
	e = tx.QueryRow(ctx, "SELECT sha256(convert_to(prosrc,'UTF8'))=decode($2,'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure($1)", standardBotMakerRosterProcV1, botMakerRosterProcSourceSHA256V1).Scan(&exact)
	if e != nil || !exact {
		return nil, ErrStandardV2WriteUnavailable
	}
	var raw string
	e = tx.QueryRow(ctx, botMakerRosterSQLV1, b.ReleaseRef, b.ReleaseEpoch, b.Symbol, b.WriterID, b.WriterGeneration, lease, b.ReaderApprovalRef, b.BotID, b.OwnerID, spec, root, roster).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 1<<20 {
		return nil, ErrStandardV2WriteUnavailable
	}
	r, e := w.DecodeBotMakerRosterV1([]byte(raw))
	if e != nil || r.Scope() != b {
		return nil, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}

type StandardV3BotMakerRosterSigner struct {
	reader *StandardV3BotMakerRosterReader
	key    ed25519.PrivateKey
	pin    w.BotMakerRosterPinV1
}
type BotMakerRosterSignedObservationV1 struct{ Reader, Manifest, Signature []byte }

// The key is pre-existing independently protected signer custody,
// not generated or obtained by this source. No generic signing endpoint.
func NewStandardV3BotMakerRosterSigner(reader *StandardV3BotMakerRosterReader, key ed25519.PrivateKey, p w.BotMakerRosterPinV1) (*StandardV3BotMakerRosterSigner, error) {
	if reader == nil || reader.c == nil || len(key) != 64 || len(p.RosterKey) != 32 || p.Scope != reader.scope || len(p.CheckpointKey) != 32 || len(p.Current.RecoverySigner) != 32 || len(p.Orders) < 1 || len(p.Orders) > 64 ||
		len(p.OtherAuthorityKeys) < 1 || len(p.OtherAuthorityKeys) > 64 || len(p.OtherAuthorityRefs) != len(p.OtherAuthorityKeys) {
		return nil, ErrStandardV2WriteInvalid
	}
	key = bytes.Clone(key)
	p.RosterKey = bytes.Clone(p.RosterKey)
	p.CheckpointKey = bytes.Clone(p.CheckpointKey)
	p.Current.RecoverySigner = bytes.Clone(p.Current.RecoverySigner)
	if !bytes.Equal(ed25519.NewKeyFromSeed(key[:32]), key) || !bytes.Equal(key[32:], p.RosterKey) || bytes.Equal(p.RosterKey, p.CheckpointKey) || bytes.Equal(p.RosterKey, p.Current.RecoverySigner) {
		return nil, ErrStandardV2WriteInvalid
	}
	p.Orders = append([]w.BotMakerRosterExpectedV1(nil), p.Orders...)
	p.OtherAuthorityRefs = append([]string(nil), p.OtherAuthorityRefs...)
	p.OtherAuthorityKeys = append([]ed25519.PublicKey(nil), p.OtherAuthorityKeys...)
	for k, x := range p.OtherAuthorityKeys {
		if len(x) != 32 {
			return nil, ErrStandardV2WriteInvalid
		}
		x = bytes.Clone(x)
		if bytes.Equal(x, make([]byte, 32)) || p.OtherAuthorityRefs[k] == p.RosterSignerRef || bytes.Equal(x, p.RosterKey) {
			return nil, ErrStandardV2WriteInvalid
		}
		p.OtherAuthorityKeys[k] = x
	}
	return &StandardV3BotMakerRosterSigner{reader, key, p}, nil
}
func (s *StandardV3BotMakerRosterSigner) SignRoster(ctx context.Context, in w.BotMakerRosterInputsV1) (BotMakerRosterSignedObservationV1, error) {
	var z BotMakerRosterSignedObservationV1
	if ctx == nil || ctx.Err() != nil || s == nil || s.reader == nil || len(s.key) != 64 {
		return z, ErrStandardV2WriteInvalid
	}
	p, in, ok := w.SnapshotBotMakerRosterSigningInputsV1(s.pin, in)
	if !ok {
		return z, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	first, e := s.reader.ReadRoster(ctx)
	if e != nil {
		return z, e
	}
	in.Reader = first
	manifest, e := w.PrepareBotMakerRosterManifestV1(p, in, time.Now().Unix())
	if e != nil || ctx.Err() != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	sig := ed25519.Sign(s.key, append([]byte(w.BotMakerRosterDomainV1), manifest...))
	second, e := s.reader.ReadRoster(ctx)
	if e != nil || !bytes.Equal(first, second) {
		return z, ErrStandardV2WriteUnavailable
	}
	v, e := w.VerifyBotMakerRosterV1(p, in, manifest, sig, time.Now().Unix())
	if e != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	_, exp, ok := v.Reader()
	z = BotMakerRosterSignedObservationV1{bytes.Clone(first), bytes.Clone(manifest), bytes.Clone(sig)}
	if !ok || ctx.Err() != nil || time.Now().Unix() >= exp {
		return BotMakerRosterSignedObservationV1{}, ErrStandardV2WriteUnavailable
	}
	return z, nil
}
