SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO fixture.inputs(id,wire)
SELECT 'partial-fee-reserve-'||side,convert_to(jsonb_build_object('version',2,'kind','reserve','effectId','partial-fee-reserve-'||side,
 'symbol','BTC-BI2XUSD','orderId','partial-fee-order-'||side,'userId',uid,'policyId','vetted-rate-'||side,
 'qtyRaw',q,'limitPriceRaw',10000000000,'maxPriceRaw',10000000000,'leverage',10,'side',side,
 'timeInForce','GTC','riskRaw',risk,'feeRaw',fee,'openingRaw',opening)::text,'UTF8')
FROM (VALUES ('LONG','fixture-fee-buyer',400000000,40000000,8000000,180000),
             ('SHORT','fixture-fee-seller',200000000,20000000,4000000,90000)) f(side,uid,q,risk,fee,opening);
INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
  policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
SELECT id,'local-release',11,'BTC-BI2XUSD',p->>'userId',p->>'orderId','reserve',0,sha256(wire),
 clock_timestamp()+interval '30 minutes','synthetic-independently-approved-partial-rate-'||(p->>'side'),p->>'policyId',
 (p->>'qtyRaw')::bigint,10000000000,10000000000,10,p->>'side',50,CASE WHEN p->>'side'='LONG' THEN 25000 ELSE 15000 END,
 45000,2000000,500000
FROM (SELECT id,wire,convert_from(wire,'UTF8')::jsonb AS p FROM fixture.inputs WHERE id LIKE 'partial-fee-reserve-%') w;
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true((fixture.effect('partial-fee-reserve-LONG')->>'version')::int=1,'second maker order reserves max opening fee');
SELECT fixture.assert_true((fixture.effect('partial-fee-reserve-SHORT')->>'version')::int=1,'second taker order reserves max opening fee');
COMMIT;
INSERT INTO fixture.inputs(id,wire)
SELECT 'book-'||repeat('e',64),convert_to(jsonb_build_object('version',2,'kind','execute',
'effectId','book-'||repeat('e',64),'symbol','BTC-BI2XUSD','evidenceId','proof-native-partial-escrow-fees')::text,'UTF8')
UNION ALL
SELECT 'partial-fee-cancel',convert_to(jsonb_build_object('version',2,'kind','cancel','effectId','partial-fee-cancel',
 'symbol','BTC-BI2XUSD','orderId','partial-fee-order-LONG','userId','fixture-fee-buyer','expectedVersion',2)::text,'UTF8');
INSERT INTO bitdx_v2_authority.ordinary_opening_fill_proofs_v1
 (evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,trade_id,candidate_digest,command_digest,
 buyer_order_id,buyer_user_id,buyer_version,buyer_filled_before,seller_order_id,seller_user_id,seller_version,seller_filled_before,
 maker_order_id,taker_order_id,qty_raw,price_raw,executed_at_rfc3339,expires_at,source_ref)
SELECT 'proof-native-partial-escrow-fees',id,'local-release',11,'BTC-BI2XUSD','fixture-writer',7,
 'native-partial-fee-trade',sha256(convert_to('native-partial-fee-candidate','UTF8')),sha256(wire),
 'partial-fee-order-LONG','fixture-fee-buyer',1,0,'partial-fee-order-SHORT','fixture-fee-seller',1,0,
 'partial-fee-order-LONG','partial-fee-order-SHORT',200000000,10000000000,
 to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
 clock_timestamp()+interval '30 minutes','synthetic-independent-partial-fee-joint-proof'
FROM fixture.inputs WHERE id='book-'||repeat('e',64);
INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref)
SELECT id,'local-release',11,'BTC-BI2XUSD','fixture-fee-buyer','partial-fee-order-LONG','cancel',2,
 sha256(wire),clock_timestamp()+interval '30 minutes','synthetic-owner-cancel-v2'
FROM fixture.inputs WHERE id='partial-fee-cancel';
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true((fixture.fill('e')->>'revenueRaw')::bigint=140000,'fee-bearing partial fill charged only executed quantity');
COMMIT;
SELECT fixture.assert_true(filled_qty=200000000 AND remaining_qty=200000000 AND opening_raw=90000 AND version=2,
 'partial maker order retained exact future opening-fee hold')
FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id='partial-fee-order-LONG';
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true((fixture.effect('partial-fee-cancel')->>'version')::int=3,'cancel released only the remaining unfilled share after a charged fill');
COMMIT;
SELECT fixture.assert_true(
 (SELECT sum("BI2XUSD") FROM public.user_balances WHERE user_id IN('fixture-fee-buyer','fixture-fee-seller')
   AND market_type='FUTURES')+(SELECT credited_raw FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1
   WHERE symbol='BTC-BI2XUSD')=200000000
 AND (SELECT credited_raw FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1 WHERE symbol='BTC-BI2XUSD')=280002
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='fixture-fee-buyer' AND market_type='FUTURES'
   AND "BI2XUSD_locked"=48000002 AND "BI2XUSD"=99899999)
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='fixture-fee-seller' AND market_type='FUTURES'
   AND "BI2XUSD_locked"=48000002 AND "BI2XUSD"=99819999),
 'partial cancel preserves actual position collateral, all prior charged fees and conservation');
RESET ROLE;
