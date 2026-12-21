-- Optional #4d building block, not signed recovery or close authority.
-- Native scoped opening anchor + immutable version-by-version proof projection.
-- No changes to V1 lots, recovery, roles, grants, outbox, or runtime.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TYPE bitdx_v2_authority.ordinary_residual_origin_v2 AS (
 release_ref text, release_epoch bigint, symbol text, lot_id text, account_id text, side text,
 opening_effect_id text, opening_candidate_digest bytea,
 qty_raw bigint, entry_price_raw bigint, basis_raw bigint, risk_raw bigint, fee_raw bigint
);

CREATE TYPE bitdx_v2_authority.ordinary_residual_step_v2 AS (
 kind text, effect_id text, trade_id text, release_ref text, release_epoch bigint, symbol text,
 lot_id text, account_id text, side text, opening_effect_id text, version_from bigint, version_to bigint,
 previous_head_sha256 bytea, candidate_digest bytea, command_digest bytea, approval_digest bytea,
 qty_closed bigint, basis_closed bigint, risk_released bigint, fee_released bigint,
 exit_notional bigint, pnl bigint, closing_fee bigint
);

CREATE TYPE bitdx_v2_authority.ordinary_residual_head_v2 AS (
 version bigint, active boolean, qty_raw bigint, basis_raw bigint, risk_raw bigint, fee_raw bigint,
 last_effect_id text, chain_sha256 bytea
);

-- Only an extant canonical version-1 lot with matching immutable opening
-- evidence can seed this staging proof. Not an inventory of spent v1 lots.
CREATE FUNCTION bitdx_v2_authority.read_ordinary_residual_origin_v2(rel text,ep bigint,book text,lot text)
RETURNS bitdx_v2_authority.ordinary_residual_origin_v2 LANGUAGE plpgsql STABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $origin$
DECLARE o bitdx_v2_authority.ordinary_residual_origin_v2;
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' THEN
  RAISE EXCEPTION 'residual proof requires the dedicated BI2X contract' USING ERRCODE='P8742'; END IF;
 SELECT p.release_ref,p.release_epoch,p.symbol,p.lot_id,p.user_id,h.side,r.effect_id,r.candidate_digest,
        p.qty_raw,p.entry_price_raw,p.entry_notional_raw::bigint,p.position_risk_raw,p.position_fee_raw
 INTO o FROM bitdx_v2_authority.ordinary_position_holds_v1 p
 JOIN bitdx_v2_authority.ordinary_order_holds_v1 h ON h.order_id=p.origin_order_id
  AND (h.release_ref,h.release_epoch,h.symbol,h.user_id)=(p.release_ref,p.release_epoch,p.symbol,p.user_id)
 JOIN bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r ON r.evidence_id=p.fill_evidence_id
  AND (r.release_ref,r.release_epoch,r.symbol)=(p.release_ref,p.release_epoch,p.symbol)
 JOIN bitdx_v2_authority.ordinary_opening_fill_proofs_v1 f
  ON (f.evidence_id,f.effect_id,f.qty_raw,f.price_raw)=(r.evidence_id,r.effect_id,p.qty_raw,p.entry_price_raw)
  AND (f.release_ref,f.release_epoch,f.symbol,f.trade_id,f.candidate_digest,f.command_digest)=
      (r.release_ref,r.release_epoch,r.symbol,r.trade_id,r.candidate_digest,r.command_digest)
 WHERE (p.release_ref,p.release_epoch,p.symbol,p.lot_id,p.lot_version)=(rel,ep,book,lot,1)
   AND p.lot_id=(r.trade_id||':'||h.side)
   AND ((h.side='LONG' AND (f.buyer_order_id,f.buyer_user_id)=(p.origin_order_id,p.user_id))
     OR (h.side='SHORT' AND (f.seller_order_id,f.seller_user_id)=(p.origin_order_id,p.user_id)))
   AND p.position_locked_raw=p.position_risk_raw::numeric+p.position_fee_raw
   AND p.entry_notional_raw*10000000000=p.qty_raw::numeric*p.entry_price_raw;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact version-1 owned opening anchor absent' USING ERRCODE='P8742'; END IF;
 RETURN o;
END $origin$;

-- Verified arithmetic and digest continuity only: the caller must first
-- establish independent approvals, authentic receipts, and the signed current
-- checkpoint. The returned digest is suitable for binding into that separate
-- envelope but this function cannot create or verify a release signature.
CREATE FUNCTION bitdx_v2_authority.fold_ordinary_residual_lineage_v2(
 a bitdx_v2_authority.ordinary_residual_origin_v2, steps bitdx_v2_authority.ordinary_residual_step_v2[])
RETURNS bitdx_v2_authority.ordinary_residual_head_v2 LANGUAGE plpgsql IMMUTABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fold$
DECLARE h bitdx_v2_authority.ordinary_residual_head_v2; s bitdx_v2_authority.ordinary_residual_step_v2;
 ids text[]:='{}'; trades text[]:='{}'; payout numeric;
 -- Canonicalize digests as lowercase hex independently of a session's bytea_output.
 zero constant bytea:=decode(repeat('0',64),'hex');
BEGIN
 IF a.release_ref IS NULL OR a.release_ref!~'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'
 OR a.release_epoch IS NULL OR a.release_epoch<1
 OR a.symbol IS DISTINCT FROM 'BI2X-BI2XUSD'
 OR a.lot_id IS NULL OR a.lot_id!~'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'
 OR a.account_id IS NULL OR a.account_id!~'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'
 OR a.side IS NULL OR a.side NOT IN('LONG','SHORT')
 OR a.opening_effect_id IS NULL OR a.opening_effect_id!~'^book-[a-f0-9]{64}$'
 OR octet_length(a.opening_candidate_digest) IS DISTINCT FROM 32 OR a.opening_candidate_digest=zero
 OR a.qty_raw IS NULL OR a.qty_raw<=0 OR a.entry_price_raw IS NULL OR a.entry_price_raw<=0
 OR a.basis_raw IS NULL OR a.basis_raw<=0 OR a.basis_raw::numeric*10000000000<>a.qty_raw::numeric*a.entry_price_raw
 OR a.risk_raw IS NULL OR a.risk_raw<=0 OR a.fee_raw IS NULL OR a.fee_raw<0
 OR a.risk_raw::numeric+a.fee_raw>9223372036854775807
 OR steps IS NULL OR cardinality(steps)>2048 THEN
  RAISE EXCEPTION 'invalid or unbounded residual opening anchor' USING ERRCODE='P8742';
 END IF;
 h:=ROW(1::bigint,true,a.qty_raw,a.basis_raw,a.risk_raw,a.fee_raw,a.opening_effect_id,
    sha256(convert_to('BITDX_BI2X_RESIDUAL_ANCHOR_V2'||chr(10)||jsonb_build_array(
      a.release_ref,a.release_epoch,a.symbol,a.lot_id,a.account_id,a.side,a.opening_effect_id,
      encode(a.opening_candidate_digest,'hex'),a.qty_raw,a.entry_price_raw,a.basis_raw,a.risk_raw,a.fee_raw)::text,'UTF8')));
 FOR s IN SELECT * FROM unnest(steps) u ORDER BY u.version_from LOOP
  IF NOT h.active OR (s.release_ref,s.release_epoch,s.symbol,s.lot_id,s.account_id,s.side,s.opening_effect_id)
    IS DISTINCT FROM (a.release_ref,a.release_epoch,a.symbol,a.lot_id,a.account_id,a.side,a.opening_effect_id)
  OR s.version_from IS DISTINCT FROM h.version OR s.version_to IS DISTINCT FROM h.version+1
  OR s.previous_head_sha256 IS DISTINCT FROM h.chain_sha256
  OR s.kind IS NULL OR s.kind NOT IN('PARTIAL_SLICE','TERMINAL_RESIDUAL_CLOSE')
  OR s.effect_id IS NULL OR s.effect_id=ANY(ids) OR s.trade_id IS NULL OR s.trade_id=ANY(trades)
  OR s.trade_id!~'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'
  OR (s.kind='PARTIAL_SLICE' AND s.effect_id!~'^partial-posted-[a-f0-9]{64}$')
  OR (s.kind='TERMINAL_RESIDUAL_CLOSE' AND (h.version=1 OR s.effect_id!~'^residual-close-[a-f0-9]{64}$'))
  OR octet_length(s.candidate_digest) IS DISTINCT FROM 32 OR s.candidate_digest=zero
  OR octet_length(s.command_digest) IS DISTINCT FROM 32 OR s.command_digest=zero
  OR octet_length(s.approval_digest) IS DISTINCT FROM 32 OR s.approval_digest=zero
  OR s.qty_closed IS NULL OR s.qty_closed<=0 OR s.qty_closed>h.qty_raw
  OR (s.kind='PARTIAL_SLICE') IS DISTINCT FROM (s.qty_closed<h.qty_raw)
  OR s.basis_closed IS NULL OR s.basis_closed<=0
  OR s.basis_closed::numeric*10000000000<>s.qty_closed::numeric*a.entry_price_raw
  OR s.risk_released IS NULL OR s.risk_released<=0 OR s.risk_released>h.risk_raw
  OR s.fee_released IS NULL OR s.fee_released<0 OR s.fee_released>h.fee_raw
  OR s.risk_released::numeric*h.qty_raw<>h.risk_raw::numeric*s.qty_closed
  OR s.fee_released::numeric*h.qty_raw<>h.fee_raw::numeric*s.qty_closed
  OR s.exit_notional IS NULL OR s.exit_notional<=0 OR s.closing_fee IS DISTINCT FROM 0::bigint THEN
    RAISE EXCEPTION 'residual scope, consecutive version, evidence or exact-slice arithmetic mismatch' USING ERRCODE='P8742';
  END IF;
  payout:=CASE WHEN a.side='LONG' THEN s.exit_notional::numeric-s.basis_closed
       ELSE s.basis_closed::numeric-s.exit_notional END;
  IF s.pnl::numeric IS DISTINCT FROM payout OR -payout>s.risk_released THEN
    RAISE EXCEPTION 'residual realized loss or cash delta did not reconcile' USING ERRCODE='P8742'; END IF;
  h:=ROW(s.version_to,s.kind='PARTIAL_SLICE',h.qty_raw-s.qty_closed,h.basis_raw-s.basis_closed,
    h.risk_raw-s.risk_released,h.fee_raw-s.fee_released,s.effect_id,
    sha256(h.chain_sha256||convert_to('BITDX_BI2X_RESIDUAL_EFFECT_V2'||chr(10)||jsonb_build_array(
      s.kind,s.effect_id,s.trade_id,s.version_from,s.version_to,encode(s.candidate_digest,'hex'),
      encode(s.command_digest,'hex'),encode(s.approval_digest,'hex'),s.qty_closed,s.basis_closed,
      s.risk_released,s.fee_released,s.exit_notional,s.pnl,s.closing_fee)::text,'UTF8')));
  IF h.active AND (h.qty_raw<=0 OR h.basis_raw<=0 OR h.risk_raw<=0)
  OR NOT h.active AND (h.qty_raw,h.basis_raw,h.risk_raw,h.fee_raw)
      IS DISTINCT FROM (0::bigint,0::bigint,0::bigint,0::bigint) THEN
    RAISE EXCEPTION 'residual head is not a positive active lot or an exact terminal zero' USING ERRCODE='P8742'; END IF;
  ids:=array_append(ids,s.effect_id); trades:=array_append(trades,s.trade_id);
 END LOOP;
 RETURN h;
END $fold$;
REVOKE ALL ON TYPE bitdx_v2_authority.ordinary_residual_origin_v2,
 bitdx_v2_authority.ordinary_residual_step_v2,bitdx_v2_authority.ordinary_residual_head_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_ordinary_residual_origin_v2(text,bigint,text,text),
 bitdx_v2_authority.fold_ordinary_residual_lineage_v2(bitdx_v2_authority.ordinary_residual_origin_v2,
 bitdx_v2_authority.ordinary_residual_step_v2[]) FROM PUBLIC;
COMMIT;
