-- Explicit wallet-owner installation for fresh canonical ordinary stock close
-- scope. Install after the ordinary close publication and private publication
-- transport migrations, with the applicable writers stopped. No role/grant,
-- funding, delivery acknowledgement, existing event rewrite or backfill.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- This contract must start before the first ordinary paired close. Preserve
-- historical receipts; never reinterpret a previously committed receipt as
-- evidence of an atomic outbox write. BI2X has a separate held policy.
LOCK TABLE bitdx_v2_authority.ordinary_paired_close_receipts_v1,
 bitdx_v2_authority.ordinary_approved_close_audit_v1,
 bitdx_v2_authority.ordinary_publication_events_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $fresh$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE symbol<>'BI2X-BI2XUSD')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_approved_close_audit_v1 WHERE symbol<>'BI2X-BI2XUSD')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_publication_events_v1 WHERE symbol<>'BI2X-BI2XUSD' AND effect_id LIKE 'close-%')
 THEN RAISE EXCEPTION 'atomic ordinary close publication requires a fresh scope without historical closes' USING ERRCODE='P8701'; END IF;
END $fresh$;

-- The marker is made by the actual native receipt INSERT, not by a later
-- observer. Full transaction identity distinguishes original atomic intake.
CREATE TABLE bitdx_v2_authority.ordinary_close_publication_tx_v1(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_paired_close_receipts_v1(effect_id),
 tx_id xid8 NOT NULL,
 grant_epoch bigint NOT NULL CHECK(grant_epoch>0),
 destination text NOT NULL CHECK(destination ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$')
);
CREATE TRIGGER ordinary_close_publication_tx_immutable_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_close_publication_tx_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.capture_ordinary_close_publication_tx_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $capture$
DECLARE g bitdx_v2_authority.ordinary_publication_grants_v1%ROWTYPE;
BEGIN
 IF NEW.symbol='BI2X-BI2XUSD' THEN RETURN NEW; END IF;
 IF session_user<>'bitdx_futures_v2_close_executor' OR current_user<>'bitdx_futures_v2_wallet_authority'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR NEW.symbol NOT IN('ADA-BI2XUSD','AVAX-BI2XUSD','BTC-BI2XUSD','DOGE-BI2XUSD',
 'ETH-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','TAO-BI2XUSD','XRP-BI2XUSD')
 THEN RAISE EXCEPTION 'atomic ordinary close requires the approved stock executor' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(
  NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.generation,NEW.writer_id,NEW.token_digest);
 SELECT p.* INTO g FROM bitdx_v2_authority.ordinary_publication_grants_v1 p
 JOIN pg_catalog.pg_roles r ON r.rolname=p.publisher_role
 WHERE p.release_ref=NEW.release_ref AND p.release_epoch=NEW.release_epoch AND p.symbol=NEW.symbol
 AND p.publisher_role='bitdx_futures_v2_publication_caller' AND p.active AND p.expires_at>clock_timestamp()
 AND r.rolcanlogin AND NOT (r.rolsuper OR r.rolbypassrls OR r.rolreplication OR r.rolcreatedb OR r.rolcreaterole)
 AND pg_catalog.has_function_privilege(r.oid,
   pg_catalog.to_regprocedure('bitdx_v2_authority.dispatch_ordinary_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea)'),'EXECUTE')
 FOR SHARE OF p;
 IF NOT FOUND THEN RAISE EXCEPTION 'current approved ordinary close publication grant required' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_close_publication_tx_v1
 VALUES(NEW.effect_id,pg_current_xact_id(),g.grant_epoch,g.destination);
 RETURN NEW;
END $capture$;

CREATE TRIGGER ordinary_close_publication_capture_tx_v1 AFTER INSERT
 ON bitdx_v2_authority.ordinary_paired_close_receipts_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.capture_ordinary_close_publication_tx_v1();

-- The actual approved dispatch inserts its audit only after the native
-- three-party postings and terminal lot changes. Format the existing v1
-- event for the first time here, from the exact receipt/proof/audit join.
-- No request-provided JSON, previously committed receipt or replay can
-- reconstruct an event in this path.
CREATE FUNCTION bitdx_v2_authority.stage_atomic_ordinary_close_publication_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $stage$
DECLARE c bitdx_v2_authority.ordinary_paired_close_receipts_v1%ROWTYPE;
 m bitdx_v2_authority.ordinary_close_publication_tx_v1%ROWTYPE; n bigint;
BEGIN
 IF NEW.symbol='BI2X-BI2XUSD' THEN RETURN NEW; END IF;
 IF session_user<>'bitdx_futures_v2_close_executor' OR current_user<>'bitdx_futures_v2_wallet_authority'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'atomic ordinary close publication requires the approved executor' USING ERRCODE='P8701'; END IF;
 SELECT r.* INTO c FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 r WHERE r.effect_id=NEW.effect_id;
 IF NOT FOUND OR (c.release_ref,c.release_epoch,c.symbol,c.writer_id,c.generation,c.token_digest)
   IS DISTINCT FROM (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.writer_id,NEW.generation,NEW.token_digest)
 THEN RAISE EXCEPTION 'atomic ordinary close receipt scope mismatch' USING ERRCODE='P8701'; END IF;
 SELECT x.* INTO m FROM bitdx_v2_authority.ordinary_close_publication_tx_v1 x
 WHERE x.effect_id=NEW.effect_id AND x.tx_id=pg_current_xact_id();
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_publication_events_v1 WHERE effect_id=NEW.effect_id)
 THEN RAISE EXCEPTION 'original ordinary close transaction required before publication' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(
  c.release_ref,c.release_epoch,c.symbol,c.generation,c.writer_id,c.token_digest);
 n:=bitdx_v2_authority.stage_ordinary_publication_v1(
  c.release_ref,c.release_epoch,c.symbol,c.effect_id,c.command_digest);
 IF n IS NULL OR n<1 OR NOT EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_publication_events_v1 e
  JOIN bitdx_v2_authority.ordinary_publication_lineage_v2 l USING(effect_id)
  WHERE e.effect_id=c.effect_id AND e.release_ref=c.release_ref AND e.release_epoch=c.release_epoch
  AND e.symbol=c.symbol AND e.dispatch_no=n AND e.wallet_digest=c.command_digest
  AND l.audited_close_effect_id=c.effect_id AND l.opening_effect_id IS NULL
  AND e.event_digest=sha256(e.event_bytes)
  AND convert_from(e.event_bytes,'UTF8')::jsonb->>'destination'=m.destination)
 THEN RAISE EXCEPTION 'atomic ordinary close publication did not stage exact original event' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $stage$;

CREATE TRIGGER ordinary_close_publication_stage_atomic_v1 AFTER INSERT
 ON bitdx_v2_authority.ordinary_approved_close_audit_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.stage_atomic_ordinary_close_publication_v1();

-- The controlled normal executor leaves these checks deferred. Recheck the
-- exact writer, grant and publisher eligibility at the deferred end-of-
-- transaction check. This is not a guard on arbitrary transaction control.
-- Failure rolls back custody, audit, marker, event and cursor together.
CREATE FUNCTION bitdx_v2_authority.require_atomic_ordinary_close_publication_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 IF NEW.symbol='BI2X-BI2XUSD' THEN RETURN NULL; END IF;
 IF session_user<>'bitdx_futures_v2_close_executor'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'invalid atomic ordinary close commit' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(
  NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.generation,NEW.writer_id,NEW.token_digest);
 PERFORM 1 FROM bitdx_v2_authority.ordinary_close_publication_tx_v1 m
 JOIN bitdx_v2_authority.ordinary_publication_events_v1 e USING(effect_id)
 JOIN bitdx_v2_authority.ordinary_publication_lineage_v2 l USING(effect_id)
 JOIN bitdx_v2_authority.ordinary_publication_grants_v1 g USING(release_ref,release_epoch,symbol)
 JOIN bitdx_v2_authority.ordinary_publication_cursor_v1 cur USING(release_ref,release_epoch,symbol)
 JOIN pg_catalog.pg_roles r ON r.rolname=g.publisher_role
 WHERE m.effect_id=NEW.effect_id AND m.tx_id=pg_current_xact_id()
 AND e.release_ref=NEW.release_ref AND e.release_epoch=NEW.release_epoch AND e.symbol=NEW.symbol
 AND e.wallet_digest=NEW.command_digest AND e.event_digest=sha256(e.event_bytes)
 AND l.audited_close_effect_id=NEW.effect_id AND l.opening_effect_id IS NULL
 AND g.grant_epoch=m.grant_epoch AND g.destination=m.destination
 AND g.publisher_role='bitdx_futures_v2_publication_caller'
 AND r.rolcanlogin AND NOT (r.rolsuper OR r.rolbypassrls OR r.rolreplication OR r.rolcreatedb OR r.rolcreaterole)
 AND pg_catalog.has_function_privilege(r.oid,
   pg_catalog.to_regprocedure('bitdx_v2_authority.dispatch_ordinary_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea)'),'EXECUTE')
 AND g.active AND g.expires_at>clock_timestamp() AND cur.staged>=e.dispatch_no
 AND convert_from(e.event_bytes,'UTF8')::jsonb->>'destination'=m.destination
 FOR SHARE OF g;
 IF NOT FOUND THEN RAISE EXCEPTION 'atomic ordinary close publication missing or grant expired at COMMIT' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_close_publication_atomic_at_commit_v1 AFTER INSERT
 ON bitdx_v2_authority.ordinary_paired_close_receipts_v1 DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_atomic_ordinary_close_publication_commit_v1();

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_close_publication_tx_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.capture_ordinary_close_publication_tx_v1(),
 bitdx_v2_authority.stage_atomic_ordinary_close_publication_v1(),
 bitdx_v2_authority.require_atomic_ordinary_close_publication_commit_v1() FROM PUBLIC;
COMMIT;
