-- The terminal bridge is actually installed on this disposable database.
-- This run tests v1 behavior with that bridge present plus safe refusal when
-- the separate independently signed v2 grant and receipts are not imported.
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $native$
DECLARE h bitdx_v2_authority.ordinary_close_head_v2; old bitdx_v2_authority.ordinary_close_head_v2;
  f constant text:='residual-close-'||repeat('a',64);
  rel constant text:='canonical-fixture-release';
  book constant text:='BI2X-BI2XUSD'; ep constant bigint:=11;
  before bytea; after bytea;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
 OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'not the owned local disposable Sydney fixture'; END IF;
 IF position('consume_ordinary_compound_native_wallet_permit_v2' in
    pg_get_functiondef('bitdx_v2_authority.guard_ordinary_hold_custody_v1()'::regprocedure))=0
 OR position('audit_ordinary_native_terminal_pool_v2' in
    pg_get_functiondef('bitdx_v2_authority.verify_ordinary_close_pool_commit_v1()'::regprocedure))=0 THEN
  RAISE EXCEPTION 'owned fixture terminal hook not installed'; END IF;
 h:=bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(rel,ep,book);
 old:=bitdx_v2_authority.audit_ordinary_native_compound_pool_v2(rel,ep,book);
 IF h IS DISTINCT FROM old OR (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (2::bigint,20000000::bigint,0::bigint) THEN
  RAISE EXCEPTION 'bridge changed native existing close cash'; END IF;
 h:=bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(rel,ep,'BTC-BI2XUSD');
 IF (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (1::bigint,70000000::bigint,0::bigint) THEN
  RAISE EXCEPTION 'bridge changed unrelated BTC custody'; END IF;
 SELECT sha256(convert_to(jsonb_agg(to_jsonb(x) ORDER BY user_id)::text,'UTF8'))
 INTO before FROM public.user_balances x WHERE market_type='FUTURES';

 BEGIN
  PERFORM bitdx_v2_authority.execute_ordinary_native_terminal_v2(f,'no-signed-grant',
    sha256('synthetic command'::bytea),'wallet-fixture-writer',13,sha256('absent writer credential'::bytea));
  RAISE EXCEPTION 'terminal wrapper moved cash without same-transaction exact signed grant and receipt';
 EXCEPTION WHEN SQLSTATE 'P8746' THEN NULL;
 END;
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_terminal_wallet_permits_v2(effect_id,lane,tx_id,account_id,market,asset,
       total_before,total_after,locked_before,locked_after)
   VALUES(f,'CLEARING',pg_current_xact_id(),'fixture-bi2x-ordinary','FUTURES','BI2XUSD',
          20000000,19999999,20000000,19999999);
  RAISE EXCEPTION 'physical terminal permit accepted without its matching receipt and posting';
 EXCEPTION WHEN SQLSTATE 'P8746' THEN NULL;
 END;
 BEGIN
  UPDATE public.user_balances SET "BI2XUSD"="BI2XUSD"-1,"BI2XUSD_locked"="BI2XUSD_locked"-1
   WHERE user_id='fixture-bi2x-ordinary' AND market_type='FUTURES';
  RAISE EXCEPTION 'new fallback permitted naked physical debit';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL;
 END;
 IF bitdx_v2_authority.consume_ordinary_compound_native_wallet_permit_v2('fixture-bi2x-ordinary','FUTURES','BI2XUSD',
    20000000,19999999,20000000,19999999)
 OR bitdx_v2_authority.consume_ordinary_compound_native_wallet_permit_v2('fixture-bi2x-ordinary','SPOT','BI2XUSD',
    20000000,19999999,20000000,19999999)
 OR bitdx_v2_authority.consume_ordinary_compound_native_wallet_permit_v2('fixture-bi2x-ordinary','FUTURES','USDT',
    20000000,19999999,20000000,19999999) THEN
   RAISE EXCEPTION 'missing or wrong-bound compound permit accepted'; END IF;
 SELECT sha256(convert_to(jsonb_agg(to_jsonb(x) ORDER BY user_id)::text,'UTF8'))
 INTO after FROM public.user_balances x WHERE market_type='FUTURES';
 IF before IS DISTINCT FROM after
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_wallet_postings_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_wallet_permits_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_cash_legs_v2)
 OR has_function_privilege('bitdx_futures_v2_bi2x_close_executor',
  'bitdx_v2_authority.execute_ordinary_native_terminal_v2(text,text,bytea,text,bigint,bytea)','EXECUTE') THEN
  RAISE EXCEPTION 'fixture bridge wrote unauthorized terminals or exposed legacy execution'; END IF;
END
$native$;
COMMIT;
SELECT 'NATIVE_BI2X_TERMINAL_PHYSICAL_PERMIT_BRIDGE_V1_PRESERVED_AUTHORIZED_PAYOUT_NOT_RUN' AS exact_result;
