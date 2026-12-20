-- Fresh synthetic corpus, no seeded lots or live output. Fixture proof producer
-- uses independent wallet role and actually reserves and executes each opening.
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked")
SELECT 'pc-'||case_id||'-'||u,'FUTURES',500000000,0
FROM generate_series(1,5) case_id CROSS JOIN unnest(ARRAY['long','short','other-long','other-short']) u;
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES
 ('pc-clear-btc','FUTURES',40000000,0),('pc-clear-eth','FUTURES',100000000,0),('pc-unfunded-sol','FUTURES',0,0);
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
SELECT 'local-release',11,b,'fixture-writer',7,sha256('opaque-local-wallet-lease'::bytea),
 clock_timestamp()+interval '2 hours',clock_timestamp()+interval '30 minutes',true
FROM unnest(ARRAY['ETH-BI2XUSD','SOL-BI2XUSD']) b;
INSERT INTO bitdx_v2_authority.ordinary_close_allocation_proofs_v1 VALUES
 ('local-release',11,'BTC-BI2XUSD','pc-clear-btc','BI2XUSD',40000000,40000000,'synthetic-reconciled-funding-btc','pc-btc-approve',clock_timestamp()+interval '30 minutes',true),
 ('local-release',11,'ETH-BI2XUSD','pc-clear-eth','BI2XUSD',100000000,100000000,'synthetic-reconciled-funding-eth','pc-eth-approve',clock_timestamp()+interval '30 minutes',true),
 ('local-release',11,'SOL-BI2XUSD','pc-unfunded-sol','BI2XUSD',20000000,20000000,'synthetic-funding-proof-with-no-cash-sol','pc-sol-approve',clock_timestamp()+interval '30 minutes',true);
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT bitdx_v2_authority.register_ordinary_close_pool_v1('local-release',11,'BTC-BI2XUSD');
SELECT bitdx_v2_authority.register_ordinary_close_pool_v1('local-release',11,'ETH-BI2XUSD');
DO $$
BEGIN
 BEGIN
  PERFORM bitdx_v2_authority.register_ordinary_close_pool_v1('local-release',11,'SOL-BI2XUSD');
  RAISE EXCEPTION 'unbacked clearing allocation admitted';
 EXCEPTION WHEN SQLSTATE 'P8702' THEN RAISE NOTICE 'PASS: approval without actual prefunded custody cannot open a pool'; END;
END $$;
COMMIT;
SELECT fixture.assert_true("BI2XUSD"=40000000 AND "BI2XUSD_locked"=40000000,'BTC clearing locks exactly its separately funded 40')
FROM public.user_balances WHERE user_id='pc-clear-btc' AND market_type='FUTURES';

CREATE FUNCTION fixture.pc_open(case_id int,lane text,price bigint) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,fixture,pg_temp AS $body$
DECLARE
 side text; u text; oid text; rid text; proof text; k int;
 wire bytea; token bytea:=sha256('opaque-local-wallet-lease'::bytea); price_raw bigint:=price*100000000;
 n bigint:=price*1000000; rf bigint; r bigint; maker_oid text; taker_oid text; maker_uid text; taker_uid text;
BEGIN
 FOR k IN 1..2 LOOP
  side:=CASE WHEN k=1 THEN 'LONG' ELSE 'SHORT' END;
  u:='pc-'||case_id||'-'||CASE WHEN lane=lower(side) THEN lane ELSE 'other-'||lower(side) END;
  oid:='pc-order-'||case_id||'-'||lane||'-'||side;
  rid:='pc-reserve-'||case_id||'-'||lane||'-'||side;
  IF k=1 THEN maker_oid:=oid;maker_uid:=u; ELSE taker_oid:=oid;taker_uid:=u; END IF;
  rf:=div(n::numeric*2000000+99999999,100000000);
  r:=div(n::numeric+1,2);
  wire:=convert_to(jsonb_build_object('version',2,'kind','reserve','effectId',rid,'symbol','BTC-BI2XUSD',
   'orderId',oid,'userId',u,'policyId','pc-policy-'||u,'qtyRaw',100000000,'limitPriceRaw',price_raw,'maxPriceRaw',price_raw,
   'leverage',2,'side',side,'timeInForce','GTC','riskRaw',r,'feeRaw',rf)::text,'UTF8');
  INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
    (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
     policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
  VALUES(rid,'local-release',11,'BTC-BI2XUSD',u,oid,'reserve',0,sha256(wire),clock_timestamp()+interval '20 minutes',
    'synthetic-independent-'||rid,'pc-policy-'||u,100000000,price_raw,price_raw,2,side,50,0,0,2000000,500000);
  PERFORM bitdx_v2_authority.apply_ordinary_order_hold_v1('local-release',11,'BTC-BI2XUSD',7,'fixture-writer',rid,wire,token);
 END LOOP;
 rid:='book-'||encode(sha256(convert_to('pc-open-'||case_id||'-'||lane,'UTF8')),'hex');
 proof:='pc-open-proof-'||case_id||'-'||lane;
 wire:=convert_to(jsonb_build_object('version',2,'kind','execute','effectId',rid,'symbol','BTC-BI2XUSD','evidenceId',proof)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.ordinary_opening_fill_proofs_v1
 (evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,trade_id,candidate_digest,command_digest,
 buyer_order_id,buyer_user_id,buyer_version,buyer_filled_before,seller_order_id,seller_user_id,seller_version,seller_filled_before,
 maker_order_id,taker_order_id,qty_raw,price_raw,executed_at_rfc3339,expires_at,source_ref)
 VALUES(proof,rid,'local-release',11,'BTC-BI2XUSD','fixture-writer',7,'pc-opening-trade-'||case_id||'-'||lane,
  sha256(convert_to(proof,'UTF8')),sha256(wire),maker_oid,maker_uid,1,0,taker_oid,taker_uid,1,0,maker_oid,taker_oid,
  100000000,price_raw,to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
  clock_timestamp()+interval '20 minutes','independent-fixture-'||proof);
 PERFORM bitdx_v2_authority.apply_ordinary_opening_fill_v1('local-release',11,'BTC-BI2XUSD',7,'fixture-writer',rid,wire,token);
END $body$;

BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1(u,'local-release',11,'independent-fixture-cutover-'||u)
FROM (SELECT 'pc-'||case_id||'-'||side AS u FROM generate_series(1,5) case_id
 CROSS JOIN unnest(ARRAY['long','short','other-long','other-short']) side) accounts;
SELECT fixture.pc_open(i,'long',l),fixture.pc_open(i,'short',s)
FROM (VALUES (1,80,100),(2,140,110),(3,100,112),(4,100,140),(5,100,100)) scenario(i,l,s);
COMMIT;
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE lot_id LIKE 'pc-opening-trade-%')=20,
 'all twenty prior positions came from real opening procedures; no position inventory seeded');
INSERT INTO fixture.inputs(id,wire)
SELECT 'close-'||encode(sha256(convert_to('pc-close-'||i,'UTF8')),'hex'),
 convert_to(jsonb_build_object('version',2,'kind','execute','effectId','close-'||encode(sha256(convert_to('pc-close-'||i,'UTF8')),'hex'),
  'symbol','BTC-BI2XUSD','evidenceId','pc-close-proof-'||i)::text,'UTF8')
FROM generate_series(1,5) i;
INSERT INTO bitdx_v2_authority.ordinary_paired_close_proofs_v1
(evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,generation,command_digest,candidate_digest,trade_id,
 long_lot_id,long_user_id,long_lot_version,short_lot_id,short_user_id,short_lot_version,long_close_order_ref,short_close_order_ref,
 long_limit_raw,short_limit_raw,maker_position_side,qty_raw,price_raw,executed_at,expires_at,source_ref)
SELECT 'pc-close-proof-'||f.i,z.id,'local-release',11,'BTC-BI2XUSD','fixture-writer',7,
 sha256(z.wire),sha256(convert_to('independent-close-candidate-'||f.i,'UTF8')),'pc-close-trade-'||f.i,
 'pc-opening-trade-'||f.i||'-long:LONG','pc-'||f.i||'-long',1,
 'pc-opening-trade-'||f.i||'-short:SHORT','pc-'||f.i||'-short',1,
 'pc-close-order-'||f.i||'-LONG','pc-close-order-'||f.i||'-SHORT',f.p::bigint*100000000,f.p::bigint*100000000,
 'LONG',100000000,f.p::bigint*100000000,clock_timestamp(),clock_timestamp()+interval '30 minutes',
 'independently-attested-full-paired-close-'||f.i
FROM (VALUES (1,110),(2,110),(3,104),(4,110),(5,40)) f(i,p)
JOIN fixture.inputs z ON z.id='close-'||encode(sha256(convert_to('pc-close-'||f.i,'UTF8')),'hex');

CREATE FUNCTION fixture.pc_close(i int) RETURNS jsonb LANGUAGE SQL
 SET search_path=pg_catalog,fixture,pg_temp AS $bitdx$
 SELECT bitdx_v2_authority.apply_ordinary_paired_close_v1('local-release',11,'BTC-BI2XUSD',7,'fixture-writer',id,wire,token)
 FROM fixture.inputs WHERE id='close-'||encode(sha256(convert_to('pc-close-'||i,'UTF8')),'hex')
$bitdx$;
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true(fixture.pc_close(1)->>'evidenceId'='pc-close-proof-1','realized 30 gain and 10 loss funded from BTC pool');
COMMIT;
SELECT fixture.assert_true(long_pnl_raw=30000000 AND short_pnl_raw=-10000000
 AND principal_before=40000000 AND principal_after=20000000 AND surplus_after=0,
 'exact 20 funded gap; pool principal 40 to 20')
FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE evidence_id='pc-close-proof-1';
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true(fixture.pc_close(2)->>'evidenceId'='pc-close-proof-2','30 actually collected normal close surplus');
COMMIT;
SELECT fixture.assert_true(long_pnl_raw=-30000000 AND short_pnl_raw=0
 AND principal_before=20000000 AND principal_after=40000000 AND surplus_before=0 AND surplus_after=10000000,
 '20 repays principal and remaining 10 is segregated contract surplus')
FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE evidence_id='pc-close-proof-2';
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true(fixture.pc_close(3)->>'evidenceId'='pc-close-proof-3','next 12 normal payout completely backed');
COMMIT;
SELECT fixture.assert_true(long_pnl_raw=4000000 AND short_pnl_raw=8000000
 AND principal_before=40000000 AND principal_after=38000000 AND surplus_before=10000000 AND surplus_after=0,
 'uses same-contract surplus 10 first and only 2 more principal')
FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE evidence_id='pc-close-proof-3';

BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$
BEGIN
 BEGIN
  PERFORM fixture.pc_close(4); RAISE EXCEPTION 'would consume other market or underfund payout';
 EXCEPTION WHEN SQLSTATE 'P8702' THEN RAISE NOTICE 'PASS: same-contract gap 40 with only 38 available rejected'; END;
 BEGIN
  PERFORM fixture.pc_close(5); RAISE EXCEPTION 'ordinary close bypassed insufficient position risk';
 EXCEPTION WHEN SQLSTATE 'P8702' THEN RAISE NOTICE 'PASS: loss 60 exceeds prior lot risk 50; no bankruptcy or ordinary money moved'; END;
END $$;
COMMIT;
SELECT fixture.assert_true(
 (SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1)=3
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_close_wallet_postings_v1)=9
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_cash_permits_v1)
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1
      WHERE user_id IN('pc-4-long','pc-4-short','pc-5-long','pc-5-short'))=4
 AND (SELECT count(*) FROM public.user_balances
      WHERE user_id IN('pc-4-long','pc-4-short','pc-5-long','pc-5-short') AND "BI2XUSD"=500000000)=4
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='pc-clear-eth' AND "BI2XUSD"=100000000 AND "BI2XUSD_locked"=100000000)
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='pc-clear-btc' AND "BI2XUSD"=38000000 AND "BI2XUSD_locked"=38000000),
 'unfunded close left both owned lots and cash intact; no ETH movement or extra audit');
RESET ROLE;
