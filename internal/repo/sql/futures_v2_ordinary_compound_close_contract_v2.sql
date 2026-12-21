-- Exact BI2X slice + terminal economic contract for isolated positive testing.
-- Deliberately opt-in and refused on every database except the owned fixture.
-- No importer is mounted and all new economic receipt insertions hard-deny.
BEGIN;
DO $isolated$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
   OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'compound close contract limited to the native isolated fixture' USING ERRCODE='P8745';
 END IF;
END $isolated$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- Independently verified demo authorization must bind both operations; it
-- cannot be manufactured by a SQL caller or inferred from a preview. The
-- two closing outcomes are distinct, ordered, and owned by the same pair.
CREATE TABLE bitdx_v2_authority.ordinary_native_compound_demo_grants_v2(
 grant_ref text PRIMARY KEY CHECK(grant_ref<>''),
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 asset text NOT NULL CHECK(asset='BI2XUSD'),market text NOT NULL CHECK(market='FUTURES'),
 scope text NOT NULL CHECK(scope='VOLUNTARY_ISOLATED_LIMIT_GTC_ZERO_EXACT'),
 writer_id text NOT NULL CHECK(writer_id<>''),writer_generation bigint NOT NULL CHECK(writer_generation>0),
 token_sha256 bytea NOT NULL CHECK(octet_length(token_sha256)=32),
 custody_approval_ref text NOT NULL CHECK(custody_approval_ref<>''),
 long_account text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 short_account text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 long_lot text NOT NULL,short_lot text NOT NULL,
 initial_long_version bigint NOT NULL CHECK(initial_long_version>0),
 initial_short_version bigint NOT NULL CHECK(initial_short_version>0),
 slice_effect_id text NOT NULL UNIQUE CHECK(slice_effect_id~'^partial-posted-[a-f0-9]{64}$'),
 slice_approval_ref text NOT NULL UNIQUE CHECK(slice_approval_ref<>'' AND slice_approval_ref<>grant_ref),
 slice_approval_sha256 bytea NOT NULL CHECK(octet_length(slice_approval_sha256)=32),
 terminal_effect_id text NOT NULL UNIQUE CHECK(terminal_effect_id~'^residual-close-[a-f0-9]{64}$'),
 terminal_approval_ref text NOT NULL UNIQUE CHECK(terminal_approval_ref<>'' AND terminal_approval_ref<>slice_approval_ref AND terminal_approval_ref<>grant_ref),
 terminal_approval_sha256 bytea NOT NULL CHECK(octet_length(terminal_approval_sha256)=32
     AND terminal_approval_sha256<>slice_approval_sha256),
 independent_signer_ref text NOT NULL CHECK(independent_signer_ref<>'' AND independent_signer_ref<>writer_id),
 verified_signed_grant_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(verified_signed_grant_sha256)=32),
 independent_recovery_key_sha256 bytea NOT NULL CHECK(octet_length(independent_recovery_key_sha256)=32),
 not_before timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 CHECK(long_account<>short_account AND long_lot<>short_lot
     AND expires_at>not_before AND expires_at<=not_before+interval '15 minutes')
);
CREATE TRIGGER ordinary_native_compound_demo_grant_held_v2 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2();
CREATE TRIGGER ordinary_native_compound_demo_grant_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE TABLE bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2,
 grant_ref text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_native_compound_demo_grants_v2,
 predecessor_slice_effect_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_partial_posted_close_v2,
 custody_account text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 pool_version bigint NOT NULL CHECK(pool_version>2),
 principal_before bigint NOT NULL CHECK(principal_before>=0),principal_after bigint NOT NULL CHECK(principal_after>=0),
 surplus_before bigint NOT NULL CHECK(surplus_before>=0),surplus_after bigint NOT NULL CHECK(surplus_after>=0),
 long_pnl bigint NOT NULL,short_pnl bigint NOT NULL,tx_id xid8 NOT NULL,
 CHECK(long_pnl::numeric+short_pnl+principal_after::numeric-principal_before+surplus_after::numeric-surplus_before=0)
);
CREATE TRIGGER ordinary_native_compound_terminal_cash_held_v2 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2();
CREATE TRIGGER ordinary_native_compound_terminal_cash_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Common movement ledger: no terminal is silently cast back to a v1 close
-- or a positive-residual slice. The exact typed identity is hashed.
CREATE VIEW bitdx_v2_authority.ordinary_native_compound_close_movements_v2 WITH(security_barrier=true) AS
 SELECT m.* FROM bitdx_v2_authority.ordinary_close_movements_v2 m
 UNION ALL
 SELECT 3::int,r.effect_id,r.trade_id,r.release_ref,r.release_epoch,r.symbol,c.custody_account,c.pool_version,
  c.principal_before,c.principal_after,c.surplus_before,c.surplus_after,c.long_pnl,c.short_pnl
 FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 r
 JOIN bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 c USING(effect_id);

CREATE FUNCTION bitdx_v2_authority.fold_ordinary_native_compound_close_v2(rel text,ep bigint,book text,custodian text,funded bigint,
 moves bitdx_v2_authority.ordinary_close_move_v2[])
RETURNS bitdx_v2_authority.ordinary_close_head_v2 LANGUAGE plpgsql IMMUTABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fold$
DECLARE m bitdx_v2_authority.ordinary_close_move_v2;
 h bitdx_v2_authority.ordinary_close_head_v2; ids text[]:='{}'; trades text[]:='{}';
 p numeric; s numeric; net numeric;
BEGIN
 IF rel IS NULL OR rel='' OR ep IS NULL OR ep<1 OR book IS DISTINCT FROM 'BI2X-BI2XUSD'
 OR custodian IS NULL OR custodian='' OR funded IS NULL OR funded<=0 OR moves IS NULL OR cardinality(moves)>2048 THEN
  RAISE EXCEPTION 'bounded same-contract compound cash fold required' USING ERRCODE='P8745'; END IF;
 h:=ROW(1::bigint,funded,0::bigint,sha256(convert_to('BITDX_COMPOUND_CLOSE_CHAIN_V2'||chr(10)||
    jsonb_build_array(rel,ep,book,custodian,funded)::text,'UTF8')));
 FOR m IN SELECT * FROM unnest(moves) u ORDER BY u.pool_version LOOP
  IF (m.release_ref,m.release_epoch,m.symbol,m.custody_user_id,m.pool_version,m.principal_before,m.surplus_before)
  IS DISTINCT FROM (rel,ep,book,custodian,h.version+1,h.principal_raw,h.surplus_raw)
  OR m.long_pnl_raw IS NULL OR m.short_pnl_raw IS NULL OR m.trade_id IS NULL OR m.trade_id='' OR m.trade_id=ANY(trades)
  OR m.effect_id IS NULL OR m.effect_id=ANY(ids) OR m.format_version IS NULL OR m.format_version NOT IN(1,2,3)
  OR (m.format_version=1 AND m.effect_id!~'^close-[a-f0-9]{64}$')
  OR (m.format_version=2 AND m.effect_id!~'^partial-posted-[a-f0-9]{64}$')
  OR (m.format_version=3 AND m.effect_id!~'^residual-close-[a-f0-9]{64}$') THEN
   RAISE EXCEPTION 'compound movement scope, order or typed effect identity mismatch' USING ERRCODE='P8745'; END IF;
  net:=m.long_pnl_raw::numeric+m.short_pnl_raw;
  IF net>=0 THEN
   s:=greatest(0,h.surplus_raw::numeric-net);
   p:=h.principal_raw::numeric-greatest(0,net-h.surplus_raw);
  ELSE
   p:=least(funded::numeric,h.principal_raw::numeric-net);
   s:=h.surplus_raw::numeric+(-net-(p-h.principal_raw));
  END IF;
  IF p<0 OR s<0 OR p+s>9223372036854775807 OR
   (m.principal_after::numeric,m.surplus_after::numeric) IS DISTINCT FROM (p,s) THEN
   RAISE EXCEPTION 'compound cash draw or restoration exceeds approved same-contract principal and surplus' USING ERRCODE='P8745'; END IF;
  h:=ROW(m.pool_version,p::bigint,s::bigint,sha256(h.chain_digest||convert_to(to_jsonb(m)::text,'UTF8')));
  ids:=array_append(ids,m.effect_id);trades:=array_append(trades,m.trade_id);
 END LOOP;
 RETURN h;
END $fold$;

-- Independently approved compound identity for either operation. Must be
-- rechecked before permits and at COMMIT in the eventual outer transaction.
-- No receipt is expected to exist yet when signed gate admission is checked.
CREATE FUNCTION bitdx_v2_authority.require_ordinary_native_compound_demo_v2(
 grant_arg text, kind text, effect text, rel text, ep bigint, book text, writer text, gen bigint, token bytea,
 approval_sha bytea, long_user text, short_user text, long_id text, short_id text, long_ver bigint, short_ver bigint)
RETURNS bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 LANGUAGE plpgsql
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $grant$
DECLARE g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 slice_receipt bitdx_v2_authority.ordinary_partial_posted_close_v2%ROWTYPE;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR book IS DISTINCT FROM 'BI2X-BI2XUSD' OR kind IS NULL OR kind NOT IN('PARTIAL_SLICE','TERMINAL_RESIDUAL_CLOSE') THEN
  RAISE EXCEPTION 'compound authorization limited to exact owned synthetic serializable BI2X' USING ERRCODE='P8745'; END IF;
 SELECT * INTO g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=grant_arg;
 IF NOT FOUND OR (g.release_ref,g.release_epoch,g.symbol,g.writer_id,g.writer_generation,g.token_sha256,
    g.long_account,g.short_account,g.long_lot,g.short_lot)
  IS DISTINCT FROM (rel,ep,book,writer,gen,token,long_user,short_user,long_id,short_id)
 OR g.not_before>clock_timestamp() OR g.expires_at<=clock_timestamp() THEN
  RAISE EXCEPTION 'exact independently signed compound demo grant unavailable' USING ERRCODE='P8745'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,token);
 PERFORM 1 FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 x WHERE x.grant_ref=grant_arg FOR UPDATE;
 IF NOT FOUND OR g.expires_at<=clock_timestamp() THEN
  RAISE EXCEPTION 'compound demo grant expired during lock' USING ERRCODE='P8745'; END IF;
 IF kind='PARTIAL_SLICE' THEN
  IF (effect,approval_sha,long_ver,short_ver) IS DISTINCT FROM
   (g.slice_effect_id,g.slice_approval_sha256,g.initial_long_version,g.initial_short_version) THEN
   RAISE EXCEPTION 'slice does not match the compound grant' USING ERRCODE='P8745'; END IF;
 ELSE
  IF (effect,approval_sha,long_ver::numeric,short_ver::numeric) IS DISTINCT FROM
    (g.terminal_effect_id,g.terminal_approval_sha256,g.initial_long_version::numeric+1,g.initial_short_version::numeric+1) THEN
   RAISE EXCEPTION 'terminal does not match independently approved residual versions' USING ERRCODE='P8745'; END IF;
  SELECT * INTO slice_receipt FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 WHERE effect_id=g.slice_effect_id;
  IF NOT FOUND OR (slice_receipt.release_ref,slice_receipt.release_epoch,slice_receipt.symbol,slice_receipt.approval_ref,slice_receipt.approval_digest)
      IS DISTINCT FROM (rel,ep,book,g.slice_approval_ref,g.slice_approval_sha256)
   OR (SELECT count(*) FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
       JOIN bitdx_v2_authority.ordinary_partial_posted_leg_v2 l ON (l.lot_id,l.version_after)=(h.lot_id,h.version)
       WHERE l.effect_id=g.slice_effect_id AND h.state='ACTIVE' AND h.last_effect_id=g.slice_effect_id
        AND ((l.owner_side='LONG' AND (l.account_id,h.lot_id,h.version)=(long_user,long_id,long_ver))
          OR (l.owner_side='SHORT' AND (l.account_id,h.lot_id,h.version)=(short_user,short_id,short_ver))))<>2
   OR (SELECT count(*) FROM bitdx_v2_authority.ordinary_partial_permit_consumptions_v2 m
        WHERE m.effect_id=g.slice_effect_id)<>3 THEN
   RAISE EXCEPTION 'terminal grant needs two active residuals and original consumed cash permits' USING ERRCODE='P8745'; END IF;
 END IF;
 RETURN g;
END $grant$;

-- The future terminal executor must derive its pool movement from the
-- two real live heads under the compound grant, not register a naked debit.
-- Keep this check separate from the immutable terminal receipt head. A
-- later reviewed integration must still provide its physical cash permit
-- consumption and terminal CAS before removing any held guards.
CREATE FUNCTION bitdx_v2_authority.validate_ordinary_native_compound_terminal_cash_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $terminal$
DECLARE r bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 l bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE;
 s bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE;
 pool bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE;
BEGIN
 SELECT * INTO r FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 WHERE effect_id=NEW.effect_id;
 IF NOT FOUND OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned() THEN
   RAISE EXCEPTION 'terminal cash has no same-transaction typed receipt' USING ERRCODE='P8745'; END IF;
 SELECT * INTO g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=NEW.grant_ref;
 IF NOT FOUND OR NEW.predecessor_slice_effect_id IS DISTINCT FROM g.slice_effect_id
 OR r.approval_ref IS DISTINCT FROM g.terminal_approval_ref THEN
   RAISE EXCEPTION 'terminal cash not bound to the granted predecessor and recovery' USING ERRCODE='P8745'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_native_compound_demo_v2(NEW.grant_ref,'TERMINAL_RESIDUAL_CLOSE',
   r.effect_id,r.release_ref,r.release_epoch,r.symbol,r.writer_id,r.writer_generation,g.token_sha256,
   r.approval_sha256,g.long_account,g.short_account,r.long_lot,r.short_lot,r.long_version,r.short_version);
 SELECT * INTO STRICT pool FROM bitdx_v2_authority.ordinary_close_pools_v1
 WHERE (release_ref,release_epoch,symbol)=(r.release_ref,r.release_epoch,r.symbol) FOR UPDATE;
 IF (pool.custody_user_id,pool.version::numeric+1,pool.principal_raw,pool.surplus_raw)
 IS DISTINCT FROM (NEW.custody_account,NEW.pool_version::numeric,NEW.principal_before,NEW.surplus_before)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1 a
   WHERE (a.release_ref,a.release_epoch,a.symbol,a.custody_user_id,a.approval_ref,a.asset,a.funded_raw)
    =(r.release_ref,r.release_epoch,r.symbol,NEW.custody_account,g.custody_approval_ref,'BI2XUSD',pool.funded_raw)
     AND a.active AND a.approved_until>clock_timestamp()) THEN
   RAISE EXCEPTION 'terminal cash pool/prefund revision is not exact' USING ERRCODE='P8745'; END IF;
 -- Lock both heads in the same global order before reading either amount.
 PERFORM 1 FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id IN(r.long_lot,r.short_lot)
  ORDER BY lot_id FOR UPDATE;
 SELECT * INTO STRICT l FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=r.long_lot;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=r.short_lot;
 IF (l.state,l.version,l.chain_sha256,l.qty_raw,l.last_effect_id)
 IS DISTINCT FROM ('ACTIVE'::text,r.long_version,r.long_predecessor_sha256,r.closed_qty,NEW.predecessor_slice_effect_id)
 OR (s.state,s.version,s.chain_sha256,s.qty_raw,s.last_effect_id)
 IS DISTINCT FROM ('ACTIVE'::text,r.short_version,r.short_predecessor_sha256,r.closed_qty,NEW.predecessor_slice_effect_id)
 OR (NEW.long_pnl::numeric,NEW.short_pnl::numeric) IS DISTINCT FROM
   (r.exit_notional::numeric-l.basis_raw,s.basis_raw::numeric-r.exit_notional)
 OR -NEW.long_pnl::numeric>l.risk_raw OR -NEW.short_pnl::numeric>s.risk_raw THEN
  RAISE EXCEPTION 'terminal does not close exactly the two current funded residuals' USING ERRCODE='P8745'; END IF;
 RETURN NEW;
END $terminal$;
CREATE TRIGGER ordinary_native_compound_terminal_cash_verified_v2 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.validate_ordinary_native_compound_terminal_cash_v2();

-- Cross-version pool-side commit gate candidate. The terminal physical
-- transaction must separately prove/consume its exact three distinct permits
-- and terminal head CASs before this helper can be used for a wallet guard.
-- Deliberately refuses any terminal pending that integration; v1/slice use
-- already reviewed exact physical reconciliation, not a relaxed aggregate.
CREATE FUNCTION bitdx_v2_authority.audit_ordinary_native_compound_pool_v2(rel text,ep bigint,book text)
RETURNS bitdx_v2_authority.ordinary_close_head_v2 LANGUAGE plpgsql STABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $audit$
DECLARE pool bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE;
 legacy bitdx_v2_authority.ordinary_close_head_v2; typed bitdx_v2_authority.ordinary_close_head_v2;
 m bitdx_v2_authority.ordinary_close_move_v2[];
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 r
   WHERE (r.release_ref,r.release_epoch,r.symbol)=(rel,ep,book)) THEN
  RAISE EXCEPTION 'terminal-specific three-party physical cash permit handling is not mounted' USING ERRCODE='P8745';
 END IF;
 legacy:=bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(rel,ep,book);
 IF book<>'BI2X-BI2XUSD' THEN RETURN legacy; END IF;
 SELECT * INTO STRICT pool FROM bitdx_v2_authority.ordinary_close_pools_v1 p
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(rel,ep,book);
 SELECT coalesce(array_agg(ROW(s.*)::bitdx_v2_authority.ordinary_close_move_v2 ORDER BY s.pool_version),
   '{}'::bitdx_v2_authority.ordinary_close_move_v2[]) INTO m
 FROM (SELECT * FROM bitdx_v2_authority.ordinary_native_compound_close_movements_v2 r
  WHERE (r.release_ref,r.release_epoch,r.symbol)=(rel,ep,book) LIMIT 2049) s;
 typed:=bitdx_v2_authority.fold_ordinary_native_compound_close_v2(rel,ep,book,pool.custody_user_id,pool.funded_raw,m);
 IF (typed.version,typed.principal_raw,typed.surplus_raw) IS DISTINCT FROM
    (legacy.version,legacy.principal_raw,legacy.surplus_raw) THEN
  RAISE EXCEPTION 'typed compound fold diverges from existing physical reconciliation' USING ERRCODE='P8745'; END IF;
 RETURN typed;
END $audit$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_native_compound_demo_grants_v2,
 bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2,bitdx_v2_authority.ordinary_native_compound_close_movements_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.fold_ordinary_native_compound_close_v2(text,bigint,text,text,bigint,
 bitdx_v2_authority.ordinary_close_move_v2[]),
 bitdx_v2_authority.require_ordinary_native_compound_demo_v2(text,text,text,text,bigint,text,text,bigint,bytea,bytea,
 text,text,text,text,bigint,bigint),bitdx_v2_authority.audit_ordinary_native_compound_pool_v2(text,bigint,text),
 bitdx_v2_authority.validate_ordinary_native_compound_terminal_cash_v2() FROM PUBLIC;
COMMIT;
