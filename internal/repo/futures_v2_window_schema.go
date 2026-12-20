//go:build bitdx_isolated_lab

package repo

const futuresV2WindowDDL = `
CREATE TABLE IF NOT EXISTS futures_v2_window_scopes (
 symbol text PRIMARY KEY
);
CREATE TABLE IF NOT EXISTS futures_v2_window_caps (
 symbol text NOT NULL,
 version bigint NOT NULL CHECK (version>=2),
 cap_raw bigint NOT NULL CHECK (cap_raw BETWEEN 0 AND 100000000),
 actor text NOT NULL CHECK (actor<>''),
 changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(symbol,version)
);
CREATE TABLE IF NOT EXISTS futures_v2_windows (
 window_id text PRIMARY KEY,
 symbol text NOT NULL REFERENCES futures_v2_window_scopes(symbol),
 first_seq bigint NOT NULL CHECK(first_seq>0),
 through_seq bigint NOT NULL CHECK(through_seq>=first_seq),
 cap_version bigint NOT NULL CHECK(cap_version>=1),
 cap_raw bigint NOT NULL CHECK(cap_raw BETWEEN 0 AND 100000000),
 state text NOT NULL CHECK(state IN ('OPEN','SEALED','APPLIED')),
 version bigint NOT NULL CHECK(version>0),
 manifest_hash bytea,
 CHECK ((state='OPEN' AND manifest_hash IS NULL) OR (state<>'OPEN' AND octet_length(manifest_hash)=32)),
 UNIQUE (symbol,first_seq)
);
CREATE INDEX IF NOT EXISTS futures_v2_windows_symbol_state ON futures_v2_windows(symbol,state);
CREATE TABLE IF NOT EXISTS futures_v2_window_losses (
 window_id text NOT NULL REFERENCES futures_v2_windows(window_id),
 incident_id text PRIMARY KEY REFERENCES futures_v2_incidents(incident_id),
 evidence_id text UNIQUE NOT NULL REFERENCES futures_v2_evidence(evidence_id),
 event_seq bigint NOT NULL CHECK(event_seq>0)
);
CREATE INDEX IF NOT EXISTS futures_v2_window_losses_window ON futures_v2_window_losses(window_id,incident_id);
CREATE TABLE IF NOT EXISTS futures_v2_window_gap_scopes (
 symbol text PRIMARY KEY REFERENCES futures_v2_window_scopes(symbol)
);
CREATE TABLE IF NOT EXISTS futures_v2_window_gap_origins (
 evidence_id text PRIMARY KEY REFERENCES futures_v2_evidence(evidence_id),
 effect_id text UNIQUE NOT NULL REFERENCES futures_v2_receipts(effect_id),
 execution_id text UNIQUE NOT NULL REFERENCES futures_v2_executions(proof_id)
);
CREATE TABLE IF NOT EXISTS futures_v2_window_gap_rejections (
 evidence_id text PRIMARY KEY REFERENCES futures_v2_evidence(evidence_id),
 effect_id text UNIQUE NOT NULL,
 symbol text NOT NULL REFERENCES futures_v2_window_gap_scopes(symbol),
 request_hash bytea NOT NULL CHECK(octet_length(request_hash)=32)
);
CREATE TABLE IF NOT EXISTS futures_v2_window_gap_abandoned (
 evidence_id text PRIMARY KEY REFERENCES futures_v2_window_gap_rejections(evidence_id)
);
CREATE TABLE IF NOT EXISTS futures_v2_window_funds (
 window_id text NOT NULL REFERENCES futures_v2_windows(window_id),
 source_id text PRIMARY KEY REFERENCES futures_v2_evidence(evidence_id),
 user_id text NOT NULL REFERENCES users(id),
 kind text NOT NULL CHECK(kind IN ('profit','treasury')),
 event_seq bigint NOT NULL CHECK(event_seq>0),
 post_seal boolean NOT NULL DEFAULT false CHECK (NOT post_seal OR kind='treasury'),
 funded_raw bigint NOT NULL CHECK(funded_raw>0),
 remaining_raw bigint NOT NULL CHECK(remaining_raw IN (0,funded_raw))
);
CREATE INDEX IF NOT EXISTS futures_v2_window_funds_owner ON futures_v2_window_funds(user_id);
CREATE INDEX IF NOT EXISTS futures_v2_window_funds_window ON futures_v2_window_funds(window_id,source_id);
CREATE UNIQUE INDEX IF NOT EXISTS futures_v2_evidence_funding_origin_all
 ON futures_v2_evidence ((payload->>'sourceRef')) WHERE kind IN ('funding','window-funding');
CREATE OR REPLACE FUNCTION f2_window_progress() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'window deletion disallowed' USING ERRCODE='23514'; END IF;
 IF TG_OP='INSERT' THEN
  PERFORM pg_advisory_xact_lock(4518702111102);
  IF NEW.state<>'OPEN' OR NEW.version<>1 OR NEW.manifest_hash IS NOT NULL OR EXISTS(
     SELECT 1 FROM futures_v2_windows WHERE symbol=NEW.symbol AND first_seq<=NEW.through_seq AND through_seq>=NEW.first_seq
  ) THEN RAISE EXCEPTION 'window create disallowed' USING ERRCODE='23514'; END IF;
  RETURN NEW;
 END IF;
 IF ROW(NEW.window_id,NEW.symbol,NEW.first_seq,NEW.through_seq,NEW.cap_version,NEW.cap_raw)
    IS DISTINCT FROM ROW(OLD.window_id,OLD.symbol,OLD.first_seq,OLD.through_seq,OLD.cap_version,OLD.cap_raw)
    OR NEW.version<>OLD.version+1 OR NOT(
       (OLD.state='OPEN' AND NEW.state='SEALED' AND NEW.manifest_hash IS NOT NULL)
       OR (OLD.state='SEALED' AND NEW.state='APPLIED' AND NEW.manifest_hash=OLD.manifest_hash)
    )
 THEN RAISE EXCEPTION 'window transition disallowed' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $f$;
CREATE OR REPLACE FUNCTION f2_window_member_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
DECLARE win futures_v2_windows%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'window member deletion disallowed' USING ERRCODE='23514'; END IF;
 SELECT * INTO win FROM futures_v2_windows WHERE window_id=NEW.window_id FOR UPDATE;
 IF TG_OP='INSERT' THEN
  IF NOT FOUND THEN RAISE EXCEPTION 'window not found' USING ERRCODE='23514'; END IF;
  IF TG_TABLE_NAME='futures_v2_window_funds' THEN
   IF NEW.post_seal THEN
    IF win.state<>'SEALED' OR NEW.kind<>'treasury' OR NEW.event_seq<=win.through_seq OR NEW.remaining_raw<>NEW.funded_raw THEN
     RAISE EXCEPTION 'invalid treasury top-up' USING ERRCODE='23514'; END IF;
   ELSIF win.state<>'OPEN' OR NEW.event_seq NOT BETWEEN win.first_seq AND win.through_seq OR NEW.remaining_raw<>NEW.funded_raw THEN
    RAISE EXCEPTION 'window fund outside open manifest' USING ERRCODE='23514'; END IF;
  ELSIF win.state<>'OPEN' OR NEW.event_seq NOT BETWEEN win.first_seq AND win.through_seq THEN
   RAISE EXCEPTION 'window loss outside open manifest' USING ERRCODE='23514';
  END IF;
 ELSIF TG_TABLE_NAME='futures_v2_window_funds' THEN
  IF win.state<>'SEALED' OR NEW.remaining_raw<>0 OR OLD.remaining_raw<>OLD.funded_raw
    OR ROW(NEW.window_id,NEW.source_id,NEW.user_id,NEW.kind,NEW.event_seq,NEW.funded_raw,NEW.post_seal)
       IS DISTINCT FROM ROW(OLD.window_id,OLD.source_id,OLD.user_id,OLD.kind,OLD.event_seq,OLD.funded_raw,OLD.post_seal)
  THEN RAISE EXCEPTION 'funding reallocation disallowed' USING ERRCODE='23514'; END IF;
 ELSE RAISE EXCEPTION 'sealed loss membership is immutable' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $f$;
DO $triggers$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['futures_v2_window_scopes','futures_v2_window_caps','futures_v2_window_gap_scopes','futures_v2_window_gap_origins','futures_v2_window_gap_rejections','futures_v2_window_gap_abandoned'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid=to_regclass('public.'||t) AND tgname='f2_window_immutable') THEN
   EXECUTE format('CREATE TRIGGER f2_window_immutable BEFORE UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.futures_v2_prevent_rewrite()',t);
  END IF;
 END LOOP;
 FOREACH t IN ARRAY ARRAY['futures_v2_window_losses','futures_v2_window_funds'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid=to_regclass('public.'||t) AND tgname='f2_window_member_guard') THEN
   EXECUTE format('CREATE TRIGGER f2_window_member_guard BEFORE INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.f2_window_member_guard()',t);
  END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='futures_v2_windows'::regclass AND tgname='f2_window_create') THEN
  CREATE TRIGGER f2_window_create BEFORE INSERT ON futures_v2_windows FOR EACH ROW EXECUTE FUNCTION f2_window_progress();
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='futures_v2_windows'::regclass AND tgname='f2_window_progress') THEN
  CREATE TRIGGER f2_window_progress BEFORE UPDATE OR DELETE ON futures_v2_windows FOR EACH ROW EXECUTE FUNCTION f2_window_progress();
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='futures_v2_window_funds'::regclass AND tgname='f2_window_custody') THEN
  CREATE CONSTRAINT TRIGGER f2_window_custody AFTER INSERT OR UPDATE OR DELETE ON futures_v2_window_funds
   DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION futures_v2_check_custody_trigger();
 END IF;
END $triggers$;
`
