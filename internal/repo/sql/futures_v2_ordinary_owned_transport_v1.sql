-- Explicit standard private transport ABI for canonical owned primitives.
-- Install after owner-only admission/proof. No role or caller grants here.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE FUNCTION bitdx_v2_authority.dispatch_ordinary_owned_v1(
 rel text,ep bigint,book text,gen bigint,writer text,lease_hash bytea,
 action text,approval text,account text,client_id_arg text,oid text,version_arg bigint,gate_hash bytea,payload bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
DECLARE reply jsonb; checkpoint text; sealed text; durable_digest bytea; durable_generation bigint;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off' THEN
  RAISE EXCEPTION 'serializable private owned authority required' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
 CASE action
 WHEN 'admit' THEN
   IF approval IS NULL OR account IS NULL OR client_id_arg IS NULL OR oid IS NULL OR version_arg IS NOT NULL
      OR gate_hash IS NULL OR octet_length(gate_hash)<>32 OR payload IS NULL THEN
    RAISE EXCEPTION 'invalid private owned-admission scope' USING ERRCODE='P8703'; END IF;
   IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_approvals_v1 a
      WHERE a.approval_id=approval AND a.release_ref=rel AND a.release_epoch=ep AND a.symbol=book
       AND a.account_id=account AND a.client_order_id=client_id_arg AND a.gateway_ticket_digest=gate_hash)
      OR oid IS DISTINCT FROM convert_from(payload,'UTF8')::jsonb->>'orderId' THEN
    RAISE EXCEPTION 'independent gateway ticket ownership required' USING ERRCODE='P8701'; END IF;
   reply:=bitdx_v2_authority.admit_ordinary_owned_place_v1(rel,ep,book,gen,writer,lease_hash,gate_hash,approval,payload);
   -- Bind the transport to the immutable custody receipt, never the active
   -- caller generation or a digest merely echoed from this request.
   SELECT r.command_digest,r.generation INTO STRICT durable_digest,durable_generation
   FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p
   JOIN bitdx_v2_authority.ordinary_hold_receipts_v1 r ON r.effect_id=p.reserve_effect_id
      AND r.order_id=p.order_id AND r.user_id=p.account_id AND r.symbol=p.symbol
      AND r.release_ref=p.release_ref AND r.release_epoch=p.release_epoch
      AND r.command_digest=p.command_digest AND r.generation=p.generation
      AND r.writer_id=p.writer_id AND r.token_digest=p.token_digest
   WHERE p.order_id=oid AND p.approval_id=approval AND p.account_id=account AND p.client_order_id=client_id_arg
     AND p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book
     AND r.command_digest=sha256(payload) AND r.effect_id=reply->>'effectId'
     AND r.receipt=jsonb_set(reply,'{replayed}','false'::jsonb);
   RETURN jsonb_build_object('receipt',reply||jsonb_build_object(
      'commandDigest',encode(durable_digest,'hex'),'writerEpoch',durable_generation));
 WHEN 'seal' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR payload IS NOT NULL OR account IS NULL OR client_id_arg IS NULL
      OR oid IS NULL OR version_arg IS NULL OR version_arg<1 THEN
    RAISE EXCEPTION 'invalid private sealed placement scope' USING ERRCODE='P8703'; END IF;
   IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p
     WHERE p.order_id=oid AND p.account_id=account AND p.client_order_id=client_id_arg
      AND p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book) THEN
    RAISE EXCEPTION 'exact owned placement required' USING ERRCODE='P8701'; END IF;
   sealed:=bitdx_v2_authority.seal_ordinary_owned_place_v1(rel,ep,book,gen,writer,lease_hash,oid,version_arg);
   RETURN jsonb_build_object('outcome',sealed,'orderId',oid,'version',version_arg);
 WHEN 'prepare' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR account IS NOT NULL OR client_id_arg IS NOT NULL
      OR oid IS NOT NULL OR version_arg IS NOT NULL OR payload IS NULL THEN
    RAISE EXCEPTION 'invalid private opening proof scope' USING ERRCODE='P8703'; END IF;
   checkpoint:=convert_from(payload,'UTF8')::jsonb->'Scope'->>'Checkpoint';
   reply:=bitdx_v2_authority.prepare_ordinary_owned_opening_v1(rel,ep,book,gen,writer,lease_hash,checkpoint,payload);
   RETURN jsonb_build_object('preparation',reply);
 ELSE
   RAISE EXCEPTION 'unsupported private owned operation' USING ERRCODE='P8703';
 END CASE;
END $dispatch$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.dispatch_ordinary_owned_v1(text,bigint,text,bigint,text,bytea,text,text,text,text,text,bigint,bytea,bytea) FROM PUBLIC;
COMMIT;
