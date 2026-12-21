-- Optional held-only BI2X atomic opening candidate. Apply only after BI2X
-- held close and resting inspection migrations, never automatically at boot.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- Extend only the internal BI2X lease helper; previous external procedures
-- retain their own exact session_user restrictions and are not granted.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.require_ordinary_bi2x_held_v1(
 rel text,ep bigint,book text,gen bigint,writer text,token bytea,checkpoint text,runtime bytea,checkpoint_key bytea,read_mode boolean)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $require$
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' OR read_mode IS NULL OR
  (read_mode AND session_user NOT IN('bitdx_futures_v2_bi2x_held_recovery','bitdx_futures_v2_bi2x_cancel_resolver','bitdx_futures_v2_bi2x_close_confirmer')) OR
  (NOT read_mode AND session_user NOT IN('bitdx_futures_v2_bi2x_held_writer','bitdx_futures_v2_bi2x_cancel_executor','bitdx_futures_v2_bi2x_close_preparer','bitdx_futures_v2_bi2x_close_executor','bitdx_futures_v2_bi2x_atomic_resting'))
 THEN RAISE EXCEPTION 'explicit BI2X-only held role required' USING ERRCODE='P8701'; END IF;
 -- A revocation transaction must serialize with any held financial write.
 -- Recheck by database clock again below and on each deferred receipt guard.
 IF NOT read_mode THEN
   PERFORM 1 FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 q
    WHERE (q.release_ref,q.release_epoch,q.symbol,q.generation)=(rel,ep,book,gen)
      AND NOT q.revoked AND q.expires_at>clock_timestamp()
   FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'held BI2X consent expired or revoked' USING ERRCODE='P8701'; END IF;
 END IF;
 IF NOT EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
   JOIN bitdx_v2_authority.ordinary_close_allocation_proofs_v1 p USING(release_ref,release_epoch,symbol)
   JOIN bitdx_v2_authority.ordinary_close_pools_v1 c USING(release_ref,release_epoch,symbol)
   JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 u ON u.user_id=c.custody_user_id
      AND (u.release_ref,u.release_epoch)=(b.release_ref,b.release_epoch) AND u.custody_kind='ORDINARY_CLEARING'
   JOIN public.user_balances cash ON cash.user_id=c.custody_user_id AND cash.market_type='FUTURES'
   JOIN bitdx_v2_authority.ordinary_recovery_checkpoints_v1 anchor ON
    (anchor.release_ref,anchor.release_epoch,anchor.symbol,anchor.checkpoint_ref)=(b.release_ref,b.release_epoch,b.symbol,b.checkpoint_ref)
   CROSS JOIN LATERAL(SELECT k.checkpoint_ref,k.seq FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 k
    WHERE (k.release_ref,k.release_epoch,k.symbol)=(b.release_ref,b.release_epoch,b.symbol) ORDER BY k.seq DESC LIMIT 1) k
  WHERE (b.release_ref,b.release_epoch,b.symbol,b.generation,b.writer_id,b.writer_token_digest)=(rel,ep,book,gen,writer,token)
   AND NOT b.revoked AND b.approved_at<=clock_timestamp() AND b.expires_at>clock_timestamp()
   AND k.seq>=anchor.seq AND (checkpoint IS NULL OR checkpoint=k.checkpoint_ref)
   AND (runtime IS NULL OR runtime=b.runtime_digest) AND (checkpoint_key IS NULL OR checkpoint_key=b.checkpoint_pubkey_digest)
   AND p.active AND p.approved_until>clock_timestamp() AND (p.custody_user_id,p.approval_ref,p.funding_receipt_ref)=(b.custody_user_id,b.custody_approval_ref,b.funding_receipt_ref)
   AND (p.custody_user_id,p.funded_raw)=(c.custody_user_id,c.funded_raw) AND p.asset='BI2XUSD'
   AND cash."BI2XUSD"=c.principal_raw::numeric+c.surplus_raw AND cash."BI2XUSD_locked"=cash."BI2XUSD")
 THEN RAISE EXCEPTION 'current independent BI2X checkpoint, runtime or dedicated custody not verified' USING ERRCODE='P8701'; END IF;
END $require$;

-- Explicit placement authority is deliberately different from the earlier
-- PREPARE_ONLY review. The independent policy database principal persists an
-- exact checked decision, never the matcher or this procedure's login. No
-- grants, deployment registration, or authority provisioning in this file.
CREATE TABLE bitdx_v2_authority.ordinary_bi2x_atomic_resting_permits_v1 (
 intent_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1,
 approval_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_owned_place_approvals_v1,
 authority_digest bytea NOT NULL UNIQUE CHECK(octet_length(authority_digest)=32),
 reserve_digest bytea NOT NULL CHECK(octet_length(reserve_digest)=32),
 mark_digest bytea NOT NULL CHECK(octet_length(mark_digest)=32),
 candidate_digest bytea NOT NULL CHECK(octet_length(candidate_digest)=32),
 policy_ref text NOT NULL CHECK(policy_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 observed_ms bigint NOT NULL CHECK(observed_ms>0),
 valid_until_ms bigint NOT NULL CHECK(valid_until_ms>observed_ms AND valid_until_ms-observed_ms<=4000)
);
CREATE TRIGGER bi2x_atomic_resting_permit_immutable_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_bi2x_atomic_resting_permits_v1 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE TABLE bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1 (
 intent_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_bi2x_atomic_resting_permits_v1,
 order_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_owned_place_outcomes_v1,
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 checkpoint_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_recovery_checkpoints_v1(checkpoint_ref),
 writer_id text NOT NULL,generation bigint NOT NULL,token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 placement_digest bytea NOT NULL UNIQUE CHECK(octet_length(placement_digest)=32),
 valid_until_ms bigint NOT NULL,
 witnessed_at_ms bigint NOT NULL CHECK(witnessed_at_ms>0 AND witnessed_at_ms<valid_until_ms)
);
CREATE TRIGGER bi2x_atomic_resting_audit_immutable_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Alter only the BI2X path under this separately reviewed optional migration.
-- Serialize checkpoints with every existing wallet mutation on the canonical
-- BI2X lease row AND change its MVCC version. FOR UPDATE alone would allow a
-- transaction that waited behind a newer version to retain an old head read.
-- No authority role can update/reissue a lease on its own.
CREATE FUNCTION bitdx_v2_authority.fence_bi2x_atomic_checkpoint_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lock$
BEGIN
 UPDATE bitdx_v2_authority.ordinary_hold_leases_v1 SET active=active
 WHERE (release_ref,release_epoch,symbol)=(NEW.release_ref,NEW.release_epoch,NEW.symbol);
 IF NOT FOUND THEN RAISE EXCEPTION 'BI2X checkpoint must use exact canonical lane' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $lock$;
CREATE TRIGGER bi2x_atomic_checkpoint_lane_serial_v1 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_recovery_checkpoints_v1 FOR EACH ROW
 WHEN(NEW.symbol='BI2X-BI2XUSD') EXECUTE FUNCTION bitdx_v2_authority.fence_bi2x_atomic_checkpoint_v1();

CREATE OR REPLACE FUNCTION bitdx_v2_authority.require_ordinary_hold_lease_v1(rel text, epoch bigint, book text,
 generation_arg bigint, writer text, token bytea)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $lease$
BEGIN
 IF book='BI2X-BI2XUSD' THEN
  UPDATE bitdx_v2_authority.ordinary_hold_leases_v1 SET active=active
  WHERE release_ref=rel AND release_epoch=epoch AND symbol=book AND generation=generation_arg AND writer_id=writer
    AND token_digest=token AND active AND lease_expires_at>clock_timestamp() AND approved_until>clock_timestamp();
 ELSE
  PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_leases_v1
  WHERE release_ref=rel AND release_epoch=epoch AND symbol=book AND generation=generation_arg AND writer_id=writer
    AND token_digest=token AND active AND lease_expires_at>clock_timestamp() AND approved_until>clock_timestamp()
  FOR UPDATE;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'order hold writer is not currently authorized' USING ERRCODE='P8701'; END IF;
 IF book='BI2X-BI2XUSD' THEN
  PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,epoch,book,generation_arg,writer,token,NULL,NULL,NULL,false);
 END IF;
END $lease$;

CREATE FUNCTION bitdx_v2_authority.check_bi2x_atomic_resting_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 IF floor(extract(epoch FROM clock_timestamp())*1000)>=NEW.valid_until_ms THEN
  RAISE EXCEPTION 'BI2X atomic placement authority expired before commit' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(
  NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.generation,NEW.writer_id,NEW.token_digest);
 PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.checkpoint_ref);
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER bi2x_atomic_resting_audit_at_commit_v1 AFTER INSERT
 ON bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_atomic_resting_commit_v1();

-- The caller may only transmit verified exact bytes from the independent
-- policy producer. There is no split reserve/seal or general dispatch.
CREATE FUNCTION bitdx_v2_authority.place_ordinary_bi2x_atomic_resting_v1(
 req jsonb,writer_arg text,tok_arg bytea,runtime_arg bytea,key_arg bytea,
 authority_arg bytea,ticket_arg bytea,command_arg bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $place$
DECLARE
 rv bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1%ROWTYPE;
 permit bitdx_v2_authority.ordinary_bi2x_atomic_resting_permits_v1%ROWTYPE;
 a bitdx_v2_authority.ordinary_owned_place_approvals_v1%ROWTYPE;
 old bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1%ROWTYPE;
 cp bitdx_v2_authority.ordinary_recovery_checkpoints_v1%ROWTYPE;
 mark jsonb; intent jsonb; snapshot text; mark_ms bigint; expires_ms bigint;
 rel text:=req->>'releaseRef'; ep bigint:=(req->>'releaseEpoch')::bigint;
 gen bigint:=(req->>'writerGeneration')::bigint; wanted text:=req->>'checkpointRef';
 oid text:=req->>'orderId'; side_arg text:=req->>'side'; px bigint:=(req->>'priceRaw')::bigint;
 book constant text:='BI2X-BI2XUSD'; proof bytea; now_ms bigint;
BEGIN
 IF session_user<>'bitdx_futures_v2_bi2x_atomic_resting'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR req IS NULL OR jsonb_typeof(req)<>'object' OR octet_length(req::text)>4096 OR req->>'symbol' IS DISTINCT FROM book
 OR writer_arg IS NULL OR tok_arg IS NULL OR octet_length(tok_arg)<>32 OR runtime_arg IS NULL OR octet_length(runtime_arg)<>32
 OR key_arg IS NULL OR octet_length(key_arg)<>32 OR authority_arg IS NULL OR octet_length(authority_arg)<>32
 OR ticket_arg IS NULL OR octet_length(ticket_arg)<>32 OR command_arg IS NULL OR octet_length(command_arg) NOT BETWEEN 1 AND 4096
 THEN RAISE EXCEPTION 'exact BI2X atomic placement authority required' USING ERRCODE='P8703'; END IF;

 SELECT * INTO rv FROM bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1 x
 WHERE x.intent_id=req->>'intentId' AND x.candidate=req AND x.checkpoint_ref=wanted;
 IF NOT FOUND THEN RAISE EXCEPTION 'no exact review for BI2X placement' USING ERRCODE='P8701'; END IF;
 SELECT * INTO permit FROM bitdx_v2_authority.ordinary_bi2x_atomic_resting_permits_v1 x
 WHERE x.intent_id=rv.intent_id AND x.approval_id=rv.approval_id AND x.authority_digest=authority_arg
   AND x.reserve_digest=sha256(command_arg) AND encode(x.mark_digest,'hex')=req->>'markDigest'
   AND encode(x.candidate_digest,'hex')=req->>'candidateDigest';
 IF NOT FOUND THEN RAISE EXCEPTION 'independent BI2X placement permission is absent or differs' USING ERRCODE='P8701'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_owned_place_approvals_v1 x
 WHERE x.approval_id=rv.approval_id AND (x.release_ref,x.release_epoch,x.symbol,x.checkpoint_ref)=(rel,ep,book,wanted)
  AND x.gateway_ticket_digest=ticket_arg AND x.expected_command_digest=permit.reserve_digest
  AND (x.account_id,x.client_order_id,x.side,x.limit_raw,x.qty_raw,x.leverage)=
      (req->>'account',req->>'clientId',side_arg,px,(req->>'qtyRaw')::bigint,(req->>'leverage')::bigint)
  AND x.leverage BETWEEN 1 AND 50 AND x.max_leverage<=50;
 IF NOT FOUND OR oid IS DISTINCT FROM 'v2-'||encode(sha256(convert_to('['||to_json(book)::text||','||
    to_json(rel)::text||','||to_json(a.account_id)::text||','||to_json(a.client_order_id)::text||']','UTF8')),'hex')
 THEN RAISE EXCEPTION 'changed BI2X owner, order, policy or command' USING ERRCODE='P8701'; END IF;

 -- An exact terminal replay is a no-write operation, including lease notes.
 -- The current nonrevoked same writer/approval must still be independently
 -- valid. The historical pre-mutation orderbook does not get rebuilt or
 -- compared to today's book. Expiry only forbids a new mutation.
 SELECT * INTO old FROM bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1 x WHERE x.intent_id=rv.intent_id;
 IF FOUND THEN
  IF (old.order_id,old.release_ref,old.release_epoch,old.symbol,old.checkpoint_ref,old.writer_id,old.generation,old.token_digest)
     IS DISTINCT FROM (oid,rel,ep,book,wanted,writer_arg,gen,tok_arg)
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 l
      WHERE (l.release_ref,l.release_epoch,l.symbol,l.writer_id,l.generation,l.token_digest)=(rel,ep,book,writer_arg,gen,tok_arg)
       AND l.active AND least(l.lease_expires_at,l.approved_until)>clock_timestamp())
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
      WHERE (b.release_ref,b.release_epoch,b.symbol,b.writer_id,b.generation,b.writer_token_digest)=(rel,ep,book,writer_arg,gen,tok_arg)
       AND NOT b.revoked AND b.approved_at<=clock_timestamp() AND b.expires_at>clock_timestamp() AND b.runtime_digest=runtime_arg
       AND b.checkpoint_pubkey_digest=key_arg)
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1 o
     JOIN bitdx_v2_authority.ordinary_owned_place_admissions_v1 j ON j.order_id=o.order_id
     JOIN bitdx_v2_authority.ordinary_hold_receipts_v1 d ON d.effect_id=j.reserve_effect_id
     WHERE o.order_id=oid AND o.order_version=1 AND o.filled_raw=0 AND o.outcome='RESTING' AND j.approval_id=a.approval_id
      AND j.command_digest=permit.reserve_digest AND d.command_digest=j.command_digest)
  THEN RAISE EXCEPTION 'unproved exact BI2X placement replay' USING ERRCODE='P8701'; END IF;
  proof:=old.placement_digest;
  now_ms:=old.witnessed_at_ms;
 ELSE
  PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer_arg,tok_arg);
  PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,ep,book,gen,writer_arg,tok_arg,wanted,runtime_arg,key_arg,false);
  SELECT * INTO cp FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 x
  WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book) ORDER BY x.seq DESC LIMIT 1;
  IF cp.checkpoint_ref IS DISTINCT FROM wanted OR cp.seq IS DISTINCT FROM (req->>'checkpointSequence')::bigint
   OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 x WHERE x.order_id=oid)
  THEN RAISE EXCEPTION 'new BI2X placement head/identity not current' USING ERRCODE='P8701'; END IF;
  mark:=convert_from(rv.native_mark,'UTF8')::jsonb;
  intent:=convert_from(rv.resting_intent,'UTF8')::jsonb;
  mark_ms:=(mark->>'ObservedMillis')::bigint;
  expires_ms:=(mark->>'ExpiresMillis')::bigint;
  now_ms:=floor(extract(epoch FROM clock_timestamp())*1000);
  IF mark_ms IS DISTINCT FROM permit.observed_ms OR mark_ms>now_ms OR expires_ms IS NULL
  OR expires_ms<=now_ms OR expires_ms-mark_ms>4000 OR permit.valid_until_ms>expires_ms
  OR permit.valid_until_ms>coalesce((intent->>'ExpiresMillis')::bigint,0) OR permit.valid_until_ms<=now_ms
  OR mark->>'Source' IS DISTINCT FROM 'bitdxfeed:BI2X' OR mark->>'Asset' IS DISTINCT FROM 'BI2X'
  OR mark->>'Quote' IS DISTINCT FROM 'BI2XUSD' OR mark->>'RedisKey' IS DISTINCT FROM 'v2mark:BI2X'
  OR (mark->>'PriceRaw')::bigint IS NULL OR (mark->>'PriceRaw')::bigint<=0
  OR permit.mark_digest IS DISTINCT FROM sha256(convert_to(E'BITDX_FUTURES_V2_BI2X_HELD_OPENING_V1/native-mark\n','UTF8')||rv.native_mark)
  OR (mark->>'Symbol',mark->>'Release',mark->>'Writer',mark->>'Checkpoint',mark->>'SnapshotDigest',
      (mark->>'ReleaseEpoch')::bigint,(mark->>'WriterGeneration')::bigint,(mark->>'CheckpointSequence')::bigint)
     IS DISTINCT FROM (book,rel,writer_arg,wanted,req->>'snapshotDigest',ep,gen,cp.seq)
  THEN RAISE EXCEPTION 'stale, changed or unauthorized scoped BI2X mark' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.require_ordinary_owned_inventory_v1(rel,ep,book,NULL);
  snapshot:=bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(rel,ep,book);
  IF encode(sha256(convert_to(snapshot,'UTF8')),'hex') IS DISTINCT FROM req->>'snapshotDigest' OR
   bitdx_v2_authority.best_ordinary_owned_maker_v1(rel,ep,book,side_arg,px) IS NOT NULL
  THEN RAISE EXCEPTION 'changed BI2X canonical head or crossing order' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.admit_ordinary_owned_place_v1(rel,ep,book,gen,writer_arg,tok_arg,ticket_arg,a.approval_id,command_arg);
  IF bitdx_v2_authority.seal_ordinary_owned_place_v1(rel,ep,book,gen,writer_arg,tok_arg,oid,1) IS DISTINCT FROM 'RESTING' THEN
   RAISE EXCEPTION 'BI2X placement not a zero-fill canonical resting order' USING ERRCODE='P8701'; END IF;
  proof:=sha256(convert_to(E'BITDX_FUTURES_V2_BI2X_HELD_ATOMIC_RESTING_RESULT_V1\n','UTF8')||
     permit.candidate_digest||permit.reserve_digest||permit.authority_digest);
  INSERT INTO bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1
   VALUES(rv.intent_id,oid,rel,ep,book,wanted,writer_arg,gen,tok_arg,proof,permit.valid_until_ms,now_ms);
 END IF;
 SELECT * INTO STRICT cp FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 x
 WHERE (x.release_ref,x.release_epoch,x.symbol,x.checkpoint_ref)=(rel,ep,book,wanted);
 RETURN jsonb_build_object(
  'placement',jsonb_build_object('state','committed','request',req,'placementDigest',encode(proof,'hex'),'orderVersion',1,'filledRaw',0),
  'approvalId',a.approval_id,'policyRef',permit.policy_ref,'observedMillis',permit.observed_ms,'expiresMillis',permit.valid_until_ms,
  'witnessedMillis',now_ms,'manifest',encode(cp.signed_manifest,'base64'),'manifestSignature',encode(cp.signature,'base64'),
  'nativeMark',encode(rv.native_mark,'base64'),'markSignature',encode(rv.mark_signature,'base64'),
  'reviewIntent',encode(rv.resting_intent,'base64'),'reviewSignature',encode(rv.intent_signature,'base64'));
END $place$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_bi2x_atomic_resting_permits_v1,
 bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.fence_bi2x_atomic_checkpoint_v1(),
 bitdx_v2_authority.check_bi2x_atomic_resting_commit_v1(),
 bitdx_v2_authority.place_ordinary_bi2x_atomic_resting_v1(jsonb,text,bytea,bytea,bytea,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
