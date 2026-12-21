-- Check the candidate against genuine v1 demo cash and two typed arithmetic
-- vectors. Nothing in this fixture grants settlement or sends a Kafka event.
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $fixture$
DECLARE
 rel constant text:='canonical-fixture-release'; ep constant bigint:=11;
 book constant text:='BI2X-BI2XUSD'; cust constant text:='fixture-bi2x-ordinary';
 slice constant text:='partial-posted-'||repeat('a',64);
 terminal constant text:='residual-close-'||repeat('b',64);
 h bitdx_v2_authority.ordinary_close_head_v2;
 old bitdx_v2_authority.ordinary_close_head_v2;
 a bitdx_v2_authority.ordinary_close_move_v2;
 b bitdx_v2_authority.ordinary_close_move_v2;
 c bitdx_v2_authority.ordinary_close_move_v2;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
   OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'not the owned local disposable Sydney fixture'; END IF;
 h:=bitdx_v2_authority.audit_ordinary_native_compound_pool_v2(rel,ep,book);
 old:=bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(rel,ep,book);
 IF (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (old.version,old.principal_raw,old.surplus_raw)
 OR (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (2::bigint,20000000::bigint,0::bigint) THEN
  RAISE EXCEPTION 'compound transport changed existing physical v1 cash head'; END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.ordinary_native_compound_close_movements_v2
 WHERE (release_ref,release_epoch,symbol)=(rel,ep,book);
 b:=ROW(2,slice,'fixture-compound-hypothetical-slice',rel,ep,book,cust,3,
  20000000,10000000,0,0,15000000,-5000000)::bitdx_v2_authority.ordinary_close_move_v2;
 c:=ROW(3,terminal,'fixture-compound-hypothetical-terminal',rel,ep,book,cust,4,
  10000000,0,0,0,15000000,-5000000)::bitdx_v2_authority.ordinary_close_move_v2;
 h:=bitdx_v2_authority.fold_ordinary_native_compound_close_v2(rel,ep,book,cust,40000000,ARRAY[a,c,b]);
 IF (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (4::bigint,0::bigint,0::bigint)
 OR octet_length(h.chain_digest)<>32 THEN
  RAISE EXCEPTION 'distinct typed slice and terminal vector did not fold exactly'; END IF;
 c.effect_id:=b.effect_id;
 BEGIN
  PERFORM bitdx_v2_authority.fold_ordinary_native_compound_close_v2(rel,ep,book,cust,40000000,ARRAY[a,b,c]);
  RAISE EXCEPTION 'terminal reused a slice identity';
 EXCEPTION WHEN SQLSTATE 'P8745' THEN NULL;
 END;
 c.effect_id:=terminal;c.long_pnl_raw:=15000001;
 BEGIN
  PERFORM bitdx_v2_authority.fold_ordinary_native_compound_close_v2(rel,ep,book,cust,40000000,ARRAY[a,b,c]);
  RAISE EXCEPTION 'terminal exceeded its own collateral pool by one atom';
 EXCEPTION WHEN SQLSTATE 'P8745' THEN NULL;
 END;
 BEGIN
  PERFORM bitdx_v2_authority.require_ordinary_native_compound_demo_v2(
   'not-approved','TERMINAL_RESIDUAL_CLOSE',terminal,rel,ep,book,'wallet-fixture-writer',13,
   sha256('synthetic-non-grant'::bytea),sha256('synthetic-non-approval'::bytea),
   'fixture-bi2x-maker','fixture-bi2x-high-short','fixture-bi2x-one-fill:LONG','fixture-bi2x-high-open:SHORT',2,2);
  RAISE EXCEPTION 'terminal authorization inferred without an independent compound grant';
 EXCEPTION WHEN SQLSTATE 'P8745' THEN NULL;
 END;
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_native_compound_demo_grants_v2(grant_ref) VALUES('fixture-fabricated');
  RAISE EXCEPTION 'compound approval gate was inadvertently enabled';
 EXCEPTION WHEN SQLSTATE 'P8740' THEN NULL;
 END;
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2(effect_id) VALUES(terminal);
  RAISE EXCEPTION 'compound terminal cash gate was inadvertently enabled';
 EXCEPTION WHEN SQLSTATE 'P8740' THEN NULL;
 END;
 IF has_function_privilege('bitdx_futures_v2_bi2x_held_recovery',
    'bitdx_v2_authority.audit_ordinary_native_compound_pool_v2(text,bigint,text)','EXECUTE')
 OR has_table_privilege('bitdx_futures_v2_bi2x_close_executor',
    'bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2','INSERT')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2) THEN
  RAISE EXCEPTION 'isolated contract gave runtime grants or wrote any compound economic state'; END IF;
END
$fixture$;
COMMIT;
SELECT 'NATIVE_BI2X_COMPOUND_TWO_EFFECT_CASH_CONTRACT_HELD_NO_PAYOUT_NO_KAFKA' AS exact_result;
