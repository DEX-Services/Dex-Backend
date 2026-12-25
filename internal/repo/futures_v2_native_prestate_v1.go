package repo

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"time"

	"github.com/jackc/pgx/v5"
)

const StandardStockPrestateRoleV1 = "bitdx_futures_v3_prestate_reader"
const StandardBI2XPrestateRoleV1 = "bitdx_futures_bi2x_prestate_reader"
const StandardFeePrestateRoleV1 = "bitdx_futures_fee_prestate_reader"
const standardStockPrestateProcV1 = "bitdx_v2_authority.read_atomic_v3_prestate_v1(text,bigint,text,text,bigint,bytea)"
const standardBI2XPrestateProcV1 = "bitdx_v2_authority.read_bi2x_atomic_v4_prestate_v1(text,bigint,text,text,bigint,bytea)"
const standardFeePrestateProcV1 = "bitdx_v2_authority.read_atomic_fee_v1_prestate_v1(text,bigint,text,text,bigint,bytea)"

// Fixed current observation only. No signing, original-outcome query,
// mutation or generic SQL. Each constructor admits one exact role.
type StandardNativePrestateReaderV1 struct {
	client  *standardV2AuthorityClient
	version int
	mode    string
}

func NewStandardStockPrestateReaderV1(ctx context.Context, dsn string, s StandardV2WriteScope) (*StandardNativePrestateReaderV1, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(s) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardStockPrestateRoleV1, "dedicated-current-stock-prestate-v1", standardStockPrestateProcV1)
	if e != nil {
		return nil, e
	}
	return &StandardNativePrestateReaderV1{c, 3, StandardV3AtomicOrderMode}, nil
}
func NewStandardBI2XPrestateReaderV1(ctx context.Context, dsn string, s StandardV2WriteScope) (*StandardNativePrestateReaderV1, error) {
	if ctx == nil || ctx.Err() != nil || s.SymbolsCSV != standardBI2XAtomicSymbolV4 {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardBI2XPrestateRoleV1, "dedicated-current-bi2x-prestate-v1", standardBI2XPrestateProcV1)
	if e != nil {
		return nil, e
	}
	return &StandardNativePrestateReaderV1{c, 4, StandardBI2XAtomicOrderModeV4}, nil
}
func NewStandardFeePrestateReaderV1(ctx context.Context, dsn string, s StandardV2WriteScope) (*StandardNativePrestateReaderV1, error) {
	if ctx == nil || ctx.Err() != nil || !stockAtomicV3Scope(s) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, s, StandardFeePrestateRoleV1, "dedicated-current-fee-prestate-v1", standardFeePrestateProcV1)
	if e != nil {
		return nil, e
	}
	return &StandardNativePrestateReaderV1{c, 5, StandardFeeAtomicOrderModeV1}, nil
}
func (s *StandardNativePrestateReaderV1) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardNativePrestateReaderV1) Check(ctx context.Context) error {
	if s == nil || s.client == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardNativePrestateReaderV1) ReadCurrent(ctx context.Context, id StandardV2WriteIdentity) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != s.mode || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || !s.client.symbols[id.Symbol] || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return nil, ErrStandardV2WriteInvalid
	}
	var query, lane, custodyLane string
	switch s.version {
	case 3:
		if s.client.role != StandardStockPrestateRoleV1 || s.client.proc != standardStockPrestateProcV1 || !atomicV3ExitSymbol(id.Symbol) {
			return nil, ErrStandardV2WriteInvalid
		}
		query = "SELECT bitdx_v2_authority.read_atomic_v3_prestate_v1($1,$2,$3,$4,$5,$6)::text"
	case 4:
		if s.client.role != StandardBI2XPrestateRoleV1 || s.client.proc != standardBI2XPrestateProcV1 || id.Symbol != standardBI2XAtomicSymbolV4 {
			return nil, ErrStandardV2WriteInvalid
		}
		query = "SELECT bitdx_v2_authority.read_bi2x_atomic_v4_prestate_v1($1,$2,$3,$4,$5,$6)::text"
		custodyLane = "BI2X_ONLY"
	case 5:
		if s.client.role != StandardFeePrestateRoleV1 || s.client.proc != standardFeePrestateProcV1 || !atomicV3ExitSymbol(id.Symbol) {
			return nil, ErrStandardV2WriteInvalid
		}
		query = "SELECT bitdx_v2_authority.read_atomic_fee_v1_prestate_v1($1,$2,$3,$4,$5,$6)::text"
		lane = "STOCK_FEE_V1"
	default:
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
	var raw string
	e = tx.QueryRow(ctx, query, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:]).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 4<<20 || !json.Valid([]byte(raw)) {
		return nil, ErrStandardV2WriteUnavailable
	}
	var h struct {
		Version          int    `json:"version"`
		Lane             string `json:"lane"`
		CustodyLane      string `json:"custodyLane"`
		ReleaseRef       string `json:"releaseRef"`
		ReleaseEpoch     int64  `json:"releaseEpoch"`
		Symbol           string `json:"symbol"`
		WriterID         string `json:"writerId"`
		WriterGeneration int64  `json:"writerGeneration"`
	}
	if json.Unmarshal([]byte(raw), &h) != nil || h.Version != s.version || h.Lane != lane || h.CustodyLane != custodyLane || h.ReleaseRef != id.ReleaseRef || h.ReleaseEpoch != id.ReleaseEpoch || h.Symbol != id.Symbol || h.WriterID != id.WriterID || h.WriterGeneration != id.Generation || tx.Commit(ctx) != nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}
