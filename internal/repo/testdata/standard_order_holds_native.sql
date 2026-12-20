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

-- Seed the exact resulting inventory of an already-booked partial fill under
-- owner control. No execute adapter or real order is claimed by this fixture.
BEGIN;
UPDATE bitdx_v2_authority.ordinary_order_holds_v1
 SET version=2,remaining_qty=200000000,filled_qty=200000000,risk_raw=20000000,fee_raw=4000000 WHERE order_id='order-a';
INSERT INTO bitdx_v2_authority.ordinary_position_holds_v1
 VALUES('fixture-lot','fixture-alice','local-release',11,'BTC-BI2XUSD','order-a',24000000);
COMMIT;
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
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1)=2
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
