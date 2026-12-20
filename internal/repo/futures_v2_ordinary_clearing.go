//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"errors"
	"math"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

const f2OrdinaryClearingDDL = `
CREATE TABLE IF NOT EXISTS public.futures_v2_ordinary_clearing (
 symbol text PRIMARY KEY,
 user_id text NOT NULL UNIQUE REFERENCES public.users(id),
 source_ref text NOT NULL UNIQUE,
 initial_raw bigint NOT NULL CHECK(initial_raw>0),
 remaining_raw bigint NOT NULL CHECK(remaining_raw>=0),
 accept_surplus boolean NOT NULL,
 version bigint NOT NULL CHECK(version>=1)
);
CREATE TABLE IF NOT EXISTS public.futures_v2_ordinary_clearing_postings (
 effect_id text PRIMARY KEY REFERENCES public.futures_v2_receipts(effect_id) DEFERRABLE INITIALLY DEFERRED,
 symbol text NOT NULL REFERENCES public.futures_v2_ordinary_clearing(symbol),
 version bigint NOT NULL CHECK(version>=2),
 delta_raw bigint NOT NULL CHECK(delta_raw<>0),
 UNIQUE(symbol,version)
);
CREATE OR REPLACE FUNCTION public.f2_ordinary_clearing_progress() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'ordinary clearing source cannot be deleted' USING ERRCODE='23514'; END IF;
 IF TG_OP='INSERT' THEN
  IF NEW.version<>1 OR NEW.remaining_raw<>NEW.initial_raw THEN
   RAISE EXCEPTION 'invalid initial clearing source' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
 END IF;
 IF ROW(NEW.symbol,NEW.user_id,NEW.source_ref,NEW.initial_raw,NEW.accept_surplus)
   IS DISTINCT FROM ROW(OLD.symbol,OLD.user_id,OLD.source_ref,OLD.initial_raw,OLD.accept_surplus)
   OR NEW.version<>OLD.version+1 OR NOT EXISTS (
    SELECT 1 FROM public.futures_v2_ordinary_clearing_postings WHERE symbol=NEW.symbol AND version=NEW.version
      AND delta_raw::numeric=NEW.remaining_raw::numeric-OLD.remaining_raw::numeric)
 THEN RAISE EXCEPTION 'invalid clearing source transition' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $f$;
CREATE OR REPLACE FUNCTION public.f2_ordinary_clearing_reference_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
BEGIN
 IF NEW.kind IN ('funding','window-funding') THEN
  PERFORM pg_advisory_xact_lock(4518702111102);
  IF EXISTS(SELECT 1 FROM public.futures_v2_ordinary_clearing WHERE source_ref=NEW.payload->>'sourceRef') THEN
   RAISE EXCEPTION 'ordinary clearing funding reference and recovery funding cannot overlap' USING ERRCODE='23514';
  END IF;
 END IF;
 RETURN NEW;
END $f$;
DO $body$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='public.futures_v2_ordinary_clearing'::regclass
   AND conname='f2_ordinary_clearing_prefund_ceiling') THEN
  ALTER TABLE public.futures_v2_ordinary_clearing ADD CONSTRAINT f2_ordinary_clearing_prefund_ceiling
   CHECK(remaining_raw<=initial_raw) NOT VALID;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.futures_v2_evidence'::regclass AND tgname='f2_ordinary_clearing_reference') THEN
  CREATE TRIGGER f2_ordinary_clearing_reference BEFORE INSERT ON public.futures_v2_evidence
  FOR EACH ROW EXECUTE FUNCTION public.f2_ordinary_clearing_reference_guard();
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.futures_v2_ordinary_clearing'::regclass AND tgname='f2_ordinary_clearing_progress') THEN
  CREATE TRIGGER f2_ordinary_clearing_progress BEFORE INSERT OR UPDATE OR DELETE ON public.futures_v2_ordinary_clearing
  FOR EACH ROW EXECUTE FUNCTION public.f2_ordinary_clearing_progress();
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.futures_v2_ordinary_clearing'::regclass AND tgname='f2_ordinary_clearing_custody') THEN
  CREATE CONSTRAINT TRIGGER f2_ordinary_clearing_custody AFTER INSERT OR UPDATE OR DELETE ON public.futures_v2_ordinary_clearing
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.futures_v2_check_custody_trigger();
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.futures_v2_ordinary_clearing_postings'::regclass AND tgname='f2_ordinary_clearing_immutable') THEN
  CREATE TRIGGER f2_ordinary_clearing_immutable BEFORE UPDATE OR DELETE ON public.futures_v2_ordinary_clearing_postings
  FOR EACH ROW EXECUTE FUNCTION public.futures_v2_prevent_rewrite();
 END IF;
END $body$;
`

// AllocateOrdinaryClearing is a trusted, isolated-only, one-shot allocation.
// Standard startup never calls it. It marks a real independently funded cash
// hold on a distinct synthetic account, and never credits or borrows money.
func (s *FuturesV2Store) AllocateOrdinaryClearing(ctx context.Context, symbol, owner, reference string, amountRaw int64, acceptSurplus bool) error {
	if !f2ID.MatchString(symbol) || !f2ID.MatchString(owner) || !f2ID.MatchString(reference) ||
		amountRaw <= 0 || !s.allowed[owner] {
		return w.ErrInvalid
	}
	return s.windowTx(ctx, func(tx pgx.Tx) error {
		if e := f2OrdinaryCheckLegacyOwner(ctx, tx, owner); e != nil {
			return e
		}
		var mixed bool
		if e := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM futures_v2_orders WHERE user_id=$1 AND state='OPEN')
		 OR EXISTS(SELECT 1 FROM futures_v2_lots WHERE user_id=$1 AND qty_raw>0)
		 OR EXISTS(SELECT 1 FROM futures_v2_incidents WHERE state='PENDING' AND (debtor_user_id=$1 OR beneficiary_user_id=$1))
		 OR EXISTS(SELECT 1 FROM futures_v2_funding WHERE user_id=$1 AND remaining_raw>0)
		 OR EXISTS(SELECT 1 FROM futures_v2_window_funds WHERE user_id=$1 AND remaining_raw>0)
		 OR EXISTS(SELECT 1 FROM futures_v2_evidence WHERE kind IN ('funding','window-funding') AND payload->>'sourceRef'=$2)
		 OR EXISTS(SELECT 1 FROM futures_v2_ordinary_clearing WHERE user_id=$1 OR source_ref=$2 OR symbol=$3)`, owner, reference, symbol).Scan(&mixed); e != nil {
			return e
		}
		if mixed {
			return w.ErrConflict
		}
		ready, e := tx.Exec(ctx, `UPDATE user_balances SET "BI2XUSD_locked"=$2::bigint,updated_at=now()
		 WHERE market_type='FUTURES' AND user_id=$1 AND "BI2XUSD_locked"=0 AND "BI2XUSD">=$2::bigint`, owner, amountRaw)
		if e != nil {
			return e
		}
		if ready.RowsAffected() != 1 {
			return w.ErrUnfunded
		}
		_, e = tx.Exec(ctx, `INSERT INTO futures_v2_ordinary_clearing(symbol,user_id,source_ref,initial_raw,remaining_raw,accept_surplus,version)
		 VALUES($1,$2,$3,$4,$4,$5,1)`, symbol, owner, reference, amountRaw, acceptSurplus)
		return e
	})
}

// In the wallet-only synthetic lab legacy state tables are entirely absent.
// If a rehearsal installs them, require a complete schema and empty legacy
// ownership for this account under read locks; a partial schema is unknown.
func f2OrdinaryCheckLegacyOwner(ctx context.Context, tx pgx.Tx, owner string) error {
	var present int
	if e := tx.QueryRow(ctx, `SELECT count(*) FROM unnest(ARRAY['public.engine_state_orders','public.engine_state_positions',
	'public.engine_state_reservations','public.settlement_journal','public.client_order_reservations','public.attachment_outbox']) v(t)
	WHERE to_regclass(v.t) IS NOT NULL`).Scan(&present); e != nil {
		return e
	}
	if present == 0 {
		return nil
	}
	if present != 6 {
		return w.ErrConflict
	}
	if _, e := tx.Exec(ctx, `LOCK TABLE public.attachment_outbox, public.client_order_reservations, public.engine_state_orders,
	public.engine_state_positions,public.engine_state_reservations,public.settlement_journal IN SHARE MODE NOWAIT`); e != nil {
		return e
	}
	reason, e := legacyReleaseBlock(ctx, tx, owner)
	if e != nil {
		return e
	}
	if reason != "" {
		return w.ErrConflict
	}
	return nil
}

func f2DedicatedClearingOwner(ctx context.Context, q f2WindowReader, owner string) (dedicated bool, e error) {
	e = q.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM futures_v2_ordinary_clearing WHERE user_id=$1)", owner).Scan(&dedicated)
	return
}

// applyOrdinaryClearing changes the dedicated pool and the standard-wallet
// hold by the exact opposite of the realized PnL sum. It does not include fees,
// unrealized balances, reserve availability, or amounts supplied by callers.
func (s *FuturesV2Store) applyOrdinaryClearing(ctx context.Context, tx pgx.Tx, c w.Command, buy, sell *f2ExecutionLeg) error {
	if (sell.pnl > 0 && buy.pnl > math.MaxInt64-sell.pnl) || (sell.pnl < 0 && buy.pnl < math.MinInt64-sell.pnl) {
		return w.ErrInvalid
	}
	net := buy.pnl + sell.pnl
	if net == 0 {
		return nil
	}
	if net == math.MinInt64 {
		return w.ErrInvalid
	}
	var owner, source string
	var held, ver, initial int64
	var acceptSurplus bool
	e := tx.QueryRow(ctx, `SELECT user_id,source_ref,remaining_raw,version,accept_surplus,initial_raw FROM futures_v2_ordinary_clearing
	  WHERE symbol=$1 FOR UPDATE`, c.Symbol).Scan(&owner, &source, &held, &ver, &acceptSurplus, &initial)
	if errors.Is(e, pgx.ErrNoRows) {
		return w.ErrUnfunded
	}
	if e != nil {
		return e
	}
	if owner == buy.owner || owner == sell.owner || !s.allowed[owner] || ver < 1 || ver == math.MaxInt64 || initial <= 0 || held < 0 || held > initial {
		return w.ErrConflict
	}
	if net > held {
		return w.ErrUnfunded
	}
	// Repay only proven outstanding principal.  This transaction balances
	// by moving the entire realized surplus; a proportional sweep, uncapped
	// collection or silent burn would misstate custody.  Until a distinct
	// surplus destination or net settlement is authorized, reject an excess
	// as one atomic settlement rather than consuming even the eligible part.
	if net < 0 && (!acceptSurplus || -net > initial-held) {
		return w.ErrUnfunded
	}
	var physical bool
	if e = tx.QueryRow(ctx, `SELECT "BI2XUSD_locked"=$2::bigint AND "BI2XUSD">="BI2XUSD_locked" FROM user_balances
	  WHERE user_id=$1 AND market_type='FUTURES' FOR UPDATE`, owner, held).Scan(&physical); e != nil {
		return e
	}
	if !physical {
		return w.ErrUnfunded
	}
	if e = s.wallet(ctx, tx, owner, -net, -net, "ordinary-clearing-pnl", source); e != nil {
		return e
	}
	if _, e = tx.Exec(ctx, `INSERT INTO futures_v2_ordinary_clearing_postings(effect_id,symbol,version,delta_raw) VALUES($1,$2,$3,$4)`,
		c.EffectID, c.Symbol, ver+1, -net); e != nil {
		return e
	}
	_, e = tx.Exec(ctx, "UPDATE futures_v2_ordinary_clearing SET remaining_raw=$2,version=$3 WHERE symbol=$1", c.Symbol, held-net, ver+1)
	return e
}
