-- Third opt-in migration is installed on the disposable standard wallet only.
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES
 ('fixture-fee-buyer','FUTURES',100000000,0),('fixture-fee-seller','FUTURES',100000000,0);
-- Stand-ins establish separation: custody funds existing outside the new ledger
-- cannot be touched by the escrow, and no general Treasury funds get the credit.
CREATE TABLE public.platform_treasury_balances(asset text PRIMARY KEY,available_raw numeric(38,0) NOT NULL);
CREATE TABLE public.fixture_ordinary_clearing_custody(symbol text PRIMARY KEY, available_raw numeric(38,0) NOT NULL);
INSERT INTO public.platform_treasury_balances VALUES('BI2XUSD',777777);
INSERT INTO public.fixture_ordinary_clearing_custody VALUES('BTC-BI2XUSD',555555);
SET ROLE bitdx_futures_v2_wallet_authority;
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-fee-buyer','local-release',11,'local-fee-buyer-cutover');
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-fee-seller','local-release',11,'local-fee-seller-cutover');
INSERT INTO fixture.inputs(id,wire)
SELECT 'fee-reserve-'||side,convert_to(jsonb_build_object('version',2,'kind','reserve','effectId','fee-reserve-'||side,
 'symbol','BTC-BI2XUSD','orderId','fee-order-'||side,'userId',uid,'policyId','vetted-rate-'||side,
 'qtyRaw',200000000,'limitPriceRaw',10000000100,'maxPriceRaw',10000000100,'leverage',10,'side',side,
 'timeInForce','GTC','riskRaw',20000001,'feeRaw',4000001,'openingRaw',90001)::text,'UTF8')
FROM (VALUES ('LONG','fixture-fee-buyer'),('SHORT','fixture-fee-seller')) f(side,uid);
INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
  policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
SELECT id,'local-release',11,'BTC-BI2XUSD',p->>'userId',p->>'orderId','reserve',0,sha256(wire),
 clock_timestamp()+interval '30 minutes','synthetic-independently-approved-vetting-'||(p->>'side'),p->>'policyId',
 200000000,10000000100,10000000100,10,p->>'side',50,CASE WHEN p->>'side'='LONG' THEN 25000 ELSE 15000 END,
 45000,2000000,500000
FROM (SELECT id,wire,convert_from(wire,'UTF8')::jsonb AS p FROM fixture.inputs WHERE id LIKE 'fee-reserve-%') w;
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true((fixture.effect('fee-reserve-LONG')->>'version')::int=1,'buyer reserved risk, contingent fee and opening fee');
SELECT fixture.assert_true((fixture.effect('fee-reserve-SHORT')->>'version')::int=1,'seller reserved risk, contingent fee and opening fee');
COMMIT;
INSERT INTO fixture.inputs(id,wire)
SELECT 'book-'||repeat('f',64),convert_to(jsonb_build_object('version',2,'kind','execute',
'effectId','book-'||repeat('f',64),'symbol','BTC-BI2XUSD','evidenceId','proof-native-escrow-fees')::text,'UTF8');
INSERT INTO bitdx_v2_authority.ordinary_opening_fill_proofs_v1
 (evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,trade_id,candidate_digest,command_digest,
 buyer_order_id,buyer_user_id,buyer_version,buyer_filled_before,seller_order_id,seller_user_id,seller_version,seller_filled_before,
 maker_order_id,taker_order_id,qty_raw,price_raw,executed_at_rfc3339,expires_at,source_ref)
SELECT 'proof-native-escrow-fees',id,'local-release',11,'BTC-BI2XUSD','fixture-writer',7,
 'native-fee-trade',sha256(convert_to('native-fee-candidate','UTF8')),sha256(wire),
 'fee-order-LONG','fixture-fee-buyer',1,0,'fee-order-SHORT','fixture-fee-seller',1,0,'fee-order-LONG','fee-order-SHORT',
 200000000,10000000100,to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
 clock_timestamp()+interval '30 minutes','synthetic-independent-fee-joint-proof'
FROM fixture.inputs WHERE id='book-'||repeat('f',64);
CREATE FUNCTION fixture.fee_effect() RETURNS jsonb LANGUAGE SQL
 SET search_path=pg_catalog,fixture,pg_temp AS $$
 SELECT bitdx_v2_authority.apply_ordinary_opening_fill_v1('local-release',11,'BTC-BI2XUSD',7,'fixture-writer',id,wire,token)
 FROM fixture.inputs WHERE id='book-'||repeat('f',64)
$$;
CREATE FUNCTION fixture.check_fee_clean() RETURNS void LANGUAGE plpgsql
 SET search_path=pg_catalog,fixture,pg_temp AS $$
BEGIN
 PERFORM fixture.assert_true(
   (SELECT count(*) FROM public.user_balances WHERE user_id IN('fixture-fee-buyer','fixture-fee-seller')
     AND market_type='FUTURES' AND "BI2XUSD"=100000000 AND "BI2XUSD_locked"=24090003)=2
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_order_holds_v1
        WHERE order_id IN ('fee-order-LONG','fee-order-SHORT') AND state='OPEN' AND version=1 AND filled_qty=0)=2
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 WHERE evidence_id='proof-native-escrow-fees')
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE fill_evidence_id='proof-native-escrow-fees')
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1 WHERE effect_id='book-'||repeat('f',64))
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1 WHERE credited_raw<>0)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_balance_permits_v1),
 'failed fee application left both wallet totals, hold balances, lots, and escrow unchanged');
END $$;

BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$
BEGIN
 BEGIN
  PERFORM fixture.fee_effect(); RAISE EXCEPTION 'collected opening fees without audited escrow';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: missing independently approved fee escrow blocks both legs'; END;
END $$;
SELECT fixture.check_fee_clean();
COMMIT;
DO $$
BEGIN
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_opening_fee_escrows_v1
   VALUES('local-release',11,'BTC-BI2XUSD','BI2XUSD','seed-forbidden','fixture-escrow-proof',
          clock_timestamp()+interval '30 minutes',true,1);
  RAISE EXCEPTION 'initial escrow mint was accepted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: independent fee escrow may only start at zero'; END;
END $$;
INSERT INTO bitdx_v2_authority.ordinary_opening_fee_escrows_v1
 (release_ref,release_epoch,symbol,asset,custody_ref,approval_ref,approved_until,active)
VALUES('local-release',11,'BTC-BI2XUSD','BI2XUSD','fixture-dedicated-fee-custody','fixture-escrow-proof',
       clock_timestamp()+interval '30 minutes',true);
RESET ROLE;
