-- Optional separate HELD-ONLY native inspection. No roles, grants, order
-- admission/placement, historical backfill, production mount, or fund action.
-- The independent evidence producer must stage fresh exact immutable rows;
-- neither the matcher nor the inspector can insert one.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1(
 intent_id text PRIMARY KEY CHECK(intent_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 approval_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_owned_place_approvals_v1,
 checkpoint_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_recovery_checkpoints_v1(checkpoint_ref),
 candidate jsonb NOT NULL CHECK(jsonb_typeof(candidate)='object' AND octet_length(candidate::text) BETWEEN 2 AND 4096),
 native_mark bytea NOT NULL CHECK(octet_length(native_mark) BETWEEN 1 AND 4096),
 mark_signature bytea NOT NULL CHECK(octet_length(mark_signature)=64),
 resting_intent bytea NOT NULL CHECK(octet_length(resting_intent) BETWEEN 1 AND 4096),
 intent_signature bytea NOT NULL CHECK(octet_length(intent_signature)=64),
 CHECK(coalesce(candidate->>'intentId'=intent_id AND candidate->>'checkpointRef'=checkpoint_ref
           AND candidate->>'symbol'='BI2X-BI2XUSD',false))
);
CREATE TRIGGER ordinary_bi2x_resting_review_immutable_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.inspect_ordinary_bi2x_resting_v1(
 req jsonb, writer_arg text, tok_arg bytea, runtime_arg bytea, cp_key_arg bytea)
RETURNS TABLE(snapshot text,manifest bytea,signature bytea,sequence_no bigint,
 observed_at timestamptz,lease_until timestamptz,native_mark bytea,mark_signature bytea,resting_intent bytea,intent_signature bytea)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $inspect$
DECLARE r bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1%ROWTYPE;
 cp bitdx_v2_authority.ordinary_recovery_checkpoints_v1%ROWTYPE;
 until_time timestamptz; rel text:=req->>'releaseRef'; ep bigint:=(req->>'releaseEpoch')::bigint;
 gen bigint:=(req->>'writerGeneration')::bigint; wanted text:=req->>'checkpointRef'; oid text:=req->>'orderId';
 account text:=req->>'account'; client text:=req->>'clientId'; book constant text:='BI2X-BI2XUSD';
BEGIN
 IF session_user<>'bitdx_futures_v2_bi2x_opening_inspector'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR req IS NULL OR jsonb_typeof(req)<>'object' OR octet_length(req::text)>4096
 OR (req->>'symbol') IS DISTINCT FROM book OR writer_arg IS NULL OR tok_arg IS NULL OR octet_length(tok_arg)<>32
 OR runtime_arg IS NULL OR octet_length(runtime_arg)<>32
 OR cp_key_arg IS NULL OR octet_length(cp_key_arg)<>32
 THEN RAISE EXCEPTION 'explicit read-only BI2X resting inspector required' USING ERRCODE='P8703'; END IF;

 SELECT * INTO r FROM bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1 rv
 WHERE rv.intent_id=req->>'intentId' AND rv.candidate=req AND rv.checkpoint_ref=wanted;
 IF NOT FOUND THEN RAISE EXCEPTION 'no exact independent BI2X resting review' USING ERRCODE='P8701'; END IF;

 SELECT * INTO cp FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 x
 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book) ORDER BY x.seq DESC LIMIT 1;
 IF NOT FOUND OR cp.checkpoint_ref IS DISTINCT FROM wanted OR cp.seq IS DISTINCT FROM (req->>'checkpointSequence')::bigint
 THEN RAISE EXCEPTION 'noncurrent exact BI2X checkpoint' USING ERRCODE='P8701'; END IF;

 SELECT least(l.lease_expires_at,l.approved_until,b.expires_at,p.approved_until,a.expires_at) INTO until_time
 FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
 JOIN bitdx_v2_authority.ordinary_hold_leases_v1 l ON (l.release_ref,l.release_epoch,l.symbol)=(b.release_ref,b.release_epoch,b.symbol)
 JOIN bitdx_v2_authority.ordinary_recovery_checkpoints_v1 anchor
  ON (anchor.release_ref,anchor.release_epoch,anchor.symbol,anchor.checkpoint_ref)=(b.release_ref,b.release_epoch,b.symbol,b.checkpoint_ref)
 JOIN bitdx_v2_authority.ordinary_close_allocation_proofs_v1 p ON (p.release_ref,p.release_epoch,p.symbol)=(b.release_ref,b.release_epoch,b.symbol)
 JOIN bitdx_v2_authority.ordinary_close_pools_v1 c ON (c.release_ref,c.release_epoch,c.symbol)=(b.release_ref,b.release_epoch,b.symbol)
 JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 system_custody ON system_custody.user_id=c.custody_user_id
  AND (system_custody.release_ref,system_custody.release_epoch)=(b.release_ref,b.release_epoch) AND system_custody.custody_kind='ORDINARY_CLEARING'
 JOIN public.user_balances cash ON cash.user_id=c.custody_user_id AND cash.market_type='FUTURES'
 JOIN bitdx_v2_authority.ordinary_owned_place_approvals_v1 a ON (a.release_ref,a.release_epoch,a.symbol)=(b.release_ref,b.release_epoch,b.symbol)
 JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 trader ON trader.user_id=a.account_id
  AND (trader.release_ref,trader.release_epoch)=(b.release_ref,b.release_epoch) AND trader.custody_kind='TRADER'
 WHERE (b.release_ref,b.release_epoch,b.symbol,b.generation,b.writer_id,b.writer_token_digest)=(rel,ep,book,gen,writer_arg,tok_arg)
   AND b.runtime_digest=runtime_arg AND b.checkpoint_pubkey_digest=cp_key_arg
   AND NOT b.revoked AND b.approved_at<=clock_timestamp() AND b.release_stage='HELD'
   AND l.active AND (l.generation,l.writer_id,l.token_digest)=(gen,writer_arg,tok_arg) AND cp.seq>=anchor.seq
   AND p.active AND (p.custody_user_id,p.approval_ref,p.funding_receipt_ref)=(b.custody_user_id,b.custody_approval_ref,b.funding_receipt_ref)
   AND (p.custody_user_id,p.funded_raw)=(c.custody_user_id,c.funded_raw) AND p.asset='BI2XUSD'
   AND cash."BI2XUSD"=c.principal_raw::numeric+c.surplus_raw AND cash."BI2XUSD_locked"=cash."BI2XUSD"
   AND a.approval_id=r.approval_id AND a.checkpoint_ref=wanted AND a.account_id=account AND a.client_order_id=client
   AND a.side=req->>'side' AND a.qty_raw=(req->>'qtyRaw')::bigint AND a.limit_raw=(req->>'priceRaw')::bigint
   AND a.leverage=(req->>'leverage')::bigint AND a.issued_at<=clock_timestamp() AND a.leverage BETWEEN 1 AND 50;
 IF NOT FOUND OR NOT coalesce(until_time>clock_timestamp(),false)
 THEN RAISE EXCEPTION 'held BI2X runtime custody and exact resting authority unavailable' USING ERRCODE='P8701'; END IF;

 IF EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 a
    WHERE a.approval_id=r.approval_id OR a.order_id=oid OR (a.release_ref,a.release_epoch,a.symbol,a.account_id,a.client_order_id)=(rel,ep,book,account,client))
 OR EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_order_holds_v1 h WHERE h.order_id=oid)
 OR EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_order_holds_v1 h
    LEFT JOIN bitdx_v2_authority.ordinary_owned_place_outcomes_v1 o ON o.order_id=h.order_id
     AND (o.release_ref,o.release_epoch,o.symbol)=(h.release_ref,h.release_epoch,h.symbol)
    WHERE (h.release_ref,h.release_epoch,h.symbol)=(rel,ep,book) AND h.state='OPEN'
     AND (o.order_id IS NULL OR o.outcome<>'RESTING' OR o.order_version>h.version OR o.filled_raw>h.filled_qty OR o.generation>gen))
 THEN RAISE EXCEPTION 'existing order or incomplete resting seal requires reconciliation' USING ERRCODE='P8701'; END IF;
 -- Canonical read refuses any unresolved hold/settlement effects and an
 -- unreconciled custody snapshot. Caller verifies its independent signature.
 snapshot:=bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(rel,ep,book);
 observed_at:=clock_timestamp();
 IF until_time<=observed_at OR octet_length(snapshot)>1048576 OR
    encode(sha256(convert_to(snapshot,'UTF8')),'hex') IS DISTINCT FROM req->>'snapshotDigest'
 THEN RAISE EXCEPTION 'changed BI2X wallet snapshot' USING ERRCODE='P8701'; END IF;
 manifest:=cp.signed_manifest; signature:=cp.signature; sequence_no:=cp.seq; lease_until:=until_time;
 native_mark:=r.native_mark;mark_signature:=r.mark_signature;resting_intent:=r.resting_intent;intent_signature:=r.intent_signature;
 RETURN NEXT;
END $inspect$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.inspect_ordinary_bi2x_resting_v1(jsonb,text,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
