-- Unmounted, independently authenticated read-only observer. The exact
-- request is not a publisher token or Kafka offset. This procedure returns
-- only one event already in the latest signed native checkpoint, never the
-- recovery snapshot, book, balances, next cursor, or ability to acknowledge.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE FUNCTION bitdx_v2_authority.read_bi2x_held_publication_archive_v1(
 rel text,ep bigint,book text,cp_ref text,cp_seq bigint,snapshot_hash bytea,
 dest text,cluster text,topic_arg text,no bigint,effect text,event_hash bytea,
 runtime_hash bytea,checkpoint_key_hash bytea)
RETURNS TABLE(event_bytes bytea,signed_manifest bytea,signature bytea,writer_id text,
 writer_generation bigint,observed_at timestamptz,expires_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $archive$
DECLARE c bitdx_v2_authority.ordinary_recovery_checkpoints_v1%ROWTYPE;
 e bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1%ROWTYPE;
 raw_snapshot text; snapshot jsonb; archived jsonb; k text; checkpoint_floor bigint;
BEGIN
 IF session_user<>'bitdx_futures_v2_bi2x_held_observer'
 THEN RAISE EXCEPTION 'independent BI2X observer role required' USING ERRCODE='P8701'; END IF;
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR book IS DISTINCT FROM 'BI2X-BI2XUSD' OR rel IS NULL OR ep IS NULL OR ep<1 OR cp_ref IS NULL OR cp_seq IS NULL OR cp_seq<1
 OR no IS NULL OR no<1 OR effect IS NULL OR effect !~ '^(book|close)-[a-f0-9]{64}$'
 OR snapshot_hash IS NULL OR octet_length(snapshot_hash)<>32 OR event_hash IS NULL OR octet_length(event_hash)<>32
 OR runtime_hash IS NULL OR octet_length(runtime_hash)<>32 OR checkpoint_key_hash IS NULL OR octet_length(checkpoint_key_hash)<>32
 OR dest IS NULL OR cluster IS NULL OR topic_arg IS NULL
 THEN RAISE EXCEPTION 'invalid exact BI2X archive request' USING ERRCODE='P8703'; END IF;

 observed_at:=clock_timestamp();
 SELECT w.writer_id,w.generation,anchor.seq,least(w.approved_until,w.lease_expires_at,b.expires_at,g.expires_at,p.approved_until)
 INTO writer_id,writer_generation,checkpoint_floor,expires_at
 FROM bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1 g
 JOIN bitdx_v2_authority.ordinary_hold_leases_v1 w USING(release_ref,release_epoch,symbol)
 JOIN bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
  ON (b.release_ref,b.release_epoch,b.symbol,b.generation,b.writer_id,b.writer_token_digest,b.runtime_digest)
   =(w.release_ref,w.release_epoch,w.symbol,w.generation,w.writer_id,w.token_digest,g.runtime_digest)
 JOIN bitdx_v2_authority.ordinary_recovery_checkpoints_v1 anchor
  ON (anchor.release_ref,anchor.release_epoch,anchor.symbol,anchor.checkpoint_ref)
   =(b.release_ref,b.release_epoch,b.symbol,b.checkpoint_ref)
 JOIN bitdx_v2_authority.ordinary_close_allocation_proofs_v1 p
  ON (p.release_ref,p.release_epoch,p.symbol,p.asset,p.approval_ref,p.funding_receipt_ref,p.custody_user_id)
   =(b.release_ref,b.release_epoch,b.symbol,b.asset,b.custody_approval_ref,b.funding_receipt_ref,b.custody_user_id)
 WHERE (g.release_ref,g.release_epoch,g.symbol,g.destination,g.cluster_id,g.topic)=(rel,ep,book,dest,cluster,topic_arg)
  AND b.runtime_digest=runtime_hash AND b.checkpoint_pubkey_digest=checkpoint_key_hash
  AND b.source_id='bitdxfeed:BI2X' AND b.mark_key='v2mark:BI2X' AND b.asset='BI2XUSD' AND b.release_stage='HELD'
  AND g.active AND w.active AND NOT b.revoked AND p.active AND b.approved_at<=observed_at
  AND g.approval_ref NOT IN(b.market_approval_ref,b.writer_approval_ref,b.custody_approval_ref,b.checkpoint_approval_ref);
 IF NOT FOUND OR expires_at<=observed_at THEN
  RAISE EXCEPTION 'independent BI2X archive scope unavailable' USING ERRCODE='P8701';
 END IF;

 SELECT * INTO c FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 d
 WHERE (d.release_ref,d.release_epoch,d.symbol)=(rel,ep,book) ORDER BY d.seq DESC LIMIT 1;
 IF NOT FOUND OR c.seq<checkpoint_floor OR (c.seq,c.checkpoint_ref) IS DISTINCT FROM (cp_seq,cp_ref)
 THEN RAISE EXCEPTION 'exact latest BI2X checkpoint required' USING ERRCODE='P8701'; END IF;
 SELECT q.* INTO e FROM bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1 q
 WHERE (q.release_ref,q.release_epoch,q.symbol,q.dispatch_no,q.effect_id,q.event_digest)
  =(rel,ep,book,no,effect,event_hash);
 IF NOT FOUND OR sha256(e.event_bytes)<>event_hash
 THEN RAISE EXCEPTION 'no exact canonical BI2X archived event' USING ERRCODE='P8701'; END IF;

 raw_snapshot:=bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(rel,ep,book);
 IF raw_snapshot IS NULL OR octet_length(raw_snapshot)>1048576 OR sha256(convert_to(raw_snapshot,'UTF8'))<>snapshot_hash
 THEN RAISE EXCEPTION 'BI2X canonical snapshot changed; refresh independently signed checkpoint' USING ERRCODE='P8701'; END IF;
 snapshot:=raw_snapshot::jsonb;
 archived:=convert_from(e.event_bytes,'UTF8')::jsonb;
 k:=CASE archived->>'kind' WHEN 'owned-opening-receipt' THEN 'opening' WHEN 'owned-closing-receipt' THEN 'closing' END;
 IF k IS NULL OR archived->>'walletCommandDigest' IS DISTINCT FROM encode(e.wallet_digest,'hex')
  OR (archived->>'symbol',archived->>'releaseRef',archived->>'releaseEpoch',archived->>'destination',archived->>'effectId')
   IS DISTINCT FROM (book,rel,ep::text,dest,effect)
  OR 1<>(SELECT count(*) FROM jsonb_array_elements(snapshot->'effects') x
   WHERE (x->>'id',x->>'kind',x->>'digest')=(effect,k,encode(e.wallet_digest,'hex')))
  OR 1<>(SELECT count(*) FROM jsonb_array_elements(snapshot->'outbox') x
   WHERE (x->>'effectId',x->>'tradeId',x->>'candidateDigest')=(effect,archived->>'tradeId',archived->>'candidateDigest'))
  OR expires_at<=clock_timestamp()
 THEN RAISE EXCEPTION 'archived event is not exactly sealed by the current held checkpoint' USING ERRCODE='P8701'; END IF;

 event_bytes:=e.event_bytes;
 signed_manifest:=c.signed_manifest;
 signature:=c.signature;
 RETURN NEXT;
END $archive$;

REVOKE ALL ON FUNCTION bitdx_v2_authority.read_bi2x_held_publication_archive_v1(
 text,bigint,text,text,bigint,bytea,text,text,text,bigint,text,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
