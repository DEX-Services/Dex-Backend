-- Opt-in wallet-owner migration candidate. Never invoked at service startup.
-- Install only after reviewing custody/account quarantine. No caller grants.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path = pg_catalog, bitdx_v2_authority, pg_temp;

DO $preflight$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_namespace
   WHERE nspname='bitdx_v2_authority' AND nspowner=(SELECT oid FROM pg_roles
     WHERE rolname=current_user AND NOT rolcanlogin))
 OR (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='user_balances'
     AND ((column_name IN ('BI2XUSD','BI2XUSD_locked') AND numeric_scale=0 AND is_nullable='NO')
        OR column_name IN ('user_id','market_type','updated_at')))<>5
 THEN RAISE EXCEPTION 'standard custody shape or wallet authority owner unavailable'; END IF;
END $preflight$;

-- A future reviewed canonical write authority must use this same lease row
-- for ownership (or replace this interface in the release); not a second writer.
CREATE TABLE bitdx_v2_authority.ordinary_hold_leases_v1 (
 release_ref text NOT NULL, release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol ~ '^(BTC|ETH|AVAX|LINK|SOL|DOGE|TAO|ADA|XRP)-BI2XUSD$'),
 writer_id text NOT NULL, generation bigint NOT NULL CHECK(generation>0),
 token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 approved_until timestamptz NOT NULL, lease_expires_at timestamptz NOT NULL,
 active boolean NOT NULL DEFAULT false,
 PRIMARY KEY(symbol), UNIQUE(release_ref,release_epoch,symbol),
 CHECK(lease_expires_at<=approved_until)
);

-- This is an account-wide FUTURES quarantine, not new money or a per-market
-- aggregate wallet. No removal/unquarantine workflow is supplied.
CREATE TABLE bitdx_v2_authority.ordinary_hold_cohort_v1 (
 user_id text PRIMARY KEY, release_ref text NOT NULL, release_epoch bigint NOT NULL CHECK(release_epoch>0),
 cutover_proof text NOT NULL, enrolled_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

-- Only an independently authenticated DB-wallet policy/admission service may
-- prepare a row. The matcher is not granted INSERT or any other privilege.
-- Qty/price are engine atoms (8 decimals). Rates use denominator 100,000,000.
CREATE TABLE bitdx_v2_authority.ordinary_hold_intents_v1 (
 effect_id text PRIMARY KEY, release_ref text NOT NULL, release_epoch bigint NOT NULL,
 symbol text NOT NULL, user_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 order_id text NOT NULL, action text NOT NULL CHECK(action IN ('reserve','cancel')),
 expected_version bigint NOT NULL CHECK(expected_version>=0),
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 expires_at timestamptz NOT NULL, source_ref text NOT NULL CHECK(source_ref<>''),
 policy_id text, qty_raw bigint, limit_raw bigint, ceiling_raw bigint, leverage bigint, side text,
 max_leverage bigint, maker_rate bigint, taker_rate bigint, reserve_rate bigint, maintenance_rate bigint,
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol),
 CHECK(
  (action='reserve' AND expected_version=0 AND policy_id IS NOT NULL AND policy_id<>''
    AND qty_raw IS NOT NULL AND qty_raw>0 AND limit_raw IS NOT NULL AND limit_raw>0
    AND ceiling_raw IS NOT NULL AND ceiling_raw>=limit_raw
    AND leverage IS NOT NULL AND leverage BETWEEN 1 AND 100
    AND side IS NOT NULL AND side IN ('LONG','SHORT') AND (side<>'LONG' OR limit_raw=ceiling_raw)
    AND max_leverage IS NOT NULL AND max_leverage BETWEEN leverage AND 100
    AND maker_rate IS NOT NULL AND maker_rate BETWEEN 0 AND 100000000
    AND taker_rate IS NOT NULL AND taker_rate BETWEEN 0 AND 100000000
    AND reserve_rate IS NOT NULL AND reserve_rate BETWEEN 0 AND 100000000
    AND maintenance_rate IS NOT NULL AND maintenance_rate BETWEEN 1 AND (99999999/leverage))
  OR
  (action='cancel' AND expected_version>0 AND policy_id IS NULL AND qty_raw IS NULL AND limit_raw IS NULL AND ceiling_raw IS NULL
    AND leverage IS NULL AND side IS NULL AND max_leverage IS NULL AND maker_rate IS NULL
    AND taker_rate IS NULL AND reserve_rate IS NULL AND maintenance_rate IS NULL))
);
CREATE TABLE bitdx_v2_authority.ordinary_order_holds_v1 (
 order_id text PRIMARY KEY, user_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 policy_id text NOT NULL, side text NOT NULL CHECK(side IN ('LONG','SHORT')),
 order_qty bigint NOT NULL CHECK(order_qty>0), remaining_qty bigint NOT NULL CHECK(remaining_qty BETWEEN 0 AND order_qty),
 filled_qty bigint NOT NULL CHECK(filled_qty BETWEEN 0 AND order_qty),
 reserve_effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_intents_v1,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 version bigint NOT NULL CHECK(version>0), risk_raw bigint NOT NULL CHECK(risk_raw>=0),
 fee_raw bigint NOT NULL CHECK(fee_raw>=0), opening_raw bigint NOT NULL CHECK(opening_raw>=0),
 state text NOT NULL CHECK(state IN ('OPEN','CANCELED','FILLED')),
 CHECK((state='OPEN' AND remaining_qty>0 AND risk_raw>0 AND remaining_qty=order_qty-filled_qty) OR
       (state='CANCELED' AND remaining_qty=0 AND filled_qty<order_qty AND risk_raw=0 AND fee_raw=0 AND opening_raw=0) OR
       (state='FILLED' AND remaining_qty=0 AND filled_qty=order_qty AND risk_raw=0 AND fee_raw=0 AND opening_raw=0))
);
CREATE INDEX ordinary_order_holds_by_user_v1 ON bitdx_v2_authority.ordinary_order_holds_v1(user_id) WHERE state='OPEN';

-- Shared custody inventory for reviewed future canonical executions. Not an
-- execution entry point. Cancel must never touch these owned position holds.
CREATE TABLE bitdx_v2_authority.ordinary_position_holds_v1 (
 lot_id text PRIMARY KEY, user_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 origin_order_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_order_holds_v1,
 position_locked_raw bigint NOT NULL CHECK(position_locked_raw>0)
);
CREATE INDEX ordinary_position_holds_by_user_v1 ON bitdx_v2_authority.ordinary_position_holds_v1(user_id);

CREATE TABLE bitdx_v2_authority.ordinary_hold_receipts_v1 (
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_hold_intents_v1,
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 user_id text NOT NULL, order_id text NOT NULL, writer_id text NOT NULL, generation bigint NOT NULL,
 token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 wallet_total numeric(38,0) NOT NULL,
 locked_before numeric(38,0) NOT NULL, locked_after numeric(38,0) NOT NULL,
 receipt jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(locked_before>=0 AND locked_after>=0 AND wallet_total>=greatest(locked_before,locked_after))
);

-- Transaction-local persistent permit consumed by the balance trigger. No
-- GUC or caller-supplied header can bypass the account-wide fence.
CREATE TABLE bitdx_v2_authority.ordinary_hold_balance_permits_v1 (
 tx_id xid8 NOT NULL, user_id text NOT NULL, wallet_total numeric(38,0) NOT NULL,
 locked_before numeric(38,0) NOT NULL, locked_after numeric(38,0) NOT NULL,
 PRIMARY KEY (tx_id,user_id)
);

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_hold_custody_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $guard$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1
            WHERE (OLD.market_type='FUTURES' AND user_id=OLD.user_id)
               OR (TG_OP='UPDATE' AND NEW.market_type='FUTURES' AND user_id=NEW.user_id)) THEN
   IF TG_OP='DELETE' THEN RETURN OLD; END IF;
   RETURN NEW;
 END IF;
 IF TG_OP<>'UPDATE' OR OLD.market_type<>'FUTURES' OR NEW.market_type<>OLD.market_type
    OR NEW.user_id<>OLD.user_id OR NEW."BI2XUSD"<>OLD."BI2XUSD" THEN
   RAISE EXCEPTION 'custody protected by standard V2 wallet' USING ERRCODE='P8701';
 END IF;
 DELETE FROM bitdx_v2_authority.ordinary_hold_balance_permits_v1
   WHERE tx_id=pg_current_xact_id() AND user_id=OLD.user_id
     AND wallet_total=OLD."BI2XUSD" AND locked_before=OLD."BI2XUSD_locked" AND locked_after=NEW."BI2XUSD_locked";
 IF NOT FOUND THEN RAISE EXCEPTION 'custody write not wallet authorized' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER ordinary_v2_custody_write_fence_v1 BEFORE UPDATE OR DELETE ON public.user_balances
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_hold_custody_v1();

CREATE FUNCTION bitdx_v2_authority.enroll_ordinary_hold_wallet_v1(account text, rel text, epoch bigint, cutover text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $enroll$
DECLARE total numeric; locked numeric;
BEGIN
 IF cutover IS NULL OR cutover='' OR NOT EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_hold_leases_v1
       WHERE release_ref=rel AND release_epoch=epoch AND active AND approved_until>clock_timestamp()) THEN
    RAISE EXCEPTION 'missing independent wallet cutover proof' USING ERRCODE='P8701';
 END IF;
 SELECT "BI2XUSD", "BI2XUSD_locked" INTO STRICT total,locked FROM public.user_balances
   WHERE user_id=account AND market_type='FUTURES' FOR UPDATE;
 IF locked<>0 OR total<0 THEN RAISE EXCEPTION 'wallet has legacy custody or invalid balance' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_hold_cohort_v1(user_id,release_ref,release_epoch,cutover_proof)
 VALUES(account,rel,epoch,cutover);
 INSERT INTO bitdx_v2_authority.ordinary_hold_balance_permits_v1 VALUES(pg_current_xact_id(),account,total,0,0);
 -- Version bump makes a pre-enrollment repeatable-read UPDATE serialize-fail
 -- instead of using an old trigger snapshot. No balance amount changes.
 UPDATE public.user_balances SET "BI2XUSD_locked"=0, updated_at=clock_timestamp()
   WHERE user_id=account AND market_type='FUTURES';
END $enroll$;

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_hold_lease_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $guard$
BEGIN
 IF NEW.symbol<>OLD.symbol OR NEW.release_ref<>OLD.release_ref OR NEW.release_epoch<>OLD.release_epoch
    OR NEW.generation<OLD.generation
    OR (NEW.generation=OLD.generation AND (NEW.writer_id<>OLD.writer_id OR NEW.token_digest<>OLD.token_digest
         OR (NEW.active AND NOT OLD.active)))
    OR (NEW.generation>OLD.generation AND NEW.token_digest=OLD.token_digest) THEN
   RAISE EXCEPTION 'nonmonotonic ordinary wallet writer fence' USING ERRCODE='P8701';
 END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER ordinary_hold_lease_transition_v1 BEFORE UPDATE ON bitdx_v2_authority.ordinary_hold_leases_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_hold_lease_v1();

CREATE FUNCTION bitdx_v2_authority.require_ordinary_hold_lease_v1(rel text, epoch bigint, book text,
 generation_arg bigint, writer text, token bytea)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $lease$
BEGIN
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_leases_v1
 WHERE release_ref=rel AND release_epoch=epoch AND symbol=book AND generation=generation_arg AND writer_id=writer
   AND token_digest=token AND active AND lease_expires_at>clock_timestamp() AND approved_until>clock_timestamp()
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'order hold writer is not currently authorized' USING ERRCODE='P8701'; END IF;
END $lease$;

CREATE FUNCTION bitdx_v2_authority.apply_ordinary_order_hold_v1(rel text, epoch bigint, book text,
 generation_arg bigint, writer text, effect text, payload bytea, token bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $apply$
DECLARE
 proof bitdx_v2_authority.ordinary_hold_intents_v1%ROWTYPE;
 owned bitdx_v2_authority.ordinary_order_holds_v1%ROWTYPE;
 prior bitdx_v2_authority.ordinary_hold_receipts_v1%ROWTYPE;
 total numeric; locked numeric; known_locked numeric;
 notional numeric; risk numeric; fee numeric; opening numeric; movement numeric;
 next_locked numeric; next_version bigint;
 proposed jsonb; expected jsonb; result jsonb;
 digest bytea;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable'
    OR effect IS NULL OR effect !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$' OR payload IS NULL
    OR octet_length(payload)>16384 OR token IS NULL OR octet_length(token)<>32 THEN
   RAISE EXCEPTION 'invalid ordinary order hold request' USING ERRCODE='P8703';
 END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,epoch,book,generation_arg,writer,token);
 digest := sha256(payload);
 SELECT * INTO prior FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id=effect;
 IF FOUND THEN
  IF prior.release_ref<>rel OR prior.release_epoch<>epoch OR prior.symbol<>book OR prior.command_digest<>digest THEN
    RAISE EXCEPTION 'changed ordinary order hold replay' USING ERRCODE='P8701';
  END IF;
  RETURN jsonb_set(prior.receipt,'{replayed}','true'::jsonb);
 END IF;
 SELECT * INTO proof FROM bitdx_v2_authority.ordinary_hold_intents_v1
   WHERE effect_id=effect AND release_ref=rel AND release_epoch=epoch AND symbol=book
     AND command_digest=digest AND expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'no exact wallet-owned order intent' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1 WHERE user_id=proof.user_id
   AND release_ref=rel AND release_epoch=epoch FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'wallet not under this V2 release' USING ERRCODE='P8701'; END IF;
 SELECT "BI2XUSD","BI2XUSD_locked" INTO STRICT total,locked FROM public.user_balances
   WHERE user_id=proof.user_id AND market_type='FUTURES' FOR UPDATE;
 SELECT COALESCE(sum(risk_raw::numeric+fee_raw+opening_raw),0)
        + (SELECT COALESCE(sum(position_locked_raw),0) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id=proof.user_id)
   INTO known_locked FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE user_id=proof.user_id AND state='OPEN';
 IF locked<>known_locked OR locked<0 OR total<locked THEN
  RAISE EXCEPTION 'unreconciled aggregate wallet holds' USING ERRCODE='P8701';
 END IF;
 proposed := convert_from(payload,'UTF8')::jsonb;
 expected := jsonb_build_object('version',2,'kind',proof.action,'effectId',effect,'symbol',book,
                              'orderId',proof.order_id,'userId',proof.user_id);
 IF proof.action='reserve' THEN
   notional := div(proof.qty_raw::numeric*proof.ceiling_raw+9999999999,10000000000);
   risk := div(notional+proof.leverage-1,proof.leverage);
   fee := div(notional*proof.reserve_rate+99999999,100000000);
   opening := div(notional*greatest(proof.maker_rate,proof.taker_rate)+99999999,100000000);
   movement := risk+fee+opening;
   next_version := 1;
   expected := expected || jsonb_strip_nulls(jsonb_build_object('policyId',proof.policy_id,'qtyRaw',proof.qty_raw,
      'limitPriceRaw',proof.limit_raw,'maxPriceRaw',proof.ceiling_raw,'leverage',proof.leverage,'side',proof.side,
      'timeInForce','GTC','riskRaw',risk,'feeRaw',nullif(fee,0),'openingRaw',nullif(opening,0)));
   IF proposed IS DISTINCT FROM expected OR movement>9223372036854775807 THEN
      RAISE EXCEPTION 'hold differs from authoritative price or policy' USING ERRCODE='P8703'; END IF;
   IF EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id=proof.order_id) THEN
      RAISE EXCEPTION 'order already owned' USING ERRCODE='P8701'; END IF;
   INSERT INTO bitdx_v2_authority.ordinary_order_holds_v1
      (order_id,user_id,release_ref,release_epoch,symbol,policy_id,side,order_qty,remaining_qty,filled_qty,
       reserve_effect_id,version,risk_raw,fee_raw,opening_raw,state)
   VALUES(proof.order_id,proof.user_id,rel,epoch,book,proof.policy_id,proof.side,proof.qty_raw,
      proof.qty_raw,0,effect,next_version,risk,fee,opening,'OPEN');
 ELSE
   expected := expected || jsonb_build_object('expectedVersion',proof.expected_version);
   IF proposed IS DISTINCT FROM expected THEN
      RAISE EXCEPTION 'cancel differs from authorized owned order' USING ERRCODE='P8703'; END IF;
   SELECT * INTO owned FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id=proof.order_id
      AND user_id=proof.user_id AND release_ref=rel AND release_epoch=epoch AND symbol=book
      AND state='OPEN' AND version=proof.expected_version FOR UPDATE;
   IF NOT FOUND OR owned.version=9223372036854775807 THEN
      RAISE EXCEPTION 'owned order version changed' USING ERRCODE='P8701'; END IF;
   movement := -(owned.risk_raw::numeric+owned.fee_raw+owned.opening_raw);
   next_version := owned.version+1;
   UPDATE bitdx_v2_authority.ordinary_order_holds_v1 SET version=next_version, state='CANCELED',
      remaining_qty=0, risk_raw=0,fee_raw=0,opening_raw=0 WHERE order_id=owned.order_id;
 END IF;
 next_locked := locked+movement;
 IF next_locked<0 OR next_locked>total THEN
    RAISE EXCEPTION 'ordinary order hold is not backed by custody' USING ERRCODE='P8702'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_hold_balance_permits_v1
 VALUES(pg_current_xact_id(),proof.user_id,total,locked,next_locked);
 UPDATE public.user_balances SET "BI2XUSD_locked"=next_locked, updated_at=clock_timestamp()
 WHERE user_id=proof.user_id AND market_type='FUTURES';
 result := jsonb_build_object('effectId',effect,'kind',proof.action,'symbol',book,'version',next_version,
    'replayed',false,'status','applied','revenueRaw',0,'recoveredProfitRaw',0,'treasuryRaw',0,'unfundedRaw',0);
 INSERT INTO bitdx_v2_authority.ordinary_hold_receipts_v1
   (effect_id,release_ref,release_epoch,symbol,user_id,order_id,writer_id,generation,token_digest,command_digest,
    wallet_total,locked_before,locked_after,receipt)
 VALUES(effect,rel,epoch,book,proof.user_id,proof.order_id,writer,generation_arg,token,digest,total,locked,next_locked,result);
 RETURN result;
END $apply$;

CREATE FUNCTION bitdx_v2_authority.check_ordinary_hold_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $commit$
BEGIN
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(NEW.release_ref,NEW.release_epoch,NEW.symbol,
    NEW.generation,NEW.writer_id,NEW.token_digest);
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_order_hold_fence_at_commit_v1
AFTER INSERT ON bitdx_v2_authority.ordinary_hold_receipts_v1 DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_hold_commit_v1();

CREATE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $immut$
BEGIN
 RAISE EXCEPTION 'immutable ordinary wallet order hold evidence' USING ERRCODE='P8701';
END $immut$;
CREATE TRIGGER ordinary_hold_intents_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_hold_intents_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_hold_receipts_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_hold_receipts_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_hold_cohort_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_hold_cohort_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_hold_leases_v1, bitdx_v2_authority.ordinary_hold_cohort_v1,
 bitdx_v2_authority.ordinary_hold_intents_v1, bitdx_v2_authority.ordinary_order_holds_v1,
 bitdx_v2_authority.ordinary_position_holds_v1, bitdx_v2_authority.ordinary_hold_receipts_v1,
 bitdx_v2_authority.ordinary_hold_balance_permits_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_hold_lease_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_hold_custody_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.enroll_ordinary_hold_wallet_v1(text,text,bigint,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.require_ordinary_hold_lease_v1(text,bigint,text,bigint,text,bytea) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_ordinary_order_hold_v1(text,bigint,text,bigint,text,text,bytea,bytea) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_ordinary_hold_commit_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1() FROM PUBLIC;
COMMIT;
