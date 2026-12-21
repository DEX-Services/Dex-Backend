-- Disposable Sydney native fixture only. Run after the exact full-lot,
-- preview, restart and underfunded cases in run-bi2x-held-shared-native.sh.
-- Candidate v2 rows never persist; mixed chains below are pure inputs.
DO $fixture$
DECLARE
  rel constant text := 'canonical-fixture-release';
  ep constant bigint := 11;
  book constant text := 'BI2X-BI2XUSD';
  cust constant text := 'fixture-bi2x-ordinary';
  btc constant text := 'BTC-BI2XUSD';
  h bitdx_v2_authority.ordinary_close_head_v2;
  h2 bitdx_v2_authority.ordinary_close_head_v2;
  a bitdx_v2_authority.ordinary_close_move_v2;
  b bitdx_v2_authority.ordinary_close_move_v2;
  c bitdx_v2_authority.ordinary_close_move_v2;
  bad bitdx_v2_authority.ordinary_close_move_v2[];
  n int;
  stamp text;
  mark integer;
BEGIN
  IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
     OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
    RAISE EXCEPTION 'not the owned local disposable Sydney fixture';
  END IF;
  SELECT * INTO STRICT h FROM bitdx_v2_authority.audit_ordinary_close_pool_v2(rel,ep,book);
  IF (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (2::bigint,20000000::bigint,0::bigint)
     OR octet_length(h.chain_digest) IS DISTINCT FROM 32 THEN
    RAISE EXCEPTION 'real v1 BI2X receipt/pool/physical custody do not agree';
  END IF;
  SELECT * INTO STRICT h2 FROM bitdx_v2_authority.audit_ordinary_close_pool_v2(rel,ep,btc);
  IF (h2.version,h2.principal_raw,h2.surplus_raw) IS DISTINCT FROM (1::bigint,70000000::bigint,0::bigint)
     OR h2.chain_digest = h.chain_digest THEN
    RAISE EXCEPTION 'unrelated BTC funding or scope changed';
  END IF;
  SELECT x.* INTO STRICT a FROM bitdx_v2_authority.ordinary_close_movements_v2 x
    WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
  IF a.format_version<>1 OR a.pool_version<>2 OR a.long_pnl_raw<>30000000 OR a.short_pnl_raw<>-10000000 THEN
    RAISE EXCEPTION 'actual full-lot fixture did not produce the one expected durable receipt';
  END IF;

  -- An in-memory-only hypothetical partial charge draws 10 from the same
  -- pool, then a different trade replenishes principal first, surplus second.
  b:=ROW(2,'partial-posted-'||repeat('b',64),'fixture-hypothetical-partial-debit',rel,ep,book,cust,
    3,20000000,10000000,0,0,15000000,-5000000)::bitdx_v2_authority.ordinary_close_move_v2;
  c:=ROW(2,'partial-posted-'||repeat('c',64),'fixture-hypothetical-partial-return',rel,ep,book,cust,
    4,10000000,40000000,0,10000000,10000000,-50000000)::bitdx_v2_authority.ordinary_close_move_v2;
  SELECT * INTO STRICT h2 FROM bitdx_v2_authority.fold_ordinary_close_chain_v2(rel,ep,book,cust,40000000,ARRAY[a,b,c]);
  IF (h2.version,h2.principal_raw,h2.surplus_raw) IS DISTINCT FROM (4::bigint,40000000::bigint,10000000::bigint)
     OR octet_length(h2.chain_digest) IS DISTINCT FROM 32 OR h2.chain_digest=h.chain_digest THEN
    RAISE EXCEPTION 'pure mixed receipt fold failed its exact return/replenishment vector';
  END IF;
  IF h2 IS DISTINCT FROM bitdx_v2_authority.fold_ordinary_close_chain_v2(rel,ep,book,cust,40000000,ARRAY[c,a,b]) THEN
    RAISE EXCEPTION 'fold is not deterministic for unordered receipt input';
  END IF;

  -- Reject gaps, duplicate version/trade, another contract/custodian,
  -- wrong principal movement, and a draw exceeding the remaining cash.
  FOR mark IN 1..7 LOOP
    b:=ROW(2,'partial-posted-'||repeat('b',64),'fixture-hypothetical-partial-debit',rel,ep,book,cust,
      3,20000000,10000000,0,0,15000000,-5000000)::bitdx_v2_authority.ordinary_close_move_v2;
    CASE mark
      WHEN 1 THEN b.pool_version:=4;
      WHEN 2 THEN b.pool_version:=2;
      WHEN 3 THEN b.trade_id:=a.trade_id;
      WHEN 4 THEN b.symbol:=btc;
      WHEN 5 THEN b.custody_user_id:='fixture-btc-ordinary';
      WHEN 6 THEN b.principal_after:=9999999;
      WHEN 7 THEN b.long_pnl_raw:=30000001;
    END CASE;
    bad:=ARRAY[a,b];
    BEGIN
      PERFORM bitdx_v2_authority.fold_ordinary_close_chain_v2(rel,ep,book,cust,40000000,bad);
      RAISE EXCEPTION 'invalid mixed close chain was accepted: vector %',mark;
    EXCEPTION WHEN SQLSTATE 'P8741' THEN NULL;
    END;
  END LOOP;
  IF has_function_privilege('bitdx_futures_v2_bi2x_partial_previewer',
       'bitdx_v2_authority.audit_ordinary_close_pool_v2(text,bigint,text)','EXECUTE')
     OR has_table_privilege('bitdx_futures_v2_bi2x_close_executor',
       'bitdx_v2_authority.ordinary_partial_posted_close_v2','INSERT')
     OR has_table_privilege('bitdx_futures_v2_bi2x_held_recovery',
       'bitdx_v2_authority.ordinary_close_movements_v2','SELECT') THEN
    RAISE EXCEPTION 'shadow schema exposed a native runtime authorization';
  END IF;

  -- Even the disposable owner cannot write an unmounted economic receipt.
  -- The guard fires before table constraints and the caught subtransaction
  -- cannot leave state if an unexpected trigger error occurs.
  BEGIN
    INSERT INTO bitdx_v2_authority.ordinary_partial_posted_close_v2(effect_id)
       VALUES('partial-posted-'||repeat('d',64));
    RAISE EXCEPTION 'unmounted close header accepted an insert';
  EXCEPTION WHEN SQLSTATE 'P8740' THEN NULL;
  END;
  BEGIN
    INSERT INTO bitdx_v2_authority.ordinary_partial_posted_leg_v2(effect_id)
       VALUES('partial-posted-'||repeat('d',64));
    RAISE EXCEPTION 'unmounted residual leg accepted an insert';
  EXCEPTION WHEN SQLSTATE 'P8740' THEN NULL;
  END;
  SELECT count(*) INTO n FROM bitdx_v2_authority.ordinary_partial_posted_close_v2;
  IF n<>0 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_posted_leg_v2) OR
     NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_preview_audit_v2) OR
     (SELECT bitdx_v2_authority.audit_ordinary_close_pool_v2(rel,ep,book)) IS DISTINCT FROM h THEN
    RAISE EXCEPTION 'fixture left economic state, lost preview evidence, or changed the verified close head';
  END IF;
END
$fixture$;
SELECT 'NATIVE_BI2X_4D_SHADOW_COMMON_CASH_FOLD_AND_HARD_INSERT_REFUSAL_NO_NEW_SETTLEMENT' AS exact_result;
