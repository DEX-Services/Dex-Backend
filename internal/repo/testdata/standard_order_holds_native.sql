CREATE SCHEMA fixture;
GRANT USAGE ON SCHEMA fixture TO bitdx_futures_v2_wallet_authority,bitdx_hold_fixture_legacy,bitdx_hold_fixture_caller;
GRANT CREATE ON SCHEMA fixture TO bitdx_futures_v2_wallet_authority;
CREATE TABLE fixture.inputs(id text PRIMARY KEY, wire bytea NOT NULL, token bytea NOT NULL DEFAULT sha256('opaque-local-wallet-lease'::bytea));
GRANT SELECT,INSERT ON fixture.inputs TO bitdx_futures_v2_wallet_authority;
CREATE FUNCTION fixture.assert_true(ok bool, label text) RETURNS void LANGUAGE plpgsql AS $assert$
BEGIN
 IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAILED: %',label; END IF;
 RAISE NOTICE 'PASS: %',label;
END $assert$;
CREATE FUNCTION fixture.effect(id_arg text, generation bigint DEFAULT 7, writer text DEFAULT 'fixture-writer')
RETURNS jsonb LANGUAGE sql AS $$
 SELECT bitdx_v2_authority.apply_ordinary_order_hold_v1('local-release',11,'BTC-BI2XUSD',generation,writer,id,wire,token)
 FROM fixture.inputs WHERE id=id_arg;
$$;
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
VALUES('local-release',11,'BTC-BI2XUSD','fixture-writer',7,sha256('opaque-local-wallet-lease'::bytea),
   clock_timestamp()+interval '2 hours',clock_timestamp()+interval '30 minutes',true);
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-alice','local-release',11,'local-drained-account-proof-a');
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-bob','local-release',11,'local-drained-account-proof-b');
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-race','local-release',11,'local-drained-account-proof-r');
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-seller','local-release',11,'local-drained-account-proof-s');
DO $$
BEGIN
 BEGIN
 PERFORM bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-legacy','local-release',11,'local-legacy-still-has-hold');
 RAISE EXCEPTION 'unmigrated legacy wallet entered cohort';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: legacy locked wallet cannot enroll'; END;
END $$;
INSERT INTO fixture.inputs(id,wire)
SELECT id,convert_to(jsonb_build_object('version',2,'kind','reserve','effectId',id,'symbol','BTC-BI2XUSD',
  'orderId',oid,'userId',uid,'policyId','signed-policy-a','qtyRaw',400000000,
  'limitPriceRaw',10000000000,'maxPriceRaw',10000000000,'leverage',10,'side','LONG',
  'timeInForce','GTC','riskRaw',risk,'feeRaw',8000000)::text,'UTF8')
FROM (VALUES ('reserve-pass','order-a','fixture-alice',40000000),('reserve-bad-policy','order-u','fixture-alice',39000000),
   ('reserve-unfunded','order-b','fixture-bob',40000000),('reserve-late','order-z','fixture-alice',40000000),
   ('reserve-wrong-fence','order-q','fixture-alice',40000000),('reserve-missing-proof','order-w','fixture-alice',40000000),
   ('reserve-race-one','race-one','fixture-race',40000000),('reserve-race-two','race-two','fixture-race',40000000)) AS s(id,oid,uid,risk);
INSERT INTO fixture.inputs(id,wire)
SELECT id,convert_to(jsonb_build_object('version',2,'kind','cancel','effectId',id,'symbol','BTC-BI2XUSD',
  'orderId','order-a','userId',uid,'expectedVersion',v)::text,'UTF8')
FROM (VALUES ('cancel-stale','fixture-alice',1),('cancel-wrong-owner','fixture-bob',2),
             ('cancel-pass','fixture-alice',2)) AS s(id,uid,v);
INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
  policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
SELECT id,'local-release',11,'BTC-BI2XUSD',payload->>'userId',payload->>'orderId','reserve',0,sha256(wire),
 clock_timestamp()+interval '30 minutes','fixture-proof-'||id,'signed-policy-a',
 400000000,10000000000,10000000000,10,'LONG',50,0,0,2000000,500000
FROM (SELECT id,wire,convert_from(wire,'UTF8')::jsonb AS payload FROM fixture.inputs
      WHERE id LIKE 'reserve-%' AND id<>'reserve-missing-proof') s;
INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref)
SELECT id,'local-release',11,'BTC-BI2XUSD',payload->>'userId','order-a','cancel',(payload->>'expectedVersion')::bigint,
 sha256(wire),clock_timestamp()+interval '30 minutes','fixture-proof-'||id
FROM (SELECT id,wire,convert_from(wire,'UTF8')::jsonb AS payload FROM fixture.inputs WHERE id LIKE 'cancel-%') s;

BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$
BEGIN
 BEGIN
 PERFORM fixture.effect('reserve-bad-policy'); RAISE EXCEPTION 'underquoted risk was accepted';
 EXCEPTION WHEN SQLSTATE 'P8703' THEN RAISE NOTICE 'PASS: canonical wallet policy recomputes margin'; END;
 BEGIN
 PERFORM fixture.effect('reserve-missing-proof'); RAISE EXCEPTION 'missing owned intent accepted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: missing authoritative intent denied'; END;
 BEGIN
 PERFORM fixture.effect('reserve-unfunded'); RAISE EXCEPTION 'unfunded hold committed';
 EXCEPTION WHEN SQLSTATE 'P8702' THEN RAISE NOTICE 'PASS: unfunded hold denied'; END;
 BEGIN
 PERFORM fixture.effect('reserve-wrong-fence',7,'wrong-writer'); RAISE EXCEPTION 'wrong writer admitted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: exact lease and writer required'; END;
END $$;
SELECT fixture.assert_true(NOT EXISTS (SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1), 'failed requests did not create holds');
SELECT fixture.assert_true((fixture.effect('reserve-pass')->>'version')::int=1, 'fresh native reserve recorded');
INSERT INTO fixture.inputs(id,wire)
SELECT 'reserve-seller',convert_to(jsonb_build_object('version',2,'kind','reserve','effectId','reserve-seller',
 'symbol','BTC-BI2XUSD','orderId','seller-a','userId','fixture-seller','policyId','signed-policy-seller',
 'qtyRaw',200000000,'limitPriceRaw',10000000000,'maxPriceRaw',10000000000,'leverage',10,'side','SHORT',
 'timeInForce','GTC','riskRaw',20000000,'feeRaw',4000000)::text,'UTF8');
INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
  policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
SELECT id,'local-release',11,'BTC-BI2XUSD','fixture-seller','seller-a','reserve',0,sha256(wire),
 clock_timestamp()+interval '30 minutes','fixture-proof-reserve-seller','signed-policy-seller',
 200000000,10000000000,10000000000,10,'SHORT',50,0,0,2000000,500000
FROM fixture.inputs WHERE id='reserve-seller';
SELECT fixture.assert_true((fixture.effect('reserve-seller')->>'version')::int=1, 'opposing seller reserve recorded');
COMMIT;
SELECT fixture.assert_true("BI2XUSD"=100000000 AND "BI2XUSD_locked"=48000000,'funded reserve locked 48 BI2XUSD without debiting total')
FROM public.user_balances WHERE user_id='fixture-alice' AND market_type='FUTURES';

RESET ROLE;
SET ROLE bitdx_hold_fixture_caller;
SELECT fixture.assert_true(NOT has_function_privilege(current_user,
 'bitdx_v2_authority.apply_ordinary_order_hold_v1(text,bigint,text,bigint,text,text,bytea,bytea)','EXECUTE'),
 'no direct matcher/caller grant');
RESET ROLE;
SET ROLE bitdx_hold_fixture_legacy;
DO $$
BEGIN
 BEGIN
 UPDATE public.user_balances SET "BI2XUSD_locked"=0 WHERE user_id='fixture-alice' AND market_type='FUTURES';
 RAISE EXCEPTION 'legacy released V2 hold';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: legacy cannot release V2 aggregate cash'; END;
 BEGIN
 DELETE FROM public.user_balances WHERE user_id='fixture-alice' AND market_type='FUTURES';
 RAISE EXCEPTION 'legacy removed V2 wallet';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: legacy cannot delete V2 custody'; END;
 UPDATE public.user_balances SET "BI2XUSD"="BI2XUSD"+1 WHERE user_id='fixture-alice' AND market_type='SPOT';
 PERFORM fixture.assert_true(FOUND,'legacy SPOT not enrolled or blocked');
 UPDATE public.user_balances SET "BI2XUSD_locked"=101 WHERE user_id='fixture-legacy' AND market_type='FUTURES';
 PERFORM fixture.assert_true(FOUND,'unenrolled legacy FUTURES not blocked');
END $$;
RESET ROLE;
SET ROLE bitdx_futures_v2_wallet_authority;

-- Only the independent joint proof is provisioned. The wallet operation
-- itself must consume both orders and construct the two genuine position holds.
INSERT INTO fixture.inputs(id,wire)
SELECT 'book-'||repeat(prefix,64),convert_to(jsonb_build_object('version',2,'kind','execute',
'effectId','book-'||repeat(prefix,64),'symbol','BTC-BI2XUSD','evidenceId',evidence)::text,'UTF8')
FROM (VALUES ('1','proof-native-half-fill'),('2','proof-native-stale-second-leg'),
             ('3','proof-native-price-disagrees'),('4','proof-does-not-exist')) p(prefix,evidence);
INSERT INTO bitdx_v2_authority.ordinary_opening_fill_proofs_v1
 (evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,trade_id,candidate_digest,command_digest,
 buyer_order_id,buyer_user_id,buyer_version,buyer_filled_before,seller_order_id,seller_user_id,seller_version,seller_filled_before,
 maker_order_id,taker_order_id,qty_raw,price_raw,executed_at_rfc3339,expires_at,source_ref)
SELECT convert_from(x.wire,'UTF8')::jsonb->>'evidenceId',x.id,'local-release',11,'BTC-BI2XUSD','fixture-writer',7,
 'native-trade-'||f.prefix,sha256(convert_to('candidate-for-'||f.prefix,'UTF8')),sha256(x.wire),
 'order-a','fixture-alice',1,0,'seller-a','fixture-seller',f.seller_version,0,'order-a','seller-a',
 200000000,f.trade_price,to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
 clock_timestamp()+interval '30 minutes','native-independent-proof-'||f.prefix
FROM fixture.inputs x JOIN (VALUES ('1',1,10000000000),('2',2,10000000000),('3',1,10100000000)) f(prefix,seller_version,trade_price)
  ON x.id='book-'||repeat(f.prefix,64);
RESET ROLE;
SET ROLE bitdx_futures_v2_wallet_authority;
CREATE FUNCTION fixture.fill(prefix text) RETURNS jsonb LANGUAGE sql
 SET search_path=pg_catalog, fixture, pg_temp AS $$
 SELECT bitdx_v2_authority.apply_ordinary_opening_fill_v1('local-release',11,'BTC-BI2XUSD',7,'fixture-writer',id,wire,token)
 FROM fixture.inputs WHERE id='book-'||repeat(prefix,64)
$$;
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$
BEGIN
 BEGIN
 PERFORM fixture.fill('2'); RAISE EXCEPTION 'mismatched seller version was filled';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: stale second-leg CAS rolled back first leg too'; END;
 BEGIN
 PERFORM fixture.fill('3'); RAISE EXCEPTION 'out-of-limit fill was applied';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: fill price outside owned order limit rejected'; END;
 BEGIN
 PERFORM fixture.fill('4'); RAISE EXCEPTION 'fill with no joint proof was applied';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: fill with no authoritative proof rejected'; END;
END $$;
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1)=0
 AND EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id='order-a' AND version=1 AND filled_qty=0)
 AND EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id='seller-a' AND version=1 AND filled_qty=0),
 'failed joint matches left both original orders and cash untouched');
SELECT fixture.assert_true((fixture.fill('1')->>'evidenceId')='proof-native-half-fill',
 'native audited 2-unit opening fill applied to BUY and SELL');
COMMIT;
SELECT fixture.assert_true(
 EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id='order-a'
        AND version=2 AND state='OPEN' AND remaining_qty=200000000 AND filled_qty=200000000 AND risk_raw=20000000 AND fee_raw=4000000)
 AND EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id='seller-a'
        AND version=2 AND state='FILLED' AND remaining_qty=0 AND filled_qty=200000000 AND risk_raw=0 AND fee_raw=0)
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1
  WHERE fill_evidence_id='proof-native-half-fill' AND qty_raw=200000000 AND position_locked_raw=24000000)=2
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1 WHERE evidence_id='proof-native-half-fill')=1,
 'half filled BUY, fully filled SELL, two owned positions locked 24 each and one immutable outbox');
SELECT fixture.assert_true(buyer_total=100000000 AND buyer_locked_before=48000000 AND buyer_locked_after=48000000
 AND seller_total=100000000 AND seller_locked_before=24000000 AND seller_locked_after=24000000,
 'both cash totals conserved and pre-funded collateral reclassified, not minted')
FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 WHERE evidence_id='proof-native-half-fill';
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$
BEGIN
 BEGIN
 PERFORM fixture.effect('cancel-stale'); RAISE EXCEPTION 'stale cancel accepted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: version-1 cancel after partial denied'; END;
 BEGIN
 PERFORM fixture.effect('cancel-wrong-owner'); RAISE EXCEPTION 'wrong owner cancel accepted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: other wallet cannot cancel'; END;
END $$;
SELECT fixture.assert_true((fixture.effect('cancel-pass')->>'version')::int=3,'current owned order canceled');
COMMIT;
SELECT fixture.assert_true("BI2XUSD"=100000000 AND "BI2XUSD_locked"=24000000,'cancel released only remaining 24; position 24 retained')
 FROM public.user_balances WHERE user_id='fixture-alice' AND market_type='FUTURES';
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE user_id='fixture-alice')=2
 AND EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id='cancel-pass'
            AND locked_before=48000000 AND locked_after=24000000),'exact two immutable reconciled receipts');
RESET ROLE;

-- Disposable wrapper models an authorized standard caller approaching a private
-- wallet-owned function. Its deferred commit trigger must work after the
-- wrapper returns to an unprivileged caller. Never granted by the migration.
SET ROLE bitdx_futures_v2_wallet_authority;
CREATE FUNCTION fixture.caller_effect(id_arg text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER
 SET search_path=pg_catalog, fixture, pg_temp AS $$
 SELECT fixture.effect(id_arg)
$$;
REVOKE ALL ON FUNCTION fixture.caller_effect(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fixture.caller_effect(text) TO bitdx_hold_fixture_caller;
RESET ROLE;
