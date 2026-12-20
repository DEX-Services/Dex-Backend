//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// InstallFuturesV2LabSchema is deliberately not an ordinary migration.
// The source of money remains public.user_balances. The tables below identify
// owners of subsets of its existing BI2XUSD_locked funds; they are not wallets.
func InstallFuturesV2LabSchema(ctx context.Context, pool *pgxpool.Pool) error {
	if err := ValidateFuturesV2LabPool(ctx, pool); err != nil {
		return err
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if _, err = tx.Exec(ctx, `SELECT pg_advisory_xact_lock(741298153021)`); err != nil {
		return err
	}
	var n int
	err = tx.QueryRow(ctx, `SELECT count(*) FROM information_schema.columns
  WHERE table_schema='public' AND table_name='user_balances' AND (
   column_name IN ('user_id','market_type') OR
   (column_name IN ('BI2XUSD','BI2XUSD_locked') AND data_type='numeric' AND numeric_scale=0)
  )`).Scan(&n)
	if err != nil {
		return err
	}
	if n != 4 {
		return errors.New("install the actual standard wallet schema in the disposable fixture first")
	}
	if _, err = tx.Exec(ctx, futuresV2LabDDL, pgx.QueryExecModeSimpleProtocol); err != nil {
		return fmt.Errorf("install disposable wallet V2 metadata: %w", err)
	}
	if _, err = tx.Exec(ctx, futuresV2WindowDDL, pgx.QueryExecModeSimpleProtocol); err != nil {
		return fmt.Errorf("install disposable wallet window schema: %w", err)
	}
	if _, err = tx.Exec(ctx, f2OrdinaryClearingDDL, pgx.QueryExecModeSimpleProtocol); err != nil {
		return fmt.Errorf("install isolated ordinary clearing: %w", err)
	}
	if _, err = tx.Exec(ctx, f2OrdinaryTreasuryAllocationDDL, pgx.QueryExecModeSimpleProtocol); err != nil {
		return fmt.Errorf("install isolated Treasury allocation audit: %w", err)
	}
	if _, err = tx.Exec(ctx, f2WriterLeaseDDL, pgx.QueryExecModeSimpleProtocol); err != nil {
		return fmt.Errorf("install isolated matcher writer lease: %w", err)
	}
	if _, err = tx.Exec(ctx, f2WriterPublicationDDL, pgx.QueryExecModeSimpleProtocol); err != nil {
		return fmt.Errorf("install isolated matcher publication outbox: %w", err)
	}
	return tx.Commit(ctx)
}

const futuresV2LabDDL = `
CREATE TABLE IF NOT EXISTS public.futures_v2_policies (
 policy_id TEXT PRIMARY KEY CHECK (policy_id <> ''),
 open_maker_rate BIGINT NOT NULL CHECK (open_maker_rate BETWEEN 0 AND 100000000),
 open_taker_rate BIGINT NOT NULL CHECK (open_taker_rate BETWEEN 0 AND 100000000),
 bankruptcy_rate BIGINT NOT NULL CHECK (bankruptcy_rate BETWEEN 0 AND 100000000),
 reserve_rate BIGINT NOT NULL CHECK (reserve_rate BETWEEN bankruptcy_rate AND 100000000),
 profit_cap_rate BIGINT NOT NULL CHECK (profit_cap_rate BETWEEN 0 AND 100000000),
 profit_enabled BOOL NOT NULL,
 maintenance_rate BIGINT NOT NULL CHECK (maintenance_rate>0 AND maintenance_rate<100000000),
 symbol TEXT NOT NULL CHECK (symbol<>''),
 max_leverage BIGINT NOT NULL CHECK (max_leverage BETWEEN 1 AND 100000),
 account_id TEXT REFERENCES public.users(id)
);
CREATE TABLE IF NOT EXISTS public.futures_v2_lots (
 lot_id TEXT PRIMARY KEY CHECK (lot_id <> ''),
 user_id TEXT NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
 symbol TEXT NOT NULL CHECK (symbol <> ''),
 side TEXT NOT NULL CHECK (side <> ''),
 version BIGINT NOT NULL CHECK (version>0),
 risk_raw BIGINT NOT NULL CHECK (risk_raw>=0),
 fee_raw BIGINT NOT NULL CHECK (fee_raw>=0),
 qty_raw BIGINT NOT NULL CHECK (qty_raw>=0),
 entry_notional_raw BIGINT NOT NULL CHECK (entry_notional_raw>=0),
 policy_id TEXT NOT NULL REFERENCES public.futures_v2_policies(policy_id)
);
CREATE INDEX IF NOT EXISTS futures_v2_lots_by_user ON public.futures_v2_lots(user_id);

CREATE TABLE IF NOT EXISTS public.futures_v2_orders (
 order_id TEXT PRIMARY KEY CHECK (order_id <> ''),
 user_id TEXT NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
 symbol TEXT NOT NULL CHECK (symbol <> ''),
 side TEXT NOT NULL CHECK (side <> ''),
 version BIGINT NOT NULL CHECK (version>0),
 risk_raw BIGINT NOT NULL CHECK (risk_raw>=0),
 fee_raw BIGINT NOT NULL CHECK (fee_raw>=0),
 opening_raw BIGINT NOT NULL CHECK (opening_raw>=0),
 qty_raw BIGINT NOT NULL CHECK (qty_raw>=0),
 limit_price_raw BIGINT NOT NULL CHECK (limit_price_raw>0),
 max_price_raw BIGINT NOT NULL CHECK (max_price_raw>=limit_price_raw),
 leverage BIGINT NOT NULL CHECK (leverage>0),
 policy_id TEXT NOT NULL REFERENCES public.futures_v2_policies(policy_id),
 state TEXT NOT NULL CHECK (state <> '')
);
CREATE INDEX IF NOT EXISTS futures_v2_orders_by_user ON public.futures_v2_orders(user_id);

CREATE TABLE IF NOT EXISTS public.futures_v2_incidents (
 incident_id TEXT PRIMARY KEY CHECK (incident_id <> ''),
 symbol TEXT NOT NULL CHECK (symbol <> ''),
 debtor_user_id TEXT NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
 beneficiary_user_id TEXT NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
 loss_raw BIGINT NOT NULL CHECK (loss_raw>0),
 cap_rate_raw BIGINT NOT NULL CHECK (cap_rate_raw BETWEEN 0 AND 100000000),
 cap_enabled BOOLEAN NOT NULL,
 policy_id TEXT NOT NULL REFERENCES public.futures_v2_policies(policy_id),
 state TEXT NOT NULL CHECK (state IN ('PENDING','APPLIED')),
 version BIGINT NOT NULL CHECK (version>0)
);
CREATE TABLE IF NOT EXISTS public.futures_v2_funding (
 source_id TEXT PRIMARY KEY CHECK (source_id <> ''),
 incident_id TEXT NOT NULL REFERENCES public.futures_v2_incidents(incident_id) ON DELETE RESTRICT,
 user_id TEXT NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
 kind TEXT NOT NULL CHECK (kind IN ('profit','treasury')),
 remaining_raw BIGINT NOT NULL CHECK (remaining_raw>=0),
 version BIGINT NOT NULL CHECK (version>0),
 rank BIGINT NOT NULL CHECK (rank>=0)
);
CREATE INDEX IF NOT EXISTS futures_v2_funding_by_user ON public.futures_v2_funding(user_id);
CREATE INDEX IF NOT EXISTS futures_v2_funding_by_incident ON public.futures_v2_funding(incident_id,rank,source_id);

CREATE TABLE IF NOT EXISTS public.futures_v2_receipts (
 effect_id TEXT PRIMARY KEY CHECK (effect_id <> ''),
 request_hash BYTEA NOT NULL CHECK (octet_length(request_hash)=32),
 receipt JSONB NOT NULL CHECK (jsonb_typeof(receipt)='object')
);
CREATE TABLE IF NOT EXISTS public.futures_v2_cash_audit (
 effect_id TEXT NOT NULL REFERENCES public.futures_v2_receipts(effect_id) DEFERRABLE INITIALLY DEFERRED,
 sequence INTEGER NOT NULL CHECK (sequence>=0),
 user_id TEXT NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
 total_delta_raw BIGINT NOT NULL,
 locked_delta_raw BIGINT NOT NULL,
 reason TEXT NOT NULL CHECK (btrim(reason)<>''),
 source_ref TEXT NOT NULL,
 PRIMARY KEY (effect_id,sequence)
);
CREATE INDEX IF NOT EXISTS futures_v2_cash_audit_by_user ON public.futures_v2_cash_audit(user_id,effect_id);
CREATE TABLE IF NOT EXISTS public.futures_v2_executions (
 proof_id TEXT PRIMARY KEY CHECK (proof_id <> ''),
 effect_id TEXT NOT NULL REFERENCES public.futures_v2_receipts(effect_id) DEFERRABLE INITIALLY DEFERRED,
 symbol TEXT NOT NULL CHECK (symbol <> '')
);
CREATE TABLE IF NOT EXISTS public.futures_v2_evidence (
 evidence_id TEXT PRIMARY KEY CHECK (evidence_id <> ''),
 kind TEXT NOT NULL CHECK (kind <> ''),
 payload JSONB NOT NULL CHECK (jsonb_typeof(payload)='object'),
 CHECK (kind<>'funding' OR COALESCE(jsonb_typeof(payload->'sourceRef')='string' AND btrim(payload->>'sourceRef')<>'' AND btrim(payload->>'sourceRef')=payload->>'sourceRef',false)),
 CHECK (kind<>'historical-deficit' OR COALESCE(jsonb_typeof(payload->'executedFillId')='string' AND btrim(payload->>'executedFillId')<>'' AND btrim(payload->>'executedFillId')=payload->>'executedFillId',false))
);
CREATE UNIQUE INDEX IF NOT EXISTS futures_v2_evidence_funding_origin
 ON public.futures_v2_evidence ((payload->>'sourceRef')) WHERE kind='funding';
CREATE UNIQUE INDEX IF NOT EXISTS futures_v2_evidence_historical_origin
 ON public.futures_v2_evidence ((payload->>'executedFillId')) WHERE kind='historical-deficit';

CREATE OR REPLACE FUNCTION public.futures_v2_prevent_rewrite() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
BEGIN
 RAISE EXCEPTION 'Futures V2 proof, receipt, or policy is immutable' USING ERRCODE='23514';
END $f$;
DO $triggers$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['futures_v2_policies','futures_v2_receipts','futures_v2_executions','futures_v2_evidence','futures_v2_cash_audit'] LOOP
   IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid=to_regclass('public.'||t) AND tgname='futures_v2_immutable') THEN
     EXECUTE format('CREATE TRIGGER futures_v2_immutable BEFORE UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.futures_v2_prevent_rewrite()',t);
   END IF;
 END LOOP;
END $triggers$;

CREATE OR REPLACE FUNCTION public.futures_v2_incident_progress() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
BEGIN
 IF TG_OP='DELETE' THEN
   RAISE EXCEPTION 'Futures V2 incident records cannot be deleted' USING ERRCODE='23514';
 END IF;
 IF OLD.state<>'PENDING' OR NEW.state<>'APPLIED' OR NEW.version<>OLD.version+1 OR
    (NEW.incident_id,NEW.symbol,NEW.debtor_user_id,NEW.beneficiary_user_id,NEW.loss_raw,NEW.cap_rate_raw,NEW.cap_enabled,NEW.policy_id)
       IS DISTINCT FROM
    (OLD.incident_id,OLD.symbol,OLD.debtor_user_id,OLD.beneficiary_user_id,OLD.loss_raw,OLD.cap_rate_raw,OLD.cap_enabled,OLD.policy_id) THEN
   RAISE EXCEPTION 'Futures V2 incident snapshot/transition cannot be rewritten' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $f$;

CREATE OR REPLACE FUNCTION public.futures_v2_funding_progress() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
BEGIN
 IF TG_OP='DELETE' THEN
   RAISE EXCEPTION 'Futures V2 funding claims cannot be deleted' USING ERRCODE='23514';
 END IF;
 IF NEW.remaining_raw>=OLD.remaining_raw OR NEW.version<>OLD.version+1 OR
    (NEW.source_id,NEW.incident_id,NEW.user_id,NEW.kind,NEW.rank)
      IS DISTINCT FROM (OLD.source_id,OLD.incident_id,OLD.user_id,OLD.kind,OLD.rank) THEN
   RAISE EXCEPTION 'Futures V2 funding proof ownership cannot be rewritten or replenished' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $f$;
DO $triggers$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid='public.futures_v2_incidents'::regclass AND tgname='futures_v2_progress') THEN
   CREATE TRIGGER futures_v2_progress BEFORE UPDATE OR DELETE ON public.futures_v2_incidents FOR EACH ROW EXECUTE FUNCTION public.futures_v2_incident_progress();
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid='public.futures_v2_funding'::regclass AND tgname='futures_v2_progress') THEN
   CREATE TRIGGER futures_v2_progress BEFORE UPDATE OR DELETE ON public.futures_v2_funding FOR EACH ROW EXECUTE FUNCTION public.futures_v2_funding_progress();
 END IF;
END $triggers$;

CREATE OR REPLACE FUNCTION public.futures_v2_check_owned_custody(uid text) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
DECLARE held numeric; total numeric; locked numeric;
BEGIN
 SELECT COALESCE((SELECT sum(risk_raw::numeric+fee_raw::numeric) FROM public.futures_v2_lots WHERE user_id=uid),0)
      + COALESCE((SELECT sum(risk_raw::numeric+fee_raw::numeric+opening_raw::numeric) FROM public.futures_v2_orders WHERE user_id=uid),0)
      + COALESCE((SELECT sum(remaining_raw) FROM public.futures_v2_funding WHERE user_id=uid),0)
      + COALESCE((SELECT sum(remaining_raw) FROM public.futures_v2_window_funds WHERE user_id=uid),0)
      + COALESCE((SELECT sum(remaining_raw::numeric+surplus_raw) FROM public.futures_v2_ordinary_clearing WHERE user_id=uid),0)
   INTO held;
 IF held=0 THEN RETURN; END IF; -- wallets with no V2 custody retain V1 behavior
 SELECT "BI2XUSD","BI2XUSD_locked" INTO total,locked
 FROM public.user_balances WHERE user_id=uid AND market_type='FUTURES';
 IF NOT FOUND OR held>locked OR locked>total THEN
   RAISE EXCEPTION 'Futures V2 owned funds are not backed by the standard wallet lock' USING ERRCODE='23514';
 END IF;
END $f$;

CREATE OR REPLACE FUNCTION public.futures_v2_check_custody_trigger() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
BEGIN
 IF TG_OP <> 'DELETE' THEN PERFORM public.futures_v2_check_owned_custody(NEW.user_id); END IF;
 IF TG_OP = 'DELETE' THEN PERFORM public.futures_v2_check_owned_custody(OLD.user_id);
 ELSIF TG_OP = 'UPDATE' AND OLD.user_id IS DISTINCT FROM NEW.user_id THEN
   PERFORM public.futures_v2_check_owned_custody(OLD.user_id);
 END IF;
 RETURN NULL;
END $f$;
DO $triggers$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['user_balances','futures_v2_lots','futures_v2_orders','futures_v2_funding'] LOOP
   IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid=to_regclass('public.'||t) AND tgname='futures_v2_custody') THEN
     EXECUTE format('CREATE CONSTRAINT TRIGGER futures_v2_custody AFTER INSERT OR UPDATE OR DELETE ON public.%I DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.futures_v2_check_custody_trigger()',t);
   END IF;
 END LOOP;
END $triggers$;
`
