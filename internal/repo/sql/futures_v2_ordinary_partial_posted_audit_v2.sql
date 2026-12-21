-- Phase #4d: additive posted-slice contract and common audit reader.
-- NO executor, grants, custody writes, authority or recovery mount. The
-- current v1 signer/closer cannot finish a residual; a hard DB guard prevents
-- posted v2 rows until an independent reviewed recovery migration replaces it.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_partial_posted_close_v2(
 effect_id text PRIMARY KEY CHECK(effect_id~'^partial-posted-[a-f0-9]{64}$'),
 preview_effect_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_partial_preview_audit_v2(effect_id),
 release_ref text NOT NULL, release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 writer_id text NOT NULL CHECK(writer_id<>''), writer_generation bigint NOT NULL CHECK(writer_generation>0),
 checkpoint_ref text NOT NULL CHECK(checkpoint_ref<>''), snapshot_digest bytea NOT NULL CHECK(octet_length(snapshot_digest)=32),
 approval_ref text NOT NULL UNIQUE CHECK(approval_ref<>''), approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 request_digest bytea NOT NULL UNIQUE CHECK(octet_length(request_digest)=32),
 trade_id text NOT NULL UNIQUE CHECK(trade_id<>''),
 closed_qty_raw bigint NOT NULL CHECK(closed_qty_raw>0),
 exit_price_raw bigint NOT NULL CHECK(exit_price_raw>0), exit_notional_raw bigint NOT NULL CHECK(exit_notional_raw>0),
 long_pnl_raw bigint NOT NULL, short_pnl_raw bigint NOT NULL,
 custody_user_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1(user_id),
 pool_version bigint NOT NULL CHECK(pool_version>1),
 principal_before bigint NOT NULL CHECK(principal_before>=0), principal_after bigint NOT NULL CHECK(principal_after>=0),
 surplus_before bigint NOT NULL CHECK(surplus_before>=0), surplus_after bigint NOT NULL CHECK(surplus_after>=0),
 CHECK(exit_notional_raw::numeric*10000000000=closed_qty_raw::numeric*exit_price_raw),
 CHECK(long_pnl_raw::numeric+short_pnl_raw+principal_after::numeric-principal_before+surplus_after::numeric-surplus_before=0),
 UNIQUE(release_ref,release_epoch,symbol,pool_version),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_close_pools_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_partial_posted_leg_v2(
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_partial_posted_close_v2(effect_id),
 owner_side text NOT NULL CHECK(owner_side IN('LONG','SHORT')), account_id text NOT NULL,
 lot_id text NOT NULL CHECK(lot_id<>''), opening_effect_id text NOT NULL
  REFERENCES bitdx_v2_authority.ordinary_opening_fill_receipts_v1(effect_id),
 version_before bigint NOT NULL CHECK(version_before>0), version_after bigint NOT NULL,
 entry_price_raw bigint NOT NULL CHECK(entry_price_raw>0),
 qty_before bigint NOT NULL CHECK(qty_before>0), qty_closed bigint NOT NULL CHECK(qty_closed>0),
 qty_after bigint NOT NULL CHECK(qty_after>0),
 basis_before bigint NOT NULL CHECK(basis_before>0), basis_closed bigint NOT NULL CHECK(basis_closed>0),
 basis_after bigint NOT NULL CHECK(basis_after>0),
 risk_before bigint NOT NULL CHECK(risk_before>0), risk_released bigint NOT NULL CHECK(risk_released>0),
 risk_after bigint NOT NULL CHECK(risk_after>0),
 fee_before bigint NOT NULL CHECK(fee_before>=0), fee_released bigint NOT NULL CHECK(fee_released>=0),
 fee_after bigint NOT NULL CHECK(fee_after>=0),
 pnl_raw bigint NOT NULL, closing_fee_raw bigint NOT NULL CHECK(closing_fee_raw=0),
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,
 locked_before numeric(38,0) NOT NULL,locked_after numeric(38,0) NOT NULL,
 PRIMARY KEY(effect_id,owner_side), UNIQUE(effect_id,account_id), UNIQUE(effect_id,lot_id), UNIQUE(lot_id,version_before),
 CHECK(version_after::numeric=version_before::numeric+1 AND qty_before::numeric=qty_closed::numeric+qty_after),
 CHECK(basis_before::numeric=basis_closed::numeric+basis_after
  AND basis_before::numeric*10000000000=qty_before::numeric*entry_price_raw
  AND basis_closed::numeric*10000000000=qty_closed::numeric*entry_price_raw
  AND basis_after::numeric*10000000000=qty_after::numeric*entry_price_raw),
 CHECK(risk_before::numeric=risk_released::numeric+risk_after AND fee_before::numeric=fee_released::numeric+fee_after
  AND risk_released::numeric*qty_before=risk_before::numeric*qty_closed
  AND fee_released::numeric*qty_before=fee_before::numeric*qty_closed),
 CHECK(locked_before>=risk_before::numeric+fee_before AND locked_after>=risk_after::numeric+fee_after
  AND total_before>=locked_before AND total_after>=locked_after
  AND total_after-total_before=pnl_raw AND -pnl_raw::numeric<=risk_released
  AND locked_before-locked_after=risk_released::numeric+fee_released)
);
CREATE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $closed$
BEGIN
 RAISE EXCEPTION 'versioned close recovery and residual re-close not mounted' USING ERRCODE='P8740';
END $closed$;
CREATE TRIGGER partial_post_recovery_hold_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_posted_close_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2();
CREATE TRIGGER partial_post_legs_recovery_hold_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_posted_leg_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2();
CREATE TRIGGER partial_post_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_posted_close_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER partial_post_legs_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_posted_leg_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
COMMENT ON TABLE bitdx_v2_authority.ordinary_partial_posted_close_v2 IS
 'Future committed v2 cash receipts only. Permanently closed in this migration; previews never enter this ledger.';

CREATE TYPE bitdx_v2_authority.ordinary_close_move_v2 AS(
 format_version int, effect_id text, trade_id text, release_ref text, release_epoch bigint,
 symbol text, custody_user_id text, pool_version bigint,
 principal_before bigint, principal_after bigint, surplus_before bigint, surplus_after bigint,
 long_pnl_raw bigint, short_pnl_raw bigint
);
CREATE TYPE bitdx_v2_authority.ordinary_close_head_v2 AS(
 version bigint, principal_raw bigint, surplus_raw bigint, chain_digest bytea
);
CREATE VIEW bitdx_v2_authority.ordinary_close_movements_v2 WITH(security_barrier=true) AS
 SELECT 1::int format_version,effect_id,trade_id,release_ref,release_epoch,symbol,custody_user_id,pool_version,
  principal_before,principal_after,surplus_before,surplus_after,long_pnl_raw,short_pnl_raw
 FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1
 UNION ALL
 SELECT 2::int,effect_id,trade_id,release_ref,release_epoch,symbol,custody_user_id,pool_version,
  principal_before,principal_after,surplus_before,surplus_after,long_pnl_raw,short_pnl_raw
 FROM bitdx_v2_authority.ordinary_partial_posted_close_v2;

-- Deterministic fold. No read/write authority or signed recovery permission.
-- A sum alone is not enough: before/after continuity, scope, exactly one
-- effect/trade, correct draw policy and strictly contiguous versions are all
-- required. The signed-reader rollout limit is preserved, not raised.
CREATE FUNCTION bitdx_v2_authority.fold_ordinary_close_chain_v2(rel text,ep bigint,book text,custodian text,funded bigint,
 moves bitdx_v2_authority.ordinary_close_move_v2[])
RETURNS bitdx_v2_authority.ordinary_close_head_v2 LANGUAGE plpgsql IMMUTABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fold$
DECLARE m bitdx_v2_authority.ordinary_close_move_v2;
 h bitdx_v2_authority.ordinary_close_head_v2; eids text[]:='{}'; trades text[]:='{}'; net numeric; p numeric; s numeric;
BEGIN
 IF rel IS NULL OR rel='' OR ep IS NULL OR ep<1 OR book IS NULL OR book='' OR custodian IS NULL OR custodian=''
 OR funded IS NULL OR funded<=0 OR moves IS NULL OR cardinality(moves)>2048 THEN
  RAISE EXCEPTION 'bounded scoped close chain required' USING ERRCODE='P8741';
 END IF;
 h:=ROW(1::bigint,funded,0::bigint,sha256(convert_to('BITDX_CLOSE_CHAIN_V2'||chr(10)||
  jsonb_build_array(rel,ep,book,custodian,funded)::text,'UTF8')));
 FOR m IN SELECT * FROM unnest(moves) u ORDER BY u.pool_version LOOP
  IF m.release_ref IS DISTINCT FROM rel OR m.release_epoch IS DISTINCT FROM ep OR m.symbol IS DISTINCT FROM book
  OR m.custody_user_id IS DISTINCT FROM custodian OR m.pool_version IS DISTINCT FROM h.version+1
  OR m.principal_before IS DISTINCT FROM h.principal_raw OR m.surplus_before IS DISTINCT FROM h.surplus_raw
  OR m.long_pnl_raw IS NULL OR m.short_pnl_raw IS NULL OR m.trade_id IS NULL OR m.trade_id=''
  OR m.effect_id IS NULL OR m.effect_id=ANY(eids) OR m.trade_id=ANY(trades)
  OR m.format_version IS NULL OR m.format_version NOT IN(1,2)
  OR (m.format_version=1 AND m.effect_id!~'^close-[a-f0-9]{64}$')
  OR (m.format_version=2 AND (book<>'BI2X-BI2XUSD' OR m.effect_id!~'^partial-posted-[a-f0-9]{64}$')) THEN
   RAISE EXCEPTION 'close chain scope, continuity or unique authority failed' USING ERRCODE='P8741';
  END IF;
  net:=m.long_pnl_raw::numeric+m.short_pnl_raw;
  IF net>h.principal_raw::numeric+h.surplus_raw THEN RAISE EXCEPTION 'same-contract chain is underfunded' USING ERRCODE='P8741'; END IF;
  IF net>=0 THEN
   s:=greatest(0,h.surplus_raw::numeric-net);
   p:=h.principal_raw::numeric-greatest(0,net-h.surplus_raw);
  ELSE
   p:=least(funded::numeric,h.principal_raw::numeric-net);
   s:=h.surplus_raw::numeric+(-net-(p-h.principal_raw));
  END IF;
  IF p<0 OR s<0 OR p+s>9223372036854775807 OR
     (m.principal_after::numeric,m.surplus_after::numeric) IS DISTINCT FROM (p,s) THEN
   RAISE EXCEPTION 'close chain cash policy or conservation mismatch' USING ERRCODE='P8741'; END IF;
  h:=ROW(m.pool_version,p::bigint,s::bigint,sha256(h.chain_digest||convert_to(to_jsonb(m)::text,'UTF8')));
  eids:=array_append(eids,m.effect_id); trades:=array_append(trades,m.trade_id);
 END LOOP;
 RETURN h;
END $fold$;

-- Shadow entry point for verifying authoritative durable legacy receipts against
-- their native three-party cash audit and the one physical same-contract pool.
-- As long as v2 is not connected to independently approved recovery and
-- the full residual closer, reject even an unexpectedly present v2 row.
CREATE FUNCTION bitdx_v2_authority.audit_ordinary_close_pool_v2(rel text,ep bigint,book text)
RETURNS bitdx_v2_authority.ordinary_close_head_v2 LANGUAGE plpgsql STABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $audit$
DECLARE pool bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE; h bitdx_v2_authority.ordinary_close_head_v2;
 moves bitdx_v2_authority.ordinary_close_move_v2[];
BEGIN
 SELECT * INTO pool FROM bitdx_v2_authority.ordinary_close_pools_v1 p
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(rel,ep,book);
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 x
   WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book)) THEN
  RAISE EXCEPTION 'current approved v2 recovery or clearing pool absent' USING ERRCODE='P8740';
 END IF;
 SELECT coalesce(array_agg(ROW(s.*)::bitdx_v2_authority.ordinary_close_move_v2 ORDER BY s.pool_version),
  '{}'::bitdx_v2_authority.ordinary_close_move_v2[]) INTO moves
 FROM (SELECT * FROM bitdx_v2_authority.ordinary_close_movements_v2 x
  WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book) LIMIT 2049) s;
 h:=bitdx_v2_authority.fold_ordinary_close_chain_v2(rel,ep,book,pool.custody_user_id,pool.funded_raw,moves);
 IF (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (pool.version,pool.principal_raw,pool.surplus_raw)
 OR NOT EXISTS(SELECT FROM public.user_balances b WHERE b.user_id=pool.custody_user_id AND b.market_type='FUTURES'
  AND b."BI2XUSD"=h.principal_raw::numeric+h.surplus_raw AND b."BI2XUSD_locked"=b."BI2XUSD")
 OR EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 r
  LEFT JOIN bitdx_v2_authority.ordinary_close_wallet_postings_v1 l ON l.effect_id=r.effect_id AND l.kind='LONG'
  LEFT JOIN bitdx_v2_authority.ordinary_close_wallet_postings_v1 s ON s.effect_id=r.effect_id AND s.kind='SHORT'
  LEFT JOIN bitdx_v2_authority.ordinary_close_wallet_postings_v1 c ON c.effect_id=r.effect_id AND c.kind='CLEARING'
  WHERE (r.release_ref,r.release_epoch,r.symbol)=(rel,ep,book) AND (
   (l.user_id,l.total_after-l.total_before,l.held_before-l.held_after)
     IS DISTINCT FROM (r.long_user_id,r.long_pnl_raw::numeric,r.long_position_hold_released::numeric)
   OR (s.user_id,s.total_after-s.total_before,s.held_before-s.held_after)
     IS DISTINCT FROM (r.short_user_id,r.short_pnl_raw::numeric,r.short_position_hold_released::numeric)
   OR (c.user_id,c.total_before,c.total_after,c.held_before,c.held_after) IS DISTINCT FROM
    (r.custody_user_id,r.principal_before::numeric+r.surplus_before,r.principal_after::numeric+r.surplus_after,
     r.principal_before::numeric+r.surplus_before,r.principal_after::numeric+r.surplus_after)
  )) THEN RAISE EXCEPTION 'close chain differs from legacy audit or physical same-contract custody' USING ERRCODE='P8741'; END IF;
 RETURN h;
END $audit$;
REVOKE ALL ON bitdx_v2_authority.ordinary_partial_posted_close_v2,bitdx_v2_authority.ordinary_partial_posted_leg_v2,
 bitdx_v2_authority.ordinary_close_movements_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2(),
 bitdx_v2_authority.fold_ordinary_close_chain_v2(text,bigint,text,text,bigint,bitdx_v2_authority.ordinary_close_move_v2[]),
 bitdx_v2_authority.audit_ordinary_close_pool_v2(text,bigint,text) FROM PUBLIC;
COMMIT;
