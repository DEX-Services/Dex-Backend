//go:build bitdx_isolated_lab

package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"math/big"
	"regexp"
	"strconv"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const f2Rate int64 = 100_000_000
const f2NotionalDen int64 = 10_000_000_000

var f2ID = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9:_-]{0,100}$`)

type f2AuditKey struct{}
type f2AuditScope struct {
	effect string
	seq    int
}

type FuturesV2Store struct {
	pool    *pgxpool.Pool
	fee     *ReferralRepo
	allowed map[string]bool
}

// NewFuturesV2Store is an intentionally tagged, local-only connector. Source
// activation requires an explicitly provisioned lab schema and vetted synthetic
// user list (the ordinary backend main/migrations do not register this store).
func NewFuturesV2Store(ctx context.Context, pool *pgxpool.Pool, users []string) (*FuturesV2Store, error) {
	if pool == nil || len(users) < 2 || len(users) > 500 {
		return nil, w.ErrInvalid
	}
	if err := InstallFuturesV2LabSchema(ctx, pool); err != nil {
		return nil, w.ErrUnavailable
	}
	allowed := make(map[string]bool, len(users))
	for _, a := range users {
		if !f2ID.MatchString(a) || allowed[a] {
			return nil, w.ErrInvalid
		}
		allowed[a] = true
	}
	return &FuturesV2Store{pool, NewReferralRepo(pool, NewLedgerRepo(pool)), allowed}, nil
}

func (s *FuturesV2Store) Apply(ctx context.Context, c w.Command) (out w.Receipt, err error) {
	defer func() {
		if err != nil {
			err = f2MapError(err)
			shortfall := out.UnfundedRaw
			out = w.Receipt{}
			if errors.Is(err, w.ErrUnfunded) && shortfall > 0 {
				out.UnfundedRaw = shortfall
			}
		}
	}()
	if err = c.ValidateEnvelope(); err != nil || !f2ID.MatchString(c.EffectID) || !f2ID.MatchString(c.Symbol) {
		return out, w.ErrInvalid
	}
	raw, err := json.Marshal(c)
	if err != nil {
		return out, w.ErrInvalid
	}
	hash := sha256.Sum256(raw)
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return out, err
	}
	defer tx.Rollback(ctx)
	// The one local domain guard simplifies integration/replay testing. Actual
	// cash rows are also row-locked: V1 does not use this advisory lock.
	if _, err = tx.Exec(ctx, "SELECT pg_advisory_xact_lock(4518702111102)"); err != nil {
		return out, err
	}
	epoch, e := f2RequireWriterLease(ctx, tx, c.Symbol)
	if e != nil {
		return out, e
	}
	var oldHash, rcpt []byte
	err = tx.QueryRow(ctx, `SELECT request_hash,receipt FROM futures_v2_receipts WHERE effect_id=$1`, c.EffectID).Scan(&oldHash, &rcpt)
	if err == nil {
		if !bytes.Equal(hash[:], oldHash) {
			return out, w.ErrConflict
		}
		if err = json.Unmarshal(rcpt, &out); err != nil {
			return out, w.ErrUnavailable
		}
		out.Replayed = true
		if e = f2CheckWriterBeforeCommit(ctx, tx, c.Symbol, epoch); e != nil {
			return w.Receipt{}, e
		}
		return out, tx.Commit(ctx)
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return out, err
	}
	if c.WindowVersion > 0 {
		current, e := f2RestrictedWindow(ctx, tx, c.Symbol)
		if e != nil {
			return out, e
		}
		if current.WindowID != c.WindowID || current.Version != c.WindowVersion {
			return out, w.ErrConflict
		}
	}
	ctx = context.WithValue(ctx, f2AuditKey{}, &f2AuditScope{effect: c.EffectID})
	out = w.Receipt{EffectID: c.EffectID, Kind: c.Kind, Symbol: c.Symbol, EvidenceID: c.EvidenceID, IncidentID: c.IncidentID, WindowID: c.WindowID, Status: "applied"}
	var gap f2GapBooking
	switch c.Kind {
	case "reserve":
		err = s.reserve(ctx, tx, c, &out)
	case "cancel":
		err = s.cancel(ctx, tx, c, &out)
	case "execute":
		err = s.execute(ctx, tx, c, &out, &gap)
	case "recover":
		if err = f2RejectLegacyWindowRecovery(ctx, tx, c.Symbol); err == nil {
			err = s.recover(ctx, tx, c, &out)
		}
	case "release-unused":
		if err = f2RejectLegacyWindowRecovery(ctx, tx, c.Symbol); err == nil {
			err = s.releaseUnused(ctx, tx, c, &out)
		}
	case "recover-window":
		err = s.recoverWindow(ctx, tx, c, &out)
	default:
		return out, w.ErrInvalid
	}
	if err != nil {
		return out, err
	}
	b, err := json.Marshal(out)
	if err != nil {
		return out, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO futures_v2_receipts(effect_id,request_hash,receipt) VALUES ($1,$2,$3)`, c.EffectID, hash[:], b); err != nil {
		return out, err
	}
	if err = appendV2BookEvent(ctx, tx, c, out, gap.seq); err != nil {
		return w.Receipt{}, err
	}
	if gap.seq > 0 {
		if err = s.publishGap(ctx, tx, c, gap); err != nil {
			if errors.Is(err, w.ErrUnfunded) && tx.Rollback(ctx) == nil {
				s.recordGapRejection(ctx, c, hash)
			}
			return w.Receipt{}, err
		}
	}
	if e = f2AppendWriterEpoch(ctx, tx, c, epoch); e != nil {
		return w.Receipt{}, e
	}
	if e = f2AppendWriterPublication(ctx, tx, c, epoch, hash); e != nil {
		return w.Receipt{}, e
	}
	if e = f2CheckWriterBeforeCommit(ctx, tx, c.Symbol, epoch); e != nil {
		return w.Receipt{}, e
	}
	if err = tx.Commit(ctx); err != nil {
		return w.Receipt{}, err
	}
	return out, nil
}

func f2MapError(err error) error {
	var pe *pgconn.PgError
	switch {
	case errors.Is(err, w.ErrInvalid), errors.Is(err, w.ErrConflict), errors.Is(err, w.ErrUnfunded), errors.Is(err, w.ErrUnavailable):
		return err
	case errors.Is(err, pgx.ErrNoRows) || errors.Is(err, ErrFuturesV2ReleaseOff):
		return w.ErrConflict
	case errors.As(err, &pe) && (pe.Code == "23505" || pe.Code == "23514" || pe.Code == "23503"):
		return w.ErrConflict
	default:
		return w.ErrUnavailable
	}
}

type f2Policy struct {
	id                                                  string
	maker, taker, bankruptcy, reserve, cap, maintenance int64
	enabled                                             bool
	symbol, account                                     string
	maxLeverage                                         int64
}

func f2LoadPolicy(ctx context.Context, tx pgx.Tx, id string) (f2Policy, error) {
	p := f2Policy{id: id}
	err := tx.QueryRow(ctx, `SELECT open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,profit_enabled,maintenance_rate,symbol,max_leverage,COALESCE(account_id,'') FROM futures_v2_policies WHERE policy_id=$1`, id).
		Scan(&p.maker, &p.taker, &p.bankruptcy, &p.reserve, &p.cap, &p.enabled, &p.maintenance, &p.symbol, &p.maxLeverage, &p.account)
	if err != nil {
		return p, err
	}
	if p.maker < 0 || p.taker < 0 || p.bankruptcy < 0 || p.reserve < p.bankruptcy || p.maker >= f2Rate || p.taker >= f2Rate || p.reserve >= f2Rate || p.cap < 0 || p.cap > f2Rate || p.maintenance <= 0 || p.maintenance >= f2Rate {
		return p, w.ErrInvalid
	}
	return p, nil
}

type f2Order struct {
	id, user, symbol, side, policy, state                      string
	version, risk, fee, opening, qty, limit, ceiling, leverage int64
}

func f2LoadOrder(ctx context.Context, tx pgx.Tx, id string) (f2Order, error) {
	o := f2Order{id: id}
	err := tx.QueryRow(ctx, `SELECT user_id,symbol,side,version,risk_raw,fee_raw,opening_raw,qty_raw,limit_price_raw,max_price_raw,leverage,policy_id,state
   FROM futures_v2_orders WHERE order_id=$1 FOR UPDATE`, id).Scan(&o.user, &o.symbol, &o.side, &o.version, &o.risk, &o.fee, &o.opening, &o.qty, &o.limit, &o.ceiling, &o.leverage, &o.policy, &o.state)
	return o, err
}

type f2Lot struct {
	id, user, symbol, side, policy string
	version, risk, fee, qty, entry int64
}

func f2LoadLot(ctx context.Context, tx pgx.Tx, id string) (f2Lot, error) {
	l := f2Lot{id: id}
	err := tx.QueryRow(ctx, `SELECT user_id,symbol,side,version,risk_raw,fee_raw,qty_raw,entry_notional_raw,policy_id
   FROM futures_v2_lots WHERE lot_id=$1 FOR UPDATE`, id).Scan(&l.user, &l.symbol, &l.side, &l.version, &l.risk, &l.fee, &l.qty, &l.entry, &l.policy)
	return l, err
}

func (s *FuturesV2Store) wallet(ctx context.Context, tx pgx.Tx, user string, total, locked int64, reason, source string) error {
	if !s.allowed[user] {
		return w.ErrConflict
	}
	dedicated, e := f2DedicatedClearingOwner(ctx, tx, user)
	if e != nil {
		return e
	}
	if dedicated != (reason == "ordinary-clearing-pnl") {
		return w.ErrConflict
	}
	tag, e := tx.Exec(ctx, `UPDATE user_balances SET "BI2XUSD"="BI2XUSD"+$2::bigint, "BI2XUSD_locked"="BI2XUSD_locked"+$3::bigint, updated_at=now()
  WHERE user_id=$1 AND market_type='FUTURES' AND "BI2XUSD_locked"+$3::bigint>=0 AND "BI2XUSD"+$2::bigint>="BI2XUSD_locked"+$3::bigint`, user, total, locked)
	if e != nil {
		return e
	}
	if tag.RowsAffected() != 1 {
		return w.ErrUnfunded
	}
	a, ok := ctx.Value(f2AuditKey{}).(*f2AuditScope)
	if !ok || reason == "" || source == "" {
		return w.ErrUnavailable
	}
	a.seq++
	_, e = tx.Exec(ctx, `INSERT INTO futures_v2_cash_audit(effect_id,sequence,user_id,total_delta_raw,locked_delta_raw,reason,source_ref)
       VALUES($1,$2,$3,$4,$5,$6,$7)`, a.effect, a.seq, user, total, locked, reason, source)
	return e
}
func (s *FuturesV2Store) feeOnly(ctx context.Context, tx pgx.Tx, user, effect, category string, fee int64) error {
	if fee < 0 {
		return w.ErrInvalid
	}
	if fee == 0 {
		return nil
	}
	return s.fee.settleFeeTx(ctx, tx, user, "BI2XUSD", strconv.FormatInt(fee, 10), effect, category)
}

func f2Sum(ns ...int64) (int64, error) {
	var t int64
	for _, a := range ns {
		if a < 0 || a > math.MaxInt64-t {
			return 0, w.ErrInvalid
		}
		t += a
	}
	return t, nil
}
func f2MulDiv(a, b, den int64, up bool) (int64, error) {
	if a < 0 || b < 0 || den <= 0 {
		return 0, w.ErrInvalid
	}
	v := new(big.Int).Mul(big.NewInt(a), big.NewInt(b))
	after := new(big.Int)
	remainder := new(big.Int)
	after.QuoRem(v, big.NewInt(den), remainder)
	if up && remainder.Sign() > 0 {
		after.Add(after, big.NewInt(1))
	}
	if !after.IsInt64() {
		return 0, w.ErrInvalid
	}
	return after.Int64(), nil
}
func f2Bound(qty, price, lev int64, p f2Policy) (r, f, o int64, err error) {
	n, e := f2MulDiv(qty, price, f2NotionalDen, true)
	if e != nil || n <= 0 {
		return 0, 0, 0, w.ErrInvalid
	}
	r, e = f2MulDiv(n, 1, lev, true)
	if e != nil {
		return 0, 0, 0, e
	}
	f, e = f2MulDiv(n, p.reserve, f2Rate, true)
	if e != nil {
		return 0, 0, 0, e
	}
	o, e = f2MulDiv(n, max(p.maker, p.taker), f2Rate, true)
	return r, f, o, e
}
func (s *FuturesV2Store) reserve(ctx context.Context, tx pgx.Tx, c w.Command, r *w.Receipt) error {
	if !s.allowed[c.UserID] || !f2ID.MatchString(c.OrderID) || !f2ID.MatchString(c.PolicyID) || c.ExpectedVersion != 0 || c.QtyRaw <= 0 ||
		c.Leverage < 1 || c.LimitPriceRaw <= 0 || c.MaxPriceRaw < c.LimitPriceRaw ||
		(c.Side != "LONG" && c.Side != "SHORT") || (c.Side == "LONG" && c.MaxPriceRaw != c.LimitPriceRaw) ||
		c.EvidenceID != "" || c.IncidentID != "" || c.LotID != "" {
		return w.ErrInvalid
	}
	dedicated, e := f2DedicatedClearingOwner(ctx, tx, c.UserID)
	if e != nil {
		return e
	}
	if dedicated {
		return w.ErrConflict
	}
	gate, e := f2WindowRisk(ctx, tx, c.Symbol)
	if e != nil {
		return e
	}
	if gate.Restricted {
		return w.ErrConflict
	}
	var releaseInstalled bool
	if err := tx.QueryRow(ctx, `SELECT to_regclass('public.futures_v2_release_manifest') IS NOT NULL`).Scan(&releaseInstalled); err != nil {
		return err
	}
	if releaseInstalled {
		if c.TimeInForce != "GTC" && c.TimeInForce != "IOC" {
			return w.ErrInvalid
		}
		if err := RequireFuturesV2ReleaseAdmission(ctx, tx, c.UserID, c.Symbol, c.PolicyID); err != nil {
			return err
		}
	}
	p, e := f2LoadPolicy(ctx, tx, c.PolicyID)
	if e != nil {
		return e
	}
	if p.symbol != c.Symbol || (p.account != "" && p.account != c.UserID) || c.Leverage > p.maxLeverage || p.maintenance > (f2Rate-1)/c.Leverage {
		return w.ErrConflict
	}
	risk, fee, opening, e := f2Bound(c.QtyRaw, c.MaxPriceRaw, c.Leverage, p)
	if e != nil {
		return e
	}
	if risk != c.RiskRaw || fee != c.FeeRaw || opening != c.OpeningRaw {
		return w.ErrConflict
	}
	total, e := f2Sum(risk, fee, opening)
	if e != nil {
		return e
	}
	if e = s.wallet(ctx, tx, c.UserID, 0, total, "order-hold", c.OrderID); e != nil {
		return e
	}
	_, e = tx.Exec(ctx, `INSERT INTO futures_v2_orders(order_id,user_id,symbol,side,version,risk_raw,fee_raw,opening_raw,qty_raw,limit_price_raw,max_price_raw,leverage,policy_id,state)
 VALUES($1,$2,$3,$4,1,$5,$6,$7,$8,$9,$10,$11,$12,'OPEN')`, c.OrderID, c.UserID, c.Symbol, c.Side, risk, fee, opening, c.QtyRaw, c.LimitPriceRaw, c.MaxPriceRaw, c.Leverage, c.PolicyID)
	r.Version = 1
	return e
}
func f2NoneMoney(c w.Command) bool {
	return c.RiskRaw == 0 && c.FeeRaw == 0 && c.OpeningRaw == 0 && c.QtyRaw == 0 && c.LimitPriceRaw == 0 && c.MaxPriceRaw == 0 && c.Leverage == 0 && c.Side == "" && c.LotID == ""
}
func (s *FuturesV2Store) cancel(ctx context.Context, tx pgx.Tx, c w.Command, r *w.Receipt) error {
	if !f2NoneMoney(c) || !s.allowed[c.UserID] || !f2ID.MatchString(c.OrderID) || c.ExpectedVersion < 1 || c.EvidenceID != "" || c.IncidentID != "" || c.PolicyID != "" {
		return w.ErrInvalid
	}
	o, e := f2LoadOrder(ctx, tx, c.OrderID)
	if e != nil {
		return e
	}
	if o.user != c.UserID || o.symbol != c.Symbol || o.version != c.ExpectedVersion || o.state != "OPEN" || o.version == math.MaxInt64 {
		return w.ErrConflict
	}
	released, e := f2Sum(o.risk, o.fee, o.opening)
	if e != nil {
		return e
	}
	if e = s.wallet(ctx, tx, o.user, 0, -released, "order-cancel", o.id); e != nil {
		return e
	}
	_, e = tx.Exec(ctx, `UPDATE futures_v2_orders SET state='CANCELED',version=version+1,risk_raw=0,fee_raw=0,opening_raw=0,qty_raw=0 WHERE order_id=$1`, o.id)
	r.Version = o.version + 1
	return e
}
func f2Evidence(ctx context.Context, tx pgx.Tx, id, kind string, dest any) error {
	var raw []byte
	e := tx.QueryRow(ctx, `SELECT payload FROM futures_v2_evidence WHERE evidence_id=$1 AND kind=$2`, id, kind).Scan(&raw)
	if e != nil {
		return e
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if e = dec.Decode(dest); e != nil {
		return w.ErrInvalid
	}
	if e = dec.Decode(new(any)); e != io.EOF {
		return w.ErrInvalid
	}
	return nil
}
func f2Claim(ctx context.Context, tx pgx.Tx, proof, effect, symbol string) error {
	if !f2ID.MatchString(proof) {
		return w.ErrInvalid
	}
	_, err := tx.Exec(ctx, `INSERT INTO futures_v2_executions(proof_id,effect_id,symbol) VALUES($1,$2,$3)`, proof, effect, symbol)
	return err
}

// f2ProofLabel keeps one immutable namespaces for actual execution proofs and
// independently funded settlement evidence. The namespace is server selected.
func f2ProofLabel(scope, id string) string { return fmt.Sprintf("%s:%s", scope, id) }
