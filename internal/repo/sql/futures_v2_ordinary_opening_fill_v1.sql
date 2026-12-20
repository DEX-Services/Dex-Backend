-- Wallet-owner candidate following futures_v2_ordinary_order_holds_v1.sql.
-- Default-off and unregistered: ordinary dual opening only, independently
-- pre-authorized zero execution fees on both legs. No closing cash settlement.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path = pg_catalog, bitdx_v2_authority, pg_temp;

-- Separate deterministic execution ID namespace; the existing reserve/cancel
-- ID and replay ledger cannot be reused for a fill.
ALTER TABLE bitdx_v2_authority.ordinary_hold_intents_v1
 ADD CONSTRAINT ordinary_holds_exclude_execution_effects_v1 CHECK(effect_id NOT LIKE 'book-%');

CREATE TABLE bitdx_v2_authority.ordinary_opening_fill_proofs_v1(
 evidence_id text PRIMARY KEY CHECK(evidence_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'),
 effect_id text NOT NULL UNIQUE CHECK(effect_id ~ '^book-[a-f0-9]{64}$'),
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 writer_id text NOT NULL, writer_generation bigint NOT NULL CHECK(writer_generation>0),
 trade_id text NOT NULL UNIQUE CHECK(trade_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'),
 candidate_digest bytea NOT NULL CHECK(octet_length(candidate_digest)=32),
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 buyer_order_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_order_holds_v1,
 buyer_user_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 buyer_version bigint NOT NULL CHECK(buyer_version>0), buyer_filled_before bigint NOT NULL CHECK(buyer_filled_before>=0),
 seller_order_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_order_holds_v1,
 seller_user_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 seller_version bigint NOT NULL CHECK(seller_version>0), seller_filled_before bigint NOT NULL CHECK(seller_filled_before>=0),
 maker_order_id text NOT NULL, taker_order_id text NOT NULL,
 qty_raw bigint NOT NULL CHECK(qty_raw>0), price_raw bigint NOT NULL CHECK(price_raw>0),
 executed_at_rfc3339 text NOT NULL CHECK(executed_at_rfc3339 ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z$'),
 expires_at timestamptz NOT NULL, source_ref text NOT NULL CHECK(source_ref<>''),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol),
 CHECK(buyer_order_id<>seller_order_id AND buyer_user_id<>seller_user_id
   AND maker_order_id<>taker_order_id AND maker_order_id IN(buyer_order_id,seller_order_id)
   AND taker_order_id IN(buyer_order_id,seller_order_id))
);
ALTER TABLE bitdx_v2_authority.ordinary_position_holds_v1
 ADD COLUMN fill_evidence_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_opening_fill_proofs_v1,
 ADD COLUMN qty_raw bigint NOT NULL CHECK(qty_raw>0),
 ADD COLUMN entry_price_raw bigint NOT NULL CHECK(entry_price_raw>0),
 ADD COLUMN position_risk_raw bigint NOT NULL CHECK(position_risk_raw>0),
 ADD COLUMN position_fee_raw bigint NOT NULL CHECK(position_fee_raw>=0),
 ADD CONSTRAINT ordinary_position_hold_components_v1
    CHECK(position_locked_raw=position_risk_raw::numeric+position_fee_raw);

CREATE TABLE bitdx_v2_authority.ordinary_opening_fill_receipts_v1(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_opening_fill_proofs_v1(effect_id),
 evidence_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_opening_fill_proofs_v1,
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 writer_id text NOT NULL, generation bigint NOT NULL, trade_id text NOT NULL UNIQUE,
 candidate_digest bytea NOT NULL CHECK(octet_length(candidate_digest)=32),
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 executed_at_rfc3339 text NOT NULL,
 buyer_version bigint NOT NULL, seller_version bigint NOT NULL,
 buyer_total numeric(38,0) NOT NULL, buyer_locked_before numeric(38,0) NOT NULL, buyer_locked_after numeric(38,0) NOT NULL,
 seller_total numeric(38,0) NOT NULL, seller_locked_before numeric(38,0) NOT NULL, seller_locked_after numeric(38,0) NOT NULL,
 receipt jsonb NOT NULL, committed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK (buyer_locked_after>=0 AND buyer_locked_after<=buyer_locked_before AND buyer_locked_before<=buyer_total
    AND seller_locked_after>=0 AND seller_locked_after<=seller_locked_before AND seller_locked_before<=seller_total)
);
CREATE VIEW bitdx_v2_authority.ordinary_opening_fill_outbox_v1 WITH (security_barrier=true) AS
SELECT DISTINCT effect_id,evidence_id,release_ref,release_epoch,symbol,writer_id,generation,trade_id,candidate_digest,
 command_digest,executed_at_rfc3339,receipt FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1;
CREATE TRIGGER ordinary_opening_fill_proofs_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_opening_fill_proofs_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_opening_fill_receipts_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_opening_fill_receipts_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE CONSTRAINT TRIGGER ordinary_opening_fill_fence_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_opening_fill_receipts_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_hold_commit_v1();

CREATE TYPE bitdx_v2_authority.ordinary_opening_leg_result_v1 AS (
 version bigint, wallet_total numeric, locked_before numeric, locked_after numeric
);

-- Private transaction step. Invoked only after both canonical owners and the
-- exact persisted, immutable fill were locked and authorized by the outer helper.
CREATE FUNCTION bitdx_v2_authority.apply_ordinary_opening_leg_v1(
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
 left_qty bigint; left_notional numeric; left_risk numeric := 0; left_fee numeric := 0;
 entry_notional numeric; entry_risk numeric; entry_fee numeric;
 wallet_total numeric; wallet_locked numeric; known_locked numeric; new_locked numeric;
BEGIN
 SELECT * INTO own FROM bitdx_v2_authority.ordinary_order_holds_v1
 WHERE order_id=oid AND user_id=account AND release_ref=p.release_ref AND release_epoch=p.release_epoch
   AND symbol=p.symbol AND state='OPEN' AND version=old_version AND filled_qty=old_filled FOR UPDATE;
 IF NOT FOUND OR own.side<>expected_side OR own.remaining_qty<p.qty_raw OR own.version=9223372036854775807 OR own.opening_raw<>0 THEN
    RAISE EXCEPTION 'opening fill ownership, remaining quantity or version mismatch' USING ERRCODE='P8701';
 END IF;
 SELECT * INTO STRICT terms FROM bitdx_v2_authority.ordinary_hold_intents_v1 WHERE effect_id=own.reserve_effect_id;
 IF terms.action<>'reserve' OR terms.order_id<>oid OR terms.user_id<>account OR terms.symbol<>p.symbol OR terms.side<>expected_side
    OR terms.release_ref<>p.release_ref OR terms.release_epoch<>p.release_epoch OR terms.policy_id<>own.policy_id
    OR terms.maker_rate<>0 OR terms.taker_rate<>0 OR p.price_raw>terms.ceiling_raw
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
 left_qty := own.remaining_qty-p.qty_raw;
 IF left_qty>0 THEN
   left_notional := div(left_qty::numeric*terms.ceiling_raw+9999999999,10000000000);
   left_risk := div(left_notional+terms.leverage-1,terms.leverage);
   left_fee := div(left_notional*terms.reserve_rate+99999999,100000000);
 END IF;
 -- Per-component comparison prevents paying dust from a different reserve.
 IF entry_notional<=0 OR entry_risk<=0 OR entry_risk+left_risk>own.risk_raw OR entry_fee+left_fee>own.fee_raw THEN
    RAISE EXCEPTION 'new lots and remaining order exceed actual owned hold' USING ERRCODE='P8702';
 END IF;
 new_locked := wallet_locked-own.risk_raw-own.fee_raw+entry_risk+entry_fee+left_risk+left_fee;
 INSERT INTO bitdx_v2_authority.ordinary_position_holds_v1
    (lot_id,user_id,release_ref,release_epoch,symbol,origin_order_id,position_locked_raw,
     fill_evidence_id,qty_raw,entry_price_raw,position_risk_raw,position_fee_raw)
 VALUES(p.trade_id||':'||expected_side,account,p.release_ref,p.release_epoch,p.symbol,oid,
    entry_risk+entry_fee,p.evidence_id,p.qty_raw,p.price_raw,entry_risk,entry_fee);
 UPDATE bitdx_v2_authority.ordinary_order_holds_v1 SET version=own.version+1,
  remaining_qty=left_qty, filled_qty=own.filled_qty+p.qty_raw, risk_raw=left_risk,fee_raw=left_fee,
  state=CASE WHEN left_qty=0 THEN 'FILLED' ELSE 'OPEN' END WHERE order_id=oid;
 INSERT INTO bitdx_v2_authority.ordinary_hold_balance_permits_v1
 VALUES(pg_current_xact_id(),account,wallet_total,wallet_locked,new_locked);
 UPDATE public.user_balances SET "BI2XUSD_locked"=new_locked,updated_at=clock_timestamp()
 WHERE user_id=account AND market_type='FUTURES';
 RETURN ROW(own.version+1,wallet_total,wallet_locked,new_locked);
END $leg$;

CREATE FUNCTION bitdx_v2_authority.apply_ordinary_opening_fill_v1(rel text, epoch bigint, book text,
 generation_arg bigint, writer text, effect text, payload bytea, token bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $apply$
DECLARE
 p bitdx_v2_authority.ordinary_opening_fill_proofs_v1%ROWTYPE;
 old bitdx_v2_authority.ordinary_opening_fill_receipts_v1%ROWTYPE;
 buy bitdx_v2_authority.ordinary_opening_leg_result_v1;
 sell bitdx_v2_authority.ordinary_opening_leg_result_v1;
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
 result := jsonb_build_object('effectId',effect,'kind','execute','symbol',book,'evidenceId',p.evidence_id,
   'version',1,'replayed',false,'status','applied','revenueRaw',0,'recoveredProfitRaw',0,'treasuryRaw',0,'unfundedRaw',0);
 INSERT INTO bitdx_v2_authority.ordinary_opening_fill_receipts_v1 VALUES(effect,p.evidence_id,rel,epoch,book,writer,generation_arg,
    p.trade_id,p.candidate_digest,digest,token,p.executed_at_rfc3339,buy.version,sell.version,
    buy.wallet_total,buy.locked_before,buy.locked_after,sell.wallet_total,sell.locked_before,sell.locked_after,result);
 RETURN result;
END $apply$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_opening_fill_proofs_v1,
 bitdx_v2_authority.ordinary_opening_fill_receipts_v1, bitdx_v2_authority.ordinary_opening_fill_outbox_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_ordinary_opening_leg_v1(bitdx_v2_authority.ordinary_opening_fill_proofs_v1,boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_ordinary_opening_fill_v1(text,bigint,text,bigint,text,text,bytea,bytea) FROM PUBLIC;
COMMIT;
