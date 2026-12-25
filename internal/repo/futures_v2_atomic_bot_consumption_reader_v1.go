package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/hex"
	"encoding/json"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

const StandardV3BotConsumptionReaderRole = "bitdx_futures_v2_atomic_bot_consumption_reader"
const standardBotConsumptionProcV1 = "bitdx_v2_authority.read_atomic_v3_bot_consumption_v1(text,bigint,text,text,bigint,bytea,text,text,text,bytea,bytea,text,text,text,text,bytea,bytea)"
const botConsumptionProcSourceSHA256V1 = "6abc394d5d87d693adf467d1579b2b1c8f17ab423f55f9b56cee855f844db2c6"
const botConsumptionReadSQLV1 = "SELECT bitdx_v2_authority.read_atomic_v3_bot_consumption_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17)::text"

// These are independently protected pre-admitted read-only scope pins.
// No DB role or approval row is created by this source.
type BotConsumptionReadScopeV1 struct {
	ApprovalRef, BotID, OwnerID, SpecSHA256, LocalPlanSHA256 string
	// Independently approved exact current read identity. No raw lease token
	// is accepted anywhere by the reader or separate signer.
	ReleaseRef, Symbol, WriterID, LeaseSHA256 string
	ReleaseEpoch, WriterGeneration            int64
}
type StandardV3BotConsumptionReader struct {
	c     *standardV2AuthorityClient
	scope BotConsumptionReadScopeV1
}

func NewStandardV3BotConsumptionReader(ctx context.Context, dsn string, s StandardV2WriteScope, b BotConsumptionReadScopeV1) (*StandardV3BotConsumptionReader, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(s) || !standardV2SettlementBotReadID(b.ApprovalRef) || !standardV2SettlementBotReadID(b.BotID) || !standardV2SettlementBotReadID(b.OwnerID) ||
		!botConsumptionDigestV1(b.SpecSHA256) || !botConsumptionDigestV1(b.LocalPlanSHA256) ||
		b.ReleaseRef != s.ReleaseRef || b.ReleaseEpoch != s.Epoch || !atomicV3ExitSymbol(b.Symbol) || b.WriterGeneration < 1 ||
		!standardV2WriterID.MatchString(b.WriterID) || !botConsumptionDigestV1(b.LeaseSHA256) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardV3BotConsumptionReaderRole, "dedicated-atomic-bot-consumption-v1", standardBotConsumptionProcV1)
	if e != nil {
		return nil, e
	}
	if !c.symbols[b.Symbol] {
		c.pool.Close()
		return nil, ErrStandardV2WriteInvalid
	}
	return &StandardV3BotConsumptionReader{c, b}, nil
}

// Same exact 1..120 native ID alphabet, no generic SQL selector.
func standardV2SettlementBotReadID(s string) bool {
	if len(s) == 0 || len(s) > 120 {
		return false
	}
	for i, b := range []byte(s) {
		if !(b >= 'a' && b <= 'z' || b >= 'A' && b <= 'Z' || b >= '0' && b <= '9' || i > 0 && (b == '_' || b == '.' || b == ':' || b == '-')) {
			return false
		}
	}
	return true
}
func botConsumptionDigestV1(s string) bool {
	if len(s) != 64 {
		return false
	}
	d, e := hex.DecodeString(s)
	return e == nil && len(d) == 32 && hex.EncodeToString(d) == s && !bytes.Equal(d, make([]byte, 32))
}
func (s *StandardV3BotConsumptionReader) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func (s *StandardV3BotConsumptionReader) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}

// ReadConsumed returns only an actual positive protected global grant
// consumption row bound to the original native outcome/witness transaction.
// Missing/ambiguous/error is always unknown (never retry authorization).
func (s *StandardV3BotConsumptionReader) ReadConsumed(ctx context.Context, l w.BotConsumptionLookupV1) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil || s.c.pool == nil || !l.Valid() ||
		l.ReaderApprovalRef != s.scope.ApprovalRef || l.BotID != s.scope.BotID || l.OwnerID != s.scope.OwnerID ||
		l.SpecSHA256 != s.scope.SpecSHA256 || l.LocalPlanSHA256 != s.scope.LocalPlanSHA256 ||
		s.scope.ReleaseRef != s.c.release || s.scope.ReleaseEpoch != s.c.epoch || !s.c.symbols[s.scope.Symbol] ||
		s.scope.WriterGeneration < 1 || !standardV2WriterID.MatchString(s.scope.WriterID) || !botConsumptionDigestV1(s.scope.LeaseSHA256) ||
		s.c.role != StandardV3BotConsumptionReaderRole || s.c.proc != standardBotConsumptionProcV1 {
		return nil, ErrStandardV2WriteInvalid
	}
	spec, _ := hex.DecodeString(l.SpecSHA256)
	local, _ := hex.DecodeString(l.LocalPlanSHA256)
	plan, _ := hex.DecodeString(l.PlanSHA256)
	grant, _ := hex.DecodeString(l.GrantEvidenceSHA256)
	id := s.scope
	lease, _ := hex.DecodeString(id.LeaseSHA256)
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.c.pool, s.c.role, s.c.proc, pgx.ReadOnly)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(ctx)
	var exact bool
	e = tx.QueryRow(ctx, "SELECT sha256(convert_to(prosrc,'UTF8'))=decode($2,'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure($1)", standardBotConsumptionProcV1, botConsumptionProcSourceSHA256V1).Scan(&exact)
	if e != nil || !exact {
		return nil, ErrStandardV2WriteUnavailable
	}
	var raw string
	e = tx.QueryRow(ctx, botConsumptionReadSQLV1, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.WriterGeneration, lease,
		l.ReaderApprovalRef, l.BotID, l.OwnerID, spec, local, l.Kind, l.IssuerRef, l.Nonce, l.GrantRef, plan, grant).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 16384 {
		return nil, ErrStandardV2WriteUnavailable
	}
	r, e := w.DecodeBotConsumptionReaderV1([]byte(raw))
	if e != nil || r.Lookup() != l || r.ReleaseRef != id.ReleaseRef || r.ReleaseEpoch != id.ReleaseEpoch || r.Symbol != id.Symbol ||
		r.WriterID != id.WriterID || r.WriterGeneration != id.WriterGeneration || r.LeaseSHA256 != hex.EncodeToString(lease) {
		return nil, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}

// This source belongs at the separately admitted bot-consumption signing
// service, NOT the writer/bot endpoint. It takes a protected role reader
// and independently provisioned preexisting Ed25519 private key; it exposes no
// generic Sign or endpoint and never creates a key. The service owner
// must separately bind the actual current lease/head and historical grant
// key from authorized source configuration.
type StandardV3BotConsumptionSigner struct {
	reader *StandardV3BotConsumptionReader
	key    ed25519.PrivateKey
	pin    w.BotConsumptionRecoveryPinV1
}

func NewStandardV3BotConsumptionSigner(reader *StandardV3BotConsumptionReader, key ed25519.PrivateKey, p w.BotConsumptionRecoveryPinV1) (*StandardV3BotConsumptionSigner, error) {
	if reader == nil || reader.c == nil || len(key) != ed25519.PrivateKeySize || len(p.ConsumptionKey) != 32 || len(p.GrantKey) != 32 || len(p.CheckpointKey) != 32 || len(p.Current.RecoverySigner) != 32 ||
		p.BotID != reader.scope.BotID || p.OwnerID != reader.scope.OwnerID || p.SpecSHA256 != reader.scope.SpecSHA256 || p.LocalPlanSHA256 != reader.scope.LocalPlanSHA256 ||
		p.ReaderApprovalRef != reader.scope.ApprovalRef || p.Current.ReleaseRef != reader.scope.ReleaseRef || p.Current.ReleaseEpoch != reader.scope.ReleaseEpoch ||
		p.Current.Symbol != reader.scope.Symbol || p.Current.WriterID != reader.scope.WriterID || p.Current.WriterGeneration != reader.scope.WriterGeneration || p.Current.LeaseSHA256 != reader.scope.LeaseSHA256 {
		return nil, ErrStandardV2WriteInvalid
	}
	p.ConsumptionKey = bytes.Clone(p.ConsumptionKey)
	p.GrantKey = bytes.Clone(p.GrantKey)
	p.CheckpointKey = bytes.Clone(p.CheckpointKey)
	p.Current.RecoverySigner = bytes.Clone(p.Current.RecoverySigner)
	key = bytes.Clone(key)
	actual, ok := key.Public().(ed25519.PublicKey)
	if !ok || len(actual) != ed25519.PublicKeySize || !bytes.Equal(actual, p.ConsumptionKey) || bytes.Equal(p.ConsumptionKey, make([]byte, ed25519.PublicKeySize)) {
		return nil, ErrStandardV2WriteInvalid
	}
	// All expected pins are supplied by protected construction, never by
	// any caller of SignConsumed. Construction is not runtime provisioning.
	return &StandardV3BotConsumptionSigner{reader, key, p}, nil
}

type BotConsumptionSignedV1 struct {
	Reader    []byte
	Manifest  []byte
	Signature []byte
}

// The grant and original current signed recovery materials are bounded
// exact input. The independent role obtains the actual positive consumption
// read itself, verifies both peer proofs, signs one fixed domain and checks
// a second exact native read after signing. No signing of arbitrary caller
// bytes or negative absence. A change before second read refuses.
func (s *StandardV3BotConsumptionSigner) SignConsumed(ctx context.Context, in w.BotConsumptionInputsV1) (BotConsumptionSignedV1, error) {
	var z BotConsumptionSignedV1
	if ctx == nil || ctx.Err() != nil || s == nil || s.reader == nil || len(s.key) != ed25519.PrivateKeySize ||
		len(in.Plan) == 0 || len(in.Plan) > 128<<10 || len(in.Grant) == 0 || len(in.Grant) > 8192 || len(in.GrantSignature) != 64 ||
		len(in.Checkpoint) == 0 || len(in.Checkpoint) > 8192 || len(in.CheckpointSignature) != 64 || len(in.Original.Reader) == 0 || len(in.Original.Reader) > 3<<20 ||
		len(in.Original.Manifest) == 0 || len(in.Original.Manifest) > 8192 || len(in.Original.Signature) != 64 || len(in.Reader) > 16384 {
		return z, ErrStandardV2WriteInvalid
	}
	// Immutable protected constructor pin and input snapshots before any read.
	p := s.pin
	in.Plan = bytes.Clone(in.Plan)
	in.Grant = bytes.Clone(in.Grant)
	in.GrantSignature = bytes.Clone(in.GrantSignature)
	in.Reader = bytes.Clone(in.Reader)
	in.Checkpoint = bytes.Clone(in.Checkpoint)
	in.CheckpointSignature = bytes.Clone(in.CheckpointSignature)
	in.Original.Reader = bytes.Clone(in.Original.Reader)
	in.Original.Manifest = bytes.Clone(in.Original.Manifest)
	in.Original.Signature = bytes.Clone(in.Original.Signature)
	l, e := w.BotConsumptionLookupForV1(p, in.Kind, in.Plan, in.Grant, in.GrantSignature)
	if e != nil {
		return z, ErrStandardV2WriteInvalid
	}
	raw, e := s.reader.ReadConsumed(ctx, l)
	if e != nil || ctx.Err() != nil || (len(in.Reader) > 0 && !bytes.Equal(in.Reader, raw)) {
		return z, ErrStandardV2WriteUnavailable
	}
	in.Reader = bytes.Clone(raw)
	m, e := w.PrepareBotConsumptionManifestV1(p, in, time.Now().Unix())
	if e != nil || ctx.Err() != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	// No endpoint accepts arbitrary bytes for signing.
	sig := ed25519.Sign(s.key, append([]byte(w.BotConsumptionRecoveryDomainV1), m...))
	if len(sig) != ed25519.SignatureSize || ctx.Err() != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	again, e := s.reader.ReadConsumed(ctx, l)
	if e != nil || ctx.Err() != nil || !bytes.Equal(raw, again) {
		return z, ErrStandardV2WriteUnavailable
	}
	if _, e = w.VerifyBotConsumptionRecoveryV1(p, in, m, sig, time.Now().Unix()); e != nil || ctx.Err() != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	var signedManifest w.BotConsumptionManifestV1
	if json.Unmarshal(m, &signedManifest) != nil {
		return z, ErrStandardV2WriteUnavailable
	}
	reply := BotConsumptionSignedV1{bytes.Clone(raw), bytes.Clone(m), bytes.Clone(sig)}
	// Verification and clone allocation can cross the short signed expiry.
	now := time.Now().Unix()
	if ctx.Err() != nil || signedManifest.ExpiresUnix <= now || p.Current.ExpiresUnix <= now {
		return z, ErrStandardV2WriteUnavailable
	}
	return reply, nil
}
