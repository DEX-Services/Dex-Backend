-- Default-off, operator-reviewed BI2X held publication on the same canonical ledger.
-- Install only after the BI2X owned opening/cancel/close and stock publication migrations.
-- New tables, routes and roles are separate; no roles are created or granted here.
-- No receiver network, custody writes, order enablement or deployment.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

ALTER TABLE bitdx_v2_authority.ordinary_publication_grants_v1
 ADD CONSTRAINT ordinary_stock_publication_excludes_bi2x CHECK(symbol <> 'BI2X-BI2XUSD');

CREATE TABLE bitdx_v2_authority.ordinary_bi2x_held_publication_lineage_v2(
 effect_id text PRIMARY KEY,
 opening_effect_id text UNIQUE REFERENCES bitdx_v2_authority.ordinary_opening_fill_receipts_v1(effect_id),
 audited_close_effect_id text UNIQUE REFERENCES bitdx_v2_authority.ordinary_approved_close_audit_v1(effect_id),
 CHECK((opening_effect_id IS NOT NULL AND opening_effect_id=effect_id AND audited_close_effect_id IS NULL)
    OR (audited_close_effect_id IS NOT NULL AND audited_close_effect_id=effect_id AND opening_effect_id IS NULL))
);
CREATE TRIGGER ordinary_publication_lineage_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_bi2x_held_publication_lineage_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE TABLE bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 destination text NOT NULL CHECK(destination ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 publisher_role name NOT NULL CHECK(publisher_role='bitdx_futures_v2_bi2x_held_publisher'),
 importer_role name NOT NULL CHECK(importer_role='bitdx_futures_v2_bi2x_held_importer'),
 grant_epoch bigint NOT NULL CHECK(grant_epoch>0),
 runtime_digest bytea NOT NULL CHECK(octet_length(runtime_digest)=32),
 cluster_id text NOT NULL CHECK(cluster_id ~ '^[A-Za-z0-9_-]{12,80}$'),
 topic text NOT NULL CHECK(topic ~ '^bitdx-v2-execution-bi2x-[a-z0-9][a-z0-9-]{1,74}$'),
 verifier_ref text NOT NULL CHECK(verifier_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 verifier_key_digest bytea NOT NULL CHECK(octet_length(verifier_key_digest)=32),
 grant_digest bytea NOT NULL CHECK(octet_length(grant_digest)=32),
 approval_ref text NOT NULL CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 expires_at timestamptz NOT NULL, active boolean NOT NULL,
 CHECK(symbol='BI2X-BI2XUSD'), CHECK(approval_ref<>verifier_ref),
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 staged bigint NOT NULL DEFAULT 0, acknowledged bigint NOT NULL DEFAULT 0,
 CHECK(acknowledged>=0 AND staged>=acknowledged),
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1
);
CREATE TABLE bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 dispatch_no bigint NOT NULL CHECK(dispatch_no>0),
 effect_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_bi2x_held_publication_lineage_v2(effect_id),
 wallet_digest bytea NOT NULL CHECK(octet_length(wallet_digest)=32),
 event_bytes bytea NOT NULL CHECK(octet_length(event_bytes) BETWEEN 1 AND 16384),
 event_digest bytea NOT NULL CHECK(event_digest=sha256(event_bytes)),
 PRIMARY KEY(release_ref,release_epoch,symbol,dispatch_no),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1
);
-- An independent operations-controlled evidence importer must authenticate
-- receipt bytes against its approved destination. Not writable by publisher.
-- No automatic trust in an offset, a matcher reply, or an arbitrary string.
CREATE TABLE bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 dispatch_no bigint NOT NULL, destination text NOT NULL,
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1(effect_id),
 event_digest bytea NOT NULL CHECK(octet_length(event_digest)=32),
 external_receipt_ref text NOT NULL CHECK(external_receipt_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$'),
 verifier_ref text NOT NULL CHECK(verifier_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 attestation_digest bytea NOT NULL CHECK(octet_length(attestation_digest)=32),
 evidence_bytes bytea NOT NULL CHECK(octet_length(evidence_bytes) BETWEEN 50 AND 16384),
 evidence_signature bytea NOT NULL CHECK(octet_length(evidence_signature)=64),
 PRIMARY KEY(release_ref,release_epoch,symbol,dispatch_no),
 UNIQUE(destination,external_receipt_ref),
 FOREIGN KEY(release_ref,release_epoch,symbol,dispatch_no)
 REFERENCES bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1
);
CREATE TABLE bitdx_v2_authority.ordinary_bi2x_held_publication_acks_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 dispatch_no bigint NOT NULL,
 publisher_role name NOT NULL, grant_epoch bigint NOT NULL, grant_digest bytea NOT NULL,
 attestation_digest bytea NOT NULL CHECK(octet_length(attestation_digest)=32),
 PRIMARY KEY(release_ref,release_epoch,symbol,dispatch_no),
 FOREIGN KEY(release_ref,release_epoch,symbol,dispatch_no)
 REFERENCES bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1
);
CREATE TRIGGER ordinary_publication_event_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_publication_attestation_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_publication_ack_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_bi2x_held_publication_acks_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_bi2x_held_publication_grant_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $grant_guard$
BEGIN
 IF TG_OP='DELETE' OR (to_jsonb(NEW)-'active'-'grant_epoch'-'grant_digest'-'expires_at')
       IS DISTINCT FROM (to_jsonb(OLD)-'active'-'grant_epoch'-'grant_digest'-'expires_at')
    OR NEW.grant_epoch<OLD.grant_epoch
    OR (NEW.grant_epoch=OLD.grant_epoch
        AND ((NEW.publisher_role,NEW.grant_digest,NEW.approval_ref,NEW.expires_at)
              IS DISTINCT FROM (OLD.publisher_role,OLD.grant_digest,OLD.approval_ref,OLD.expires_at)
             OR (NEW.active AND NOT OLD.active)))
    OR (NEW.grant_epoch>OLD.grant_epoch AND NEW.grant_digest=OLD.grant_digest) THEN
  RAISE EXCEPTION 'nonmonotonic publication grant' USING ERRCODE='P8701';
 END IF;
 RETURN NEW;
END $grant_guard$;
CREATE TRIGGER ordinary_publication_grant_transition_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_bi2x_held_publication_grant_v1();

-- Never use a publisher token or its transport identity as a wallet writer.
CREATE FUNCTION bitdx_v2_authority.require_bi2x_held_publication_scope_v1(rel text,ep bigint,book text)
RETURNS bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1
LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $scope$
DECLARE x bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR rel IS NULL OR ep IS NULL OR book IS DISTINCT FROM 'BI2X-BI2XUSD'
 THEN RAISE EXCEPTION 'invalid BI2X publication scope' USING ERRCODE='P8703'; END IF;
 SELECT g.* INTO x FROM bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1 g
 JOIN bitdx_v2_authority.ordinary_hold_leases_v1 w USING(release_ref,release_epoch,symbol)
 JOIN bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
 ON (b.release_ref,b.release_epoch,b.symbol,b.generation,b.writer_id,b.writer_token_digest,b.runtime_digest)
  =(w.release_ref,w.release_epoch,w.symbol,w.generation,w.writer_id,w.token_digest,g.runtime_digest)
 JOIN bitdx_v2_authority.ordinary_close_allocation_proofs_v1 p
 ON (p.release_ref,p.release_epoch,p.symbol,p.asset,p.approval_ref,p.funding_receipt_ref,p.custody_user_id)
  =(b.release_ref,b.release_epoch,b.symbol,b.asset,b.custody_approval_ref,b.funding_receipt_ref,b.custody_user_id)
 WHERE (g.release_ref,g.release_epoch,g.symbol)=(rel,ep,book) AND
  g.active AND g.expires_at>clock_timestamp() AND w.active AND w.approved_until>clock_timestamp()
  AND w.lease_expires_at>clock_timestamp() AND NOT b.revoked AND b.approved_at<=clock_timestamp() AND b.expires_at>clock_timestamp()
  AND b.source_id='bitdxfeed:BI2X' AND b.asset='BI2XUSD' AND b.mark_key='v2mark:BI2X' AND b.release_stage='HELD'
  AND p.active AND p.approved_until>clock_timestamp() AND g.approval_ref NOT IN
  (b.market_approval_ref,b.writer_approval_ref,b.custody_approval_ref,b.checkpoint_approval_ref)
 FOR SHARE OF g,w,b,p;
 IF NOT FOUND THEN RAISE EXCEPTION 'independent BI2X publication scope not current' USING ERRCODE='P8701'; END IF;
 RETURN x;
END $scope$;

CREATE FUNCTION bitdx_v2_authority.require_ordinary_bi2x_held_publication_grant_v1(
 rel text,ep bigint,book text,grant_gen bigint,token_hash bytea,actor name)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $grant$
DECLARE g bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1%ROWTYPE;
BEGIN
 g:=bitdx_v2_authority.require_bi2x_held_publication_scope_v1(rel,ep,book);
 IF grant_gen IS NULL OR token_hash IS NULL OR actor IS NULL OR actor<>session_user OR
   (g.grant_epoch,g.grant_digest,g.publisher_role) IS DISTINCT FROM (grant_gen,token_hash,actor)
 THEN RAISE EXCEPTION 'independent BI2X publisher not current' USING ERRCODE='P8701'; END IF;
 RETURN g.destination;
END $grant$;
CREATE FUNCTION bitdx_v2_authority.stage_ordinary_bi2x_held_publication_v1(
 rel text,ep bigint,book text,effect text,wallet_command_hash bytea)
RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $stage$
DECLARE
 v record;
 canonical_writer bigint; existing bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1%ROWTYPE; line bitdx_v2_authority.ordinary_bi2x_held_publication_lineage_v2%ROWTYPE;
 no bigint; dest text; wire bytea;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR rel IS NULL OR ep IS NULL OR book IS DISTINCT FROM 'BI2X-BI2XUSD' OR effect IS NULL OR effect !~ '^(book|close)-[a-f0-9]{64}$'
 OR wallet_command_hash IS NULL OR octet_length(wallet_command_hash)<>32
 THEN RAISE EXCEPTION 'invalid canonical publication intake' USING ERRCODE='P8703'; END IF;

 IF effect LIKE 'book-%' THEN
  SELECT 'owned-opening-receipt'::text AS kind,o.effect_id,o.evidence_id,o.trade_id,o.candidate_digest,o.command_digest,
   o.executed_at_rfc3339 AS executed,o.writer_id,o.generation,o.token_digest INTO v
  FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 o
  JOIN bitdx_v2_authority.ordinary_owned_opening_preparations_v1 p USING(effect_id)
  JOIN bitdx_v2_authority.ordinary_opening_fill_outbox_v1 b ON b.effect_id=o.effect_id
    AND (b.release_ref,b.release_epoch,b.symbol,b.trade_id,b.candidate_digest,b.command_digest,b.receipt)
     IS NOT DISTINCT FROM (o.release_ref,o.release_epoch,o.symbol,o.trade_id,o.candidate_digest,o.command_digest,o.receipt)
  WHERE o.release_ref=rel AND o.release_epoch=ep AND o.symbol=book AND o.effect_id=effect AND o.command_digest=wallet_command_hash
   AND o.receipt->>'effectId'=effect AND o.receipt->>'status'='applied'
   AND (p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,p.token_digest)
     IS NOT DISTINCT FROM (o.release_ref,o.release_epoch,o.symbol,o.writer_id,o.generation,o.token_digest);
 ELSE
  SELECT 'owned-closing-receipt'::text AS kind,c.effect_id,c.evidence_id,c.trade_id,c.candidate_digest,c.command_digest,
   p.executed_at_canonical AS executed,c.writer_id,c.generation,c.token_digest INTO v
  FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 c
  JOIN bitdx_v2_authority.ordinary_approved_close_audit_v1 a USING(effect_id)
  JOIN bitdx_v2_authority.ordinary_approved_close_preparations_v1 p USING(effect_id)
  JOIN bitdx_v2_authority.ordinary_paired_close_proofs_v1 q USING(effect_id)
  JOIN bitdx_v2_authority.ordinary_paired_close_outbox_v1 b ON b.effect_id=c.effect_id
    AND (b.release_ref,b.release_epoch,b.symbol,b.trade_id,b.candidate_digest,b.command_digest,b.receipt)
     IS NOT DISTINCT FROM (c.release_ref,c.release_epoch,c.symbol,c.trade_id,c.candidate_digest,c.command_digest,c.receipt)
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

 SELECT g.destination INTO dest FROM bitdx_v2_authority.require_bi2x_held_publication_scope_v1(rel,ep,book) g;
 SELECT b.generation INTO STRICT canonical_writer FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
  WHERE (b.release_ref,b.release_epoch,b.symbol)=(rel,ep,book)
     AND b.runtime_digest=(SELECT g.runtime_digest FROM bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1 g
       WHERE (g.release_ref,g.release_epoch,g.symbol)=(rel,ep,book));
 IF v.generation>canonical_writer OR NOT EXISTS (
  SELECT FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 e WHERE (e.release_ref,e.release_epoch,e.symbol,e.writer_id,e.generation,e.writer_token_digest)
   =(rel,ep,book,v.writer_id,v.generation,v.token_digest) AND e.source_id='bitdxfeed:BI2X' AND e.mark_key='v2mark:BI2X' AND e.asset='BI2XUSD'
 ) THEN RAISE EXCEPTION 'publication effect has no canonical BI2X writer lineage' USING ERRCODE='P8701'; END IF;
 wire:=convert_to(jsonb_build_object('version',1,'kind',v.kind,
   'releaseRef',rel,'releaseEpoch',ep,'symbol',book,'destination',dest,
   'effectId',v.effect_id,'evidenceId',v.evidence_id,'tradeId',v.trade_id,
   'candidateDigest',encode(v.candidate_digest,'hex'),'walletCommandDigest',encode(v.command_digest,'hex'),
   'executedAt',v.executed,'walletWriter',v.writer_id,'walletWriterEpoch',v.generation)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1(release_ref,release_epoch,symbol) VALUES(rel,ep,book)
 ON CONFLICT DO NOTHING;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1 c
 WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book FOR UPDATE;
 SELECT * INTO existing FROM bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1 q WHERE q.effect_id=effect;
 IF FOUND THEN
  IF (existing.release_ref,existing.release_epoch,existing.symbol,existing.wallet_digest,existing.event_bytes)
      IS DISTINCT FROM (rel,ep,book,wallet_command_hash,wire)
  THEN RAISE EXCEPTION 'existing publication intake changed or failed lineage check' USING ERRCODE='P8701'; END IF;
  RETURN existing.dispatch_no;
 END IF;
 INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_publication_lineage_v2
 VALUES(effect,CASE WHEN v.kind='owned-opening-receipt' THEN effect END,
               CASE WHEN v.kind='owned-closing-receipt' THEN effect END);
 SELECT * INTO STRICT line FROM bitdx_v2_authority.ordinary_bi2x_held_publication_lineage_v2 WHERE effect_id=effect;
 UPDATE bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1 c SET staged=c.staged+1
 WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book RETURNING c.staged INTO no;
 INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1
 VALUES(rel,ep,book,no,line.effect_id,wallet_command_hash,wire,sha256(wire));
 RETURN no;
END $stage$;
CREATE FUNCTION bitdx_v2_authority.read_ordinary_bi2x_held_publication_v1(
 rel text,ep bigint,book text,grant_gen bigint,token_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE dest text; at_cursor bigint; pending bigint; q bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1%ROWTYPE;
BEGIN
 dest:=bitdx_v2_authority.require_ordinary_bi2x_held_publication_grant_v1(rel,ep,book,grant_gen,token_hash,session_user);
 SELECT c.acknowledged,c.staged INTO at_cursor,pending FROM bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1 c
  WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book FOR SHARE;
 IF NOT FOUND THEN at_cursor:=0; pending:=0; END IF;
 IF pending=at_cursor THEN RETURN jsonb_build_object('cursor',at_cursor,'destination',dest); END IF;
 SELECT * INTO STRICT q FROM bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1 e
  WHERE e.release_ref=rel AND e.release_epoch=ep AND e.symbol=book AND e.dispatch_no=at_cursor+1;
 RETURN jsonb_build_object('cursor',at_cursor,'destination',dest,'dispatchNo',q.dispatch_no,'effectId',q.effect_id,
   'eventHex',encode(q.event_bytes,'hex'),'eventDigest',encode(q.event_digest,'hex'));
END $read$;

CREATE FUNCTION bitdx_v2_authority.ack_ordinary_bi2x_held_publication_v1(
 rel text,ep bigint,book text,grant_gen bigint,token_hash bytea,dispatch_arg bigint,
 effect text,event_hash bytea,receipt_ref text,attestation_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $ack$
DECLARE dest text; at_cursor bigint; persisted bitdx_v2_authority.ordinary_bi2x_held_publication_acks_v1%ROWTYPE; replayed boolean;
BEGIN
 dest:=bitdx_v2_authority.require_ordinary_bi2x_held_publication_grant_v1(rel,ep,book,grant_gen,token_hash,session_user);
 IF dispatch_arg IS NULL OR dispatch_arg<1 OR effect IS NULL OR event_hash IS NULL OR octet_length(event_hash)<>32
    OR receipt_ref IS NULL OR attestation_hash IS NULL OR octet_length(attestation_hash)<>32 THEN
  RAISE EXCEPTION 'invalid publication acknowledgement' USING ERRCODE='P8703'; END IF;
 SELECT c.acknowledged INTO at_cursor FROM bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1 c
  WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book FOR UPDATE;
 IF NOT FOUND OR dispatch_arg>at_cursor+1 OR NOT EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1 q
  JOIN bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1 a USING(release_ref,release_epoch,symbol,dispatch_no)
  WHERE q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book AND q.dispatch_no=dispatch_arg
    AND q.effect_id=effect AND a.effect_id=effect AND q.event_digest=event_hash AND a.event_digest=event_hash
    AND a.destination=dest AND a.external_receipt_ref=receipt_ref AND a.attestation_digest=attestation_hash
  ) THEN RAISE EXCEPTION 'exact independent delivery attestation required' USING ERRCODE='P8701'; END IF;
 IF dispatch_arg<=at_cursor THEN
  SELECT * INTO STRICT persisted FROM bitdx_v2_authority.ordinary_bi2x_held_publication_acks_v1 s
   WHERE s.release_ref=rel AND s.release_epoch=ep AND s.symbol=book AND s.dispatch_no=dispatch_arg
     AND s.attestation_digest=attestation_hash;
  replayed:=true;
 ELSE
  INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_publication_acks_v1
  VALUES(rel,ep,book,dispatch_arg,session_user,grant_gen,token_hash,attestation_hash) RETURNING * INTO persisted;
  UPDATE bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1 c SET acknowledged=dispatch_arg
    WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book;
  replayed:=false;
 END IF;
 RETURN jsonb_build_object('dispatchNo',persisted.dispatch_no,'status','attestation-recorded','effectId',effect,
  'eventDigest',encode(event_hash,'hex'),'destinationReceiptRef',receipt_ref,
  'grantEpoch',persisted.grant_epoch,'replayed',replayed);
END $ack$;

CREATE FUNCTION bitdx_v2_authority.check_ordinary_bi2x_held_publication_ack_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_publication_grant_v1(NEW.release_ref,NEW.release_epoch,NEW.symbol,
  NEW.grant_epoch,NEW.grant_digest,NEW.publisher_role);
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_publication_ack_current_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_bi2x_held_publication_acks_v1
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_bi2x_held_publication_ack_v1();

CREATE FUNCTION bitdx_v2_authority.dispatch_ordinary_bi2x_held_publication_v1(
 rel text,ep bigint,book text,expected_destination text,grant_gen bigint,token_hash bytea,action text,
 dispatch_arg bigint,effect text,event_hash bytea,receipt_ref text,attestation_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
BEGIN
 IF expected_destination IS NULL OR
   bitdx_v2_authority.require_ordinary_bi2x_held_publication_grant_v1(rel,ep,book,grant_gen,token_hash,session_user)
      IS DISTINCT FROM expected_destination THEN
  RAISE EXCEPTION 'exact scoped publication destination required' USING ERRCODE='P8701';
 END IF;
 CASE action
 WHEN 'read' THEN
  IF dispatch_arg IS NOT NULL OR effect IS NOT NULL OR event_hash IS NOT NULL OR receipt_ref IS NOT NULL OR attestation_hash IS NOT NULL THEN
   RAISE EXCEPTION 'acknowledgment fields not permitted on publication read' USING ERRCODE='P8703'; END IF;
  RETURN bitdx_v2_authority.read_ordinary_bi2x_held_publication_v1(rel,ep,book,grant_gen,token_hash);
 WHEN 'ack' THEN
  RETURN bitdx_v2_authority.ack_ordinary_bi2x_held_publication_v1(rel,ep,book,grant_gen,token_hash,dispatch_arg,effect,event_hash,receipt_ref,attestation_hash);
 ELSE
  RAISE EXCEPTION 'unsupported publication operation' USING ERRCODE='P8703';
 END CASE;
END $dispatch$;
-- Separately authenticated receipt-import service binds the independently
-- pinned Ed25519 signer and verifies the exact canonical bytes before calling.
-- PG is the immutable witness store and derives hashes from exact bytes; it
-- is not a second Ed25519 verifier. Keep this role exclusive to that service.
CREATE FUNCTION bitdx_v2_authority.import_ordinary_bi2x_held_publication_v1(
 rel text,ep bigint,book text,key_hash bytea,evidence bytea,sig bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $import$
DECLARE g bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1%ROWTYPE;
 q bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1%ROWTYPE;
 a bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1%ROWTYPE;
 j jsonb; no bigint; at_cursor bigint; event_hash text; ref text; d bytea; domain bytea;
BEGIN
 g:=bitdx_v2_authority.require_bi2x_held_publication_scope_v1(rel,ep,book);
 IF session_user<>g.importer_role OR key_hash IS DISTINCT FROM g.verifier_key_digest
 THEN RAISE EXCEPTION 'verified independent BI2X evidence importer required' USING ERRCODE='P8701'; END IF;
 IF evidence IS NULL OR octet_length(evidence) NOT BETWEEN 50 AND 16384 OR sig IS NULL OR octet_length(sig)<>64
 THEN RAISE EXCEPTION 'invalid BI2X evidence size' USING ERRCODE='P8703'; END IF;
 j:=convert_from(evidence,'UTF8')::jsonb;
 IF jsonb_typeof(j)<>'object' OR coalesce(j->>'DispatchNo','') !~ '^[1-9][0-9]{0,17}$'
 OR coalesce(j->'Location'->>'Offset','') !~ '^(0|[1-9][0-9]{0,17})$'
 THEN RAISE EXCEPTION 'invalid BI2X evidence terms' USING ERRCODE='P8703'; END IF;
 no:=(j->>'DispatchNo')::bigint;
 SELECT c.acknowledged INTO at_cursor FROM bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1 c
  WHERE (c.release_ref,c.release_epoch,c.symbol)=(rel,ep,book) FOR SHARE;
 IF NOT FOUND OR no>at_cursor+1
 THEN RAISE EXCEPTION 'BI2X publication receipt is not next in stream' USING ERRCODE='P8701'; END IF;
 SELECT * INTO q FROM bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1 e
  WHERE (e.release_ref,e.release_epoch,e.symbol,e.dispatch_no)=(rel,ep,book,no);
 IF NOT FOUND THEN RAISE EXCEPTION 'no exact BI2X publication intake' USING ERRCODE='P8701'; END IF;
 event_hash:=encode(q.event_digest,'hex');
 IF j IS DISTINCT FROM jsonb_build_object('Version',1,
  'Stream',jsonb_build_object('Symbol',book,'ReleaseRef',rel,'ReleaseEpoch',ep),
  'Destination',g.destination,'EffectID',q.effect_id,'EventDigest',event_hash,'DispatchNo',no,
  'Location',jsonb_build_object('ClusterID',g.cluster_id,'Topic',g.topic,'Partition',0,'Offset',(j->'Location'->>'Offset')::bigint),
  'Verifier',g.verifier_ref)
 THEN RAISE EXCEPTION 'signed BI2X evidence does not match immutable journal and recipient' USING ERRCODE='P8701'; END IF;
 domain:=convert_to('BITDX_FUTURES_V2_KAFKA_DESTINATION_RECEIPT_V1'||chr(10),'UTF8')||evidence;
 ref:='kafka-receipt-'||encode(sha256(domain),'hex');
 d:=sha256(domain||sig);
 INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1
 VALUES(rel,ep,book,no,g.destination,q.effect_id,q.event_digest,ref,g.verifier_ref,d,evidence,sig)
 ON CONFLICT(release_ref,release_epoch,symbol,dispatch_no) DO NOTHING;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1 r
  WHERE (r.release_ref,r.release_epoch,r.symbol,r.dispatch_no)=(rel,ep,book,no);
 IF (a.destination,a.effect_id,a.event_digest,a.external_receipt_ref,a.verifier_ref,a.attestation_digest,a.evidence_bytes,a.evidence_signature)
 IS DISTINCT FROM (g.destination,q.effect_id,q.event_digest,ref,g.verifier_ref,d,evidence,sig)
 THEN RAISE EXCEPTION 'different BI2X witness already persisted; reconcile' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_bi2x_held_publication_scope_v1(rel,ep,book);
 RETURN jsonb_build_object('destinationReceiptRef',ref,'attestationDigest',encode(d,'hex'));
END $import$;

CREATE FUNCTION bitdx_v2_authority.check_bi2x_held_publication_import_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE g bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1%ROWTYPE;
BEGIN
 g:=bitdx_v2_authority.require_bi2x_held_publication_scope_v1(NEW.release_ref,NEW.release_epoch,NEW.symbol);
 IF (g.importer_role,g.destination,g.verifier_ref) IS DISTINCT FROM (session_user,NEW.destination,NEW.verifier_ref)
 THEN RAISE EXCEPTION 'independent BI2X witness expired before commit' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER bi2x_publication_import_current_at_commit_v1
 AFTER INSERT ON bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_held_publication_import_v1();

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1,
 bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1,bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1,
 bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1,bitdx_v2_authority.ordinary_bi2x_held_publication_acks_v1,
 bitdx_v2_authority.ordinary_bi2x_held_publication_lineage_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_bi2x_held_publication_grant_v1(),
 bitdx_v2_authority.require_bi2x_held_publication_scope_v1(text,bigint,text),
 bitdx_v2_authority.require_ordinary_bi2x_held_publication_grant_v1(text,bigint,text,bigint,bytea,name),
 bitdx_v2_authority.stage_ordinary_bi2x_held_publication_v1(text,bigint,text,text,bytea),
 bitdx_v2_authority.read_ordinary_bi2x_held_publication_v1(text,bigint,text,bigint,bytea),
 bitdx_v2_authority.ack_ordinary_bi2x_held_publication_v1(text,bigint,text,bigint,bytea,bigint,text,bytea,text,bytea),
 bitdx_v2_authority.check_ordinary_bi2x_held_publication_ack_v1(),
 bitdx_v2_authority.check_bi2x_held_publication_import_v1(),
 bitdx_v2_authority.dispatch_ordinary_bi2x_held_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea),
 bitdx_v2_authority.import_ordinary_bi2x_held_publication_v1(text,bigint,text,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
