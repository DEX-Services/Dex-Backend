//go:build bitdx_isolated_lab

package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"sort"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const f2BookDDL = `
CREATE TABLE IF NOT EXISTS public.futures_v2_book_events (
 sequence BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 effect_id TEXT UNIQUE NOT NULL REFERENCES public.futures_v2_receipts(effect_id),
 symbol TEXT NOT NULL,
 recorded_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
 command JSONB NOT NULL CHECK(jsonb_typeof(command)='object')
);
CREATE INDEX IF NOT EXISTS futures_v2_book_events_symbol_seq ON public.futures_v2_book_events(symbol,sequence);
DO $body$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='public.futures_v2_book_events'::regclass AND tgname='f2_book_immutable') THEN
 CREATE TRIGGER f2_book_immutable BEFORE UPDATE OR DELETE ON public.futures_v2_book_events
 FOR EACH ROW EXECUTE FUNCTION public.futures_v2_prevent_rewrite();
 END IF;
END $body$;`

// InstallFuturesV2BookRecovery is an explicit isolated-only opt-in. An older
// V2 store with no authoritative journal cannot be retrospectively ordered.
func InstallFuturesV2BookRecovery(ctx context.Context, pool *pgxpool.Pool) error {
	if pool == nil {
		return w.ErrInvalid
	}
	if e := InstallFuturesV2LabSchema(ctx, pool); e != nil {
		return e
	}
	tx, e := pool.Begin(ctx)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if _, e = tx.Exec(ctx, "SELECT pg_advisory_xact_lock(4518702111102)"); e != nil {
		return e
	}
	var enabled, populated bool
	if e = tx.QueryRow(ctx, `SELECT to_regclass('public.futures_v2_book_events') IS NOT NULL,
   EXISTS(SELECT 1 FROM futures_v2_receipts) OR EXISTS(SELECT 1 FROM futures_v2_orders)
   OR EXISTS(SELECT 1 FROM futures_v2_lots) OR EXISTS(SELECT 1 FROM futures_v2_executions)`).Scan(&enabled, &populated); e != nil {
		return e
	}
	if !enabled && populated {
		return fmt.Errorf("%w: pre-journal V2 state has no verified priority", w.ErrConflict)
	}
	if _, e = tx.Exec(ctx, f2BookDDL); e != nil {
		return e
	}
	return tx.Commit(ctx)
}

// appendV2BookEvent must run after writing the settlement receipt and before
// committing the same wallet transaction. No independent cash or book write.
func appendV2BookEvent(ctx context.Context, tx pgx.Tx, c w.Command, receipt w.Receipt, explicitSequence int64) error {
	var enabled bool
	if e := tx.QueryRow(ctx, `SELECT to_regclass('public.futures_v2_book_events') IS NOT NULL`).Scan(&enabled); e != nil {
		return e
	}
	if !enabled {
		if explicitSequence != 0 {
			return w.ErrConflict
		}
		return nil
	}
	if c.Kind == "reserve" && c.TimeInForce != "GTC" && c.TimeInForce != "IOC" {
		return f2BookConflict("recoverable order needs an explicit time in force")
	}
	if receipt.EffectID != c.EffectID || receipt.Symbol != c.Symbol || receipt.Kind != c.Kind {
		return w.ErrConflict
	}
	b, e := json.Marshal(c)
	if e != nil {
		return e
	}
	if explicitSequence != 0 {
		_, e = tx.Exec(ctx, `INSERT INTO futures_v2_book_events(sequence,effect_id,symbol,command) OVERRIDING SYSTEM VALUE VALUES($1,$2,$3,$4)`, explicitSequence, c.EffectID, c.Symbol, b)
		return e
	}
	_, e = tx.Exec(ctx, `INSERT INTO futures_v2_book_events(effect_id,symbol,command) VALUES($1,$2,$3)`, c.EffectID, c.Symbol, b)
	return e
}

type FuturesV2BookOrder struct {
	OrderID             string    `json:"orderId"`
	UserID              string    `json:"userId"`
	Side                string    `json:"side"`
	PolicyID            string    `json:"policyId"`
	Version             int64     `json:"version"`
	QuantityRaw         int64     `json:"quantityRaw"`
	LimitPriceRaw       int64     `json:"limitPriceRaw"`
	MaxPriceRaw         int64     `json:"maxPriceRaw"`
	Leverage            int64     `json:"leverage"`
	RiskRaw             int64     `json:"riskRaw"`
	FeeRaw              int64     `json:"feeRaw"`
	OpeningRaw          int64     `json:"openingRaw"`
	Priority            int64     `json:"priority"`
	OriginalQuantityRaw int64     `json:"originalQuantityRaw"`
	TimeInForce         string    `json:"timeInForce"`
	CreatedAt           time.Time `json:"createdAt"`
	UpdatedAt           time.Time `json:"updatedAt"`
}
type FuturesV2BookLot struct {
	LotID            string `json:"lotId"`
	UserID           string `json:"userId"`
	Side             string `json:"side"`
	PolicyID         string `json:"policyId"`
	Version          int64  `json:"version"`
	QuantityRaw      int64  `json:"quantityRaw"`
	EntryNotionalRaw int64  `json:"entryNotionalRaw"`
	RiskRaw          int64  `json:"riskRaw"`
	FeeRaw           int64  `json:"feeRaw"`
}

// FuturesV2BookWatermark identifies a verified symbol snapshot. The count also
// catches a commit with an allocated sequence lower than a visible sequence.
type FuturesV2BookWatermark struct {
	ThroughSequence int64  `json:"throughSequence"`
	EventCount      int64  `json:"eventCount"`
	StateDigest     string `json:"stateDigest"`
}
type FuturesV2BookSnapshot struct {
	Symbol          string                    `json:"symbol"`
	ThroughSequence int64                     `json:"throughSequence"`
	Watermark       FuturesV2BookWatermark    `json:"watermark"`
	Orders          []FuturesV2BookOrder      `json:"orders"`
	Lots            []FuturesV2BookLot        `json:"lots"`
	Receipts        []w.Receipt               `json:"receipts"`
	Restriction     *FuturesV2BookRestriction `json:"restriction,omitempty"`
}

type f2BookEvent struct {
	seq      int64
	command  w.Command
	receipt  w.Receipt
	recorded time.Time
}
type f2ReplayOrder struct {
	order FuturesV2BookOrder
	state string
}

func f2BookConflict(reason string) error { return fmt.Errorf("%w: %s", w.ErrConflict, reason) }

// LoadBookRecovery takes one read-only consistent snapshot. The caller must
// fence other writers during restore and verify ownership/lease before serving;
// a read snapshot does not grant singleton matching authority.
func (s *FuturesV2Store) LoadBookRecovery(ctx context.Context, symbol string) (FuturesV2BookSnapshot, error) {
	return s.loadBookRecovery(ctx, symbol, 100000)
}

func (s *FuturesV2Store) loadBookRecovery(ctx context.Context, symbol string, maxEvents int) (FuturesV2BookSnapshot, error) {
	return s.loadBookRecoveryMode(ctx, symbol, maxEvents, false)
}

func (s *FuturesV2Store) LoadRestrictedBookRecovery(ctx context.Context, symbol string) (FuturesV2BookSnapshot, error) {
	return s.loadBookRecoveryMode(ctx, symbol, 100000, true)
}

func (s *FuturesV2Store) loadBookRecoveryMode(ctx context.Context, symbol string, maxEvents int, restricted bool) (FuturesV2BookSnapshot, error) {
	var empty FuturesV2BookSnapshot
	if !f2ID.MatchString(symbol) || maxEvents < 1 || maxEvents > 100000 {
		return empty, w.ErrInvalid
	}
	tx, e := s.pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.RepeatableRead, AccessMode: pgx.ReadOnly})
	if e != nil {
		return empty, e
	}
	defer tx.Rollback(ctx)
	if e = f2CheckBookEvidenceMode(ctx, tx, symbol, restricted); e != nil {
		return empty, e
	}
	var restriction *FuturesV2BookRestriction
	if restricted {
		v, err := s.readBookRestriction(ctx, tx, symbol)
		if err != nil {
			return empty, err
		}
		restriction = &v
	}
	rows, e := tx.Query(ctx, `SELECT b.sequence,b.effect_id,b.command,r.receipt,r.request_hash,b.recorded_at FROM futures_v2_book_events b
 JOIN futures_v2_receipts r USING(effect_id) WHERE b.symbol=$1 ORDER BY b.sequence LIMIT $2`, symbol, maxEvents+1)
	if e != nil {
		return empty, e
	}
	var events []f2BookEvent
	for rows.Next() {
		var v f2BookEvent
		var id string
		var c, r, hash []byte
		if e = rows.Scan(&v.seq, &id, &c, &r, &hash, &v.recorded); e != nil {
			rows.Close()
			return empty, e
		}
		if json.Unmarshal(c, &v.command) != nil || json.Unmarshal(r, &v.receipt) != nil {
			rows.Close()
			return empty, f2BookConflict("invalid event payload")
		}
		encoded, _ := json.Marshal(v.command)
		sum := sha256.Sum256(encoded)
		if !bytes.Equal(sum[:], hash) || v.command.ValidateEnvelope() != nil || v.command.EffectID != id ||
			v.command.Symbol != symbol || v.receipt.EffectID != id || v.receipt.Symbol != symbol || v.receipt.Kind != v.command.Kind ||
			v.receipt.IncidentID != v.command.IncidentID || v.receipt.WindowID != v.command.WindowID || v.receipt.EvidenceID != v.command.EvidenceID || v.receipt.Status != "applied" || v.receipt.Replayed {
			rows.Close()
			return empty, f2BookConflict("receipt does not authenticate original effect")
		}
		if len(events) >= maxEvents {
			rows.Close()
			return empty, f2BookConflict("replay requires a verified checkpoint")
		}
		events = append(events, v)
	}
	rows.Close()
	if e = rows.Err(); e != nil {
		return empty, e
	}
	out := FuturesV2BookSnapshot{Symbol: symbol, Restriction: restriction, Orders: []FuturesV2BookOrder{}, Lots: []FuturesV2BookLot{}, Receipts: []w.Receipt{}}
	orders := map[string]f2ReplayOrder{}
	lots := map[string]FuturesV2BookLot{}
	for _, v := range events {
		c := v.command
		switch c.Kind {
		case "reserve":
			if _, seen := orders[c.OrderID]; seen || !s.allowed[c.UserID] || v.receipt.Version != 1 || (c.TimeInForce != "GTC" && c.TimeInForce != "IOC") {
				return empty, f2BookConflict("invalid original reserve")
			}
			orders[c.OrderID] = f2ReplayOrder{FuturesV2BookOrder{
				c.OrderID, c.UserID, c.Side, c.PolicyID, 1, c.QtyRaw, c.LimitPriceRaw, c.MaxPriceRaw, c.Leverage, c.RiskRaw, c.FeeRaw, c.OpeningRaw, v.seq, c.QtyRaw, c.TimeInForce, v.recorded.UTC(), v.recorded.UTC()}, "OPEN"}
		case "cancel":
			a, ok := orders[c.OrderID]
			if !ok || a.state != "OPEN" || a.order.UserID != c.UserID || a.order.Version != c.ExpectedVersion || v.receipt.Version != c.ExpectedVersion+1 {
				return empty, f2BookConflict("invalid cancel history")
			}
			a.order.Version++
			a.order.UpdatedAt = v.recorded.UTC()
			a.order.QuantityRaw = 0
			a.order.RiskRaw = 0
			a.order.FeeRaw = 0
			a.order.OpeningRaw = 0
			a.state = "CANCELED"
			orders[c.OrderID] = a
		case "execute":
			var m f2Match
			if e = f2Evidence(ctx, tx, c.EvidenceID, "matching", &m); e != nil {
				return empty, e
			}
			var owner string
			if e = tx.QueryRow(ctx, `SELECT effect_id FROM futures_v2_executions WHERE proof_id=$1 AND symbol=$2`, "execution:"+c.EvidenceID, symbol).Scan(&owner); e != nil {
				return empty, e
			}
			if owner != c.EffectID || m.Symbol != symbol || m.IncidentID != c.IncidentID || m.QtyRaw <= 0 || v.receipt.Version != max(m.BuyVersion, m.SellVersion)+1 {
				return empty, f2BookConflict("matching effect is not exclusively claimed")
			}
			for _, side := range []struct {
				order, lot, side string
				version          int64
				reduce           bool
				maker            bool
			}{
				{m.BuyOrderID, m.BuyLotID, "LONG", m.BuyVersion, m.BuyReduce, m.MakerSide == "BUY"},
				{m.SellOrderID, m.SellLotID, "SHORT", m.SellVersion, m.SellReduce, m.MakerSide == "SELL"},
			} {
				if side.reduce {
					a, ok := lots[side.lot]
					if !ok || a.Side == side.side || a.Version != side.version || a.QuantityRaw < m.QtyRaw {
						return empty, f2BookConflict("stale reduction history")
					}
					original := a.QuantityRaw
					risk, er := f2MulDiv(a.RiskRaw, m.QtyRaw, original, false)
					if er != nil {
						return empty, er
					}
					fee, er := f2MulDiv(a.FeeRaw, m.QtyRaw, original, false)
					if er != nil {
						return empty, er
					}
					entry, er := f2MulDiv(a.EntryNotionalRaw, m.QtyRaw, original, false)
					if er != nil {
						return empty, er
					}
					a.Version++
					a.QuantityRaw -= m.QtyRaw
					a.RiskRaw -= risk
					a.FeeRaw -= fee
					a.EntryNotionalRaw -= entry
					lots[side.lot] = a
				} else {
					a, ok := orders[side.order]
					if _, seen := lots[side.lot]; seen || !ok || a.state != "OPEN" || a.order.Side != side.side || a.order.Version != side.version || a.order.QuantityRaw < m.QtyRaw {
						return empty, f2BookConflict("invalid opening history")
					}
					p, er := f2LoadPolicy(ctx, tx, a.order.PolicyID)
					if er != nil {
						return empty, er
					}
					entry, er := f2MulDiv(m.QtyRaw, m.PriceRaw, f2NotionalDen, false)
					if er != nil {
						return empty, er
					}
					risk, er := f2MulDiv(entry, 1, a.order.Leverage, true)
					if er != nil {
						return empty, er
					}
					fee, er := f2MulDiv(entry, p.reserve, f2Rate, true)
					if er != nil {
						return empty, er
					}
					lots[side.lot] = FuturesV2BookLot{side.lot, a.order.UserID, side.side, a.order.PolicyID, 1, m.QtyRaw, entry, risk, fee}
					a.order.Version++
					a.order.UpdatedAt = v.recorded.UTC()
					a.order.QuantityRaw -= m.QtyRaw
					a.order.RiskRaw = 0
					a.order.FeeRaw = 0
					a.order.OpeningRaw = 0
					if a.order.QuantityRaw == 0 {
						a.state = "FILLED"
					} else {
						a.order.RiskRaw, a.order.FeeRaw, a.order.OpeningRaw, er = f2Bound(a.order.QuantityRaw, a.order.MaxPriceRaw, a.order.Leverage, p)
						if er != nil {
							return empty, er
						}
					}
					orders[side.order] = a
				}
			}
		case "recover", "release-unused", "recover-window": // Receipts remain available for durable incident replay.
		default:
			return empty, f2BookConflict("unknown event kind")
		}
		out.ThroughSequence = v.seq
		out.Receipts = append(out.Receipts, v.receipt)
	}
	if e = f2VerifyBookRows(ctx, tx, symbol, orders, lots, &out); e != nil {
		return empty, e
	}
	out.Watermark, e = f2ReadBookWatermark(ctx, tx, symbol)
	if e != nil {
		return empty, e
	}
	if out.Watermark.ThroughSequence != out.ThroughSequence || out.Watermark.EventCount != int64(len(events)) {
		return empty, f2BookConflict("watermark does not cover verified replay")
	}
	if e = tx.Commit(ctx); e != nil {
		return empty, e
	}
	return out, nil
}

func f2VerifyBookRows(ctx context.Context, tx pgx.Tx, symbol string, orders map[string]f2ReplayOrder, lots map[string]FuturesV2BookLot, out *FuturesV2BookSnapshot) error {
	rows, e := tx.Query(ctx, `SELECT order_id,user_id,side,policy_id,version,qty_raw,limit_price_raw,max_price_raw,leverage,risk_raw,fee_raw,opening_raw,state
    FROM futures_v2_orders WHERE symbol=$1`, symbol)
	if e != nil {
		return e
	}
	for rows.Next() {
		var a FuturesV2BookOrder
		var state string
		if e = rows.Scan(&a.OrderID, &a.UserID, &a.Side, &a.PolicyID, &a.Version, &a.QuantityRaw, &a.LimitPriceRaw, &a.MaxPriceRaw, &a.Leverage, &a.RiskRaw, &a.FeeRaw, &a.OpeningRaw, &state); e != nil {
			rows.Close()
			return e
		}
		v, ok := orders[a.OrderID]
		a.Priority = v.order.Priority
		a.OriginalQuantityRaw = v.order.OriginalQuantityRaw
		a.TimeInForce = v.order.TimeInForce
		a.CreatedAt = v.order.CreatedAt
		a.UpdatedAt = v.order.UpdatedAt
		if !ok || a != v.order || state != v.state {
			rows.Close()
			return f2BookConflict("owned order differs from replay")
		}
		delete(orders, a.OrderID)
		if state == "OPEN" {
			if a.TimeInForce != "GTC" {
				rows.Close()
				return f2BookConflict("unresolved IOC remainder; not a resting order")
			}
			out.Orders = append(out.Orders, a)
		}
	}
	rows.Close()
	if e = rows.Err(); e != nil {
		return e
	}
	if len(orders) != 0 {
		return f2BookConflict("missing owned order")
	}
	rows, e = tx.Query(ctx, `SELECT lot_id,user_id,side,policy_id,version,qty_raw,entry_notional_raw,risk_raw,fee_raw
 FROM futures_v2_lots WHERE symbol=$1 ORDER BY lot_id`, symbol)
	if e != nil {
		return e
	}
	for rows.Next() {
		var a FuturesV2BookLot
		if e = rows.Scan(&a.LotID, &a.UserID, &a.Side, &a.PolicyID, &a.Version, &a.QuantityRaw, &a.EntryNotionalRaw, &a.RiskRaw, &a.FeeRaw); e != nil {
			rows.Close()
			return e
		}
		if v, ok := lots[a.LotID]; !ok || a != v {
			rows.Close()
			return f2BookConflict("owned lot differs from replay")
		}
		delete(lots, a.LotID)
		if a.QuantityRaw > 0 {
			out.Lots = append(out.Lots, a)
		}
	}
	rows.Close()
	if e = rows.Err(); e != nil {
		return e
	}
	if len(lots) != 0 {
		return f2BookConflict("missing owned lot")
	}
	if e = f2CheckBookWallet(ctx, tx, symbol); e != nil {
		return e
	}
	// Physical database row order is irrelevant; priority is the commit ordinal.
	sort.Slice(out.Orders, func(i, j int) bool { return out.Orders[i].Priority < out.Orders[j].Priority })
	return nil
}

func f2CheckBookWallet(ctx context.Context, tx pgx.Tx, symbol string) error {
	// Validate actual standard wallet coverage, not a second balance.
	var short bool
	if e := tx.QueryRow(ctx, `WITH scope AS (
 SELECT user_id FROM futures_v2_orders WHERE symbol=$1 UNION SELECT user_id FROM futures_v2_lots WHERE symbol=$1
 UNION SELECT user_id FROM futures_v2_ordinary_clearing WHERE symbol=$1),
 buckets AS (
 SELECT user_id,(risk_raw::numeric+fee_raw+opening_raw) raw FROM futures_v2_orders
 UNION ALL SELECT user_id,(risk_raw::numeric+fee_raw) FROM futures_v2_lots
 UNION ALL SELECT user_id,remaining_raw::numeric FROM futures_v2_funding
 UNION ALL SELECT user_id,remaining_raw::numeric FROM futures_v2_window_funds
 UNION ALL SELECT user_id,remaining_raw::numeric+surplus_raw FROM futures_v2_ordinary_clearing),
 owned AS (SELECT user_id,sum(raw) raw FROM buckets GROUP BY user_id)
 SELECT EXISTS(SELECT 1 FROM scope s LEFT JOIN owned o USING(user_id)
 LEFT JOIN user_balances b ON b.user_id=s.user_id AND b.market_type='FUTURES'
 WHERE b.user_id IS NULL OR b."BI2XUSD_locked"<COALESCE(o.raw,0) OR b."BI2XUSD"<b."BI2XUSD_locked")
 OR EXISTS(SELECT 1 FROM futures_v2_ordinary_clearing p
  JOIN user_balances b ON b.user_id=p.user_id AND b.market_type='FUTURES'
  WHERE p.symbol=$1 AND (p.remaining_raw>p.initial_raw OR b."BI2XUSD_locked"<>p.remaining_raw::numeric+p.surplus_raw
    OR p.version<>1+(SELECT count(*) FROM futures_v2_ordinary_clearing_postings a WHERE a.symbol=p.symbol)
    OR p.remaining_raw<>p.initial_raw::numeric+COALESCE(
      (SELECT sum(a.delta_raw::numeric-a.surplus_delta_raw) FROM futures_v2_ordinary_clearing_postings a WHERE a.symbol=p.symbol),0)
    OR p.surplus_raw<>COALESCE(
      (SELECT sum(a.surplus_delta_raw::numeric) FROM futures_v2_ordinary_clearing_postings a WHERE a.symbol=p.symbol),0)))
 OR EXISTS(SELECT 1 FROM futures_v2_ordinary_clearing_postings j
  JOIN futures_v2_ordinary_clearing p USING(symbol)
  LEFT JOIN futures_v2_receipts r ON r.effect_id=j.effect_id
  WHERE j.symbol=$1 AND (
   r.receipt->>'status' IS DISTINCT FROM 'applied' OR r.receipt->>'kind' IS DISTINCT FROM 'execute'
   OR r.receipt->>'symbol' IS DISTINCT FROM $1
   OR 1<>(SELECT count(*) FROM futures_v2_cash_audit a WHERE a.effect_id=j.effect_id AND a.reason='ordinary-clearing-pnl'
    AND a.user_id=p.user_id AND a.source_ref=p.source_ref AND a.total_delta_raw=j.delta_raw AND a.locked_delta_raw=j.delta_raw)))`, symbol).Scan(&short); e != nil {
		return e
	}
	if short {
		return f2BookConflict("wallet does not back replayed custody")
	}
	return nil
}

// CheckBookRecoveryWatermark performs a final read-only fence without repeating
// matching replay or exposing order/account data. A successful check is about one
// database snapshot, not a lease: the caller must still hold exclusive matching
// authority and prevent evidence or state writers during the readiness handoff.
func (s *FuturesV2Store) CheckBookRecoveryWatermark(ctx context.Context, symbol string, expected FuturesV2BookWatermark) error {
	if !f2ID.MatchString(symbol) || expected.ThroughSequence < expected.EventCount || expected.EventCount < 0 ||
		expected.EventCount > 100000 || (expected.EventCount == 0 && expected.ThroughSequence != 0) || len(expected.StateDigest) != 64 {
		return w.ErrInvalid
	}
	tx, e := s.pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.RepeatableRead, AccessMode: pgx.ReadOnly})
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if e = f2CheckBookEvidence(ctx, tx, symbol); e != nil {
		return e
	}
	got, e := f2ReadBookWatermark(ctx, tx, symbol)
	if e != nil {
		return e
	}
	if got != expected {
		return f2BookConflict("recovery watermark changed")
	}
	if e = f2CheckBookWallet(ctx, tx, symbol); e != nil {
		return e
	}
	return tx.Commit(ctx)
}

func f2CheckBookEvidence(ctx context.Context, tx pgx.Tx, symbol string) error {
	return f2CheckBookEvidenceMode(ctx, tx, symbol, false)
}

func f2CheckBookEvidenceMode(ctx context.Context, tx pgx.Tx, symbol string, restricted bool) error {
	var intact, gap, pending, pendingIncident bool
	// These V2 tables provide append-only evidence. An absent/disabled trigger
	// invalidates recovery, even before a changed proof is observed. Database
	// superusers/owners able to rewrite schema remain outside this trust model.
	if e := tx.QueryRow(ctx, `SELECT count(*)=10 FROM (VALUES
 ('public.futures_v2_book_events','f2_book_immutable'),
 ('public.futures_v2_receipts','futures_v2_immutable'),
 ('public.futures_v2_executions','futures_v2_immutable'),
 ('public.futures_v2_evidence','futures_v2_immutable'),
 ('public.futures_v2_policies','futures_v2_immutable'),
 ('public.futures_v2_window_gap_origins','f2_window_immutable'),
 ('public.futures_v2_window_gap_scopes','f2_window_immutable'),
 ('public.futures_v2_window_gap_rejections','f2_window_immutable'),
 ('public.futures_v2_window_gap_abandoned','f2_window_immutable'),
 ('public.futures_v2_ordinary_clearing_postings','f2_ordinary_clearing_immutable')
 ) AS required(relation,name) JOIN pg_catalog.pg_trigger t
 ON t.tgrelid=to_regclass(required.relation) AND t.tgname=required.name
 WHERE t.tgenabled IN ('O','A') AND t.tgfoid=to_regprocedure('public.futures_v2_prevent_rewrite()')`).Scan(&intact); e != nil {
		return e
	}
	if !intact {
		return f2BookConflict("book recovery audit is absent or not immutable")
	}
	if e := tx.QueryRow(ctx, `SELECT
 EXISTS (SELECT 1 FROM futures_v2_receipts r LEFT JOIN futures_v2_book_events b USING(effect_id)
   WHERE (r.receipt->>'symbol'=$1 AND (b.effect_id IS NULL OR b.symbol<>$1))
      OR (b.symbol=$1 AND r.receipt->>'symbol' IS DISTINCT FROM $1)),
 EXISTS (SELECT 1 FROM futures_v2_evidence v LEFT JOIN futures_v2_executions x ON x.proof_id='execution:'||v.evidence_id AND x.symbol=$1
   LEFT JOIN futures_v2_book_events b ON b.effect_id=x.effect_id AND b.symbol=$1
      AND b.command->>'kind'='execute' AND b.command->>'evidenceId'=v.evidence_id
   WHERE v.kind='matching' AND (v.payload->>'symbol'=$1 OR COALESCE(v.payload->>'symbol','')='') AND b.effect_id IS NULL
     AND NOT (COALESCE(v.payload->>'mode','')='bankruptcy-gap' AND EXISTS(
       SELECT 1 FROM futures_v2_window_gap_abandoned a JOIN futures_v2_window_gap_rejections q USING(evidence_id)
        WHERE a.evidence_id=v.evidence_id AND q.symbol=$1 AND v.payload->>'symbol'=$1
          AND q.effect_id='v2-fill:'||v.evidence_id AND x.proof_id IS NULL)))
 OR EXISTS (SELECT 1 FROM futures_v2_executions x LEFT JOIN futures_v2_evidence v
      ON x.proof_id='execution:'||v.evidence_id AND v.kind='matching' AND v.payload->>'symbol'=$1
   LEFT JOIN futures_v2_book_events b ON b.effect_id=x.effect_id AND b.symbol=$1
      AND b.command->>'kind'='execute' AND b.command->>'evidenceId'=v.evidence_id
   WHERE x.symbol=$1 AND x.proof_id LIKE 'execution:%' AND b.effect_id IS NULL)
, EXISTS (SELECT 1 FROM futures_v2_incidents WHERE symbol=$1 AND state='PENDING')`, symbol).Scan(&gap, &pending, &pendingIncident); e != nil {
		return e
	}
	if gap || pending || (pendingIncident && !restricted) {
		return f2BookConflict("missing journal or unresolved matching proof / incident")
	}
	return nil
}

func f2ReadBookWatermark(ctx context.Context, tx pgx.Tx, symbol string) (FuturesV2BookWatermark, error) {
	var out FuturesV2BookWatermark
	var sized bool
	// Per-row fingerprints keep intermediate strings bounded. Include MVCC row
	// versions to detect an identical-value replacement of mutable ownership.
	// Include journal identities as well as MAX/count: MAX alone cannot catch
	// another transaction publishing a lower already-allocated sequence.
	e := tx.QueryRow(ctx, `WITH
 events AS (
 SELECT sequence, encode(sha256(convert_to(jsonb_build_array(sequence,effect_id)::text,'UTF8')),'hex') digest
 FROM futures_v2_book_events WHERE symbol=$1 ORDER BY sequence LIMIT 100001
 ), orders AS (
 SELECT order_id,encode(sha256(convert_to(jsonb_build_array(to_jsonb(o),xmin::text)::text,'UTF8')),'hex') digest
 FROM futures_v2_orders o WHERE symbol=$1 ORDER BY order_id COLLATE "C" LIMIT 100001
 ), lots AS (
 SELECT lot_id,encode(sha256(convert_to(jsonb_build_array(to_jsonb(l),xmin::text)::text,'UTF8')),'hex') digest
 FROM futures_v2_lots l WHERE symbol=$1 ORDER BY lot_id COLLATE "C" LIMIT 100001
 ), e AS (SELECT coalesce(max(sequence),0) highest,count(*) n,coalesce(string_agg(digest,'' ORDER BY sequence),'') hashes FROM events),
 o AS (SELECT count(*) n,coalesce(string_agg(digest,'' ORDER BY order_id COLLATE "C"),'') hashes FROM orders),
 l AS (SELECT count(*) n,coalesce(string_agg(digest,'' ORDER BY lot_id COLLATE "C"),'') hashes FROM lots),
 p AS (SELECT coalesce((SELECT to_jsonb(c)::text FROM futures_v2_ordinary_clearing c WHERE symbol=$1),'') data)
 SELECT e.highest,e.n,encode(sha256(convert_to(jsonb_build_array($1::text,e.hashes,o.hashes,l.hashes,p.data)::text,'UTF8')),'hex'),
 e.n<=100000 AND o.n<=100000 AND l.n<=100000 FROM e CROSS JOIN o CROSS JOIN l CROSS JOIN p`, symbol).Scan(&out.ThroughSequence, &out.EventCount, &out.StateDigest, &sized)
	if e != nil {
		return FuturesV2BookWatermark{}, e
	}
	if !sized {
		return FuturesV2BookWatermark{}, f2BookConflict("watermark requires a verified checkpoint")
	}
	return out, nil
}
