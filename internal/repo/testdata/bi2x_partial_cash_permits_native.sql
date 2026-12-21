-- Disposable Sydney fixture. Preserve the native v1 positive and cold
-- replay, compare authoritative cash heads, and deny blocked v2 activity.
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $fixture$
DECLARE
 rel constant text:='canonical-fixture-release'; ep constant bigint:=11;
 book constant text:='BI2X-BI2XUSD'; btc constant text:='BTC-BI2XUSD';
 e constant text:='partial-posted-'||repeat('d',64);
 h bitdx_v2_authority.ordinary_close_head_v2;
 expected bitdx_v2_authority.ordinary_close_head_v2;
 b text; x int;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
  OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'not the owned local disposable Sydney fixture';
 END IF;
 SELECT * INTO STRICT h FROM bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(rel,ep,book);
 SELECT * INTO STRICT expected FROM bitdx_v2_authority.audit_ordinary_close_pool_v2(rel,ep,book);
 IF h IS DISTINCT FROM expected OR (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (2::bigint,20000000::bigint,0::bigint) THEN
  RAISE EXCEPTION 'V1/v2 transition changed the real existing BI2X full close or its physical cash';
 END IF;
 SELECT * INTO STRICT h FROM bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(rel,ep,btc);
 IF (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (1::bigint,70000000::bigint,0::bigint) THEN
  RAISE EXCEPTION 'other contract custody moved';
 END IF;
 IF has_table_privilege('bitdx_futures_v2_bi2x_close_executor',
   'bitdx_v2_authority.ordinary_partial_cash_authority_v2','INSERT')
 OR has_table_privilege('bitdx_futures_v2_bi2x_close_executor',
   'bitdx_v2_authority.ordinary_partial_cash_permits_v2','INSERT')
 OR has_function_privilege('bitdx_futures_v2_bi2x_held_recovery',
   'bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(text,bigint,text)','EXECUTE')
 OR has_function_privilege('bitdx_futures_v2_bi2x_close_executor',
   'bitdx_v2_authority.consume_ordinary_partial_cash_permit_v2(text,text,text,numeric,numeric,numeric,numeric)','EXECUTE') THEN
  RAISE EXCEPTION 'existing role unexpectedly acquired authority';
 END IF;
 SELECT count(*) INTO x FROM pg_catalog.pg_trigger
 WHERE tgname IN ('ordinary_partial_cash_permit_at_commit_v2','ordinary_partial_cash_receipt_at_commit_v2','ordinary_partial_cash_revocation_at_commit_v2')
 AND tgdeferrable AND tginitdeferred AND tgenabled='O';
 IF x<>3 THEN RAISE EXCEPTION 'expected initially deferred V2 cash checks absent'; END IF;
 b:=(SELECT to_jsonb(w)::text FROM public.user_balances w WHERE user_id='fixture-bi2x-ordinary' AND market_type='FUTURES');
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_partial_cash_authority_v2(effect_id) VALUES(e);
  RAISE EXCEPTION 'unmounted independent cash authority inserted';
 EXCEPTION WHEN SQLSTATE 'P8740' THEN NULL;
 END;
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_partial_native_cas_seals_v2(effect_id,owner_side) VALUES(e,'LONG');
  RAISE EXCEPTION 'unmounted residual CAS seal inserted';
 EXCEPTION WHEN SQLSTATE 'P8740' THEN NULL;
 END;
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_partial_cash_postings_v2(effect_id,tx_id,account_id,kind,market,asset,
   total_before,total_after,locked_before,locked_after)
  VALUES(e,pg_current_xact_id(),'fixture-bi2x-ordinary','CLEARING','FUTURES','BI2XUSD',20000000,19999999,20000000,19999999);
  RAISE EXCEPTION 'naked V2 posting accepted';
 EXCEPTION WHEN SQLSTATE 'P8743' THEN NULL;
 END;
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_partial_cash_permits_v2(effect_id,kind,tx_id,account_id,market,asset,
   total_before,total_after,locked_before,locked_after)
  VALUES(e,'CLEARING',pg_current_xact_id(),'fixture-bi2x-ordinary','FUTURES','BI2XUSD',20000000,19999999,20000000,19999999);
  RAISE EXCEPTION 'permit without exact receipt and posting accepted';
 EXCEPTION WHEN SQLSTATE 'P8743' THEN NULL;
 END;
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_partial_cash_revocations_v2(effect_id,independent_ref,revoked_at)
  VALUES(e,'fixture-independent-revocation',clock_timestamp());
  RAISE EXCEPTION 'revocation without a physical versioned authority fence was accepted';
 EXCEPTION WHEN SQLSTATE 'P8743' THEN NULL;
 END;
 IF bitdx_v2_authority.consume_ordinary_partial_cash_permit_v2('fixture-bi2x-ordinary','FUTURES','BI2XUSD',
      20000000,19999999,20000000,19999999)
 OR bitdx_v2_authority.consume_ordinary_partial_cash_permit_v2('fixture-bi2x-ordinary','SPOT','BI2XUSD',
      20000000,19999999,20000000,19999999)
 OR bitdx_v2_authority.consume_ordinary_partial_cash_permit_v2('fixture-bi2x-ordinary','FUTURES','USDT',
      20000000,19999999,20000000,19999999) THEN
  RAISE EXCEPTION 'missing/mismatched permit was consumed';
 END IF;
 BEGIN
  UPDATE public.user_balances SET "BI2XUSD"="BI2XUSD"-1,"BI2XUSD_locked"="BI2XUSD_locked"-1
   WHERE user_id='fixture-bi2x-ordinary' AND market_type='FUTURES';
  RAISE EXCEPTION 'existing V1 guard stopped requiring a real permit';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL;
 END;
 IF b IS DISTINCT FROM (SELECT to_jsonb(w)::text FROM public.user_balances w
   WHERE user_id='fixture-bi2x-ordinary' AND market_type='FUTURES')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_authority_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_fence_state_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_revocations_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_native_cas_seals_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_postings_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_permits_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_permit_consumptions_v2) THEN
  RAISE EXCEPTION 'held candidate left an unauthorized state';
 END IF;
END
$fixture$;
COMMIT;
SELECT 'NATIVE_BI2X_4D_CASH_PERMIT_TRANSITION_HELD_V1_UNCHANGED_NO_V2_POSTING' AS exact_result;
