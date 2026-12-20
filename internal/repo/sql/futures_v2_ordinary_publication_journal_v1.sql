-- Optional owner-installed reconciliation for exact committed ordinary openings.
-- No application mounts it, no roles/grants, no triggers on custody tables.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_publication_grants_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 destination text NOT NULL CHECK(destination ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 publisher_role name NOT NULL, grant_epoch bigint NOT NULL CHECK(grant_epoch>0),
 grant_digest bytea NOT NULL CHECK(octet_length(grant_digest)=32),
 approval_ref text NOT NULL CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 expires_at timestamptz NOT NULL, active boolean NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_publication_cursor_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 staged bigint NOT NULL DEFAULT 0, acknowledged bigint NOT NULL DEFAULT 0,
 CHECK(acknowledged>=0 AND staged>=acknowledged),
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.ordinary_publication_grants_v1
);
CREATE TABLE bitdx_v2_authority.ordinary_publication_events_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 dispatch_no bigint NOT NULL CHECK(dispatch_no>0),
 effect_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_opening_fill_receipts_v1(effect_id),
 wallet_digest bytea NOT NULL CHECK(octet_length(wallet_digest)=32),
 event_bytes bytea NOT NULL CHECK(octet_length(event_bytes) BETWEEN 1 AND 16384),
 event_digest bytea NOT NULL CHECK(event_digest=sha256(event_bytes)),
 PRIMARY KEY(release_ref,release_epoch,symbol,dispatch_no),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.ordinary_publication_cursor_v1
);
-- An independent operations-controlled evidence importer must authenticate
-- receipt bytes against its approved destination. Not writable by publisher.
-- No automatic trust in an offset, a matcher reply, or an arbitrary string.
CREATE TABLE bitdx_v2_authority.ordinary_publication_attestations_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 dispatch_no bigint NOT NULL, destination text NOT NULL,
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_publication_events_v1(effect_id),
 event_digest bytea NOT NULL CHECK(octet_length(event_digest)=32),
 external_receipt_ref text NOT NULL CHECK(external_receipt_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$'),
 verifier_ref text NOT NULL CHECK(verifier_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 attestation_digest bytea NOT NULL CHECK(octet_length(attestation_digest)=32),
 PRIMARY KEY(release_ref,release_epoch,symbol,dispatch_no),
 UNIQUE(destination,external_receipt_ref),
 FOREIGN KEY(release_ref,release_epoch,symbol,dispatch_no)
 REFERENCES bitdx_v2_authority.ordinary_publication_events_v1
);
CREATE TABLE bitdx_v2_authority.ordinary_publication_acks_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 dispatch_no bigint NOT NULL,
 publisher_role name NOT NULL, grant_epoch bigint NOT NULL, grant_digest bytea NOT NULL,
 attestation_digest bytea NOT NULL CHECK(octet_length(attestation_digest)=32),
 PRIMARY KEY(release_ref,release_epoch,symbol,dispatch_no),
 FOREIGN KEY(release_ref,release_epoch,symbol,dispatch_no)
 REFERENCES bitdx_v2_authority.ordinary_publication_attestations_v1
);
CREATE TRIGGER ordinary_publication_event_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_publication_events_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_publication_attestation_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_publication_attestations_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_publication_ack_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_publication_acks_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_publication_grant_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $grant_guard$
BEGIN
 IF TG_OP='DELETE' OR (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.destination)
      IS DISTINCT FROM (OLD.release_ref,OLD.release_epoch,OLD.symbol,OLD.destination)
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
CREATE TRIGGER ordinary_publication_grant_transition_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_publication_grants_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_publication_grant_v1();

CREATE FUNCTION bitdx_v2_authority.require_ordinary_publication_grant_v1(
 rel text,ep bigint,book text,grant_gen bigint,token_hash bytea,actor name)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $required$
DECLARE dest text;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
    OR rel IS NULL OR ep IS NULL OR book IS NULL OR grant_gen IS NULL OR grant_gen<1 OR token_hash IS NULL OR octet_length(token_hash)<>32
    OR actor IS NULL THEN RAISE EXCEPTION 'invalid publication identity' USING ERRCODE='P8703'; END IF;
 SELECT g.destination INTO dest FROM bitdx_v2_authority.ordinary_publication_grants_v1 g
 JOIN bitdx_v2_authority.ordinary_hold_leases_v1 w USING(release_ref,release_epoch,symbol)
 WHERE g.release_ref=rel AND g.release_epoch=ep AND g.symbol=book AND g.grant_epoch=grant_gen
   AND g.grant_digest=token_hash AND g.publisher_role=actor AND g.active AND g.expires_at>clock_timestamp()
   AND w.active AND w.approved_until>clock_timestamp() AND w.lease_expires_at>clock_timestamp()
 FOR SHARE OF g,w;
 IF NOT FOUND THEN RAISE EXCEPTION 'publication grant not current' USING ERRCODE='P8701'; END IF;
 RETURN dest;
END $required$;

-- Owner explicitly reconciles the actual receipt into this destination's
-- journal. Sequence is accepted intake order, not execution time or broker
-- offset. Existing receipts are neither auto-enqueued nor declared delivered.
CREATE FUNCTION bitdx_v2_authority.stage_ordinary_publication_v1(
 rel text,ep bigint,book text,effect text,wallet_command_hash bytea)
RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $stage$
DECLARE o bitdx_v2_authority.ordinary_opening_fill_receipts_v1%ROWTYPE; existing bitdx_v2_authority.ordinary_publication_events_v1%ROWTYPE;
 no bigint; dest text; wire bytea;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
    OR rel IS NULL OR ep IS NULL OR book IS NULL OR effect IS NULL OR wallet_command_hash IS NULL
    OR octet_length(wallet_command_hash)<>32 THEN RAISE EXCEPTION 'invalid publication intake' USING ERRCODE='P8703'; END IF;
 SELECT * INTO o FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r
 WHERE r.release_ref=rel AND r.release_epoch=ep AND r.symbol=book AND r.effect_id=effect AND r.command_digest=wallet_command_hash
   AND r.receipt->>'effectId'=effect AND r.receipt->>'status'='applied'
   AND EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_opening_preparations_v1 p WHERE p.effect_id=r.effect_id);
 IF NOT FOUND THEN RAISE EXCEPTION 'exact owned opening wallet receipt required' USING ERRCODE='P8701'; END IF;
 SELECT g.destination INTO dest FROM bitdx_v2_authority.ordinary_publication_grants_v1 g
 JOIN bitdx_v2_authority.ordinary_hold_leases_v1 w USING(release_ref,release_epoch,symbol)
 WHERE g.release_ref=rel AND g.release_epoch=ep AND g.symbol=book AND g.active AND g.expires_at>clock_timestamp()
   AND w.active AND w.approved_until>clock_timestamp() AND w.lease_expires_at>clock_timestamp() FOR SHARE OF g,w;
 IF NOT FOUND THEN RAISE EXCEPTION 'no approved publication destination' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_publication_cursor_v1(release_ref,release_epoch,symbol) VALUES(rel,ep,book)
 ON CONFLICT DO NOTHING;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_publication_cursor_v1 c
 WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book FOR UPDATE;
 SELECT * INTO existing FROM bitdx_v2_authority.ordinary_publication_events_v1 q WHERE q.effect_id=effect;
 IF FOUND THEN
  IF (existing.release_ref,existing.release_epoch,existing.symbol,existing.wallet_digest) IS DISTINCT FROM (rel,ep,book,wallet_command_hash) THEN
   RAISE EXCEPTION 'changed publication intake' USING ERRCODE='P8701'; END IF;
  RETURN existing.dispatch_no;
 END IF;
 UPDATE bitdx_v2_authority.ordinary_publication_cursor_v1 c SET staged=c.staged+1
 WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book RETURNING c.staged INTO no;
 -- Internal evidence envelope only, not a Kafka or public trade payload.
 wire:=convert_to(jsonb_build_object('version',1,'kind','owned-opening-receipt',
  'releaseRef',o.release_ref,'releaseEpoch',o.release_epoch,'symbol',o.symbol,'destination',dest,
  'effectId',o.effect_id,'evidenceId',o.evidence_id,'tradeId',o.trade_id,
  'candidateDigest',encode(o.candidate_digest,'hex'),'walletCommandDigest',encode(o.command_digest,'hex'),
  'executedAt',o.executed_at_rfc3339,'walletWriter',o.writer_id,'walletWriterEpoch',o.generation)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.ordinary_publication_events_v1
 VALUES(rel,ep,book,no,effect,o.command_digest,wire,sha256(wire));
 RETURN no;
END $stage$;

CREATE FUNCTION bitdx_v2_authority.read_ordinary_publication_v1(
 rel text,ep bigint,book text,grant_gen bigint,token_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE dest text; at_cursor bigint; pending bigint; q bitdx_v2_authority.ordinary_publication_events_v1%ROWTYPE;
BEGIN
 dest:=bitdx_v2_authority.require_ordinary_publication_grant_v1(rel,ep,book,grant_gen,token_hash,session_user);
 SELECT c.acknowledged,c.staged INTO at_cursor,pending FROM bitdx_v2_authority.ordinary_publication_cursor_v1 c
  WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book FOR SHARE;
 IF NOT FOUND THEN at_cursor:=0; pending:=0; END IF;
 IF pending=at_cursor THEN RETURN jsonb_build_object('cursor',at_cursor,'destination',dest); END IF;
 SELECT * INTO STRICT q FROM bitdx_v2_authority.ordinary_publication_events_v1 e
  WHERE e.release_ref=rel AND e.release_epoch=ep AND e.symbol=book AND e.dispatch_no=at_cursor+1;
 RETURN jsonb_build_object('cursor',at_cursor,'destination',dest,'dispatchNo',q.dispatch_no,'effectId',q.effect_id,
   'eventHex',encode(q.event_bytes,'hex'),'eventDigest',encode(q.event_digest,'hex'));
END $read$;

CREATE FUNCTION bitdx_v2_authority.ack_ordinary_publication_v1(
 rel text,ep bigint,book text,grant_gen bigint,token_hash bytea,dispatch_arg bigint,
 effect text,event_hash bytea,receipt_ref text,attestation_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $ack$
DECLARE dest text; at_cursor bigint; persisted bitdx_v2_authority.ordinary_publication_acks_v1%ROWTYPE; replayed boolean;
BEGIN
 dest:=bitdx_v2_authority.require_ordinary_publication_grant_v1(rel,ep,book,grant_gen,token_hash,session_user);
 IF dispatch_arg IS NULL OR dispatch_arg<1 OR effect IS NULL OR event_hash IS NULL OR octet_length(event_hash)<>32
    OR receipt_ref IS NULL OR attestation_hash IS NULL OR octet_length(attestation_hash)<>32 THEN
  RAISE EXCEPTION 'invalid publication acknowledgement' USING ERRCODE='P8703'; END IF;
 SELECT c.acknowledged INTO at_cursor FROM bitdx_v2_authority.ordinary_publication_cursor_v1 c
  WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book FOR UPDATE;
 IF NOT FOUND OR dispatch_arg>at_cursor+1 OR NOT EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_publication_events_v1 q
  JOIN bitdx_v2_authority.ordinary_publication_attestations_v1 a USING(release_ref,release_epoch,symbol,dispatch_no)
  WHERE q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book AND q.dispatch_no=dispatch_arg
    AND q.effect_id=effect AND a.effect_id=effect AND q.event_digest=event_hash AND a.event_digest=event_hash
    AND a.destination=dest AND a.external_receipt_ref=receipt_ref AND a.attestation_digest=attestation_hash
  ) THEN RAISE EXCEPTION 'exact independent delivery attestation required' USING ERRCODE='P8701'; END IF;
 IF dispatch_arg<=at_cursor THEN
  SELECT * INTO STRICT persisted FROM bitdx_v2_authority.ordinary_publication_acks_v1 s
   WHERE s.release_ref=rel AND s.release_epoch=ep AND s.symbol=book AND s.dispatch_no=dispatch_arg
     AND s.attestation_digest=attestation_hash;
  replayed:=true;
 ELSE
  INSERT INTO bitdx_v2_authority.ordinary_publication_acks_v1
  VALUES(rel,ep,book,dispatch_arg,session_user,grant_gen,token_hash,attestation_hash) RETURNING * INTO persisted;
  UPDATE bitdx_v2_authority.ordinary_publication_cursor_v1 c SET acknowledged=dispatch_arg
    WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book;
  replayed:=false;
 END IF;
 RETURN jsonb_build_object('dispatchNo',persisted.dispatch_no,'status','attestation-recorded','effectId',effect,
  'eventDigest',encode(event_hash,'hex'),'destinationReceiptRef',receipt_ref,
  'grantEpoch',persisted.grant_epoch,'replayed',replayed);
END $ack$;

CREATE FUNCTION bitdx_v2_authority.check_ordinary_publication_ack_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 PERFORM bitdx_v2_authority.require_ordinary_publication_grant_v1(NEW.release_ref,NEW.release_epoch,NEW.symbol,
  NEW.grant_epoch,NEW.grant_digest,NEW.publisher_role);
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_publication_ack_current_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_publication_acks_v1
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_publication_ack_v1();

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_publication_grants_v1,bitdx_v2_authority.ordinary_publication_cursor_v1,
 bitdx_v2_authority.ordinary_publication_events_v1,bitdx_v2_authority.ordinary_publication_attestations_v1,
 bitdx_v2_authority.ordinary_publication_acks_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_publication_grant_v1(),
 bitdx_v2_authority.require_ordinary_publication_grant_v1(text,bigint,text,bigint,bytea,name),
 bitdx_v2_authority.stage_ordinary_publication_v1(text,bigint,text,text,bytea),
 bitdx_v2_authority.read_ordinary_publication_v1(text,bigint,text,bigint,bytea),
 bitdx_v2_authority.ack_ordinary_publication_v1(text,bigint,text,bigint,bytea,bigint,text,bytea,text,bytea),
 bitdx_v2_authority.check_ordinary_publication_ack_v1() FROM PUBLIC;
COMMIT;
