-- Positive native demo transaction for the exact isolated Sydney fixture.
-- No role/login or startup mount. Run only under a separate ephemeral writer
-- after the signed fixture importer admitted the exact compound action.
BEGIN;
DO $owned$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
 OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'compound execution limited to the owned disposable fixture' USING ERRCODE='P8747'; END IF;
END $owned$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- Only fixture-local V2 entrypoints/deferred checks change their fence
-- call. Their existing participant/permit/cash checks are unmodified. No
-- change or role opt-in is made to any V1 function.
DO $route_fixture_v2_fence$
DECLARE p oid; old_def text; new_def text;
 old_call constant text:='bitdx_v2_authority.require_ordinary_hold_lease_v1(';
 new_call constant text:='bitdx_v2_authority.require_ordinary_compound_fixture_fence_v2(';
 v1_guard_fp bytea;
BEGIN
 v1_guard_fp:=sha256(convert_to(pg_get_functiondef(
  'bitdx_v2_authority.require_ordinary_hold_lease_v1(text,bigint,text,bigint,text,bytea)'::regprocedure),'UTF8'));
 FOR p IN
   SELECT fn.oid FROM pg_proc fn JOIN pg_namespace n ON n.oid=fn.pronamespace
   WHERE n.nspname='bitdx_v2_authority' AND fn.proname IN
    ('require_ordinary_partial_cash_fence_v2','require_ordinary_native_compound_demo_v2',
     'require_ordinary_terminal_cash_commit_v2','execute_ordinary_native_terminal_v2')
 LOOP
   old_def:=pg_get_functiondef(p);
   IF (length(old_def)-length(replace(old_def,old_call,'')))<>length(old_call)
     OR position(new_call IN old_def)<>0 THEN
     RAISE EXCEPTION 'optional V2 fence caller does not match exact reviewed shape' USING ERRCODE='P8747'; END IF;
   new_def:=replace(old_def,old_call,new_call);
   EXECUTE new_def;
   IF replace(pg_get_functiondef(p),new_call,old_call) IS DISTINCT FROM old_def THEN
    RAISE EXCEPTION 'optional V2 fence caller changed beyond the single isolated selector' USING ERRCODE='P8747'; END IF;
 END LOOP;
 IF (SELECT count(*) FROM pg_proc fn JOIN pg_namespace n ON n.oid=fn.pronamespace
   WHERE n.nspname='bitdx_v2_authority' AND fn.proname IN
    ('require_ordinary_partial_cash_fence_v2','require_ordinary_native_compound_demo_v2',
     'require_ordinary_terminal_cash_commit_v2','execute_ordinary_native_terminal_v2'))<>4
 OR v1_guard_fp IS DISTINCT FROM sha256(convert_to(pg_get_functiondef(
  'bitdx_v2_authority.require_ordinary_hold_lease_v1(text,bigint,text,bigint,text,bytea)'::regprocedure),'UTF8')) THEN
  RAISE EXCEPTION 'V1 fixture lease is not byte-equivalent or incomplete V2 selector list' USING ERRCODE='P8747'; END IF;
END $route_fixture_v2_fence$;

CREATE TABLE bitdx_v2_authority.ordinary_compound_demo_transactions_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_compound_demo_actions_v2,
 grant_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_compound_demo_grants_v2,
 tx_id xid8 NOT NULL UNIQUE,
 kind text NOT NULL CHECK(kind IN('PARTIAL_SLICE','TERMINAL_RESIDUAL_CLOSE')),
 command_sha256 bytea NOT NULL CHECK(octet_length(command_sha256)=32),
 source_role name NOT NULL CHECK(source_role='bitdx_fixture_compound_demo_writer')
);
CREATE TABLE bitdx_v2_authority.ordinary_compound_demo_outbox_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_compound_demo_transactions_v2,
 grant_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_compound_demo_grants_v2,
 trade_id text NOT NULL UNIQUE,
 kind text NOT NULL CHECK(kind IN('PARTIAL_SLICE','TERMINAL_RESIDUAL_CLOSE')),
 cash_receipt jsonb NOT NULL, event_sha256 bytea NOT NULL CHECK(octet_length(event_sha256)=32),
 CHECK(event_sha256=sha256(convert_to(cash_receipt::text,'UTF8')))
);
CREATE TRIGGER ordinary_compound_demo_transaction_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_compound_demo_transactions_v2 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_compound_demo_outbox_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_compound_demo_outbox_v2 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- This is a fail-closed replacement for the pre-integration hard stops,
-- installed only under the exact demo database assertion above. An isolated
-- writer cannot insert directly; these triggers validate immutable action
-- authority and explicit transaction intent from the SECURITY DEFINER path.
CREATE FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE j jsonb:=to_jsonb(NEW);
 a bitdx_v2_authority.ordinary_compound_demo_actions_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 x bitdx_v2_authority.ordinary_compound_demo_transactions_v2%ROWTYPE;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR session_user<>'bitdx_fixture_compound_demo_writer' THEN
  RAISE EXCEPTION 'no independent owned demo writer transaction' USING ERRCODE='P8747'; END IF;
 SELECT * INTO x FROM bitdx_v2_authority.ordinary_compound_demo_transactions_v2 d
 WHERE (d.effect_id,d.tx_id,d.source_role)=(j->>'effect_id',pg_current_xact_id_if_assigned(),session_user);
 IF NOT FOUND THEN RAISE EXCEPTION 'missing current exact compound operation transaction' USING ERRCODE='P8747'; END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.ordinary_compound_demo_actions_v2 WHERE effect_id=x.effect_id;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=x.grant_ref;
 IF (a.grant_ref,a.kind,a.command_sha256) IS DISTINCT FROM (x.grant_ref,x.kind,x.command_sha256)
 OR a.expires_at<=clock_timestamp() OR g.expires_at<=clock_timestamp() THEN
  RAISE EXCEPTION 'compound operation authority expired or mismatched' USING ERRCODE='P8747'; END IF;
 CASE TG_TABLE_NAME
 WHEN 'ordinary_partial_cash_authority_v2' THEN
  IF a.kind<>'PARTIAL_SLICE' OR (j->>'approval_ref',j->>'checkpoint_ref',(j->>'closed_qty')::bigint,(j->>'exit_price')::bigint)
   IS DISTINCT FROM (g.slice_approval_ref,a.checkpoint_ref,a.qty,a.price) THEN
   RAISE EXCEPTION 'slice authorization diverges from imported signed action' USING ERRCODE='P8747'; END IF;
 WHEN 'ordinary_partial_posted_close_v2' THEN
  IF a.kind<>'PARTIAL_SLICE' OR (j->>'checkpoint_ref',j->>'trade_id',(j->>'closed_qty_raw')::bigint,(j->>'exit_price_raw')::bigint)
   IS DISTINCT FROM (a.checkpoint_ref,a.trade_id,a.qty,a.price) THEN
   RAISE EXCEPTION 'prepared slice receipt differs from authorized candidate' USING ERRCODE='P8747'; END IF;
 WHEN 'ordinary_partial_posted_leg_v2' THEN
  IF a.kind<>'PARTIAL_SLICE' OR (j->>'owner_side') NOT IN('LONG','SHORT') OR (j->>'qty_closed')::bigint IS DISTINCT FROM a.qty THEN
   RAISE EXCEPTION 'slice receipt leg differs from authorized quantity' USING ERRCODE='P8747'; END IF;
 WHEN 'ordinary_native_residual_execution_bindings_v2' THEN
  IF a.kind<>'PARTIAL_SLICE' OR (j->>'independent_binding_ref',j->>'candidate_sha256',j->>'long_predecessor_sha256',j->>'short_predecessor_sha256')
    IS DISTINCT FROM (encode(a.action_sha256,'hex'),to_jsonb(a.candidate_sha256)#>>'{}',
      to_jsonb(a.long_head_sha256)#>>'{}',to_jsonb(a.short_head_sha256)#>>'{}') THEN
   RAISE EXCEPTION 'slice executor binding differs from verified signature and heads' USING ERRCODE='P8747'; END IF;
 WHEN 'ordinary_partial_native_cas_seals_v2' THEN
  IF a.kind<>'PARTIAL_SLICE' OR NOT EXISTS(
    SELECT FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
    JOIN bitdx_v2_authority.ordinary_partial_posted_leg_v2 l ON l.lot_id=h.lot_id AND l.effect_id=a.effect_id
    WHERE (h.state,h.version,h.last_effect_id,h.transition_tx::text,l.owner_side,h.lot_id,
       to_jsonb(h.chain_sha256)#>>'{}')
     =('ACTIVE',l.version_after,a.effect_id,j->>'tx_id',j->>'owner_side',j->>'lot_id',j->>'successor_digest')) THEN
    RAISE EXCEPTION 'cash permit requested without actual same-transaction residual head' USING ERRCODE='P8747'; END IF;
 WHEN 'ordinary_native_residual_terminal_receipts_v2' THEN
  IF a.kind<>'TERMINAL_RESIDUAL_CLOSE' OR (j->>'checkpoint_ref',j->>'approval_ref',j->>'trade_id',(j->>'closed_qty')::bigint,(j->>'exit_price')::bigint)
   IS DISTINCT FROM (a.checkpoint_ref,g.terminal_approval_ref,a.trade_id,a.qty,a.price) THEN
   RAISE EXCEPTION 'terminal receipt diverges from separately signed action' USING ERRCODE='P8747'; END IF;
 WHEN 'ordinary_native_compound_terminal_cash_v2' THEN
  IF a.kind<>'TERMINAL_RESIDUAL_CLOSE' OR (j->>'grant_ref',j->>'predecessor_slice_effect_id',j->>'tx_id')
   IS DISTINCT FROM (g.grant_ref,g.slice_effect_id,x.tx_id::text) THEN
   RAISE EXCEPTION 'terminal cash has no same-transaction approved predecessor' USING ERRCODE='P8747'; END IF;
 ELSE RAISE EXCEPTION 'unregistered compound estate mutation' USING ERRCODE='P8747';
 END CASE;
 RETURN NEW;
END $guard$;

DROP TRIGGER partial_cash_authority_closed_v2 ON bitdx_v2_authority.ordinary_partial_cash_authority_v2;
CREATE TRIGGER partial_cash_authority_exact_demo_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_cash_authority_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2();
DROP TRIGGER partial_post_recovery_hold_v2 ON bitdx_v2_authority.ordinary_partial_posted_close_v2;
CREATE TRIGGER partial_post_exact_demo_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_posted_close_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2();
DROP TRIGGER partial_post_legs_recovery_hold_v2 ON bitdx_v2_authority.ordinary_partial_posted_leg_v2;
CREATE TRIGGER partial_post_leg_exact_demo_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_posted_leg_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2();
DROP TRIGGER ordinary_native_residual_binding_held_v2 ON bitdx_v2_authority.ordinary_native_residual_execution_bindings_v2;
CREATE TRIGGER ordinary_native_residual_binding_exact_demo_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_native_residual_execution_bindings_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2();
DROP TRIGGER partial_cash_residual_closed_v2 ON bitdx_v2_authority.ordinary_partial_native_cas_seals_v2;
CREATE TRIGGER partial_cash_residual_exact_demo_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_native_cas_seals_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2();
DROP TRIGGER ordinary_native_terminal_held_v2 ON bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2;
CREATE TRIGGER ordinary_native_terminal_exact_demo_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2();
DROP TRIGGER ordinary_native_compound_terminal_cash_held_v2 ON bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2;
CREATE TRIGGER ordinary_native_compound_terminal_cash_exact_demo_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2();

-- Wallet totals are taken from the physical ledger, not the preview. The
-- selected split is independently recomputed, and then the exact typed
-- receipts, v2 CAS and one-use permits commit with the physical wallet/pool.
CREATE FUNCTION bitdx_v2_authority.apply_ordinary_compound_demo_slice_v2(e text,preview text)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $slice$
DECLARE a bitdx_v2_authority.ordinary_compound_demo_actions_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 v bitdx_v2_authority.ordinary_partial_preview_approvals_v2%ROWTYPE;
 z bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE;
 h bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE;
 mover record;p bitdx_v2_authority.ordinary_partial_cash_postings_v2%ROWTYPE;
 long_j jsonb;short_j jsonb;entry bitdx_v2_authority.ordinary_position_holds_v1%ROWTYPE;
 total numeric;held numeric;known numeric; net numeric; principal numeric; surplus numeric; notional bigint;
 old_pool bitdx_v2_authority.ordinary_close_head_v2; n integer:=0;
BEGIN
 SELECT * INTO STRICT a FROM bitdx_v2_authority.ordinary_compound_demo_actions_v2 WHERE effect_id=e AND kind='PARTIAL_SLICE';
 SELECT * INTO STRICT g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=a.grant_ref;
 PERFORM bitdx_v2_authority.require_ordinary_native_compound_demo_v2(g.grant_ref,a.kind,e,g.release_ref,g.release_epoch,g.symbol,
   g.writer_id,g.writer_generation,g.token_sha256,a.instruction_sha256,g.long_account,g.short_account,g.long_lot,g.short_lot,a.long_ver,a.short_ver);
 SELECT * INTO v FROM bitdx_v2_authority.ordinary_partial_preview_approvals_v2 q WHERE q.effect_id=preview FOR UPDATE;
 IF NOT FOUND OR (v.release_ref,v.release_epoch,v.symbol,v.checkpoint_ref,v.checkpoint_seq,v.snapshot_digest,
   v.quantity_raw,v.price_raw,v.long_lot,v.short_lot,v.long_version,v.short_version,v.long_user_id,v.short_user_id)
  IS DISTINCT FROM (g.release_ref,g.release_epoch,g.symbol,a.checkpoint_ref,a.checkpoint_sequence,a.snapshot_sha256,
   a.qty,a.price,g.long_lot,g.short_lot,a.long_ver,a.short_ver,g.long_account,g.short_account)
 OR v.expires_at<=clock_timestamp() OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_preview_revocations_v2 x WHERE x.effect_id=preview)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_preview_audit_v2 x
    WHERE x.effect_id=preview AND x.command_digest=v.command_digest AND x.projection->>'status'='PROJECTION_ONLY')
 OR sha256(convert_to(bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(g.release_ref,g.release_epoch,g.symbol),'UTF8'))
   IS DISTINCT FROM a.snapshot_sha256 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 q
   WHERE (q.release_ref,q.release_epoch,q.symbol,q.state)=(g.release_ref,g.release_epoch,g.symbol,'OPEN'))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 d
   WHERE (d.release_ref,d.release_epoch,d.symbol)=(g.release_ref,g.release_epoch,g.symbol)
   AND (d.long_lot_id IN(g.long_lot,g.short_lot) OR d.short_lot_id IN(g.long_lot,g.short_lot))) THEN
  RAISE EXCEPTION 'signed slice no longer matches the current opening/custody checkpoint' USING ERRCODE='P8747'; END IF;
 SELECT * INTO STRICT z FROM bitdx_v2_authority.ordinary_close_pools_v1 f
  WHERE (f.release_ref,f.release_epoch,f.symbol)=(g.release_ref,g.release_epoch,g.symbol) FOR UPDATE;
 old_pool:=bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(g.release_ref,g.release_epoch,g.symbol);
 IF (old_pool.version,old_pool.principal_raw,old_pool.surplus_raw)
  IS DISTINCT FROM (z.version,z.principal_raw,z.surplus_raw) THEN
  RAISE EXCEPTION 'original physical same-contract pool head mismatch' USING ERRCODE='P8747'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1 q
  WHERE q.user_id IN(g.long_account,g.short_account,z.custody_user_id) AND (q.release_ref,q.release_epoch)=(g.release_ref,g.release_epoch)
  ORDER BY q.user_id FOR UPDATE;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>3 THEN RAISE EXCEPTION 'slice requires two owner wallets and distinct owned pool' USING ERRCODE='P8747'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE lot_id IN(g.long_lot,g.short_lot) ORDER BY lot_id FOR UPDATE;
 PERFORM 1 FROM public.user_balances b WHERE b.market_type='FUTURES' AND b.user_id IN(g.long_account,g.short_account,z.custody_user_id)
  ORDER BY b.user_id FOR UPDATE;
 notional:=bitdx_v2_authority.exact_partial_value_v2(a.qty,a.price,10000000000);
 FOR mover IN SELECT * FROM (VALUES('LONG',g.long_account,g.long_lot,a.long_ver,a.long_head_sha256),
   ('SHORT',g.short_account,g.short_lot,a.short_ver,a.short_head_sha256)) x(side,account,lot,ver,digest) ORDER BY lot LOOP
  SELECT * INTO STRICT entry FROM bitdx_v2_authority.ordinary_position_holds_v1
   WHERE (lot_id,user_id,lot_version,release_ref,release_epoch,symbol)=(mover.lot,mover.account,mover.ver,g.release_ref,g.release_epoch,g.symbol);
  h:=bitdx_v2_authority.stage_ordinary_native_residual_v2(g.release_ref,g.release_epoch,g.symbol,mover.lot);
  IF h.chain_sha256 IS DISTINCT FROM mover.digest THEN
   RAISE EXCEPTION 'approved slice precursor changed' USING ERRCODE='P8747'; END IF;
  SELECT b."BI2XUSD",b."BI2XUSD_locked" INTO STRICT total,held FROM public.user_balances b
   WHERE b.user_id=mover.account AND b.market_type='FUTURES';
  SELECT coalesce(sum(x.risk_raw::numeric+x.fee_raw+x.opening_raw),0)+(SELECT coalesce(sum(y.position_locked_raw),0)
      FROM bitdx_v2_authority.ordinary_owned_active_positions_v2 y WHERE y.user_id=mover.account) INTO known
   FROM bitdx_v2_authority.ordinary_order_holds_v1 x WHERE x.user_id=mover.account AND x.state='OPEN';
  IF known IS DISTINCT FROM held THEN RAISE EXCEPTION 'same-transaction slice physical collateral mismatch' USING ERRCODE='P8747'; END IF;
  IF mover.side='LONG' THEN long_j:=bitdx_v2_authority.preview_ordinary_partial_leg_v2(entry,mover.side,a.qty,notional,total,held);
  ELSE short_j:=bitdx_v2_authority.preview_ordinary_partial_leg_v2(entry,mover.side,a.qty,notional,total,held); END IF;
 END LOOP;
 net:=(long_j->>'pnl')::numeric+(short_j->>'pnl')::numeric;
 IF net>=0 THEN
  surplus:=greatest(0,z.surplus_raw::numeric-net);principal:=z.principal_raw::numeric-greatest(0,net-z.surplus_raw);
 ELSE
  principal:=least(z.funded_raw::numeric,z.principal_raw::numeric-net);surplus:=z.surplus_raw::numeric+(-net-(principal-z.principal_raw));
 END IF;
 IF principal<0 OR surplus<0 OR principal+surplus>9223372036854775807 THEN
  RAISE EXCEPTION 'insufficient independently approved same-contract clearing for slice' USING ERRCODE='P8732'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_partial_cash_authority_v2
  (effect_id,preview_effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,token_digest,checkpoint_ref,snapshot_digest,
   independent_recovery_policy_ref,independent_recovery_signer_ref,independent_recovery_approval_digest,approval_ref,approval_digest,request_digest,
   pool_allocation_approval_ref,long_account,short_account,long_lot,short_lot,long_version,short_version,closed_qty,exit_price,not_before,expires_at)
 VALUES(e,preview,g.release_ref,g.release_epoch,g.symbol,g.writer_id,g.writer_generation,g.token_sha256,a.checkpoint_ref,a.snapshot_sha256,
   g.grant_ref,g.independent_signer_ref,a.action_sha256,g.slice_approval_ref,a.instruction_sha256,a.command_sha256,
   g.custody_approval_ref,g.long_account,g.short_account,g.long_lot,g.short_lot,a.long_ver,a.short_ver,a.qty,a.price,
   clock_timestamp()-interval '1 second',least(a.expires_at,g.expires_at,v.expires_at));
 INSERT INTO bitdx_v2_authority.ordinary_partial_posted_close_v2
 VALUES(e,preview,g.release_ref,g.release_epoch,g.symbol,g.writer_id,g.writer_generation,a.checkpoint_ref,a.snapshot_sha256,
  g.slice_approval_ref,a.instruction_sha256,a.command_sha256,a.trade_id,a.qty,a.price,notional,(long_j->>'pnl')::bigint,
  (short_j->>'pnl')::bigint,z.custody_user_id,z.version+1,z.principal_raw,principal,z.surplus_raw,surplus);
 INSERT INTO bitdx_v2_authority.ordinary_native_residual_execution_bindings_v2
 VALUES(e,a.candidate_sha256,a.long_head_sha256,a.short_head_sha256,encode(a.action_sha256,'hex'));
 FOR mover IN SELECT * FROM (VALUES('LONG',long_j),('SHORT',short_j)) x(side,leg) LOOP
  INSERT INTO bitdx_v2_authority.ordinary_partial_posted_leg_v2
   SELECT e,mover.side,mover.leg->>'owner',o.lot_id,o.opening_effect_id,
    (mover.leg->>'versionBefore')::bigint,(mover.leg->>'versionAfter')::bigint,(mover.leg->>'entryPriceRaw')::bigint,
    (mover.leg->>'quantityBefore')::bigint,a.qty,(mover.leg->>'quantityAfter')::bigint,
    (mover.leg->>'basisBefore')::bigint,(mover.leg->>'basisReleased')::bigint,(mover.leg->>'basisAfter')::bigint,
    (mover.leg->>'riskBefore')::bigint,(mover.leg->>'riskReleased')::bigint,(mover.leg->>'riskAfter')::bigint,
    (mover.leg->>'feeReserveBefore')::bigint,(mover.leg->>'feeReserveReleased')::bigint,(mover.leg->>'feeReserveAfter')::bigint,
    (mover.leg->>'pnl')::bigint,0,(mover.leg->>'walletBefore')::numeric,(mover.leg->>'walletAfter')::numeric,
    (mover.leg->>'holdBefore')::numeric,(mover.leg->>'holdAfter')::numeric
   FROM bitdx_v2_authority.ordinary_native_residual_origins_v2 o WHERE o.lot_id=mover.leg->>'lotId';
  IF NOT FOUND THEN RAISE EXCEPTION 'slice original anchor was unavailable' USING ERRCODE='P8747'; END IF;
  INSERT INTO bitdx_v2_authority.ordinary_partial_cash_postings_v2 VALUES(e,pg_current_xact_id(),mover.leg->>'owner',
    mover.side,'FUTURES','BI2XUSD',(mover.leg->>'walletBefore')::numeric,(mover.leg->>'walletAfter')::numeric,
    (mover.leg->>'holdBefore')::numeric,(mover.leg->>'holdAfter')::numeric);
 END LOOP;
 INSERT INTO bitdx_v2_authority.ordinary_partial_cash_postings_v2 VALUES(e,pg_current_xact_id(),z.custody_user_id,
 'CLEARING','FUTURES','BI2XUSD',z.principal_raw::numeric+z.surplus_raw,principal+surplus,z.principal_raw::numeric+z.surplus_raw,principal+surplus);
 PERFORM bitdx_v2_authority.apply_ordinary_native_residual_pair_v2(e);
 FOR p IN SELECT * FROM bitdx_v2_authority.ordinary_partial_cash_postings_v2 WHERE effect_id=e ORDER BY account_id LOOP
  INSERT INTO bitdx_v2_authority.ordinary_partial_cash_permits_v2
   VALUES(e,p.kind,p.tx_id,p.account_id,p.market,p.asset,p.total_before,p.total_after,p.locked_before,p.locked_after);
  UPDATE public.user_balances b SET "BI2XUSD"=p.total_after,"BI2XUSD_locked"=p.locked_after,updated_at=clock_timestamp()
  WHERE b.user_id=p.account_id AND b.market_type=p.market
    AND (b."BI2XUSD",b."BI2XUSD_locked")=(p.total_before,p.locked_before);
  IF NOT FOUND THEN RAISE EXCEPTION 'slice cash predecessor atom changed' USING ERRCODE='P8747'; END IF;
 END LOOP;
 UPDATE bitdx_v2_authority.ordinary_close_pools_v1 b SET principal_raw=principal,surplus_raw=surplus,version=z.version+1
 WHERE (b.release_ref,b.release_epoch,b.symbol,b.version)=(g.release_ref,g.release_epoch,g.symbol,z.version);
 IF NOT FOUND THEN RAISE EXCEPTION 'slice same-contract pool version changed' USING ERRCODE='P8747'; END IF;
 PERFORM bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(g.release_ref,g.release_epoch,g.symbol);
 RETURN jsonb_build_object('kind','PARTIAL_SLICE','effectId',e,'tradeId',a.trade_id,'symbol',g.symbol,
  'commandSha256',encode(a.command_sha256,'hex'),'poolVersion',z.version+1,
  'longPnlRaw',(long_j->>'pnl')::bigint,'shortPnlRaw',(short_j->>'pnl')::bigint,
  'longResidualQtyRaw',(long_j->>'quantityAfter')::bigint,'shortResidualQtyRaw',(short_j->>'quantityAfter')::bigint);
END $slice$;

-- Build the distinct terminal receipt from the real active residual basis,
-- exact independently signed action and the current same-contract pool.
CREATE FUNCTION bitdx_v2_authority.apply_ordinary_compound_demo_terminal_v2(e text)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $terminal$
DECLARE a bitdx_v2_authority.ordinary_compound_demo_actions_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 z bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE;
 l bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE;
 s bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE;
 old_pool bitdx_v2_authority.ordinary_close_head_v2; notional bigint; pnl_l numeric; pnl_s numeric;
 net numeric; principal numeric; surplus numeric;
BEGIN
 SELECT * INTO STRICT a FROM bitdx_v2_authority.ordinary_compound_demo_actions_v2 WHERE effect_id=e AND kind='TERMINAL_RESIDUAL_CLOSE';
 SELECT * INTO STRICT g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=a.grant_ref;
 PERFORM bitdx_v2_authority.require_ordinary_native_compound_demo_v2(g.grant_ref,a.kind,e,g.release_ref,g.release_epoch,g.symbol,
  g.writer_id,g.writer_generation,g.token_sha256,a.instruction_sha256,g.long_account,g.short_account,g.long_lot,g.short_lot,a.long_ver,a.short_ver);
 SELECT * INTO STRICT z FROM bitdx_v2_authority.ordinary_close_pools_v1 pool
 WHERE (pool.release_ref,pool.release_epoch,pool.symbol)=(g.release_ref,g.release_epoch,g.symbol) FOR UPDATE;
 old_pool:=bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(g.release_ref,g.release_epoch,g.symbol);
 IF (old_pool.version,old_pool.principal_raw,old_pool.surplus_raw)
  IS DISTINCT FROM (z.version,z.principal_raw,z.surplus_raw) THEN
  RAISE EXCEPTION 'terminal physical pool predecessor differs from durable receipts' USING ERRCODE='P8747'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id IN(g.long_lot,g.short_lot) ORDER BY lot_id FOR UPDATE;
 SELECT * INTO STRICT l FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=g.long_lot;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=g.short_lot;
 IF (l.state,l.version,l.qty_raw,l.chain_sha256,l.last_effect_id) IS DISTINCT FROM
  ('ACTIVE'::text,a.long_ver,a.qty,a.long_head_sha256,g.slice_effect_id)
 OR (s.state,s.version,s.qty_raw,s.chain_sha256,s.last_effect_id) IS DISTINCT FROM
  ('ACTIVE'::text,a.short_ver,a.qty,a.short_head_sha256,g.slice_effect_id) THEN
  RAISE EXCEPTION 'terminal must consume both exactly authorized real residual quantities' USING ERRCODE='P8747'; END IF;
 notional:=bitdx_v2_authority.exact_partial_value_v2(a.qty,a.price,10000000000);
 pnl_l:=notional::numeric-l.basis_raw;pnl_s:=s.basis_raw::numeric-notional;
 IF -pnl_l>l.risk_raw OR -pnl_s>s.risk_raw OR abs(pnl_l)>9223372036854775807 OR abs(pnl_s)>9223372036854775807 THEN
  RAISE EXCEPTION 'terminal approved loss is outside the exact remaining isolated risk' USING ERRCODE='P8732'; END IF;
 net:=pnl_l+pnl_s;
 IF net>=0 THEN
  surplus:=greatest(0,z.surplus_raw::numeric-net);principal:=z.principal_raw::numeric-greatest(0,net-z.surplus_raw);
 ELSE
  principal:=least(z.funded_raw::numeric,z.principal_raw::numeric-net);surplus:=z.surplus_raw::numeric+(-net-(principal-z.principal_raw));
 END IF;
 IF principal<0 OR surplus<0 OR principal+surplus>9223372036854775807 THEN
  RAISE EXCEPTION 'insufficient independently approved same-contract clearing for terminal' USING ERRCODE='P8732'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2
 VALUES(e,g.release_ref,g.release_epoch,g.symbol,g.writer_id,g.writer_generation,a.checkpoint_ref,g.terminal_approval_ref,
  a.instruction_sha256,a.command_sha256,a.candidate_sha256,a.trade_id,g.long_lot,g.short_lot,a.long_ver,a.short_ver,
  a.long_head_sha256,a.short_head_sha256,a.qty,a.price,notional,0);
 INSERT INTO bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2
 VALUES(e,g.grant_ref,g.slice_effect_id,z.custody_user_id,z.version+1,z.principal_raw,principal,z.surplus_raw,surplus,
  pnl_l,pnl_s,pg_current_xact_id());
 RETURN bitdx_v2_authority.execute_ordinary_native_terminal_v2(e,g.grant_ref,a.command_sha256,g.writer_id,g.writer_generation,g.token_sha256);
END $terminal$;

-- Dedicated private fixture writer only; no raw INSERT or UPDATE granted to
-- it. Record the demo economic outbox in the same commit as its cash event.
-- Subsequent replies/retries cannot write another receipt or physical permit.
CREATE FUNCTION bitdx_v2_authority.execute_ordinary_compound_demo_v2(
 effect text,command bytea,token bytea,preview text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE a bitdx_v2_authority.ordinary_compound_demo_actions_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 previous bitdx_v2_authority.ordinary_compound_demo_outbox_v2%ROWTYPE; result jsonb;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR session_user<>'bitdx_fixture_compound_demo_writer' OR inet_client_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR octet_length(command) IS NULL OR octet_length(command) NOT BETWEEN 1 AND 8192 OR octet_length(token) IS DISTINCT FROM 32 THEN
  RAISE EXCEPTION 'compound cash writer is restricted to the separate loopback fixture login' USING ERRCODE='P8747'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_compound_demo_actions_v2 WHERE effect_id=effect;
 IF NOT FOUND OR a.command_sha256 IS DISTINCT FROM sha256(command) THEN
  RAISE EXCEPTION 'compound command changed or lacks independent signed action' USING ERRCODE='P8747'; END IF;
 SELECT * INTO g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=a.grant_ref;
 IF NOT FOUND OR g.token_sha256 IS DISTINCT FROM token THEN RAISE EXCEPTION 'compound writer token mismatch' USING ERRCODE='P8747'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_compound_fixture_fence_v2(g.release_ref,g.release_epoch,g.symbol,g.writer_generation,g.writer_id,token);
 SELECT * INTO previous FROM bitdx_v2_authority.ordinary_compound_demo_outbox_v2 WHERE effect_id=effect;
 IF FOUND THEN
  IF (previous.grant_ref,previous.kind,previous.trade_id) IS DISTINCT FROM (g.grant_ref,a.kind,a.trade_id) THEN
   RAISE EXCEPTION 'compound durable replay identity differs' USING ERRCODE='P8747'; END IF;
  PERFORM bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(g.release_ref,g.release_epoch,g.symbol);
  RETURN previous.cash_receipt||jsonb_build_object('replayed',true);
 END IF;
 IF a.expires_at<=clock_timestamp() OR g.expires_at<=clock_timestamp() OR g.not_before>clock_timestamp() THEN
  RAISE EXCEPTION 'compound action expired before writing' USING ERRCODE='P8747'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_compound_demo_transactions_v2
 VALUES(effect,g.grant_ref,pg_current_xact_id(),a.kind,a.command_sha256,session_user);
 CASE a.kind
 WHEN 'PARTIAL_SLICE' THEN
  IF preview IS NULL THEN RAISE EXCEPTION 'native prechecked preview required alongside independent execution grant' USING ERRCODE='P8747'; END IF;
  result:=bitdx_v2_authority.apply_ordinary_compound_demo_slice_v2(effect,preview);
 WHEN 'TERMINAL_RESIDUAL_CLOSE' THEN
  IF preview IS NOT NULL THEN RAISE EXCEPTION 'terminal receipt cannot reuse partial preview as authority' USING ERRCODE='P8747'; END IF;
  result:=bitdx_v2_authority.apply_ordinary_compound_demo_terminal_v2(effect);
 ELSE RAISE EXCEPTION 'unsupported compound demo effect' USING ERRCODE='P8747';
 END CASE;
 result:=result-'replayed';
 INSERT INTO bitdx_v2_authority.ordinary_compound_demo_outbox_v2
 VALUES(effect,g.grant_ref,a.trade_id,a.kind,result,sha256(convert_to(result::text,'UTF8')));
 RETURN result||jsonb_build_object('replayed',false);
END $execute$;

-- Stable, exact physical ledger view for the separate fixture recovery
-- signer. It exposes only the two owned demo lots, their signed head chain,
-- the one BI2X pool and the actual economic receipts of this compound grant.
CREATE FUNCTION bitdx_v2_authority.build_ordinary_compound_demo_snapshot_v2(grant_arg text)
RETURNS text LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $snapshot$
DECLARE g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 cash bitdx_v2_authority.ordinary_close_head_v2;
 lots jsonb; wallets jsonb; events jsonb; terminal_count int; active_count int;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' THEN
  RAISE EXCEPTION 'compound recovery requires the owned disposable fixture' USING ERRCODE='P8747'; END IF;
 SELECT * INTO g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=grant_arg;
 IF NOT FOUND THEN RAISE EXCEPTION 'no independently imported compound grant' USING ERRCODE='P8747'; END IF;
 cash:=bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(g.release_ref,g.release_epoch,g.symbol);
 SELECT count(*),count(*) FILTER (WHERE h.state='TERMINAL'),
  jsonb_agg(jsonb_build_object('id',h.lot_id,'state',h.state,'version',h.version,'qty',h.qty_raw,
   'basis',h.basis_raw,'risk',h.risk_raw,'fee',h.fee_raw,'headSHA256',encode(h.chain_sha256,'hex'),
   'openingEffect',x.opening_effect_id,'lastEffect',h.last_effect_id) ORDER BY h.lot_id)
 INTO active_count,terminal_count,lots FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
  JOIN bitdx_v2_authority.ordinary_native_residual_origins_v2 x USING(lot_id)
 WHERE ((h.lot_id,(x.origin).account_id,(x.origin).side) IN ((g.long_lot,g.long_account,'LONG'),(g.short_lot,g.short_account,'SHORT')))
  AND ((x.origin).release_ref,(x.origin).release_epoch,(x.origin).symbol)=(g.release_ref,g.release_epoch,g.symbol);
 IF active_count<>2 OR terminal_count NOT IN(0,2) THEN
  RAISE EXCEPTION 'compound recovery requires both consistent durable native heads' USING ERRCODE='P8747'; END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
  LEFT JOIN bitdx_v2_authority.ordinary_owned_active_positions_v2 p USING(lot_id)
  WHERE h.lot_id IN(g.long_lot,g.short_lot) AND (
    (h.state='TERMINAL' AND p.lot_id IS NOT NULL) OR
    (h.state<>'TERMINAL' AND (p.lot_version,p.qty_raw,p.position_locked_raw)
      IS DISTINCT FROM (h.version,h.qty_raw,h.risk_raw::numeric+h.fee_raw)))) THEN
  RAISE EXCEPTION 'compound recovery active projection differs from durable physical head' USING ERRCODE='P8747'; END IF;
 IF EXISTS(SELECT FROM public.user_balances w WHERE w.market_type='FUTURES' AND w.user_id IN(g.long_account,g.short_account)
   AND (w."BI2XUSD"<w."BI2XUSD_locked" OR w."BI2XUSD_locked" IS DISTINCT FROM
   ((SELECT coalesce(sum(p.position_locked_raw),0) FROM bitdx_v2_authority.ordinary_owned_active_positions_v2 p WHERE p.user_id=w.user_id)
     +(SELECT coalesce(sum(o.risk_raw::numeric+o.fee_raw+o.opening_raw),0) FROM bitdx_v2_authority.ordinary_order_holds_v1 o
      WHERE o.user_id=w.user_id AND o.state='OPEN')))) THEN
  RAISE EXCEPTION 'compound recovery global physical collateral mismatch' USING ERRCODE='P8747'; END IF;
 SELECT jsonb_agg(jsonb_build_object('account',w.user_id,'balance',w."BI2XUSD",'locked',w."BI2XUSD_locked") ORDER BY w.user_id)
 INTO wallets FROM public.user_balances w WHERE w.market_type='FUTURES' AND w.user_id IN(g.long_account,g.short_account);
 IF jsonb_array_length(wallets) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'compound recovery wallet inventory missing' USING ERRCODE='P8747'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',o.effect_id,'kind',o.kind,'tradeId',o.trade_id,
   'receiptSHA256',encode(o.event_sha256,'hex')) ORDER BY o.kind,o.effect_id),'[]'::jsonb)
 INTO events FROM bitdx_v2_authority.ordinary_compound_demo_outbox_v2 o WHERE o.grant_ref=g.grant_ref;
 IF (terminal_count=2 AND jsonb_array_length(events)<>2)
 OR (terminal_count=0 AND jsonb_array_length(events)>1) THEN
  RAISE EXCEPTION 'compound economic receipt inventory conflicts with durable head state' USING ERRCODE='P8747'; END IF;
 RETURN jsonb_build_object('grant',grant_arg,'releaseRef',g.release_ref,'releaseEpoch',g.release_epoch,'symbol',g.symbol,
  'positions',lots,'wallets',wallets,'outbox',events,
  'pool',jsonb_build_object('version',cash.version,'principal',cash.principal_raw,'surplus',cash.surplus_raw,
   'cashHeadSHA256',encode(cash.chain_digest,'hex')))::text;
END $snapshot$;

CREATE FUNCTION bitdx_v2_authority.read_ordinary_compound_demo_snapshot_v2(grant_arg text,token bytea)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR session_user<>'bitdx_fixture_compound_recovery_reader'
 OR inet_client_addr() IS DISTINCT FROM '127.0.0.1'::inet OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'on'
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 g
  WHERE g.grant_ref=grant_arg AND g.token_sha256=token AND g.expires_at>clock_timestamp()) THEN
  RAISE EXCEPTION 'compound snapshot requires separate scoped TLS fixture recovery role' USING ERRCODE='P8747'; END IF;
 RETURN bitdx_v2_authority.build_ordinary_compound_demo_snapshot_v2(grant_arg);
END $read$;

CREATE FUNCTION bitdx_v2_authority.require_ordinary_compound_demo_outbox_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_compound_demo_outbox_v2 o
  WHERE (o.effect_id,o.grant_ref,o.kind)=(NEW.effect_id,NEW.grant_ref,NEW.kind)
    AND o.cash_receipt->>'commandSha256'=encode(NEW.command_sha256,'hex')) THEN
  RAISE EXCEPTION 'compound native effect has no exact immutable economic outbox at COMMIT' USING ERRCODE='P8747'; END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_compound_demo_outbox_at_commit_v2 AFTER INSERT ON bitdx_v2_authority.ordinary_compound_demo_transactions_v2
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_compound_demo_outbox_v2();

REVOKE ALL ON bitdx_v2_authority.ordinary_compound_demo_transactions_v2,bitdx_v2_authority.ordinary_compound_demo_outbox_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_native_compound_effect_v2(),
 bitdx_v2_authority.apply_ordinary_compound_demo_slice_v2(text,text),bitdx_v2_authority.apply_ordinary_compound_demo_terminal_v2(text),
 bitdx_v2_authority.execute_ordinary_compound_demo_v2(text,bytea,bytea,text),bitdx_v2_authority.require_ordinary_compound_demo_outbox_v2(),
 bitdx_v2_authority.build_ordinary_compound_demo_snapshot_v2(text),
 bitdx_v2_authority.read_ordinary_compound_demo_snapshot_v2(text,bytea) FROM PUBLIC;
COMMIT;
