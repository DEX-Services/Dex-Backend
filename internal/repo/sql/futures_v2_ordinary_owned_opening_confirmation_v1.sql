-- Optional canonical Book reads through the existing private owned role.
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
 row record; settlement record; identity jsonb; checkpoint_arg text; expected_id text;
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
 WHEN 'assertCurrent' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR account IS NOT NULL OR client_id_arg IS NULL
      OR client_id_arg !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
      OR oid IS NOT NULL OR version_arg IS NOT NULL OR payload IS NOT NULL THEN
     RAISE EXCEPTION 'invalid exact current scope' USING ERRCODE='P8703'; END IF;
   PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,client_id_arg);
   PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
   RETURN jsonb_build_object('current',jsonb_build_object('checkpointRef',client_id_arg,'releaseRef',rel,
      'releaseEpoch',ep,'writerGeneration',gen));
 WHEN 'readOwnedOrder','readPlacement' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR account IS NULL OR client_id_arg IS NULL OR oid IS NULL
      OR account !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$' OR client_id_arg !~ '^[A-Za-z0-9._:-]{1,64}$'
      OR version_arg IS NOT NULL OR payload IS NULL OR octet_length(payload)>120 THEN
     RAISE EXCEPTION 'invalid exact owned read scope' USING ERRCODE='P8703'; END IF;
   checkpoint_arg:=convert_from(payload,'UTF8');
   IF checkpoint_arg !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$' THEN
     RAISE EXCEPTION 'invalid scoped checkpoint' USING ERRCODE='P8703'; END IF;
   expected_id:='v2-'||encode(sha256(convert_to('['||to_json(book)::text||','||to_json(rel)::text||','||
     to_json(account)::text||','||to_json(client_id_arg)::text||']','UTF8')),'hex');
   IF oid<>expected_id THEN RAISE EXCEPTION 'order identity is not owned' USING ERRCODE='P8701'; END IF;
   PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,checkpoint_arg);
   identity:=jsonb_build_object('checkpointRef',checkpoint_arg,'orderId',oid,'account',account,'clientId',client_id_arg,
      'writerGeneration',gen);
   SELECT h.order_qty,h.filled_qty,h.created_at,h.version,h.state,h.risk_raw,h.fee_raw,h.opening_raw,i.side,i.limit_raw,
     i.leverage,o.order_version AS sealed_version,o.filled_raw AS sealed_filled,o.outcome AS sealed_status,
     o.generation AS sealed_generation
   INTO row FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 a
   JOIN bitdx_v2_authority.ordinary_order_holds_v1 h ON h.order_id=a.order_id AND h.reserve_effect_id=a.reserve_effect_id
      AND h.user_id=a.account_id AND (h.release_ref,h.release_epoch,h.symbol)=(a.release_ref,a.release_epoch,a.symbol)
   JOIN bitdx_v2_authority.ordinary_hold_intents_v1 i ON i.effect_id=a.reserve_effect_id AND i.action='reserve'
      AND i.order_id=h.order_id AND i.user_id=h.user_id AND i.policy_id=h.policy_id AND i.side=h.side AND i.qty_raw=h.order_qty
      AND (i.release_ref,i.release_epoch,i.symbol)=(h.release_ref,h.release_epoch,h.symbol) AND i.command_digest=a.command_digest
   LEFT JOIN bitdx_v2_authority.ordinary_owned_place_outcomes_v1 o ON o.order_id=a.order_id
      AND (o.release_ref,o.release_epoch,o.symbol)=(a.release_ref,a.release_epoch,a.symbol)
   WHERE a.order_id=oid AND a.account_id=account AND a.client_order_id=client_id_arg
      AND (a.release_ref,a.release_epoch,a.symbol)=(rel,ep,book);
   IF NOT FOUND THEN
     IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 h WHERE h.order_id=oid)
       OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 a WHERE a.order_id=oid)
     THEN RAISE EXCEPTION 'owned order lineage is unavailable' USING ERRCODE='P8701'; END IF;
     PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
     IF action='readPlacement' THEN
       RETURN jsonb_build_object('placement',identity||jsonb_build_object('present',false,'tradeIds','[]'::jsonb));
     END IF;
     RETURN jsonb_build_object('ownedOrder',identity||jsonb_build_object('present',false));
   END IF;
   IF action='readOwnedOrder' THEN
     sealed:=CASE
        WHEN row.state='CANCELED' THEN 'CANCELLED'
        WHEN row.state='FILLED' THEN 'FILLED'
        WHEN row.state='OPEN' AND row.sealed_status IS NULL AND row.filled_qty=0 THEN 'PENDING'
        WHEN row.state='OPEN' AND row.sealed_status IS NULL AND row.filled_qty>0 THEN 'PARTIALLY_FILLED'
        WHEN row.state='OPEN' AND row.sealed_status='RESTING' AND row.filled_qty=0 THEN 'OPEN'
        WHEN row.state='OPEN' AND row.sealed_status='RESTING' AND row.filled_qty>0 THEN 'PARTIALLY_FILLED'
     END;
     IF sealed IS NULL THEN RAISE EXCEPTION 'unverified owned order state' USING ERRCODE='P8701'; END IF;
     PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
     RETURN jsonb_build_object('ownedOrder',identity||jsonb_build_object('present',true,'side',row.side,'status',sealed,
       'priceRaw',row.limit_raw,'qtyRaw',row.order_qty,'filledRaw',row.filled_qty,
       'heldRaw',(row.risk_raw::numeric+row.fee_raw+row.opening_raw)::bigint,
       'createdNS',(extract(epoch FROM row.created_at)*1000000000)::bigint,
       'leverage',row.leverage,'version',row.version));
   END IF;
   -- Existing unsealed orders are ambiguous, not fresh. Only original
   -- committed fill versions through the immutable seal contribute to replay.
   IF row.sealed_status IS NULL OR row.sealed_version>row.version OR row.sealed_version>257 OR row.sealed_generation>gen
      OR row.sealed_filled>row.filled_qty OR row.sealed_filled<0
      OR (row.sealed_status='FILLED') IS DISTINCT FROM (row.sealed_filled=row.order_qty)
   THEN RAISE EXCEPTION 'owned placement lacks exact terminal seal' USING ERRCODE='P8701'; END IF;
   SELECT count(*) AS total,count(DISTINCT f.v) AS versions,coalesce(sum(f.qty_raw),0) AS filled,
      coalesce(jsonb_agg(f.trade_id ORDER BY f.v),'[]'::jsonb) AS trades
   INTO settlement FROM (
     SELECT r.trade_id,q.qty_raw,CASE WHEN q.buyer_order_id=oid THEN r.buyer_version ELSE r.seller_version END AS v
     FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 q
     JOIN bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r USING(effect_id)
     JOIN bitdx_v2_authority.owned_opening_settlement_audit_v1 b USING(effect_id)
     WHERE ((q.buyer_order_id=oid AND q.buyer_user_id=account) OR (q.seller_order_id=oid AND q.seller_user_id=account))
       AND (q.release_ref,q.release_epoch,q.symbol)=(rel,ep,book) AND r.generation<=row.sealed_generation
       AND (q.release_ref,q.release_epoch,q.symbol,q.trade_id,q.evidence_id,q.candidate_digest,q.command_digest,q.writer_id,q.writer_generation)
          =(r.release_ref,r.release_epoch,r.symbol,r.trade_id,r.evidence_id,r.candidate_digest,r.command_digest,r.writer_id,r.generation)
       AND (b.release_ref,b.release_epoch,b.symbol,b.command_digest,b.writer_id,b.generation,b.token_digest)
          =(r.release_ref,r.release_epoch,r.symbol,r.command_digest,r.writer_id,r.generation,r.token_digest)
       AND (CASE WHEN q.buyer_order_id=oid THEN r.buyer_version ELSE r.seller_version END) BETWEEN 2 AND row.sealed_version
   ) f;
   IF settlement.total<>row.sealed_version-1 OR settlement.versions<>settlement.total OR settlement.filled<>row.sealed_filled THEN
     RAISE EXCEPTION 'sealed original executions do not reconcile' USING ERRCODE='P8701'; END IF;
   sealed:=CASE WHEN row.sealed_status='FILLED' THEN 'FILLED'
       WHEN row.sealed_filled=0 THEN 'OPEN' ELSE 'PARTIALLY_FILLED' END;
   PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
   RETURN jsonb_build_object('placement',identity||jsonb_build_object('present',true,'status',sealed,'qtyRaw',row.order_qty,
      'filledRaw',row.sealed_filled,'tradeIds',settlement.trades,'version',row.sealed_version));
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
