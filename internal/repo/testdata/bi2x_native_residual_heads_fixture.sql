-- Synthetic existing wallet rows only. Physical staging plus PostgreSQL
-- cold reread, not an activated residual or demo settlement.
\if :cold_residual
SET bitdx_lab_residual.cold TO 'yes';
\else
SET bitdx_lab_residual.cold TO 'no';
\endif
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $fixture$
DECLARE
 rel constant text:='canonical-fixture-release'; ep constant bigint:=11;
 book constant text:='BI2X-BI2XUSD'; leg_long constant text:='fixture-bi2x-one-fill:LONG';
 leg_short constant text:='fixture-bi2x-high-open:SHORT';
 closing_effect constant text:='partial-posted-'||repeat('d',64);
 terminal_effect constant text:='residual-close-'||repeat('d',64);
 h bitdx_v2_authority.ordinary_native_residual_heads_v2;
 same bitdx_v2_authority.ordinary_native_residual_heads_v2;
 orig bitdx_v2_authority.ordinary_residual_origin_v2; cash bitdx_v2_authority.ordinary_close_head_v2;
 lot text; x bigint; before bytea; after bytea;
 cold boolean := current_setting('bitdx_lab_residual.cold')='yes';
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
   OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
   RAISE EXCEPTION 'not the owned local disposable Sydney fixture';
 END IF;
 SELECT sha256(convert_to(jsonb_build_object(
   'lots',(SELECT jsonb_agg(to_jsonb(p) ORDER BY lot_id) FROM bitdx_v2_authority.ordinary_position_holds_v1 p),
   'wallet',(SELECT jsonb_agg(to_jsonb(b) ORDER BY user_id) FROM public.user_balances b WHERE b.market_type='FUTURES'),
   'pool',(SELECT jsonb_agg(to_jsonb(c) ORDER BY symbol) FROM bitdx_v2_authority.ordinary_close_pools_v1 c),
   'closes',(SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1),
   'outbox',(SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1))::text,'UTF8')) INTO before;
 IF cold IS DISTINCT FROM ((SELECT count(*) FROM bitdx_v2_authority.ordinary_native_residual_heads_v2)=2) THEN
  RAISE EXCEPTION 'expected physical staged heads did not persist across native restart';
 END IF;
 FOREACH lot IN ARRAY ARRAY[leg_long,leg_short] LOOP
  orig:=bitdx_v2_authority.read_ordinary_residual_origin_v2(rel,ep,book,lot);
  h:=bitdx_v2_authority.stage_ordinary_native_residual_v2(rel,ep,book,lot);
  same:=bitdx_v2_authority.stage_ordinary_native_residual_v2(rel,ep,book,lot);
  IF h IS DISTINCT FROM same OR (h.state,h.version,h.qty_raw,h.basis_raw,h.risk_raw,h.fee_raw,h.last_effect_id,h.transition_tx) IS DISTINCT FROM
       ('STAGED'::text,1::bigint,orig.qty_raw,orig.basis_raw,orig.risk_raw,orig.fee_raw,orig.opening_effect_id,NULL::xid8)
     OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_origins_v2 o
      WHERE (o.lot_id,o.origin,o.anchor_sha256)=(lot,orig,h.chain_sha256)) THEN
   RAISE EXCEPTION 'native version-1 stage did not bind the genuine original or replay identically'; END IF;
  SELECT count(*) INTO x FROM bitdx_v2_authority.ordinary_owned_active_positions_v2 p
  WHERE p.lot_id=lot AND (p.qty_raw,p.lot_version,p.position_locked_raw)=(orig.qty_raw,1,orig.risk_raw::numeric+orig.fee_raw);
  IF x<>1 THEN RAISE EXCEPTION 'staging removed or double-counted active V1 collateral'; END IF;
 END LOOP;
 IF has_function_privilege('bitdx_futures_v2_bi2x_close_executor',
    'bitdx_v2_authority.apply_ordinary_native_residual_pair_v2(text)','EXECUTE')
 OR has_table_privilege('bitdx_futures_v2_bi2x_held_recovery',
    'bitdx_v2_authority.ordinary_owned_active_positions_v2','SELECT')
 OR has_table_privilege('bitdx_futures_v2_bi2x_held_writer',
    'bitdx_v2_authority.ordinary_native_residual_heads_v2','UPDATE') THEN
  RAISE EXCEPTION 'native residual schema unexpectedly added a runtime permission';
 END IF;
 BEGIN
  PERFORM bitdx_v2_authority.apply_ordinary_native_residual_pair_v2(closing_effect);
  RAISE EXCEPTION 'direct native CAS without immutable cash receipt was accepted';
 EXCEPTION WHEN SQLSTATE 'P8744' THEN NULL;
 END;
 BEGIN
  UPDATE bitdx_v2_authority.ordinary_native_residual_heads_v2
  SET state='ACTIVE',version=2,qty_raw=qty_raw/2,basis_raw=basis_raw/2,risk_raw=risk_raw/2,
    last_effect_id=closing_effect,transition_tx=pg_current_xact_id() WHERE lot_id=leg_long;
  RAISE EXCEPTION 'permit-less physical head advance was accepted';
 EXCEPTION WHEN SQLSTATE 'P8744' THEN NULL;
 END;
 BEGIN
  DELETE FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=leg_long;
  RAISE EXCEPTION 'physical head disappeared without a terminal receipt';
 EXCEPTION WHEN SQLSTATE 'P8744' THEN NULL;
 END;
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2(effect_id) VALUES(terminal_effect);
  RAISE EXCEPTION 'unmounted terminal receipt accepted';
 EXCEPTION WHEN SQLSTATE 'P8740' THEN NULL;
 END;
 BEGIN
  PERFORM bitdx_v2_authority.stage_ordinary_native_residual_v2(rel,ep,book,'fixture-bi2x-one-fill:SHORT');
  RAISE EXCEPTION 'consumed v1 original resurrected as native staging head';
 EXCEPTION WHEN SQLSTATE 'P8744' THEN NULL;
 END;
 SELECT * INTO cash FROM bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(rel,ep,book);
 SELECT sha256(convert_to(jsonb_build_object(
   'lots',(SELECT jsonb_agg(to_jsonb(p) ORDER BY lot_id) FROM bitdx_v2_authority.ordinary_position_holds_v1 p),
   'wallet',(SELECT jsonb_agg(to_jsonb(b) ORDER BY user_id) FROM public.user_balances b WHERE b.market_type='FUTURES'),
   'pool',(SELECT jsonb_agg(to_jsonb(c) ORDER BY symbol) FROM bitdx_v2_authority.ordinary_close_pools_v1 c),
   'closes',(SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1),
   'outbox',(SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1))::text,'UTF8')) INTO after;
 IF before IS DISTINCT FROM after OR cash.principal_raw<>20000000
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_history_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_posted_close_v2) THEN
  RAISE EXCEPTION 'head staging changed historical V1 custody or produced an unauthorized V2 effect';
 END IF;
END
$fixture$;
COMMIT;
\if :cold_residual
SELECT 'NATIVE_BI2X_4D_PHYSICAL_HEADS_COLD_RESTART_UNAUTHORIZED_CAS_AND_TERMINAL_REFUSED' AS exact_result;
\else
SELECT 'NATIVE_BI2X_4D_TWO_PHYSICAL_OPENING_HEADS_STAGED_NO_DUPLICATE_COLLATERAL' AS exact_result;
\endif
