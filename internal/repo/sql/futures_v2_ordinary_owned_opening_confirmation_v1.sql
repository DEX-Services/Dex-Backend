-- Optional confirmed opening receipt read through the existing private owned role.
-- Install after standard owned transport and canonical opening settlement binding.
-- No new role/grants, not a publisher and does not authorize or move funds.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.dispatch_ordinary_owned_v1(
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
 WHEN 'confirmOpening' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR account IS NOT NULL OR client_id_arg IS NULL
      OR client_id_arg !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
      OR oid IS NULL OR oid !~ '^book-[a-f0-9]{64}$' OR version_arg IS NOT NULL OR payload IS NOT NULL THEN
     RAISE EXCEPTION 'invalid exact opening confirmation scope' USING ERRCODE='P8703'; END IF;
   PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,client_id_arg);
   SELECT jsonb_build_object('checkpointRef',client_id_arg,'effectId',r.effect_id,'evidenceId',r.evidence_id,
       'candidateDigest',encode(r.candidate_digest,'hex'),'tradeId',r.trade_id,'writerGeneration',r.generation)
   INTO reply
   FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r
   JOIN bitdx_v2_authority.ordinary_owned_opening_preparations_v1 p USING(effect_id)
   JOIN bitdx_v2_authority.ordinary_opening_fill_proofs_v1 q USING(effect_id)
   JOIN bitdx_v2_authority.owned_opening_settlement_audit_v1 a USING(effect_id)
   JOIN bitdx_v2_authority.ordinary_opening_fill_outbox_v1 o USING(effect_id)
   WHERE r.effect_id=oid AND r.release_ref=rel AND r.release_epoch=ep AND r.symbol=book AND r.writer_id=writer
    AND r.generation=gen AND r.token_digest=lease_hash
    AND r.evidence_id='own-fill-'||encode(r.candidate_digest,'hex')
    AND r.receipt->>'effectId'=oid AND r.receipt->>'evidenceId'=r.evidence_id AND r.receipt->>'status'='applied'
    AND r.receipt->>'kind'='execute' AND r.receipt->>'symbol'=book
    AND (p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,p.token_digest)
      IS NOT DISTINCT FROM (rel,ep,book,writer,gen,lease_hash)
    AND (a.release_ref,a.release_epoch,a.symbol,a.writer_id,a.generation,a.token_digest,a.command_digest)
      IS NOT DISTINCT FROM (rel,ep,book,writer,gen,lease_hash,r.command_digest)
    AND (q.release_ref,q.release_epoch,q.symbol,q.writer_id,q.writer_generation,q.trade_id,q.evidence_id,q.candidate_digest,q.command_digest,q.executed_at_rfc3339)
      IS NOT DISTINCT FROM (rel,ep,book,writer,gen,r.trade_id,r.evidence_id,r.candidate_digest,r.command_digest,r.executed_at_rfc3339)
    AND (o.release_ref,o.release_epoch,o.symbol,o.writer_id,o.generation,o.trade_id,o.evidence_id,o.candidate_digest,o.command_digest,o.executed_at_rfc3339,o.receipt)
      IS NOT DISTINCT FROM (rel,ep,book,writer,gen,r.trade_id,r.evidence_id,r.candidate_digest,r.command_digest,r.executed_at_rfc3339,r.receipt);
   IF NOT FOUND THEN RAISE EXCEPTION 'opening effect has no exact canonical receipt and durable outbox' USING ERRCODE='P8701'; END IF;
   PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
   RETURN jsonb_build_object('openingConfirmation',reply);
 ELSE
   RAISE EXCEPTION 'unsupported private owned operation' USING ERRCODE='P8703';
 END CASE;
END $dispatch$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.dispatch_ordinary_owned_v1(text,bigint,text,bigint,text,bytea,text,text,text,text,text,bigint,bytea,bytea) FROM PUBLIC;
COMMIT;
