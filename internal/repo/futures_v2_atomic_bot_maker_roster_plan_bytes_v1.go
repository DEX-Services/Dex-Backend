package repo

import (
	"bytes"
	"context"
	"encoding/hex"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"time"
)

const StandardV3BotMakerRosterPlanReaderRole = "bitdx_futures_v2_atomic_bot_maker_roster_plan_reader"
const standardBotMakerRosterPlanProcV1 = "bitdx_v2_authority.read_atomic_v3_bot_maker_roster_plan_bytes_v1(text,bigint,text,text,bigint,bytea,text,text,text,bytea,bytea,bytea,text)"
const botMakerRosterPlanProcSourceSHA256V1 = "90ddf95adaf840e6a99462daa47c9c35e821f18f6fb66a8e0431832673a39cb5"
const botMakerRosterPlanSQLV1 = "SELECT bitdx_v2_authority.read_atomic_v3_bot_maker_roster_plan_bytes_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)::text"

// Separate, independently admitted plan-byte role and approval, no
// ability to select arbitrary plan hashes or access unrelated tables.
type StandardV3BotMakerRosterPlanReader struct {
	c            *standardV2AuthorityClient
	scope        w.BotMakerRosterScopeV1
	planApproval string
}

func NewStandardV3BotMakerRosterPlanReader(ctx context.Context, dsn string, s StandardV2WriteScope, b w.BotMakerRosterScopeV1, planApproval string) (*StandardV3BotMakerRosterPlanReader, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(s) || !b.Valid() || !standardV2SettlementBotReadID(planApproval) || planApproval == b.ReaderApprovalRef ||
		b.ReleaseRef != s.ReleaseRef || b.ReleaseEpoch != s.Epoch {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardV3BotMakerRosterPlanReaderRole, "dedicated-atomic-bot-maker-roster-plan-v1", standardBotMakerRosterPlanProcV1)
	if e != nil {
		return nil, e
	}
	if !c.symbols[b.Symbol] {
		c.pool.Close()
		return nil, ErrStandardV2WriteInvalid
	}
	return &StandardV3BotMakerRosterPlanReader{c, b, planApproval}, nil
}
func (s *StandardV3BotMakerRosterPlanReader) Close() {
	if s != nil && s.c != nil {
		s.c.pool.Close()
	}
}
func (s *StandardV3BotMakerRosterPlanReader) Check(ctx context.Context) error {
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.c, pgx.ReadOnly)
}

// The caller's positive actual raw roster comes only from its separate
// fixed protected reader. The new role independently reproduces the entire
// roster in its own serializable read, then binds exact plan bytes and the
// resulting raw roster digest. This still is not signed original recovery
// or authority. No raw lease token accepted by either signer/reader.
func (s *StandardV3BotMakerRosterPlanReader) ReadPlanBytes(ctx context.Context, rosterRaw []byte) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.c == nil || s.c.pool == nil || !s.scope.Valid() || !standardV2SettlementBotReadID(s.planApproval) ||
		s.c.role != StandardV3BotMakerRosterPlanReaderRole || s.c.proc != standardBotMakerRosterPlanProcV1 || s.scope.ReleaseRef != s.c.release ||
		s.scope.ReleaseEpoch != s.c.epoch || !s.c.symbols[s.scope.Symbol] || len(rosterRaw) == 0 || len(rosterRaw) > 1<<20 {
		return nil, ErrStandardV2WriteInvalid
	}
	rosterRaw = bytes.Clone(rosterRaw)
	r, e := w.DecodeBotMakerRosterV1(rosterRaw)
	if e != nil || r.Scope() != s.scope || r.ReadExpiresUnix <= time.Now().Unix() {
		return nil, ErrStandardV2WriteUnavailable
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
	e = tx.QueryRow(ctx, "SELECT sha256(convert_to(prosrc,'UTF8'))=decode($2,'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure($1)", standardBotMakerRosterPlanProcV1, botMakerRosterPlanProcSourceSHA256V1).Scan(&exact)
	if e != nil || !exact {
		return nil, ErrStandardV2WriteUnavailable
	}
	var raw string
	e = tx.QueryRow(ctx, botMakerRosterPlanSQLV1, b.ReleaseRef, b.ReleaseEpoch, b.Symbol, b.WriterID, b.WriterGeneration, lease, b.ReaderApprovalRef, b.BotID, b.OwnerID, spec, root, roster, s.planApproval).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 24<<20 {
		return nil, ErrStandardV2WriteUnavailable
	}
	v, e := w.DecodeBotMakerRosterPlanBytesV1([]byte(raw), rosterRaw, s.scope, s.planApproval, time.Now().Unix())
	if e != nil || tx.Commit(ctx) != nil || ctx.Err() != nil || time.Now().Unix() >= v.PlanReadExpiresUnix {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}
