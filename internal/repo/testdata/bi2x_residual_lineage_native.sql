-- Only the isolated canonical wallet fixture, after the unchanged full-close
-- and preview checks. Hypothetical future receipts never enter a relation.
BEGIN READ ONLY;
DO $fixture$
DECLARE
 a bitdx_v2_authority.ordinary_residual_origin_v2;
 original bitdx_v2_authority.ordinary_residual_head_v2;
 partial bitdx_v2_authority.ordinary_residual_head_v2;
 terminal bitdx_v2_authority.ordinary_residual_head_v2;
 s bitdx_v2_authority.ordinary_residual_step_v2;
 f bitdx_v2_authority.ordinary_residual_step_v2;
 bad bitdx_v2_authority.ordinary_residual_step_v2;
 n int;
 rel constant text:='canonical-fixture-release';
 book constant text:='BI2X-BI2XUSD';
 ep constant bigint:=11;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
    OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'not the owned local disposable Sydney fixture';
 END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.read_ordinary_residual_origin_v2(rel,ep,book,'fixture-bi2x-one-fill:LONG');
 IF (a.account_id,a.side,a.qty_raw,a.entry_price_raw,a.basis_raw,a.risk_raw,a.fee_raw) IS DISTINCT FROM
   ('fixture-bi2x-maker'::text,'LONG'::text,100000000::bigint,10000000000::bigint,100000000::bigint,20000000::bigint,0::bigint) THEN
  RAISE EXCEPTION 'opening anchor did not come from the expected native canonical owned lot';
 END IF;
 original:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,'{}'::bitdx_v2_authority.ordinary_residual_step_v2[]);
 s:=ROW('PARTIAL_SLICE','partial-posted-'||repeat('a',64),'fixture-residual-slice',a.release_ref,a.release_epoch,a.symbol,
    a.lot_id,a.account_id,a.side,a.opening_effect_id,1,2,original.chain_sha256,
    sha256('fixture-slice-candidate'::bytea),sha256('fixture-slice-command'::bytea),sha256('fixture-slice-approval'::bytea),
    50000000,50000000,10000000,0,55000000,5000000,0)::bitdx_v2_authority.ordinary_residual_step_v2;
 partial:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,ARRAY[s]);
 IF (partial.version,partial.active,partial.qty_raw,partial.basis_raw,partial.risk_raw,partial.fee_raw,partial.last_effect_id)
    IS DISTINCT FROM (2::bigint,true,50000000::bigint,50000000::bigint,10000000::bigint,0::bigint,s.effect_id) THEN
  RAISE EXCEPTION 'partial hypothetical receipt did not preserve an exact owned residual';
 END IF;
 f:=ROW('TERMINAL_RESIDUAL_CLOSE','residual-close-'||repeat('b',64),'fixture-residual-terminal',a.release_ref,a.release_epoch,a.symbol,
    a.lot_id,a.account_id,a.side,a.opening_effect_id,2,3,partial.chain_sha256,
    sha256('fixture-terminal-candidate'::bytea),sha256('fixture-terminal-command'::bytea),sha256('fixture-terminal-approval'::bytea),
    50000000,50000000,10000000,0,44000000,-6000000,0)::bitdx_v2_authority.ordinary_residual_step_v2;
 terminal:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,ARRAY[f,s]);
 IF (terminal.version,terminal.active,terminal.qty_raw,terminal.basis_raw,terminal.risk_raw,terminal.fee_raw,terminal.last_effect_id)
    IS DISTINCT FROM (3::bigint,false,0::bigint,0::bigint,0::bigint,0::bigint,f.effect_id)
    OR terminal.chain_sha256 IN(original.chain_sha256,partial.chain_sha256) THEN
  RAISE EXCEPTION 'terminal hypothetical receipt did not consume exactly the residual';
 END IF;
 PERFORM set_config('bytea_output','escape',true);
 IF terminal IS DISTINCT FROM bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,ARRAY[s,f]) THEN
  RAISE EXCEPTION 'typed proof digest varies with order or session binary presentation';
 END IF;
 PERFORM set_config('bytea_output','hex',true);
 FOR n IN 1..11 LOOP
  bad:=f;
  CASE n
    WHEN 1 THEN bad.version_from:=1;
    WHEN 2 THEN bad.effect_id:=s.effect_id;
    WHEN 3 THEN bad.trade_id:=s.trade_id;
    WHEN 4 THEN bad.symbol:='BTC-BI2XUSD';
    WHEN 5 THEN bad.account_id:='fixture-bi2x-high-short';
    WHEN 6 THEN bad.previous_head_sha256:=original.chain_sha256;
    WHEN 7 THEN bad.risk_released:=9999999;
    WHEN 8 THEN bad.closing_fee:=1;
    WHEN 9 THEN bad.opening_effect_id:='book-'||repeat('c',64);
    WHEN 10 THEN bad.pnl:=-6000001;
    WHEN 11 THEN bad.version_to:=4;
  END CASE;
  BEGIN
   PERFORM bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,ARRAY[s,bad]);
   RAISE EXCEPTION 'invalid hypothetical residual lineage accepted: vector %',n;
  EXCEPTION WHEN SQLSTATE 'P8742' THEN NULL;
  END;
 END LOOP;
 bad:=s;
 bad.version_from:=3;bad.version_to:=4;bad.previous_head_sha256:=terminal.chain_sha256;
 BEGIN
  PERFORM bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,ARRAY[s,f,bad]);
  RAISE EXCEPTION 'terminally closed residual resurrected under a new version';
 EXCEPTION WHEN SQLSTATE 'P8742' THEN NULL;
 END;
 BEGIN
  PERFORM bitdx_v2_authority.read_ordinary_residual_origin_v2(rel,ep,book,'fixture-bi2x-one-fill:SHORT');
  RAISE EXCEPTION 'already-consumed native v1 opening resurrected a lot';
 EXCEPTION WHEN SQLSTATE 'P8742' THEN NULL;
 END;
 IF has_function_privilege('bitdx_futures_v2_bi2x_held_recovery',
      'bitdx_v2_authority.read_ordinary_residual_origin_v2(text,bigint,text,text)','EXECUTE')
 OR has_function_privilege('bitdx_futures_v2_bi2x_close_executor',
      'bitdx_v2_authority.fold_ordinary_residual_lineage_v2(bitdx_v2_authority.ordinary_residual_origin_v2,bitdx_v2_authority.ordinary_residual_step_v2[])','EXECUTE')
 OR (SELECT bitdx_v2_authority.read_ordinary_residual_origin_v2(rel,ep,book,a.lot_id)) IS DISTINCT FROM a
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_posted_close_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_posted_leg_v2) THEN
  RAISE EXCEPTION 'shadow residual proof exposed authority or wrote a lot, receipt, or posting';
 END IF;
END
$fixture$;
COMMIT;
SELECT 'NATIVE_BI2X_4D_SHADOW_RESIDUAL_ANCHOR_SLICE_TERMINAL_FOLD_NO_WRITES' AS exact_result;
