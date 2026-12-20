-- Explicit wallet-owner candidate after ordinary paired close. No startup
-- installation, roles, grants, live source approval, or release activation.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
DO $preflight$
BEGIN
 IF (SELECT count(*) FROM information_schema.columns WHERE table_schema='public'
      AND table_name='platform_treasury_balances' AND (column_name IN('asset','updated_at')
      OR (column_name='available_raw' AND numeric_scale=0 AND is_nullable='NO')))<>3
  THEN RAISE EXCEPTION 'canonical platform Treasury balance unavailable'; END IF;
 -- Do not replace an already approved settlement metadata catalog.
 IF to_regclass('bitdx_v2_authority.write_grants_v1') IS NOT NULL
  THEN RAISE EXCEPTION 'compose treasury grant projection into the existing catalog through separately reviewed DDL'; END IF;
END $preflight$;

CREATE TABLE bitdx_v2_authority.ordinary_treasury_release_grants_v1(
 release_ref text NOT NULL CHECK(release_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'),
 release_epoch bigint NOT NULL CHECK(release_epoch>0), symbol text NOT NULL,
 approval_ref text NOT NULL CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'),
 actor_ref text NOT NULL CHECK(actor_ref='admin'), currency text NOT NULL CHECK(currency='BI2XUSD'),
 source_reconciliation_ref text NOT NULL CHECK(source_reconciliation_ref<>''),
 source_reconciled_raw numeric(38,0) NOT NULL CHECK(source_reconciled_raw>0),
 custody_user_id text NOT NULL UNIQUE,custody_approval_ref text NOT NULL CHECK(custody_approval_ref<>''),
 custody_kind text NOT NULL CHECK(custody_kind='DEDICATED_SYSTEM'),
 maximum_raw bigint NOT NULL CHECK(maximum_raw>0 AND maximum_raw<=source_reconciled_raw),
 approved_at timestamptz NOT NULL, expires_at timestamptz NOT NULL CHECK(expires_at>approved_at),
 clearing_expires_at timestamptz NOT NULL CHECK(clearing_expires_at>approved_at),
 authority_verified boolean NOT NULL DEFAULT false,custody_verified boolean NOT NULL DEFAULT false,
 cash_reconciled boolean NOT NULL DEFAULT false,writer_fenced boolean NOT NULL DEFAULT false,
 recovery_verified boolean NOT NULL DEFAULT false,procedures_verified boolean NOT NULL DEFAULT false,
 active boolean NOT NULL DEFAULT false,
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_treasury_first_transfers_v1(
 request_id uuid PRIMARY KEY, tx_id xid8 NOT NULL UNIQUE, release_ref text NOT NULL, release_epoch bigint NOT NULL,
 symbol text NOT NULL UNIQUE, currency text NOT NULL CHECK(currency='BI2XUSD'), actor_ref text NOT NULL,
 custody_user_id text NOT NULL UNIQUE, approval_ref text NOT NULL, source_reconciliation_ref text NOT NULL,
 custody_approval_ref text NOT NULL, amount_raw bigint NOT NULL CHECK(amount_raw>0),
 treasury_before numeric(38,0) NOT NULL, treasury_after numeric(38,0) NOT NULL,
 destination_total_before numeric(38,0) NOT NULL CHECK(destination_total_before=0),
 destination_held_before numeric(38,0) NOT NULL CHECK(destination_held_before=0),
 destination_total_after numeric(38,0) NOT NULL CHECK(destination_total_after=amount_raw),
 destination_held_after numeric(38,0) NOT NULL CHECK(destination_held_after=amount_raw),
 CHECK(treasury_after>=0 AND treasury_before-treasury_after=amount_raw),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_treasury_release_grants_v1
);
CREATE TABLE bitdx_v2_authority.ordinary_treasury_credit_permits_v1(
 tx_id xid8 NOT NULL, user_id text NOT NULL, request_id uuid NOT NULL UNIQUE
   REFERENCES bitdx_v2_authority.ordinary_treasury_first_transfers_v1,
 amount_raw bigint NOT NULL CHECK(amount_raw>0), PRIMARY KEY(tx_id,user_id)
);

CREATE VIEW bitdx_v2_authority.ordinary_treasury_grants_v1 WITH (security_barrier=true) AS
SELECT DISTINCT 'ordinary-treasury'::text AS purpose,symbol,release_ref,release_epoch,
 1::integer AS contract_version,'standard-wallet-v2'::text AS ledger_mode,currency,
 CASE WHEN active THEN 'ACTIVE' ELSE 'OFF' END AS release_state,
 approved_at,least(expires_at,clearing_expires_at) AS expires_at,authority_verified,custody_verified,cash_reconciled,writer_fenced,recovery_verified,procedures_verified,
 approval_ref,maximum_raw,ARRAY[]::text[] AS approved_order_modes
FROM bitdx_v2_authority.ordinary_treasury_release_grants_v1;
CREATE VIEW bitdx_v2_authority.write_grants_v1 WITH (security_barrier=true) AS
SELECT DISTINCT * FROM bitdx_v2_authority.ordinary_treasury_grants_v1;
CREATE VIEW bitdx_v2_authority.ordinary_treasury_receipts_v1 WITH (security_barrier=true) AS
SELECT DISTINCT request_id,release_ref,release_epoch,actor_ref,symbol,approval_ref,currency,
 'first-ordinary-treasury-allocation'::text AS transfer_kind,amount_raw,
 -amount_raw AS source_total_delta_raw,0::bigint AS source_locked_delta_raw,
 amount_raw AS custody_total_delta_raw,amount_raw AS custody_locked_delta_raw,true AS sealed
FROM bitdx_v2_authority.ordinary_treasury_first_transfers_v1;

-- Add an exact transaction-scoped zero-to-funded custody update. Ordinary
-- hold/close permits remain unchanged; neither a client flag nor credit entry
-- permits a Treasury-sourced wallet increase by itself.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.guard_ordinary_hold_custody_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_cohort_v1
    WHERE (OLD.market_type='FUTURES' AND user_id=OLD.user_id)
       OR (TG_OP='UPDATE' AND NEW.market_type='FUTURES' AND user_id=NEW.user_id)) THEN
  IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
 END IF;
 IF TG_OP<>'UPDATE' OR OLD.market_type<>'FUTURES' OR NEW.market_type<>OLD.market_type OR NEW.user_id<>OLD.user_id THEN
  RAISE EXCEPTION 'custody protected by standard V2 wallet' USING ERRCODE='P8701';
 END IF;
 DELETE FROM bitdx_v2_authority.ordinary_hold_balance_permits_v1
 WHERE tx_id=pg_current_xact_id() AND user_id=OLD.user_id AND wallet_total=OLD."BI2XUSD"
   AND coalesce(wallet_total_after,wallet_total)=NEW."BI2XUSD"
   AND locked_before=OLD."BI2XUSD_locked" AND locked_after=NEW."BI2XUSD_locked";
 IF FOUND THEN RETURN NEW; END IF;
 DELETE FROM bitdx_v2_authority.ordinary_close_cash_permits_v1
 WHERE tx_id=pg_current_xact_id() AND user_id=OLD.user_id AND total_before=OLD."BI2XUSD"
   AND total_after=NEW."BI2XUSD" AND held_before=OLD."BI2XUSD_locked" AND held_after=NEW."BI2XUSD_locked";
 IF FOUND THEN RETURN NEW; END IF;
 DELETE FROM bitdx_v2_authority.ordinary_treasury_credit_permits_v1
 WHERE tx_id=pg_current_xact_id() AND user_id=OLD.user_id AND OLD."BI2XUSD"=0 AND OLD."BI2XUSD_locked"=0
   AND amount_raw=NEW."BI2XUSD" AND amount_raw=NEW."BI2XUSD_locked";
 IF NOT FOUND THEN RAISE EXCEPTION 'custody write not wallet authorized' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;

CREATE FUNCTION bitdx_v2_authority.verify_ordinary_treasury_first_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $audit$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_treasury_release_grants_v1
    WHERE release_ref=NEW.release_ref AND release_epoch=NEW.release_epoch AND symbol=NEW.symbol AND active
      AND actor_ref=NEW.actor_ref AND approval_ref=NEW.approval_ref AND custody_user_id=NEW.custody_user_id
      AND custody_approval_ref=NEW.custody_approval_ref AND source_reconciliation_ref=NEW.source_reconciliation_ref
      AND authority_verified AND custody_verified AND cash_reconciled AND writer_fenced AND recovery_verified AND procedures_verified
      AND maximum_raw>=NEW.amount_raw AND source_reconciled_raw>=NEW.treasury_before AND approved_at<=clock_timestamp() AND expires_at>clock_timestamp())
 OR NOT EXISTS(SELECT FROM public.platform_treasury_balances WHERE asset=NEW.currency AND available_raw=NEW.treasury_after)
 OR NOT EXISTS(SELECT FROM public.user_balances WHERE user_id=NEW.custody_user_id AND market_type='FUTURES'
       AND "BI2XUSD"=NEW.destination_total_after AND "BI2XUSD_locked"=NEW.destination_held_after)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE release_ref=NEW.release_ref
    AND release_epoch=NEW.release_epoch AND symbol=NEW.symbol AND custody_user_id=NEW.custody_user_id
    AND funded_raw=NEW.amount_raw AND principal_raw=NEW.amount_raw AND surplus_raw=0 AND version=1)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1 WHERE release_ref=NEW.release_ref
    AND release_epoch=NEW.release_epoch AND symbol=NEW.symbol AND asset=NEW.currency
    AND funding_receipt_ref='ordinary-treasury:'||NEW.request_id::text AND approval_ref=NEW.approval_ref
    AND funded_raw=NEW.amount_raw AND custody_user_id=NEW.custody_user_id AND active AND approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_treasury_credit_permits_v1 WHERE request_id=NEW.request_id) THEN
  RAISE EXCEPTION 'Treasury first allocation custody or authority failed reconciliation at COMMIT' USING ERRCODE='P8701';
 END IF;
 RETURN NULL;
END $audit$;
CREATE CONSTRAINT TRIGGER ordinary_treasury_first_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_treasury_first_transfers_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.verify_ordinary_treasury_first_commit_v1();
CREATE TRIGGER ordinary_treasury_first_transfers_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_treasury_first_transfers_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(rid uuid,actor text,book text,rel text,ep bigint,raw bigint)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $allocate$
DECLARE
 g bitdx_v2_authority.ordinary_treasury_release_grants_v1%ROWTYPE;
 prior bitdx_v2_authority.ordinary_treasury_first_transfers_v1%ROWTYPE;
 source_cash numeric; destination_cash numeric; destination_hold numeric;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR rid IS NULL
 OR rid::text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
 OR actor IS DISTINCT FROM 'admin' OR raw IS NULL OR raw<=0 THEN
  RAISE EXCEPTION 'invalid first Treasury allocation request' USING ERRCODE='P8701';
 END IF;
 -- The cleared contract can be staged/off. This bind does not turn a writer on.
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_leases_v1 WHERE release_ref=rel AND release_epoch=ep AND symbol=book FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'no approved staged contract' USING ERRCODE='P8701'; END IF;
 SELECT * INTO g FROM bitdx_v2_authority.ordinary_treasury_release_grants_v1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book AND actor_ref=actor AND currency='BI2XUSD'
  AND active AND authority_verified AND custody_verified AND cash_reconciled AND writer_fenced AND recovery_verified AND procedures_verified
  AND approved_at<=clock_timestamp() AND expires_at>clock_timestamp() AND clearing_expires_at>clock_timestamp() FOR UPDATE;
 IF NOT FOUND OR raw>g.maximum_raw THEN RAISE EXCEPTION 'Treasury custody, approval or allocation cap unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO prior FROM bitdx_v2_authority.ordinary_treasury_first_transfers_v1 WHERE request_id=rid;
 IF FOUND THEN
  IF prior.release_ref<>rel OR prior.release_epoch<>ep OR prior.symbol<>book OR prior.actor_ref<>actor OR prior.amount_raw<>raw
     OR prior.custody_user_id<>g.custody_user_id OR prior.approval_ref<>g.approval_ref THEN
   RAISE EXCEPTION 'first Treasury allocation replay conflict' USING ERRCODE='P8701';
  END IF;
  RETURN true;
 END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_treasury_first_transfers_v1 WHERE symbol=book)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol=book OR custody_user_id=g.custody_user_id)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_cohort_v1 WHERE user_id=g.custody_user_id) THEN
  RAISE EXCEPTION 'ordinary clearing first allocation or custody already exists' USING ERRCODE='P8701';
 END IF;
 SELECT available_raw INTO source_cash FROM public.platform_treasury_balances WHERE asset='BI2XUSD' FOR UPDATE;
 IF NOT FOUND OR source_cash<raw THEN
  RAISE EXCEPTION 'verified spendable BI2XUSD general Treasury is insufficient' USING ERRCODE='P8702';
 END IF;
 IF source_cash>g.source_reconciled_raw THEN
  RAISE EXCEPTION 'Treasury balance has cash outside the independently reconciled source snapshot' USING ERRCODE='P8701'; END IF;
 SELECT "BI2XUSD","BI2XUSD_locked" INTO destination_cash,destination_hold FROM public.user_balances
  WHERE user_id=g.custody_user_id AND market_type='FUTURES' FOR UPDATE;
 IF NOT FOUND OR destination_cash<>0 OR destination_hold<>0 THEN
  RAISE EXCEPTION 'require exclusive, independently approved empty same-contract custody wallet' USING ERRCODE='P8701';
 END IF;
 INSERT INTO bitdx_v2_authority.ordinary_treasury_first_transfers_v1 VALUES(rid,pg_current_xact_id(),rel,ep,book,g.currency,actor,
  g.custody_user_id,g.approval_ref,g.source_reconciliation_ref,g.custody_approval_ref,raw,source_cash,source_cash-raw,
  destination_cash,destination_hold,raw,raw);
 UPDATE public.platform_treasury_balances SET available_raw=source_cash-raw,updated_at=clock_timestamp()
  WHERE asset=g.currency AND available_raw=source_cash;
 IF NOT FOUND THEN RAISE EXCEPTION 'Treasury available cash changed' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_hold_cohort_v1(user_id,release_ref,release_epoch,cutover_proof,custody_kind)
  VALUES(g.custody_user_id,rel,ep,g.custody_approval_ref,'ORDINARY_CLEARING');
 INSERT INTO bitdx_v2_authority.ordinary_treasury_credit_permits_v1 VALUES(pg_current_xact_id(),g.custody_user_id,rid,raw);
 UPDATE public.user_balances SET "BI2XUSD"=raw,"BI2XUSD_locked"=raw,updated_at=clock_timestamp()
  WHERE user_id=g.custody_user_id AND market_type='FUTURES' AND "BI2XUSD"=0 AND "BI2XUSD_locked"=0;
 IF NOT FOUND THEN RAISE EXCEPTION 'ordinary clearing target changed' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_close_allocation_proofs_v1 VALUES(rel,ep,book,g.custody_user_id,g.currency,raw,g.maximum_raw,
  'ordinary-treasury:'||rid::text,g.approval_ref,g.clearing_expires_at,true);
 INSERT INTO bitdx_v2_authority.ordinary_close_pools_v1 VALUES(rel,ep,book,g.custody_user_id,raw,raw,0,1);
 RETURN true;
END $allocate$;
REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_treasury_release_grants_v1,bitdx_v2_authority.ordinary_treasury_first_transfers_v1,
 bitdx_v2_authority.ordinary_treasury_credit_permits_v1,bitdx_v2_authority.ordinary_treasury_grants_v1,
 bitdx_v2_authority.write_grants_v1,bitdx_v2_authority.ordinary_treasury_receipts_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.verify_ordinary_treasury_first_commit_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint) FROM PUBLIC;
COMMIT;
