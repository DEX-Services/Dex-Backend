-- Explicit opt-in extension for approved ordinary opening fees only.
-- Wallet-owned, nonspendable escrow. No distribution or Treasury allocation.
-- Install after futures_v2_ordinary_opening_fill_v1.sql; never at service startup.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

ALTER TABLE bitdx_v2_authority.ordinary_hold_balance_permits_v1
 ADD COLUMN wallet_total_after numeric(38,0),
 ADD CONSTRAINT ordinary_hold_permit_no_mint_v1
  CHECK(wallet_total_after IS NULL OR wallet_total_after BETWEEN locked_after AND wallet_total);

CREATE TABLE bitdx_v2_authority.ordinary_opening_fee_escrows_v1 (
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 asset text NOT NULL CHECK(asset='BI2XUSD'),
 custody_ref text NOT NULL UNIQUE CHECK(custody_ref<>''),
 approval_ref text NOT NULL CHECK(approval_ref<>''),
 approved_until timestamptz NOT NULL, active boolean NOT NULL DEFAULT false,
 credited_raw numeric(38,0) NOT NULL DEFAULT 0 CHECK(credited_raw>=0),
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);

CREATE TABLE bitdx_v2_authority.ordinary_opening_fee_receipts_v1 (
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_opening_fill_receipts_v1,
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 custody_ref text NOT NULL, approval_ref text NOT NULL, asset text NOT NULL CHECK(asset='BI2XUSD'),
 buyer_user_id text NOT NULL, seller_user_id text NOT NULL,
 buyer_fee_raw bigint NOT NULL CHECK(buyer_fee_raw>=0), seller_fee_raw bigint NOT NULL CHECK(seller_fee_raw>=0),
 buyer_total_before numeric(38,0) NOT NULL, buyer_total_after numeric(38,0) NOT NULL,
 seller_total_before numeric(38,0) NOT NULL, seller_total_after numeric(38,0) NOT NULL,
 escrow_before numeric(38,0) NOT NULL, escrow_after numeric(38,0) NOT NULL,
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_opening_fee_escrows_v1,
 CHECK(buyer_user_id<>seller_user_id AND custody_ref NOT IN(buyer_user_id,seller_user_id)
   AND buyer_total_before-buyer_total_after=buyer_fee_raw AND buyer_total_after>=0
   AND seller_total_before-seller_total_after=seller_fee_raw AND seller_total_after>=0
   AND escrow_before>=0 AND escrow_after>escrow_before
   AND escrow_after-escrow_before=buyer_fee_raw::numeric+seller_fee_raw)
);
CREATE INDEX ordinary_opening_fee_receipts_scope_v1 ON bitdx_v2_authority.ordinary_opening_fee_receipts_v1(release_ref,release_epoch,symbol);

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_opening_fee_escrow_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $feeescrow$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.credited_raw<>0 THEN RAISE EXCEPTION 'fee escrow must start empty' USING ERRCODE='P8701'; END IF;
  RETURN NEW;
 END IF;
 IF TG_OP='DELETE' OR NEW.custody_ref<>OLD.custody_ref OR NEW.release_ref<>OLD.release_ref
    OR NEW.release_epoch<>OLD.release_epoch OR NEW.symbol<>OLD.symbol OR NEW.asset<>OLD.asset
    OR NEW.approval_ref<>OLD.approval_ref OR NEW.credited_raw<OLD.credited_raw THEN
  RAISE EXCEPTION 'nonspendable fee escrow is locked to its approval and cannot be drawn' USING ERRCODE='P8701';
 END IF;
 RETURN NEW;
END $feeescrow$;
CREATE TRIGGER ordinary_opening_fee_escrow_guard_v1 BEFORE INSERT OR UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_opening_fee_escrows_v1 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_opening_fee_escrow_v1();
CREATE TRIGGER ordinary_opening_fee_receipts_immutable_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_opening_fee_receipts_v1 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- A custody credit without its balanced fee audit cannot commit, even
-- if an authorized maintenance role executes a direct UPDATE by mistake.
CREATE FUNCTION bitdx_v2_authority.check_ordinary_opening_fee_balance_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $feebalance$
DECLARE sealed_total numeric; credit_total numeric;
BEGIN
 SELECT credited_raw INTO STRICT credit_total FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1
 WHERE release_ref=NEW.release_ref AND release_epoch=NEW.release_epoch AND symbol=NEW.symbol;
 SELECT coalesce(sum(buyer_fee_raw::numeric+seller_fee_raw),0) INTO sealed_total
 FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1
 WHERE release_ref=NEW.release_ref AND release_epoch=NEW.release_epoch AND symbol=NEW.symbol;
 IF sealed_total<>credit_total THEN
  RAISE EXCEPTION 'fee custody credit lacks a balanced audited settlement' USING ERRCODE='P8701';
 END IF;
 RETURN NULL;
END $feebalance$;
CREATE CONSTRAINT TRIGGER ordinary_opening_fee_balance_at_commit_v1 AFTER UPDATE
 ON bitdx_v2_authority.ordinary_opening_fee_escrows_v1 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
 WHEN (OLD.credited_raw IS DISTINCT FROM NEW.credited_raw)
 EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_opening_fee_balance_v1();

CREATE FUNCTION bitdx_v2_authority.check_ordinary_opening_fee_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $feecommit$
BEGIN
 PERFORM 1 FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1
 WHERE release_ref=NEW.release_ref AND release_epoch=NEW.release_epoch AND symbol=NEW.symbol
   AND asset=NEW.asset AND custody_ref=NEW.custody_ref AND approval_ref=NEW.approval_ref
   AND active AND approved_until>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'fee escrow custody approval expired before commit' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $feecommit$;
CREATE CONSTRAINT TRIGGER ordinary_opening_fee_escrow_at_commit_v1 AFTER INSERT
 ON bitdx_v2_authority.ordinary_opening_fee_receipts_v1 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_opening_fee_commit_v1();

ALTER TYPE bitdx_v2_authority.ordinary_opening_leg_result_v1 ADD ATTRIBUTE execution_fee_raw bigint;
ALTER TYPE bitdx_v2_authority.ordinary_opening_leg_result_v1 ADD ATTRIBUTE wallet_total_after numeric;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.guard_ordinary_hold_custody_v1()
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
    OR NEW.user_id<>OLD.user_id THEN
   RAISE EXCEPTION 'custody protected by standard V2 wallet' USING ERRCODE='P8701';
 END IF;
 DELETE FROM bitdx_v2_authority.ordinary_hold_balance_permits_v1
   WHERE tx_id=pg_current_xact_id() AND user_id=OLD.user_id
     AND wallet_total=OLD."BI2XUSD" AND coalesce(wallet_total_after,wallet_total)=NEW."BI2XUSD"
     AND locked_before=OLD."BI2XUSD_locked" AND locked_after=NEW."BI2XUSD_locked";
 IF NOT FOUND THEN RAISE EXCEPTION 'custody write not wallet authorized' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.apply_ordinary_opening_leg_v1(
 p bitdx_v2_authority.ordinary_opening_fill_proofs_v1, for_buyer boolean)
RETURNS bitdx_v2_authority.ordinary_opening_leg_result_v1 LANGUAGE plpgsql
SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $leg$
DECLARE
 own bitdx_v2_authority.ordinary_order_holds_v1%ROWTYPE;
 terms bitdx_v2_authority.ordinary_hold_intents_v1%ROWTYPE;
 account text := CASE WHEN for_buyer THEN p.buyer_user_id ELSE p.seller_user_id END;
 oid text := CASE WHEN for_buyer THEN p.buyer_order_id ELSE p.seller_order_id END;
 old_version bigint := CASE WHEN for_buyer THEN p.buyer_version ELSE p.seller_version END;
 old_filled bigint := CASE WHEN for_buyer THEN p.buyer_filled_before ELSE p.seller_filled_before END;
 expected_side text := CASE WHEN for_buyer THEN 'LONG' ELSE 'SHORT' END;
 left_qty bigint; left_notional numeric; left_risk numeric := 0; left_fee numeric := 0; left_opening numeric := 0;
 entry_notional numeric; entry_risk numeric; entry_fee numeric; trade_fee numeric; selected_rate bigint;
 wallet_total numeric; wallet_locked numeric; known_locked numeric; new_locked numeric; new_total numeric;
BEGIN
 SELECT * INTO own FROM bitdx_v2_authority.ordinary_order_holds_v1
 WHERE order_id=oid AND user_id=account AND release_ref=p.release_ref AND release_epoch=p.release_epoch
   AND symbol=p.symbol AND state='OPEN' AND version=old_version AND filled_qty=old_filled FOR UPDATE;
 IF NOT FOUND OR own.side<>expected_side OR own.remaining_qty<p.qty_raw OR own.version=9223372036854775807 THEN
    RAISE EXCEPTION 'opening fill ownership, remaining quantity or version mismatch' USING ERRCODE='P8701';
 END IF;
 SELECT * INTO STRICT terms FROM bitdx_v2_authority.ordinary_hold_intents_v1 WHERE effect_id=own.reserve_effect_id;
 IF terms.action<>'reserve' OR terms.order_id<>oid OR terms.user_id<>account OR terms.symbol<>p.symbol OR terms.side<>expected_side
    OR terms.release_ref<>p.release_ref OR terms.release_epoch<>p.release_epoch OR terms.policy_id<>own.policy_id
    OR p.price_raw>terms.ceiling_raw
    OR (oid=p.maker_order_id AND p.price_raw<>terms.limit_raw)
    OR (for_buyer AND p.price_raw>terms.limit_raw) OR (NOT for_buyer AND p.price_raw<terms.limit_raw) THEN
    RAISE EXCEPTION 'fill price or fee lane not authorized by original wallet policy' USING ERRCODE='P8701';
 END IF;
 IF EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_position_holds_v1 l JOIN bitdx_v2_authority.ordinary_order_holds_v1 o
       ON o.order_id=l.origin_order_id WHERE l.user_id=account AND l.symbol=p.symbol AND o.side<>expected_side) THEN
    RAISE EXCEPTION 'opposite position requires a closing settlement lane' USING ERRCODE='P8701';
 END IF;
 SELECT "BI2XUSD","BI2XUSD_locked" INTO STRICT wallet_total,wallet_locked FROM public.user_balances
   WHERE user_id=account AND market_type='FUTURES' FOR UPDATE;
 SELECT COALESCE(sum(risk_raw::numeric+fee_raw+opening_raw),0)
            + (SELECT COALESCE(sum(position_locked_raw),0) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id=account)
   INTO known_locked FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE user_id=account AND state='OPEN';
 IF wallet_locked<>known_locked OR wallet_locked<0 OR wallet_total<wallet_locked THEN
    RAISE EXCEPTION 'opening fill custody is not reconciled' USING ERRCODE='P8701';
 END IF;
 entry_notional := div(p.qty_raw::numeric*p.price_raw,10000000000);
 entry_risk := div(entry_notional+terms.leverage-1,terms.leverage);
 entry_fee := div(entry_notional*terms.reserve_rate+99999999,100000000);
 selected_rate := CASE WHEN oid=p.maker_order_id THEN terms.maker_rate ELSE terms.taker_rate END;
 trade_fee := div(entry_notional*selected_rate+99999999,100000000);
 left_qty := own.remaining_qty-p.qty_raw;
 IF left_qty>0 THEN
   left_notional := div(left_qty::numeric*terms.ceiling_raw+9999999999,10000000000);
   left_risk := div(left_notional+terms.leverage-1,terms.leverage);
   left_fee := div(left_notional*terms.reserve_rate+99999999,100000000);
   left_opening := div(left_notional*greatest(terms.maker_rate,terms.taker_rate)+99999999,100000000);
 END IF;
 -- Per-component comparison prevents paying dust from a different reserve.
 IF entry_notional<=0 OR entry_risk<=0 OR entry_risk+left_risk>own.risk_raw OR entry_fee+left_fee>own.fee_raw
    OR trade_fee+left_opening>own.opening_raw THEN
    RAISE EXCEPTION 'new lots and remaining order exceed actual owned hold' USING ERRCODE='P8702';
 END IF;
 new_locked := wallet_locked-own.risk_raw-own.fee_raw-own.opening_raw+entry_risk+entry_fee+left_risk+left_fee+left_opening;
 new_total := wallet_total-trade_fee;
 IF new_locked<0 OR new_locked>new_total THEN
    RAISE EXCEPTION 'opening fee would overdraw cash or collateral' USING ERRCODE='P8702';
 END IF;
 INSERT INTO bitdx_v2_authority.ordinary_position_holds_v1
    (lot_id,user_id,release_ref,release_epoch,symbol,origin_order_id,position_locked_raw,
     fill_evidence_id,qty_raw,entry_price_raw,position_risk_raw,position_fee_raw)
 VALUES(p.trade_id||':'||expected_side,account,p.release_ref,p.release_epoch,p.symbol,oid,
    entry_risk+entry_fee,p.evidence_id,p.qty_raw,p.price_raw,entry_risk,entry_fee);
 UPDATE bitdx_v2_authority.ordinary_order_holds_v1 SET version=own.version+1,
  remaining_qty=left_qty, filled_qty=own.filled_qty+p.qty_raw, risk_raw=left_risk,fee_raw=left_fee,opening_raw=left_opening,
  state=CASE WHEN left_qty=0 THEN 'FILLED' ELSE 'OPEN' END WHERE order_id=oid;
 INSERT INTO bitdx_v2_authority.ordinary_hold_balance_permits_v1
 VALUES(pg_current_xact_id(),account,wallet_total,wallet_locked,new_locked,new_total);
 UPDATE public.user_balances SET "BI2XUSD"=new_total,"BI2XUSD_locked"=new_locked,updated_at=clock_timestamp()
 WHERE user_id=account AND market_type='FUTURES';
 RETURN ROW(own.version+1,wallet_total,wallet_locked,new_locked,trade_fee::bigint,new_total);
END $leg$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.apply_ordinary_opening_fill_v1(rel text, epoch bigint, book text,
 generation_arg bigint, writer text, effect text, payload bytea, token bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $apply$
DECLARE
 p bitdx_v2_authority.ordinary_opening_fill_proofs_v1%ROWTYPE;
 old bitdx_v2_authority.ordinary_opening_fill_receipts_v1%ROWTYPE;
 buy bitdx_v2_authority.ordinary_opening_leg_result_v1;
 sell bitdx_v2_authority.ordinary_opening_leg_result_v1;
 escrow bitdx_v2_authority.ordinary_opening_fee_escrows_v1%ROWTYPE;
 total_fee numeric; known_escrow numeric;
 digest bytea; result jsonb; owned_count int;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable'
    OR effect IS NULL OR effect !~ '^book-[a-f0-9]{64}$' OR payload IS NULL
    OR octet_length(payload)>16384 OR token IS NULL OR octet_length(token)<>32 THEN
   RAISE EXCEPTION 'invalid ordinary opening fill request' USING ERRCODE='P8703';
 END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,epoch,book,generation_arg,writer,token);
 digest := sha256(payload);
 SELECT * INTO old FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 WHERE effect_id=effect;
 IF FOUND THEN
   IF old.release_ref<>rel OR old.release_epoch<>epoch OR old.symbol<>book OR old.command_digest<>digest
       OR old.generation>generation_arg OR (old.generation=generation_arg AND old.writer_id<>writer) THEN
     RAISE EXCEPTION 'changed ordinary opening fill replay' USING ERRCODE='P8701';
   END IF;
   IF (old.receipt->>'revenueRaw')::bigint>0 AND NOT EXISTS
      (SELECT FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1
       WHERE effect_id=effect AND release_ref=rel AND release_epoch=epoch AND symbol=book
         AND buyer_fee_raw::numeric+seller_fee_raw=(old.receipt->>'revenueRaw')::bigint) THEN
      RAISE EXCEPTION 'gross fee receipt is not reconciled' USING ERRCODE='P8701';
   END IF;
   RETURN jsonb_set(old.receipt,'{replayed}','true'::jsonb);
 END IF;
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1
 WHERE release_ref=rel AND release_epoch=epoch AND symbol=book AND writer_id=writer AND writer_generation=generation_arg
   AND effect_id=effect AND command_digest=digest AND expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independent joint match proof missing' USING ERRCODE='P8701'; END IF;
 IF convert_from(payload,'UTF8')::jsonb IS DISTINCT FROM jsonb_build_object('version',2,'kind','execute','effectId',effect,
     'symbol',book,'evidenceId',p.evidence_id) OR p.executed_at_rfc3339::timestamptz>clock_timestamp() THEN
   RAISE EXCEPTION 'execute command or timestamp differs from opening proof' USING ERRCODE='P8703';
 END IF;
 -- Different markets can share a wallet. Lock cohorts in the same order for
 -- every opening and hold; no negative balance or partial matched leg can commit.
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1
 WHERE release_ref=rel AND release_epoch=epoch AND user_id IN (p.buyer_user_id,p.seller_user_id)
 ORDER BY user_id FOR UPDATE;
 GET DIAGNOSTICS owned_count=ROW_COUNT;
 IF owned_count<>2 THEN RAISE EXCEPTION 'both owned Futures wallets required' USING ERRCODE='P8701'; END IF;
 buy := bitdx_v2_authority.apply_ordinary_opening_leg_v1(p,true);
 sell := bitdx_v2_authority.apply_ordinary_opening_leg_v1(p,false);
 total_fee := buy.execution_fee_raw::numeric + sell.execution_fee_raw;
 IF total_fee>9223372036854775807 THEN
   RAISE EXCEPTION 'opening fee outside canonical receipt precision' USING ERRCODE='P8703';
 END IF;
 IF total_fee>0 THEN
   SELECT * INTO escrow FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1
   WHERE release_ref=rel AND release_epoch=epoch AND symbol=book AND asset='BI2XUSD'
     AND active AND approved_until>clock_timestamp() FOR UPDATE;
   IF NOT FOUND OR escrow.custody_ref IN(p.buyer_user_id,p.seller_user_id) THEN
      RAISE EXCEPTION 'independent opening fee escrow not authorized' USING ERRCODE='P8701';
   END IF;
   SELECT coalesce(sum(buyer_fee_raw::numeric+seller_fee_raw),0) INTO known_escrow
   FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1 WHERE release_ref=rel AND release_epoch=epoch AND symbol=book;
   IF escrow.credited_raw<>known_escrow THEN
      RAISE EXCEPTION 'fee escrow ledger does not reconcile' USING ERRCODE='P8701';
   END IF;
   UPDATE bitdx_v2_authority.ordinary_opening_fee_escrows_v1 SET credited_raw=escrow.credited_raw+total_fee
      WHERE release_ref=rel AND release_epoch=epoch AND symbol=book;
 END IF;
 result := jsonb_build_object('effectId',effect,'kind','execute','symbol',book,'evidenceId',p.evidence_id,
   'version',1,'replayed',false,'status','applied','revenueRaw',total_fee,'recoveredProfitRaw',0,'treasuryRaw',0,'unfundedRaw',0);
 INSERT INTO bitdx_v2_authority.ordinary_opening_fill_receipts_v1 VALUES(effect,p.evidence_id,rel,epoch,book,writer,generation_arg,
    p.trade_id,p.candidate_digest,digest,token,p.executed_at_rfc3339,buy.version,sell.version,
    buy.wallet_total,buy.locked_before,buy.locked_after,sell.wallet_total,sell.locked_before,sell.locked_after,result);
 IF total_fee>0 THEN
    INSERT INTO bitdx_v2_authority.ordinary_opening_fee_receipts_v1 VALUES(effect,rel,epoch,book,
       escrow.custody_ref,escrow.approval_ref,escrow.asset,p.buyer_user_id,p.seller_user_id,
       buy.execution_fee_raw,sell.execution_fee_raw,buy.wallet_total,buy.wallet_total_after,
       sell.wallet_total,sell.wallet_total_after,escrow.credited_raw,escrow.credited_raw+total_fee);
 END IF;
 RETURN result;
END $apply$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_opening_fee_escrows_v1,
 bitdx_v2_authority.ordinary_opening_fee_receipts_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_opening_fee_escrow_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_ordinary_opening_fee_balance_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_ordinary_opening_fee_commit_v1() FROM PUBLIC;
COMMIT;
