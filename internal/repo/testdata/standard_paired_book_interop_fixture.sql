-- Fresh synthetic corpus, no seeded lots or live output. Fixture proof producer
-- uses independent wallet role and actually reserves and executes each opening.
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked")
SELECT 'pc-'||case_id||'-'||u,'FUTURES',500000000,0
FROM generate_series(1,4) case_id CROSS JOIN unnest(ARRAY['long','short','other-long','other-short']) u;
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES
 ('pc-clear-btc','FUTURES',:btc_initial,0),('pc-clear-eth','FUTURES',100000000,0),('pc-unfunded-sol','FUTURES',0,0);
GRANT UPDATE("BI2XUSD") ON public.user_balances TO bitdx_futures_v2_wallet_authority;
CREATE SCHEMA paired_fixture AUTHORIZATION bitdx_futures_v2_wallet_authority;
SET ROLE bitdx_futures_v2_wallet_authority;
CREATE FUNCTION paired_fixture.assert_true(ok bool, label text) RETURNS void LANGUAGE plpgsql AS $check$
BEGIN
 IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'fixture precondition: %',label; END IF;
END $check$;
INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
SELECT release_ref,release_epoch,symbol,writer_id,writer_generation,lease_token_sha256,
 lease_expires_at,lease_expires_at,active FROM bitdx_v2_authority.fixture_writer_fences;
INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
SELECT 'fixture-release-write-v1',31,b,'wallet-fixture-writer-a',7,sha256('synthetic-wallet-lease-a-0123456789abcdef0123456789'::bytea),
 clock_timestamp()+interval '2 hours',clock_timestamp()+interval '30 minutes',true
FROM unnest(ARRAY['ETH-BI2XUSD','SOL-BI2XUSD']) b;
INSERT INTO bitdx_v2_authority.ordinary_close_allocation_proofs_v1 VALUES
 ('fixture-release-write-v1',31,'ETH-BI2XUSD','pc-clear-eth','BI2XUSD',100000000,100000000,'synthetic-reconciled-funding-eth','pc-eth-approve',clock_timestamp()+interval '30 minutes',true),
 ('fixture-release-write-v1',31,'SOL-BI2XUSD','pc-unfunded-sol','BI2XUSD',20000000,20000000,'synthetic-funding-proof-with-no-cash-sol','pc-sol-approve',clock_timestamp()+interval '30 minutes',true);
BEGIN ISOLATION LEVEL SERIALIZABLE;
\if :direct_btc_funding
INSERT INTO bitdx_v2_authority.ordinary_close_allocation_proofs_v1 VALUES
 ('fixture-release-write-v1',31,'BTC-BI2XUSD','pc-clear-btc','BI2XUSD',40000000,40000000,'synthetic-reconciled-funding-btc','pc-btc-approve',clock_timestamp()+interval '30 minutes',true);
SELECT bitdx_v2_authority.register_ordinary_close_pool_v1('fixture-release-write-v1',31,'BTC-BI2XUSD');
\endif
SELECT bitdx_v2_authority.register_ordinary_close_pool_v1('fixture-release-write-v1',31,'ETH-BI2XUSD');
DO $$
BEGIN
 BEGIN
  PERFORM bitdx_v2_authority.register_ordinary_close_pool_v1('fixture-release-write-v1',31,'SOL-BI2XUSD');
  RAISE EXCEPTION 'unbacked clearing allocation admitted';
 EXCEPTION WHEN SQLSTATE 'P8702' THEN RAISE NOTICE 'PASS: approval without actual prefunded custody cannot open a pool'; END;
END $$;
COMMIT;
SELECT paired_fixture.assert_true("BI2XUSD"=:btc_initial AND "BI2XUSD_locked"=:btc_initial,'BTC clearing begins with the independent fixture allocation or zero for Treasury mode')
FROM public.user_balances WHERE user_id='pc-clear-btc' AND market_type='FUTURES';

CREATE FUNCTION paired_fixture.pc_open(case_id int,lane text,price bigint) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,paired_fixture,pg_temp AS $body$
DECLARE
 side text; u text; oid text; rid text; proof text; k int;
 wire bytea; token bytea:=sha256('synthetic-wallet-lease-a-0123456789abcdef0123456789'::bytea); price_raw bigint:=price*100000000;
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
  VALUES(rid,'fixture-release-write-v1',31,'BTC-BI2XUSD',u,oid,'reserve',0,sha256(wire),clock_timestamp()+interval '20 minutes',
    'synthetic-independent-'||rid,'pc-policy-'||u,100000000,price_raw,price_raw,2,side,50,0,0,2000000,500000);
  PERFORM bitdx_v2_authority.apply_ordinary_order_hold_v1('fixture-release-write-v1',31,'BTC-BI2XUSD',7,'wallet-fixture-writer-a',rid,wire,token);
 END LOOP;
 rid:='book-'||encode(sha256(convert_to('pc-open-'||case_id||'-'||lane,'UTF8')),'hex');
 proof:='pc-open-proof-'||case_id||'-'||lane;
 wire:=convert_to(jsonb_build_object('version',2,'kind','execute','effectId',rid,'symbol','BTC-BI2XUSD','evidenceId',proof)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.ordinary_opening_fill_proofs_v1
 (evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,trade_id,candidate_digest,command_digest,
 buyer_order_id,buyer_user_id,buyer_version,buyer_filled_before,seller_order_id,seller_user_id,seller_version,seller_filled_before,
 maker_order_id,taker_order_id,qty_raw,price_raw,executed_at_rfc3339,expires_at,source_ref)
 VALUES(proof,rid,'fixture-release-write-v1',31,'BTC-BI2XUSD','wallet-fixture-writer-a',7,'pc-opening-trade-'||case_id||'-'||lane,
  sha256(convert_to(proof,'UTF8')),sha256(wire),maker_oid,maker_uid,1,0,taker_oid,taker_uid,1,0,maker_oid,taker_oid,
  100000000,price_raw,to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
  clock_timestamp()+interval '20 minutes','independent-fixture-'||proof);
 PERFORM bitdx_v2_authority.apply_ordinary_opening_fill_v1('fixture-release-write-v1',31,'BTC-BI2XUSD',7,'wallet-fixture-writer-a',rid,wire,token);
END $body$;

BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1(u,'fixture-release-write-v1',31,'independent-fixture-cutover-'||u)
FROM (SELECT 'pc-'||case_id||'-'||side AS u FROM generate_series(1,4) case_id
 CROSS JOIN unnest(ARRAY['long','short','other-long','other-short']) side) accounts;
SELECT paired_fixture.pc_open(i,'long',l),paired_fixture.pc_open(i,'short',s)
FROM (VALUES (1,80,100),(2,140,110),(3,100,112),(4,100,140)) scenario(i,l,s);
COMMIT;
SELECT paired_fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE lot_id LIKE 'pc-opening-trade-%')=16,
 'all sixteen prior positions came from real opening procedures; no position inventory seeded');
-- No close proof, receipt, trade, balance or hold is seeded by this file.
-- Standard server ABI fixture composition invokes the real wallet function.
CREATE OR REPLACE VIEW bitdx_v2_authority.settlement_effect_receipts_v2 WITH (security_barrier=true) AS
 SELECT DISTINCT effect_id,release_ref,symbol,writer_id,'LIMIT_GTC'::text AS order_mode,
 'settlement-fixture-approved-a'::text AS approval_ref,release_epoch,generation AS writer_generation,
 command_digest AS command_sha256,receipt,true AS sealed,true AS authority_audited
 FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.apply_proven_settlement_v2(
 rel text,contract text,epoch bigint,generation bigint,writer text,mode text,id text,canonical bytea,lease_digest bytea)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
BEGIN
 IF mode<>'LIMIT_GTC' OR id NOT LIKE 'close-%' THEN
  RAISE EXCEPTION 'fixture exposes only ordinary paired close' USING ERRCODE='P8701';
 END IF;
 PERFORM bitdx_v2_authority.apply_ordinary_paired_close_v1(rel,epoch,contract,generation,writer,id,canonical,lease_digest);
 RETURN true;
END $dispatch$;
RESET ROLE;
