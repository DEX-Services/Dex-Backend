-- Optional wallet-owner candidate, after the opening-fee migration. Do not
-- install at startup or grant caller execution. Full lot against full lot,
-- ordinary voluntary close with independently certified zero closing charges.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

ALTER TABLE bitdx_v2_authority.ordinary_hold_cohort_v1 ADD COLUMN custody_kind text NOT NULL DEFAULT 'TRADER'
 CHECK(custody_kind IN('TRADER','ORDINARY_CLEARING'));
ALTER TABLE bitdx_v2_authority.ordinary_hold_intents_v1
 ADD CONSTRAINT ordinary_holds_exclude_close_effects_v1 CHECK(effect_id NOT LIKE 'close-%');
ALTER TABLE bitdx_v2_authority.ordinary_position_holds_v1 ADD COLUMN lot_version bigint NOT NULL DEFAULT 1 CHECK(lot_version=1),
 ADD COLUMN entry_notional_raw numeric GENERATED ALWAYS AS (div(qty_raw::numeric*entry_price_raw,10000000000)) STORED;

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_clearing_custodian_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_cohort_v1 WHERE user_id=NEW.user_id AND custody_kind='TRADER') THEN
  RAISE EXCEPTION 'ordinary clearing custody cannot place trader orders' USING ERRCODE='P8701';
 END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER ordinary_hold_intents_trader_only_v1 BEFORE INSERT ON bitdx_v2_authority.ordinary_hold_intents_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_clearing_custodian_v1();

-- This approval references independently verified prefund already in
-- public.user_balances. The helper locks it; it does not create or transfer capital.
CREATE TABLE bitdx_v2_authority.ordinary_close_allocation_proofs_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 custody_user_id text NOT NULL UNIQUE, asset text NOT NULL CHECK(asset='BI2XUSD'),
 funded_raw bigint NOT NULL CHECK(funded_raw>0), approved_cap_raw bigint NOT NULL CHECK(approved_cap_raw>=funded_raw),
 funding_receipt_ref text NOT NULL UNIQUE CHECK(funding_receipt_ref<>''),
 approval_ref text NOT NULL CHECK(approval_ref<>''), approved_until timestamptz NOT NULL,
 active boolean NOT NULL DEFAULT false, PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_close_pools_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 custody_user_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 funded_raw bigint NOT NULL CHECK(funded_raw>0), principal_raw bigint NOT NULL CHECK(principal_raw>=0 AND principal_raw<=funded_raw),
 surplus_raw bigint NOT NULL CHECK(surplus_raw>=0 AND (surplus_raw=0 OR principal_raw=funded_raw)),
 version bigint NOT NULL DEFAULT 1 CHECK(version>0),
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_close_allocation_proofs_v1
);
CREATE FUNCTION bitdx_v2_authority.register_ordinary_close_pool_v1(rel text,ep bigint,book text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $bind$
DECLARE a bitdx_v2_authority.ordinary_close_allocation_proofs_v1%ROWTYPE; total numeric; held numeric;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' THEN RAISE EXCEPTION 'serializable pool registration required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book AND active AND approved_until>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'independent ordinary clearing allocation proof missing' USING ERRCODE='P8701'; END IF;
 SELECT "BI2XUSD","BI2XUSD_locked" INTO STRICT total,held FROM public.user_balances
 WHERE user_id=a.custody_user_id AND market_type='FUTURES' FOR UPDATE;
 IF held<>0 OR total<>a.funded_raw THEN RAISE EXCEPTION 'dedicated ordinary clearing wallet is not actually prefunded' USING ERRCODE='P8702'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_hold_cohort_v1(user_id,release_ref,release_epoch,cutover_proof,custody_kind)
 VALUES(a.custody_user_id,rel,ep,a.funding_receipt_ref,'ORDINARY_CLEARING');
 INSERT INTO bitdx_v2_authority.ordinary_hold_balance_permits_v1(tx_id,user_id,wallet_total,locked_before,locked_after)
 VALUES(pg_current_xact_id(),a.custody_user_id,total,0,total);
 UPDATE public.user_balances SET "BI2XUSD_locked"=total,updated_at=clock_timestamp()
 WHERE user_id=a.custody_user_id AND market_type='FUTURES';
 INSERT INTO bitdx_v2_authority.ordinary_close_pools_v1 VALUES(rel,ep,book,a.custody_user_id,a.funded_raw,a.funded_raw,0,1);
END $bind$;

CREATE TABLE bitdx_v2_authority.ordinary_paired_close_proofs_v1(
 evidence_id text PRIMARY KEY CHECK(evidence_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'),
 effect_id text NOT NULL UNIQUE CHECK(effect_id ~ '^close-[a-f0-9]{64}$'),
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 writer_id text NOT NULL, generation bigint NOT NULL CHECK(generation>0),
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 candidate_digest bytea NOT NULL CHECK(octet_length(candidate_digest)=32),
 trade_id text NOT NULL UNIQUE CHECK(trade_id<>''),
 long_lot_id text NOT NULL, long_user_id text NOT NULL, long_lot_version bigint NOT NULL CHECK(long_lot_version=1),
 short_lot_id text NOT NULL, short_user_id text NOT NULL, short_lot_version bigint NOT NULL CHECK(short_lot_version=1),
 long_close_order_ref text NOT NULL UNIQUE CHECK(long_close_order_ref<>''),
 short_close_order_ref text NOT NULL UNIQUE CHECK(short_close_order_ref<>''),
 long_limit_raw bigint NOT NULL CHECK(long_limit_raw>0), short_limit_raw bigint NOT NULL CHECK(short_limit_raw>0),
 maker_position_side text NOT NULL CHECK(maker_position_side IN('LONG','SHORT')),
 qty_raw bigint NOT NULL CHECK(qty_raw>0), price_raw bigint NOT NULL CHECK(price_raw>0),
 executed_at timestamptz NOT NULL, expires_at timestamptz NOT NULL CHECK(expires_at>executed_at),
 source_ref text NOT NULL CHECK(source_ref<>''),
 CHECK(long_lot_id<>short_lot_id AND long_user_id<>short_user_id AND long_close_order_ref<>short_close_order_ref
  AND long_limit_raw<=price_raw AND short_limit_raw>=price_raw
  AND (CASE WHEN maker_position_side='LONG' THEN long_limit_raw ELSE short_limit_raw END)=price_raw),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);

CREATE TABLE bitdx_v2_authority.ordinary_paired_close_receipts_v1(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_paired_close_proofs_v1(effect_id),
 evidence_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_paired_close_proofs_v1,
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 writer_id text NOT NULL, generation bigint NOT NULL, token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 candidate_digest bytea NOT NULL CHECK(octet_length(candidate_digest)=32), trade_id text NOT NULL UNIQUE,
 long_lot_id text NOT NULL,short_lot_id text NOT NULL,long_user_id text NOT NULL,short_user_id text NOT NULL,
 custody_user_id text NOT NULL, approval_ref text NOT NULL,
 qty_raw bigint NOT NULL CHECK(qty_raw>0), execution_price_raw bigint NOT NULL CHECK(execution_price_raw>0),
 exit_notional_raw numeric NOT NULL CHECK(exit_notional_raw>0),
 long_entry_notional_raw numeric NOT NULL CHECK(long_entry_notional_raw>0),
 short_entry_notional_raw numeric NOT NULL CHECK(short_entry_notional_raw>0),
 long_pnl_raw bigint NOT NULL,short_pnl_raw bigint NOT NULL,
 long_position_hold_released bigint NOT NULL CHECK(long_position_hold_released>0),
 short_position_hold_released bigint NOT NULL CHECK(short_position_hold_released>0),
 principal_before bigint NOT NULL,principal_after bigint NOT NULL,
 surplus_before bigint NOT NULL,surplus_after bigint NOT NULL,pool_version bigint NOT NULL,
 receipt jsonb NOT NULL,
 CHECK(long_user_id<>short_user_id AND custody_user_id NOT IN(long_user_id,short_user_id)),
 CHECK(long_pnl_raw=exit_notional_raw-long_entry_notional_raw AND short_pnl_raw=short_entry_notional_raw-exit_notional_raw),
 CHECK(long_pnl_raw::numeric+short_pnl_raw+principal_after::numeric-principal_before+surplus_after::numeric-surplus_before=0)
);
CREATE TABLE bitdx_v2_authority.ordinary_close_wallet_postings_v1(
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_paired_close_receipts_v1,
 user_id text NOT NULL, kind text NOT NULL CHECK(kind IN('LONG','SHORT','CLEARING')),
 total_before numeric(38,0) NOT NULL, total_after numeric(38,0) NOT NULL,
 held_before numeric(38,0) NOT NULL, held_after numeric(38,0) NOT NULL,
 PRIMARY KEY(effect_id,user_id), UNIQUE(effect_id,kind),
 CHECK(held_before>=0 AND held_after>=0 AND total_before>=held_before AND total_after>=held_after)
);
CREATE TABLE bitdx_v2_authority.ordinary_close_cash_permits_v1(
 tx_id xid8 NOT NULL, user_id text NOT NULL, effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_paired_close_receipts_v1,
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,
 held_before numeric(38,0) NOT NULL,held_after numeric(38,0) NOT NULL,
 PRIMARY KEY(tx_id,user_id)
);

-- Extend only the already-fenced aggregate wallet, not legacy ad hoc transfers.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.guard_ordinary_hold_custody_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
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
 IF NOT FOUND THEN RAISE EXCEPTION 'custody write not wallet authorized' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;

CREATE FUNCTION bitdx_v2_authority.require_ordinary_close_cash_audit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $audit$
DECLARE t record; row_count int; net numeric;
BEGIN
 SELECT count(*),coalesce(sum(total_after-total_before),0) INTO row_count,net
 FROM bitdx_v2_authority.ordinary_close_wallet_postings_v1 WHERE effect_id=NEW.effect_id;
 IF row_count<>3 OR net<>0 THEN RAISE EXCEPTION 'paired close lacks balanced three-party cash audit' USING ERRCODE='P8701'; END IF;
 FOR t IN SELECT * FROM bitdx_v2_authority.ordinary_close_wallet_postings_v1 WHERE effect_id=NEW.effect_id LOOP
  IF (t.kind='LONG' AND (t.user_id<>NEW.long_user_id OR t.total_after-t.total_before<>NEW.long_pnl_raw
      OR t.held_before-t.held_after<>NEW.long_position_hold_released))
   OR (t.kind='SHORT' AND (t.user_id<>NEW.short_user_id OR t.total_after-t.total_before<>NEW.short_pnl_raw
      OR t.held_before-t.held_after<>NEW.short_position_hold_released))
   OR (t.kind='CLEARING' AND (t.user_id<>NEW.custody_user_id OR t.held_before<>NEW.principal_before::numeric+NEW.surplus_before
       OR t.total_before<>t.held_before OR t.held_after<>NEW.principal_after::numeric+NEW.surplus_after OR t.total_after<>t.held_after))
  THEN RAISE EXCEPTION 'paired close audit identity or custody mismatch' USING ERRCODE='P8701'; END IF;
 END LOOP;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1
 WHERE release_ref=NEW.release_ref AND release_epoch=NEW.release_epoch AND symbol=NEW.symbol
  AND active AND approved_until>clock_timestamp() AND approval_ref=NEW.approval_ref AND custody_user_id=NEW.custody_user_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ordinary clearing approval unavailable at COMMIT' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $audit$;
CREATE CONSTRAINT TRIGGER ordinary_close_cash_audit_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_paired_close_receipts_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_close_cash_audit_v1();
CREATE CONSTRAINT TRIGGER ordinary_close_writer_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_paired_close_receipts_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_hold_commit_v1();

CREATE FUNCTION bitdx_v2_authority.require_ordinary_close_permit_audit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $permit$
BEGIN
 PERFORM 1 FROM bitdx_v2_authority.ordinary_close_wallet_postings_v1 WHERE effect_id=NEW.effect_id AND user_id=NEW.user_id
 AND total_before=NEW.total_before AND total_after=NEW.total_after AND held_before=NEW.held_before AND held_after=NEW.held_after;
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_cash_permits_v1 WHERE tx_id=NEW.tx_id AND user_id=NEW.user_id) THEN
  RAISE EXCEPTION 'unconsumed or unaudited paired close cash permit' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $permit$;
CREATE CONSTRAINT TRIGGER ordinary_close_permit_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_close_cash_permits_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_close_permit_audit_v1();

CREATE FUNCTION bitdx_v2_authority.apply_ordinary_close_posting_v1(e text, who text, lane text,
 old_total numeric,new_total numeric,old_held numeric,new_held numeric)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $post$
BEGIN
 IF new_total<new_held OR new_held<0 THEN RAISE EXCEPTION 'paired close exceeds available custody' USING ERRCODE='P8702'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_close_wallet_postings_v1 VALUES(e,who,lane,old_total,new_total,old_held,new_held);
 INSERT INTO bitdx_v2_authority.ordinary_close_cash_permits_v1 VALUES(pg_current_xact_id(),who,e,old_total,new_total,old_held,new_held);
 UPDATE public.user_balances SET "BI2XUSD"=new_total,"BI2XUSD_locked"=new_held,updated_at=clock_timestamp()
 WHERE user_id=who AND market_type='FUTURES' AND "BI2XUSD"=old_total AND "BI2XUSD_locked"=old_held;
 IF NOT FOUND THEN RAISE EXCEPTION 'paired close custody row changed' USING ERRCODE='P8701'; END IF;
END $post$;

CREATE TYPE bitdx_v2_authority.ordinary_closed_leg_v1 AS (
 pnl bigint, entry_raw numeric, total_before numeric, total_after numeric, held_before numeric, held_after numeric
);
CREATE FUNCTION bitdx_v2_authority.verify_ordinary_closed_leg_v1(
 p bitdx_v2_authority.ordinary_paired_close_proofs_v1, for_long boolean)
RETURNS bitdx_v2_authority.ordinary_closed_leg_v1 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
DECLARE
 lot bitdx_v2_authority.ordinary_position_holds_v1%ROWTYPE;
 ord bitdx_v2_authority.ordinary_order_holds_v1%ROWTYPE;
 rules bitdx_v2_authority.ordinary_hold_intents_v1%ROWTYPE;
 who text := CASE WHEN for_long THEN p.long_user_id ELSE p.short_user_id END;
 lid text := CASE WHEN for_long THEN p.long_lot_id ELSE p.short_lot_id END;
 wanted_side text := CASE WHEN for_long THEN 'LONG' ELSE 'SHORT' END;
 expected_version bigint := CASE WHEN for_long THEN p.long_lot_version ELSE p.short_lot_version END;
 fill_notional numeric; pnl numeric; chosen_rate bigint;
 cash_total numeric; held numeric; reconciled numeric;
BEGIN
 SELECT * INTO lot FROM bitdx_v2_authority.ordinary_position_holds_v1
 WHERE lot_id=lid AND user_id=who AND symbol=p.symbol AND release_ref=p.release_ref AND release_epoch=p.release_epoch
 AND qty_raw=p.qty_raw AND lot_version=expected_version FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'full owned prior lot and exact quantity required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT ord FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id=lot.origin_order_id;
 SELECT * INTO STRICT rules FROM bitdx_v2_authority.ordinary_hold_intents_v1 WHERE effect_id=ord.reserve_effect_id;
 IF ord.user_id<>who OR ord.symbol<>p.symbol OR ord.side<>wanted_side OR rules.policy_id<>ord.policy_id
    OR rules.release_ref<>p.release_ref OR rules.release_epoch<>p.release_epoch THEN
  RAISE EXCEPTION 'paired close origin or policy mismatch' USING ERRCODE='P8701'; END IF;
 chosen_rate:=CASE WHEN p.maker_position_side=wanted_side THEN rules.maker_rate ELSE rules.taker_rate END;
 IF chosen_rate IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'paired close does not support nonzero execution fee' USING ERRCODE='P8701'; END IF;
 fill_notional:=div(p.qty_raw::numeric*p.price_raw,10000000000);
 pnl:=CASE WHEN for_long THEN fill_notional-lot.entry_notional_raw ELSE lot.entry_notional_raw-fill_notional END;
 IF fill_notional<=0 OR pnl>9223372036854775807 OR -pnl>lot.position_risk_raw THEN
   RAISE EXCEPTION 'paired close notional or loss outside funded position risk' USING ERRCODE='P8702'; END IF;
 SELECT "BI2XUSD","BI2XUSD_locked" INTO STRICT cash_total,held FROM public.user_balances
 WHERE user_id=who AND market_type='FUTURES' FOR UPDATE;
 SELECT coalesce(sum(risk_raw::numeric+fee_raw+opening_raw),0)
      +(SELECT coalesce(sum(position_locked_raw),0) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id=who)
 INTO reconciled FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE user_id=who AND state='OPEN';
 IF held<>reconciled OR cash_total<held OR held<lot.position_locked_raw OR cash_total+pnl<held-lot.position_locked_raw THEN
  RAISE EXCEPTION 'trader close custody does not reconcile' USING ERRCODE='P8702'; END IF;
 RETURN ROW(pnl::bigint,lot.entry_notional_raw,cash_total,cash_total+pnl,held,held-lot.position_locked_raw);
END $leg$;

CREATE FUNCTION bitdx_v2_authority.apply_ordinary_paired_close_v1(rel text,ep bigint,book text,
 generation_arg bigint,writer text,e text,payload bytea,token bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $close$
DECLARE
 p bitdx_v2_authority.ordinary_paired_close_proofs_v1%ROWTYPE;
 old bitdx_v2_authority.ordinary_paired_close_receipts_v1%ROWTYPE;
 a bitdx_v2_authority.ordinary_close_allocation_proofs_v1%ROWTYPE;
 pool bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE;
 long_leg bitdx_v2_authority.ordinary_closed_leg_v1; short_leg bitdx_v2_authority.ordinary_closed_leg_v1;
 d bytea; net numeric; pool_cash numeric; pool_hold numeric; result jsonb;
 known_principal numeric; known_surplus numeric; n int; new_principal numeric; new_surplus numeric; new_cash numeric;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR payload IS NULL OR octet_length(payload)>16384
    OR token IS NULL OR octet_length(token)<>32 OR e IS NULL OR e !~ '^close-[a-f0-9]{64}$' THEN
  RAISE EXCEPTION 'invalid paired close envelope' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,generation_arg,writer,token);
 d:=sha256(payload);
 SELECT * INTO old FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE effect_id=e;
 IF FOUND THEN
  IF old.release_ref<>rel OR old.release_epoch<>ep OR old.symbol<>book OR old.command_digest<>d
   OR old.generation>generation_arg OR (old.generation=generation_arg AND old.writer_id<>writer) THEN
   RAISE EXCEPTION 'paired close replay differs from sealed effect' USING ERRCODE='P8701'; END IF;
  RETURN jsonb_set(old.receipt,'{replayed}','true'::jsonb);
 END IF;
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1
 WHERE effect_id=e AND symbol=book AND release_ref=rel AND release_epoch=ep AND writer_id=writer
  AND generation=generation_arg AND command_digest=d AND executed_at<=clock_timestamp() AND expires_at>clock_timestamp();
 IF NOT FOUND OR convert_from(payload,'UTF8')::jsonb IS DISTINCT FROM
    jsonb_build_object('version',2,'kind','execute','effectId',e,'symbol',book,'evidenceId',p.evidence_id) THEN
  RAISE EXCEPTION 'independent exact paired close evidence missing' USING ERRCODE='P8701'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1
 WHERE symbol=book AND release_ref=rel AND release_epoch=ep AND active AND approved_until>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'same-contract clearing approval missing' USING ERRCODE='P8701'; END IF;
 SELECT * INTO pool FROM bitdx_v2_authority.ordinary_close_pools_v1
 WHERE symbol=book AND release_ref=rel AND release_epoch=ep AND custody_user_id=a.custody_user_id AND funded_raw=a.funded_raw FOR UPDATE;
 IF NOT FOUND OR pool.version=9223372036854775807 OR a.custody_user_id IN(p.long_user_id,p.short_user_id) THEN
  RAISE EXCEPTION 'dedicated funded clearing wallet unavailable' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1 WHERE release_ref=rel AND release_epoch=ep
 AND ((user_id IN(p.long_user_id,p.short_user_id) AND custody_kind='TRADER')
   OR (user_id=a.custody_user_id AND custody_kind='ORDINARY_CLEARING')) ORDER BY user_id FOR UPDATE;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>3 THEN RAISE EXCEPTION 'close and clearing custody must be separately owned' USING ERRCODE='P8701'; END IF;
 SELECT "BI2XUSD","BI2XUSD_locked" INTO STRICT pool_cash,pool_hold FROM public.user_balances
 WHERE user_id=a.custody_user_id AND market_type='FUTURES' FOR UPDATE;
 SELECT pool.funded_raw+coalesce(sum(principal_after::numeric-principal_before),0),
        coalesce(sum(surplus_after::numeric-surplus_before),0)
 INTO known_principal,known_surplus FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book;
 IF pool_cash<>pool_hold OR pool_hold<>pool.principal_raw::numeric+pool.surplus_raw
    OR known_principal<>pool.principal_raw OR known_surplus<>pool.surplus_raw THEN
  RAISE EXCEPTION 'physical and attributed clearing custody fail reconciliation' USING ERRCODE='P8701'; END IF;
 long_leg:=bitdx_v2_authority.verify_ordinary_closed_leg_v1(p,true);
 short_leg:=bitdx_v2_authority.verify_ordinary_closed_leg_v1(p,false);
 net:=long_leg.pnl::numeric+short_leg.pnl;
 IF net>pool_hold THEN RAISE EXCEPTION 'same-contract clearing cannot fully fund realized payout' USING ERRCODE='P8702'; END IF;
 IF net>=0 THEN
  new_surplus:=greatest(0,pool.surplus_raw-net);
  new_principal:=pool.principal_raw-greatest(0,net-pool.surplus_raw);
 ELSE
  new_principal:=least(pool.funded_raw,pool.principal_raw-net);
  new_surplus:=pool.surplus_raw+(-net-(new_principal-pool.principal_raw));
 END IF;
 new_cash:=new_principal+new_surplus;
 IF new_cash>9223372036854775807 THEN RAISE EXCEPTION 'ordinary clearing amount overflows canonical precision' USING ERRCODE='P8703'; END IF;
 result:=jsonb_build_object('effectId',e,'kind','execute','symbol',book,'evidenceId',p.evidence_id,'version',1,'replayed',false,
  'status','applied','revenueRaw',0,'recoveredProfitRaw',0,'treasuryRaw',0,'unfundedRaw',0);
 INSERT INTO bitdx_v2_authority.ordinary_paired_close_receipts_v1 VALUES(e,p.evidence_id,rel,ep,book,writer,generation_arg,token,d,
   p.candidate_digest,p.trade_id,p.long_lot_id,p.short_lot_id,p.long_user_id,p.short_user_id,a.custody_user_id,a.approval_ref,p.qty_raw,p.price_raw,
   div(p.qty_raw::numeric*p.price_raw,10000000000),long_leg.entry_raw,short_leg.entry_raw,long_leg.pnl,short_leg.pnl,
   long_leg.held_before-long_leg.held_after,short_leg.held_before-short_leg.held_after,
   pool.principal_raw,new_principal,pool.surplus_raw,new_surplus,pool.version+1,result);
 PERFORM bitdx_v2_authority.apply_ordinary_close_posting_v1(e,p.long_user_id,'LONG',
  long_leg.total_before,long_leg.total_after,long_leg.held_before,long_leg.held_after);
 PERFORM bitdx_v2_authority.apply_ordinary_close_posting_v1(e,p.short_user_id,'SHORT',
  short_leg.total_before,short_leg.total_after,short_leg.held_before,short_leg.held_after);
 PERFORM bitdx_v2_authority.apply_ordinary_close_posting_v1(e,a.custody_user_id,'CLEARING',pool_cash,new_cash,pool_hold,new_cash);
 DELETE FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE lot_id IN(p.long_lot_id,p.short_lot_id);
 UPDATE bitdx_v2_authority.ordinary_close_pools_v1 SET principal_raw=new_principal,surplus_raw=new_surplus,version=pool.version+1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book;
 RETURN result;
END $close$;

-- Also reject a naked change to clearing bookkeeping: a held wallet balance
-- and a closure-derived immutable movement are both required at COMMIT.
CREATE FUNCTION bitdx_v2_authority.verify_ordinary_close_pool_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pool$
DECLARE cur bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE; principal numeric; surplus numeric; expected_version bigint;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'clearing pool has no ad hoc removal' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT cur FROM bitdx_v2_authority.ordinary_close_pools_v1
 WHERE release_ref=NEW.release_ref AND release_epoch=NEW.release_epoch AND symbol=NEW.symbol;
 SELECT cur.funded_raw+coalesce(sum(principal_after::numeric-principal_before),0),
 coalesce(sum(surplus_after::numeric-surplus_before),0),1+count(*)
 INTO principal,surplus,expected_version FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1
 WHERE release_ref=cur.release_ref AND release_epoch=cur.release_epoch AND symbol=cur.symbol;
 IF principal<>cur.principal_raw OR surplus<>cur.surplus_raw OR expected_version<>cur.version
   OR NOT EXISTS(SELECT FROM public.user_balances WHERE user_id=cur.custody_user_id AND market_type='FUTURES'
      AND "BI2XUSD"=principal+surplus AND "BI2XUSD_locked"=principal+surplus)
   OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1 WHERE
    release_ref=cur.release_ref AND release_epoch=cur.release_epoch AND symbol=cur.symbol AND funded_raw=cur.funded_raw
    AND custody_user_id=cur.custody_user_id AND active AND approved_until>clock_timestamp()) THEN
  RAISE EXCEPTION 'ordinary pool commit custody does not reconcile to approved funding and close receipts' USING ERRCODE='P8701';
 END IF;
 RETURN NULL;
END $pool$;
CREATE CONSTRAINT TRIGGER ordinary_close_pool_reconcile_at_commit_v1 AFTER INSERT OR UPDATE OR DELETE
ON bitdx_v2_authority.ordinary_close_pools_v1 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
EXECUTE FUNCTION bitdx_v2_authority.verify_ordinary_close_pool_commit_v1();

CREATE TRIGGER ordinary_paired_close_proofs_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_paired_close_proofs_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_paired_close_receipts_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_paired_close_receipts_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_paired_close_postings_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_close_wallet_postings_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE VIEW bitdx_v2_authority.ordinary_paired_close_outbox_v1 WITH (security_barrier=true) AS
SELECT DISTINCT effect_id,evidence_id,release_ref,release_epoch,symbol,writer_id,generation,trade_id,candidate_digest,command_digest,receipt
FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1;
REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_close_allocation_proofs_v1,bitdx_v2_authority.ordinary_close_pools_v1,
 bitdx_v2_authority.ordinary_paired_close_proofs_v1,bitdx_v2_authority.ordinary_paired_close_receipts_v1,
 bitdx_v2_authority.ordinary_close_wallet_postings_v1,bitdx_v2_authority.ordinary_close_cash_permits_v1,
 bitdx_v2_authority.ordinary_paired_close_outbox_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.verify_ordinary_close_pool_commit_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_clearing_custodian_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.register_ordinary_close_pool_v1(text,bigint,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.require_ordinary_close_cash_audit_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.require_ordinary_close_permit_audit_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_ordinary_close_posting_v1(text,text,text,numeric,numeric,numeric,numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.verify_ordinary_closed_leg_v1(bitdx_v2_authority.ordinary_paired_close_proofs_v1,boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_ordinary_paired_close_v1(text,bigint,text,bigint,text,text,bytea,bytea) FROM PUBLIC;
COMMIT;
