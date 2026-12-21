-- Optional wallet-owner canonical closing→publication composition. Requires
-- the approved paired-close and original opening-only journal migrations.
-- Does not send, acknowledge, approve recipients, install roles or move cash.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_publication_lineage_v2(
 effect_id text PRIMARY KEY,
 opening_effect_id text UNIQUE REFERENCES bitdx_v2_authority.ordinary_opening_fill_receipts_v1(effect_id),
 audited_close_effect_id text UNIQUE REFERENCES bitdx_v2_authority.ordinary_approved_close_audit_v1(effect_id),
 CHECK((opening_effect_id IS NOT NULL AND opening_effect_id=effect_id AND audited_close_effect_id IS NULL)
    OR (audited_close_effect_id IS NOT NULL AND audited_close_effect_id=effect_id AND opening_effect_id IS NULL))
);
-- Bind existing opening events without rewriting their immutable bytes,
-- prior recipient attestations, dispatch numbers or acknowledgements.
INSERT INTO bitdx_v2_authority.ordinary_publication_lineage_v2(effect_id,opening_effect_id)
 SELECT e.effect_id,e.effect_id FROM bitdx_v2_authority.ordinary_publication_events_v1 e
 JOIN bitdx_v2_authority.ordinary_opening_fill_receipts_v1 o USING(effect_id)
 WHERE e.release_ref=o.release_ref AND e.release_epoch=o.release_epoch AND e.symbol=o.symbol AND e.wallet_digest=o.command_digest;
ALTER TABLE bitdx_v2_authority.ordinary_publication_events_v1
 ADD CONSTRAINT ordinary_publication_effect_lineage_v2 FOREIGN KEY(effect_id)
 REFERENCES bitdx_v2_authority.ordinary_publication_lineage_v2(effect_id);
-- The validated new authority must exist before dropping the old narrow FK.
ALTER TABLE bitdx_v2_authority.ordinary_publication_events_v1 DROP CONSTRAINT ordinary_publication_events_v1_effect_id_fkey;
CREATE TRIGGER ordinary_publication_lineage_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_publication_lineage_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE OR REPLACE FUNCTION bitdx_v2_authority.stage_ordinary_publication_v1(
 rel text,ep bigint,book text,effect text,wallet_command_hash bytea)
RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $stage$
DECLARE
 v record; existing bitdx_v2_authority.ordinary_publication_events_v1%ROWTYPE; line bitdx_v2_authority.ordinary_publication_lineage_v2%ROWTYPE;
 no bigint; dest text; wire bytea;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR rel IS NULL OR ep IS NULL OR book IS NULL OR effect IS NULL OR effect !~ '^(book|close)-[a-f0-9]{64}$'
 OR wallet_command_hash IS NULL OR octet_length(wallet_command_hash)<>32
 THEN RAISE EXCEPTION 'invalid canonical publication intake' USING ERRCODE='P8703'; END IF;

 IF effect LIKE 'book-%' THEN
  SELECT 'owned-opening-receipt'::text AS kind,o.effect_id,o.evidence_id,o.trade_id,o.candidate_digest,o.command_digest,
   o.executed_at_rfc3339 AS executed,o.writer_id,o.generation INTO v
  FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 o
  JOIN bitdx_v2_authority.ordinary_owned_opening_preparations_v1 p USING(effect_id)
  WHERE o.release_ref=rel AND o.release_epoch=ep AND o.symbol=book AND o.effect_id=effect AND o.command_digest=wallet_command_hash
   AND o.receipt->>'effectId'=effect AND o.receipt->>'status'='applied'
   AND (p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,p.token_digest)
     IS NOT DISTINCT FROM (o.release_ref,o.release_epoch,o.symbol,o.writer_id,o.generation,o.token_digest);
 ELSE
  SELECT 'owned-closing-receipt'::text AS kind,c.effect_id,c.evidence_id,c.trade_id,c.candidate_digest,c.command_digest,
   p.executed_at_canonical AS executed,c.writer_id,c.generation INTO v
  FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 c
  JOIN bitdx_v2_authority.ordinary_approved_close_audit_v1 a USING(effect_id)
  JOIN bitdx_v2_authority.ordinary_approved_close_preparations_v1 p USING(effect_id)
  JOIN bitdx_v2_authority.ordinary_paired_close_proofs_v1 q USING(effect_id)
  WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book AND c.effect_id=effect AND c.command_digest=wallet_command_hash
   AND c.receipt->>'effectId'=effect AND c.receipt->>'status'='applied' AND c.receipt->>'kind'='execute'
   AND c.evidence_id='approved-close-'||encode(c.candidate_digest,'hex')
   AND (a.release_ref,a.release_epoch,a.symbol,a.writer_id,a.generation,a.token_digest,a.preparation_id)
       IS NOT DISTINCT FROM (c.release_ref,c.release_epoch,c.symbol,c.writer_id,c.generation,c.token_digest,c.effect_id)
   AND (p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,p.token_digest)
       IS NOT DISTINCT FROM (c.release_ref,c.release_epoch,c.symbol,c.writer_id,c.generation,c.token_digest)
   AND (q.release_ref,q.release_epoch,q.symbol,q.writer_id,q.generation,q.evidence_id,q.trade_id,q.candidate_digest,q.command_digest)
       IS NOT DISTINCT FROM (c.release_ref,c.release_epoch,c.symbol,c.writer_id,c.generation,c.evidence_id,c.trade_id,c.candidate_digest,c.command_digest)
   AND p.executed_at_canonical::timestamptz=q.executed_at;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact canonically audited owned publication receipt required' USING ERRCODE='P8701'; END IF;

 SELECT g.destination INTO dest FROM bitdx_v2_authority.ordinary_publication_grants_v1 g
 JOIN bitdx_v2_authority.ordinary_hold_leases_v1 w USING(release_ref,release_epoch,symbol)
 WHERE g.release_ref=rel AND g.release_epoch=ep AND g.symbol=book AND g.active AND g.expires_at>clock_timestamp()
   AND w.active AND w.approved_until>clock_timestamp() AND w.lease_expires_at>clock_timestamp() FOR SHARE OF g,w;
 IF NOT FOUND THEN RAISE EXCEPTION 'no approved canonical publication destination' USING ERRCODE='P8701'; END IF;
 wire:=convert_to(jsonb_build_object('version',1,'kind',v.kind,
   'releaseRef',rel,'releaseEpoch',ep,'symbol',book,'destination',dest,
   'effectId',v.effect_id,'evidenceId',v.evidence_id,'tradeId',v.trade_id,
   'candidateDigest',encode(v.candidate_digest,'hex'),'walletCommandDigest',encode(v.command_digest,'hex'),
   'executedAt',v.executed,'walletWriter',v.writer_id,'walletWriterEpoch',v.generation)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.ordinary_publication_cursor_v1(release_ref,release_epoch,symbol) VALUES(rel,ep,book)
 ON CONFLICT DO NOTHING;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_publication_cursor_v1 c
 WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book FOR UPDATE;
 SELECT * INTO existing FROM bitdx_v2_authority.ordinary_publication_events_v1 q WHERE q.effect_id=effect;
 IF FOUND THEN
  IF (existing.release_ref,existing.release_epoch,existing.symbol,existing.wallet_digest,existing.event_bytes)
      IS DISTINCT FROM (rel,ep,book,wallet_command_hash,wire)
  THEN RAISE EXCEPTION 'existing publication intake changed or failed lineage check' USING ERRCODE='P8701'; END IF;
  RETURN existing.dispatch_no;
 END IF;
 INSERT INTO bitdx_v2_authority.ordinary_publication_lineage_v2
 VALUES(effect,CASE WHEN v.kind='owned-opening-receipt' THEN effect END,
               CASE WHEN v.kind='owned-closing-receipt' THEN effect END);
 SELECT * INTO STRICT line FROM bitdx_v2_authority.ordinary_publication_lineage_v2 WHERE effect_id=effect;
 UPDATE bitdx_v2_authority.ordinary_publication_cursor_v1 c SET staged=c.staged+1
 WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book RETURNING c.staged INTO no;
 INSERT INTO bitdx_v2_authority.ordinary_publication_events_v1
 VALUES(rel,ep,book,no,line.effect_id,wallet_command_hash,wire,sha256(wire));
 RETURN no;
END $stage$;
REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_publication_lineage_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.stage_ordinary_publication_v1(text,bigint,text,text,bytea) FROM PUBLIC;
COMMIT;
