-- #4d.5: physical residual state/CAS, native opening-bound, no public route.
-- Only a baseline can be staged without a committed v2 receipt, current
-- independent authority and exact same-transaction cash intent. Staging
-- neither removes nor duplicates an active v1 position or its collateral.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_native_residual_origins_v2(
 lot_id text PRIMARY KEY, origin bitdx_v2_authority.ordinary_residual_origin_v2 NOT NULL,
 opening_effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_opening_fill_receipts_v1,
 anchor_sha256 bytea NOT NULL CHECK(octet_length(anchor_sha256)=32),
 CHECK(lot_id=(origin).lot_id AND opening_effect_id=(origin).opening_effect_id AND (origin).symbol='BI2X-BI2XUSD')
);

CREATE TABLE bitdx_v2_authority.ordinary_native_residual_heads_v2(
 lot_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_native_residual_origins_v2,
 state text NOT NULL CHECK(state IN('STAGED','ACTIVE','TERMINAL')),
 version bigint NOT NULL CHECK(version>0),
 qty_raw bigint NOT NULL,basis_raw bigint NOT NULL,risk_raw bigint NOT NULL,fee_raw bigint NOT NULL,
 last_effect_id text NOT NULL, chain_sha256 bytea NOT NULL CHECK(octet_length(chain_sha256)=32),
 transition_tx xid8,
 CHECK((state='STAGED' AND version=1 AND transition_tx IS NULL AND last_effect_id~'^book-[a-f0-9]{64}$'
        AND qty_raw>0 AND basis_raw>0 AND risk_raw>0 AND fee_raw>=0)
 OR (state='ACTIVE' AND version>1 AND transition_tx IS NOT NULL AND last_effect_id~'^partial-posted-[a-f0-9]{64}$'
        AND qty_raw>0 AND basis_raw>0 AND risk_raw>0 AND fee_raw>=0)
 OR (state='TERMINAL' AND version>2 AND transition_tx IS NOT NULL AND last_effect_id~'^residual-close-[a-f0-9]{64}$'
        AND (qty_raw,basis_raw,risk_raw,fee_raw)=(0,0,0,0)))
);

-- Signed intake binds an independent candidate and the exact two CAS
-- predecessors; the older slice header has only a request digest. Never
-- alias these two concepts or accept a preview as signed execution.
CREATE TABLE bitdx_v2_authority.ordinary_native_residual_execution_bindings_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_partial_posted_close_v2,
 candidate_sha256 bytea NOT NULL CHECK(octet_length(candidate_sha256)=32),
 long_predecessor_sha256 bytea NOT NULL CHECK(octet_length(long_predecessor_sha256)=32),
 short_predecessor_sha256 bytea NOT NULL CHECK(octet_length(short_predecessor_sha256)=32),
 independent_binding_ref text NOT NULL UNIQUE CHECK(independent_binding_ref<>'')
);
CREATE TRIGGER ordinary_native_residual_binding_held_v2 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_native_residual_execution_bindings_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2();

-- Terminal closure of two already-versioned residuals is a distinct source
-- receipt. This reserved physical format cannot affect cash until the
-- terminal permit/commit audit and signed matcher recovery are composed.
CREATE TABLE bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2(
 effect_id text PRIMARY KEY CHECK(effect_id~'^residual-close-[a-f0-9]{64}$'),
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 writer_id text NOT NULL CHECK(writer_id<>''),writer_generation bigint NOT NULL CHECK(writer_generation>0),
 checkpoint_ref text NOT NULL CHECK(checkpoint_ref<>''),
 approval_ref text NOT NULL UNIQUE CHECK(approval_ref<>''),
 approval_sha256 bytea NOT NULL CHECK(octet_length(approval_sha256)=32),
 command_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(command_sha256)=32),
 candidate_sha256 bytea NOT NULL CHECK(octet_length(candidate_sha256)=32),
 trade_id text NOT NULL UNIQUE CHECK(trade_id<>''),
 long_lot text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_residual_origins_v2,
 short_lot text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_residual_origins_v2,
 long_version bigint NOT NULL CHECK(long_version>=2),
 short_version bigint NOT NULL CHECK(short_version>=2),
 long_predecessor_sha256 bytea NOT NULL CHECK(octet_length(long_predecessor_sha256)=32),
 short_predecessor_sha256 bytea NOT NULL CHECK(octet_length(short_predecessor_sha256)=32),
 closed_qty bigint NOT NULL CHECK(closed_qty>0),exit_price bigint NOT NULL CHECK(exit_price>0),
 exit_notional bigint NOT NULL CHECK(exit_notional>0),
 closing_fee bigint NOT NULL CHECK(closing_fee=0),CHECK(long_lot<>short_lot),
 CHECK(closed_qty::numeric*exit_price=exit_notional::numeric*10000000000),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_close_pools_v1
);
CREATE TRIGGER ordinary_native_terminal_held_v2 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2();

CREATE TABLE bitdx_v2_authority.ordinary_native_residual_history_v2(
 lot_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_residual_origins_v2,
 version_from bigint NOT NULL CHECK(version_from>0),version_to bigint NOT NULL,
 slice_effect_id text REFERENCES bitdx_v2_authority.ordinary_partial_posted_close_v2,
 terminal_effect_id text REFERENCES bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2,
 step bitdx_v2_authority.ordinary_residual_step_v2 NOT NULL,tx_id xid8 NOT NULL,
 PRIMARY KEY(lot_id,version_from),UNIQUE(lot_id,slice_effect_id),UNIQUE(lot_id,terminal_effect_id),
 CHECK(version_to::numeric=version_from::numeric+1 AND (step).lot_id=lot_id
  AND (step).version_from=version_from AND (step).version_to=version_to
  AND ((slice_effect_id IS NOT NULL AND terminal_effect_id IS NULL
     AND (step).kind='PARTIAL_SLICE' AND (step).effect_id=slice_effect_id)
    OR (slice_effect_id IS NULL AND terminal_effect_id IS NOT NULL
     AND (step).kind='TERMINAL_RESIDUAL_CLOSE' AND (step).effect_id=terminal_effect_id)))
);

CREATE TRIGGER ordinary_native_residual_origin_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_native_residual_origins_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_native_residual_history_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_native_residual_history_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_native_residual_binding_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_native_residual_execution_bindings_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_native_terminal_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Canonical selected active positions only. A staged version 1 is not read
-- as a second position; activated successors suppress their exact old lot.
-- Existing V1 callers don't use this view and receive no new capabilities.
CREATE VIEW bitdx_v2_authority.ordinary_owned_active_positions_v2 WITH(security_barrier=true) AS
 SELECT p.lot_id,p.user_id,p.release_ref,p.release_epoch,p.symbol,p.origin_order_id,
   p.fill_evidence_id,p.qty_raw,p.entry_price_raw,p.entry_notional_raw,
   p.position_risk_raw,p.position_fee_raw,p.position_locked_raw,p.lot_version
 FROM bitdx_v2_authority.ordinary_position_holds_v1 p
 WHERE NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
   WHERE h.lot_id=p.lot_id AND h.state IN('ACTIVE','TERMINAL'))
 UNION ALL
 SELECT p.lot_id,p.user_id,p.release_ref,p.release_epoch,p.symbol,p.origin_order_id,
   p.fill_evidence_id,h.qty_raw,p.entry_price_raw,h.basis_raw::numeric,
   h.risk_raw,h.fee_raw,h.risk_raw::numeric+h.fee_raw,h.version
 FROM bitdx_v2_authority.ordinary_position_holds_v1 p
 JOIN bitdx_v2_authority.ordinary_native_residual_heads_v2 h ON h.lot_id=p.lot_id AND h.state='ACTIVE';

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_original_residual_lot_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $old$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
   WHERE h.lot_id=OLD.lot_id AND h.state IN('ACTIVE','TERMINAL')) THEN
  RAISE EXCEPTION 'legacy original lot was superseded by native residual authority' USING ERRCODE='P8744';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $old$;
CREATE TRIGGER ordinary_original_residual_retirement_fence_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_position_holds_v1 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_original_residual_lot_v2();

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_native_residual_origin_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $anchor$
DECLARE a bitdx_v2_authority.ordinary_residual_origin_v2;
 h bitdx_v2_authority.ordinary_residual_head_v2;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'serializable residual anchor required' USING ERRCODE='P8744'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_position_holds_v1 p WHERE p.lot_id=NEW.lot_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'canonical v1 lot unavailable' USING ERRCODE='P8744'; END IF;
 a:=bitdx_v2_authority.read_ordinary_residual_origin_v2(
  (NEW.origin).release_ref,(NEW.origin).release_epoch,(NEW.origin).symbol,NEW.lot_id);
 h:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,'{}'::bitdx_v2_authority.ordinary_residual_step_v2[]);
 IF a IS DISTINCT FROM NEW.origin OR (NEW.opening_effect_id,NEW.anchor_sha256) IS DISTINCT FROM (a.opening_effect_id,h.chain_sha256) THEN
  RAISE EXCEPTION 'native residual anchor did not match exact owned v1 lot' USING ERRCODE='P8744'; END IF;
 RETURN NEW;
END $anchor$;
CREATE TRIGGER ordinary_native_residual_origin_fence_v2 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_native_residual_origins_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_native_residual_origin_v2();

-- Derive the exact next input from locked native heads and immutable
-- authoritative v2 economic evidence, not from a caller's JSON arithmetic.
CREATE FUNCTION bitdx_v2_authority.read_ordinary_native_slice_step_v2(e text,lot text)
RETURNS bitdx_v2_authority.ordinary_residual_step_v2 LANGUAGE plpgsql STABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $step$
DECLARE s bitdx_v2_authority.ordinary_residual_step_v2;
BEGIN
 SELECT 'PARTIAL_SLICE'::text,r.effect_id,r.trade_id,r.release_ref,r.release_epoch,r.symbol,
 l.lot_id,l.account_id,l.owner_side,l.opening_effect_id,l.version_before,l.version_after,
 CASE l.owner_side WHEN 'LONG' THEN b.long_predecessor_sha256 ELSE b.short_predecessor_sha256 END,
 b.candidate_sha256,r.request_digest,r.approval_digest,l.qty_closed,l.basis_closed,l.risk_released,l.fee_released,
 r.exit_notional_raw,l.pnl_raw,l.closing_fee_raw INTO s
 FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 r
 JOIN bitdx_v2_authority.ordinary_partial_posted_leg_v2 l ON l.effect_id=r.effect_id AND l.lot_id=lot
 JOIN bitdx_v2_authority.ordinary_native_residual_execution_bindings_v2 b ON b.effect_id=r.effect_id
 JOIN bitdx_v2_authority.ordinary_partial_cash_postings_v2 p ON p.effect_id=r.effect_id AND p.kind=l.owner_side
   AND p.account_id=l.account_id AND p.tx_id=pg_current_xact_id_if_assigned()
 WHERE r.effect_id=e AND bitdx_v2_authority.match_ordinary_partial_posting_v2(p);
 IF NOT FOUND THEN RAISE EXCEPTION 'no same-transaction independently bound slice receipt and cash intent' USING ERRCODE='P8744'; END IF;
 RETURN s;
END $step$;

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_native_residual_history_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $history$
DECLARE h bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE; s bitdx_v2_authority.ordinary_residual_step_v2;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
 OR NEW.slice_effect_id IS NULL OR NEW.terminal_effect_id IS NOT NULL THEN
  RAISE EXCEPTION 'terminal native cash lane not composed, or residual step is not transaction-bound' USING ERRCODE='P8744'; END IF;
 SELECT * INTO h FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=NEW.lot_id FOR UPDATE;
 IF NOT FOUND OR h.state NOT IN('STAGED','ACTIVE') OR h.version IS DISTINCT FROM NEW.version_from THEN
  RAISE EXCEPTION 'stale or noncurrent native lot revision' USING ERRCODE='P8744'; END IF;
 s:=bitdx_v2_authority.read_ordinary_native_slice_step_v2(NEW.slice_effect_id,NEW.lot_id);
 IF s IS DISTINCT FROM NEW.step OR s.previous_head_sha256 IS DISTINCT FROM h.chain_sha256 THEN
  RAISE EXCEPTION 'native residual step differs from independently bound exact receipt' USING ERRCODE='P8744'; END IF;
 RETURN NEW;
END $history$;
CREATE TRIGGER ordinary_native_residual_history_fence_v2 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_native_residual_history_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_native_residual_history_v2();

CREATE FUNCTION bitdx_v2_authority.require_ordinary_native_residual_history_commit_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
    JOIN bitdx_v2_authority.ordinary_partial_native_cas_seals_v2 c ON c.lot_id=h.lot_id AND c.successor_digest=h.chain_sha256
    WHERE (h.lot_id,h.version,h.transition_tx,h.last_effect_id,h.state)
    =(NEW.lot_id,NEW.version_to,NEW.tx_id,NEW.slice_effect_id,'ACTIVE')
    AND (c.effect_id,c.owner_side,c.tx_id,c.version_before,c.version_after,c.predecessor_digest)
    =(NEW.slice_effect_id,(NEW.step).side,NEW.tx_id,NEW.version_from,NEW.version_to,(NEW.step).previous_head_sha256)) THEN
  RAISE EXCEPTION 'native residual history did not commit the exact physical head and cash CAS seal' USING ERRCODE='P8744';
 END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_native_residual_history_at_commit_v2 AFTER INSERT
 ON bitdx_v2_authority.ordinary_native_residual_history_v2 DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_native_residual_history_commit_v2();

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_native_residual_head_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $head$
DECLARE a bitdx_v2_authority.ordinary_residual_origin_v2; result bitdx_v2_authority.ordinary_residual_head_v2;
 steps bitdx_v2_authority.ordinary_residual_step_v2[]; lane text;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'native residual heads cannot be removed' USING ERRCODE='P8744'; END IF;
 IF current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'serializable physical residual operation required' USING ERRCODE='P8744'; END IF;
 SELECT (o.origin).* INTO a FROM bitdx_v2_authority.ordinary_native_residual_origins_v2 o WHERE o.lot_id=NEW.lot_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'physical head has no owned anchor' USING ERRCODE='P8744'; END IF;
 IF TG_OP='INSERT' THEN
  IF NEW.version IS DISTINCT FROM 1 OR NEW.state IS DISTINCT FROM 'STAGED' OR NEW.transition_tx IS NOT NULL THEN
   RAISE EXCEPTION 'only a native version-1 staging head can be created directly' USING ERRCODE='P8744'; END IF;
  steps:='{}';
  lane:='STAGED';
 ELSE
  IF NEW.lot_id IS DISTINCT FROM OLD.lot_id OR NEW.version::numeric IS DISTINCT FROM OLD.version::numeric+1
    OR OLD.state NOT IN('STAGED','ACTIVE') OR NEW.transition_tx IS DISTINCT FROM pg_current_xact_id_if_assigned()
    OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_history_v2 j
    WHERE (j.lot_id,j.version_from,j.version_to,j.tx_id)= (OLD.lot_id,OLD.version,NEW.version,NEW.transition_tx)
      AND (j.step).previous_head_sha256=OLD.chain_sha256) THEN
   RAISE EXCEPTION 'physical residual CAS has no exact current native posting step' USING ERRCODE='P8744'; END IF;
  SELECT array_agg(j.step ORDER BY j.version_from) INTO steps
  FROM (SELECT step,version_from FROM bitdx_v2_authority.ordinary_native_residual_history_v2
        WHERE lot_id=OLD.lot_id ORDER BY version_from LIMIT 2049) j;
  lane:='ACTIVE';
 END IF;
 result:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,steps);
 IF (NEW.state,NEW.version,NEW.qty_raw,NEW.basis_raw,NEW.risk_raw,NEW.fee_raw,NEW.last_effect_id,NEW.chain_sha256)
 IS DISTINCT FROM (lane,result.version,result.qty_raw,result.basis_raw,result.risk_raw,result.fee_raw,result.last_effect_id,result.chain_sha256) THEN
   RAISE EXCEPTION 'physical residual head diverges from exact immutable lineage' USING ERRCODE='P8744'; END IF;
 RETURN NEW;
END $head$;
CREATE TRIGGER ordinary_native_residual_head_fence_v2 BEFORE INSERT OR UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_native_residual_heads_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_native_residual_head_v2();

-- Private baseline staging + cold read contract. It has no cash privileges,
-- never writes balances, and leaves the v1 row fully active.
CREATE FUNCTION bitdx_v2_authority.stage_ordinary_native_residual_v2(rel text,ep bigint,book text,lot text)
RETURNS bitdx_v2_authority.ordinary_native_residual_heads_v2 LANGUAGE plpgsql
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $stage$
DECLARE a bitdx_v2_authority.ordinary_residual_origin_v2; h bitdx_v2_authority.ordinary_residual_head_v2;
 old bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE;
 locked numeric; known numeric;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'serializable native staging required' USING ERRCODE='P8744'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_position_holds_v1 p WHERE p.lot_id=lot FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'canonical active original lot absent' USING ERRCODE='P8744'; END IF;
 a:=bitdx_v2_authority.read_ordinary_residual_origin_v2(rel,ep,book,lot);
 SELECT "BI2XUSD_locked" INTO STRICT locked FROM public.user_balances WHERE user_id=a.account_id AND market_type='FUTURES';
 SELECT coalesce(sum(risk_raw::numeric+fee_raw+opening_raw),0)+(SELECT coalesce(sum(position_locked_raw),0)
  FROM bitdx_v2_authority.ordinary_owned_active_positions_v2 p WHERE p.user_id=a.account_id) INTO known
 FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE user_id=a.account_id AND state='OPEN';
 IF known IS DISTINCT FROM locked THEN RAISE EXCEPTION 'physical wallet collateral is not reconciled' USING ERRCODE='P8744'; END IF;
 h:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,'{}'::bitdx_v2_authority.ordinary_residual_step_v2[]);
 SELECT * INTO old FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=lot;
 IF FOUND THEN
  IF (old.state,old.version,old.chain_sha256) IS DISTINCT FROM ('STAGED',h.version,h.chain_sha256) THEN
   RAISE EXCEPTION 'old opening cannot overwrite a native active residual' USING ERRCODE='P8744'; END IF;
  RETURN old;
 END IF;
 INSERT INTO bitdx_v2_authority.ordinary_native_residual_origins_v2 VALUES(lot,a,a.opening_effect_id,h.chain_sha256);
 INSERT INTO bitdx_v2_authority.ordinary_native_residual_heads_v2
 VALUES(lot,'STAGED',h.version,h.qty_raw,h.basis_raw,h.risk_raw,h.fee_raw,h.last_effect_id,h.chain_sha256,NULL)
 RETURNING * INTO old;
 RETURN old;
END $stage$;

-- Held CAS API for both exact slices together. Requires receipt, signed
-- binding and both cash intent rows from the same independently authorized
-- outer transaction. The current migrations keep those inputs hard-closed.
CREATE FUNCTION bitdx_v2_authority.apply_ordinary_native_residual_pair_v2(e text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $apply$
DECLARE r bitdx_v2_authority.ordinary_partial_posted_close_v2%ROWTYPE;
 l bitdx_v2_authority.ordinary_partial_posted_leg_v2%ROWTYPE;
 a bitdx_v2_authority.ordinary_residual_origin_v2; s bitdx_v2_authority.ordinary_residual_step_v2;
 prior bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE; h bitdx_v2_authority.ordinary_residual_head_v2;
 steps bitdx_v2_authority.ordinary_residual_step_v2[]; n int:=0;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'serializable paired native residual required' USING ERRCODE='P8744'; END IF;
 SELECT * INTO r FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 WHERE effect_id=e;
 IF NOT FOUND THEN RAISE EXCEPTION 'no immutable authorized paired cash receipt' USING ERRCODE='P8744'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_partial_cash_fence_v2(r);
 FOR l IN SELECT * FROM bitdx_v2_authority.ordinary_partial_posted_leg_v2 WHERE effect_id=e ORDER BY lot_id LOOP
  PERFORM 1 FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE lot_id=l.lot_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'canonical physical lot missing at CAS' USING ERRCODE='P8744'; END IF;
  SELECT * INTO prior FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=l.lot_id FOR UPDATE;
  IF NOT FOUND THEN prior:=bitdx_v2_authority.stage_ordinary_native_residual_v2(r.release_ref,r.release_epoch,r.symbol,l.lot_id); END IF;
  s:=bitdx_v2_authority.read_ordinary_native_slice_step_v2(e,l.lot_id);
  IF (prior.version,prior.qty_raw,prior.basis_raw,prior.risk_raw,prior.fee_raw,prior.chain_sha256)
    IS DISTINCT FROM (l.version_before,l.qty_before,l.basis_before,l.risk_before,l.fee_before,s.previous_head_sha256) THEN
   RAISE EXCEPTION 'native residual compare-and-swap predecessor mismatch' USING ERRCODE='P8744'; END IF;
  INSERT INTO bitdx_v2_authority.ordinary_native_residual_history_v2
   VALUES(l.lot_id,l.version_before,l.version_after,e,NULL,s,pg_current_xact_id());
  SELECT (o.origin).* INTO STRICT a FROM bitdx_v2_authority.ordinary_native_residual_origins_v2 o WHERE o.lot_id=l.lot_id;
  SELECT array_agg(j.step ORDER BY j.version_from) INTO steps
   FROM (SELECT step,version_from FROM bitdx_v2_authority.ordinary_native_residual_history_v2
         WHERE lot_id=l.lot_id ORDER BY version_from LIMIT 2049) j;
  h:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,steps);
  IF (h.version,h.active,h.qty_raw,h.basis_raw,h.risk_raw,h.fee_raw)
    IS DISTINCT FROM (l.version_after,true,l.qty_after,l.basis_after,l.risk_after,l.fee_after) THEN
   RAISE EXCEPTION 'folded successor differs from exact paired cash receipt' USING ERRCODE='P8744'; END IF;
  -- A physical MVCC bump on the version-1 row before activating its
  -- successor prevents a v1 writer with an older serializable snapshot
  -- from deleting a now-retired original. No v1 amount/version is changed.
  IF prior.state='STAGED' THEN
   UPDATE bitdx_v2_authority.ordinary_position_holds_v1 p SET position_locked_raw=p.position_locked_raw
    WHERE p.lot_id=l.lot_id AND p.lot_version=1;
   IF NOT FOUND THEN RAISE EXCEPTION 'native original MVCC retirement fence unavailable' USING ERRCODE='P8744'; END IF;
  END IF;
  UPDATE bitdx_v2_authority.ordinary_native_residual_heads_v2 SET state='ACTIVE',version=h.version,qty_raw=h.qty_raw,
   basis_raw=h.basis_raw,risk_raw=h.risk_raw,fee_raw=h.fee_raw,last_effect_id=h.last_effect_id,chain_sha256=h.chain_sha256,
   transition_tx=pg_current_xact_id() WHERE lot_id=l.lot_id AND version=prior.version AND chain_sha256=prior.chain_sha256;
  IF NOT FOUND THEN RAISE EXCEPTION 'paired native residual lost physical compare-and-swap' USING ERRCODE='P8744'; END IF;
  INSERT INTO bitdx_v2_authority.ordinary_partial_native_cas_seals_v2(effect_id,owner_side,tx_id,lot_id,version_before,version_after,
    predecessor_digest,successor_digest) VALUES(e,l.owner_side,pg_current_xact_id(),l.lot_id,l.version_before,l.version_after,
    prior.chain_sha256,h.chain_sha256);
  n:=n+1;
 END LOOP;
 IF n<>2 THEN RAISE EXCEPTION 'native residual operation requires both exact owned legs' USING ERRCODE='P8744'; END IF;
END $apply$;

REVOKE ALL ON bitdx_v2_authority.ordinary_native_residual_origins_v2,bitdx_v2_authority.ordinary_native_residual_heads_v2,
 bitdx_v2_authority.ordinary_native_residual_execution_bindings_v2,bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2,
 bitdx_v2_authority.ordinary_native_residual_history_v2,bitdx_v2_authority.ordinary_owned_active_positions_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_original_residual_lot_v2(),
 bitdx_v2_authority.guard_ordinary_native_residual_origin_v2(),bitdx_v2_authority.read_ordinary_native_slice_step_v2(text,text),
 bitdx_v2_authority.guard_ordinary_native_residual_history_v2(),bitdx_v2_authority.guard_ordinary_native_residual_head_v2(),
 bitdx_v2_authority.require_ordinary_native_residual_history_commit_v2(),
 bitdx_v2_authority.stage_ordinary_native_residual_v2(text,bigint,text,text),
 bitdx_v2_authority.apply_ordinary_native_residual_pair_v2(text) FROM PUBLIC;
COMMIT;
