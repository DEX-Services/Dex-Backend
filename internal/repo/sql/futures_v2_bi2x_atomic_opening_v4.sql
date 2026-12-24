-- Independently reviewed optional fresh BI2X singleton native opening source.
-- Based on exact stock SQL SHA256 abd46b81e5d81bb48c0e100df2f9b81644850b47c94b5b4999464f0e1c374ecb.
-- Actual common funding, identity and mutual-exclusion gates included.
-- Source only, not authorization to install/run; separate protected roles and real
-- reader/mark/checkpoint and custody authorities remain mandatory.
-- Never create account, fund, grant role, seed authority or import legacy cash.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- Exact existing latest held guard and identity installation prerequisites.
-- Do not overwrite a different deployed procedure or older incomplete lane.
DO $old_guard_pin$
BEGIN
 IF (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.require_ordinary_hold_lease_v1(text,bigint,text,bigint,text,bytea)')) IS DISTINCT FROM '29ef1d21742cd6903deb33b78fc253d83263c2f2cf691f2a9325a64b9bd88e16'
 OR (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.claim_ordinary_v2_identity_v3(text,text,bigint,text,text,text,bytea,text,bigint,bytea)')) IS DISTINCT FROM 'c6109ab2529bafc881aaaffcfcbe4a15de3362d68f85800e69ed594629c6dfa3'
 OR (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.assert_ordinary_v2_identity_v3(text,text,bigint,text,text,text)')) IS DISTINCT FROM '660fd9ff5c57df8d2fd6b605313decf18fd0fa44fbcbd2535c0fb697b66377d7'
 OR (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.require_ordinary_bi2x_held_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,boolean)')) IS DISTINCT FROM '56a0c70b4b3fbc6357206f56d30d0f7908480f8598d1ac764d3844c35c8bc4fb'
 THEN RAISE EXCEPTION 'exact latest legacy BI2X held and identity guard prerequisite required' USING ERRCODE='P8701'; END IF;
END $old_guard_pin$;

-- Common fresh dedication gate. No legacy migration or implied funding.
-- This must be installed with BI2X native tables in one controlled fresh/
-- quiescent installation before any stock/BI2X separate custody enrollment.
LOCK TABLE bitdx_v2_authority.atomic_v3_custody,bitdx_v2_authority.atomic_v3_clearing,
 bitdx_v2_authority.atomic_v3_scope,bitdx_v2_authority.atomic_v3_orders,bitdx_v2_authority.atomic_v3_lots,
 bitdx_v2_authority.atomic_v3_receipts,bitdx_v2_authority.atomic_v3_exit_receipts,bitdx_v2_authority.atomic_v3_effect_identity,
 bitdx_v2_authority.atomic_v3_outbox,bitdx_v2_authority.atomic_v3_witness,bitdx_v2_authority.atomic_v3_exit_outbox,bitdx_v2_authority.atomic_v3_exit_witness,
 bitdx_v2_authority.ordinary_hold_leases_v1,bitdx_v2_authority.ordinary_owned_place_admissions_v1 IN ACCESS EXCLUSIVE MODE;
DO $fresh_bi2x$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_custody) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_clearing)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope WHERE active) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_outbox) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_witness)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_outbox) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_witness)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol='BI2X-BI2XUSD' AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'fresh independent custody and quiescent BI2X installation required' USING ERRCODE='P8701'; END IF;
END $fresh_bi2x$;

-- One original independently verified custody source cannot fund two lanes,
-- even with different textual refs. Owner-only immutable pre-enrollment
-- exact claimed funding, no new transfer or default amount here.
CREATE TABLE bitdx_v2_authority.dedicated_funding_claim_v1(
 funding_ref text PRIMARY KEY CHECK(funding_ref<>''),
 custody_ref text NOT NULL UNIQUE CHECK(custody_ref<>''),
 funding_digest bytea NOT NULL UNIQUE CHECK(octet_length(funding_digest)=32),
 custody_source_digest bytea NOT NULL UNIQUE CHECK(octet_length(custody_source_digest)=32),
 lane text NOT NULL CHECK(lane IN('STOCK_NINE','STOCK_CLEARING','BI2X_ONLY','BI2X_CLEARING')),
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),owner_id text NOT NULL,
 asset text NOT NULL CHECK(asset='BI2XUSD'),funded_raw numeric(38,0) NOT NULL CHECK(funded_raw>0),
 independent_approval_ref text NOT NULL CHECK(independent_approval_ref<>''),approved_at timestamptz NOT NULL,
 enrollment_expires_at timestamptz NOT NULL CHECK(enrollment_expires_at>approved_at)
);
CREATE TRIGGER dedicated_funding_claim_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.dedicated_funding_claim_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.require_dedicated_funding_claim_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $funding$
DECLARE wanted_lane text; r bitdx_v2_authority.dedicated_funding_claim_v1%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'no removal of dedicated custody claim' USING ERRCODE='P8701'; END IF;
 wanted_lane:=CASE TG_TABLE_NAME WHEN 'atomic_v3_custody' THEN 'STOCK_NINE' WHEN 'atomic_v3_clearing' THEN 'STOCK_CLEARING'
 WHEN 'bi2x_atomic_v4_custody' THEN 'BI2X_ONLY' WHEN 'bi2x_atomic_v4_clearing' THEN 'BI2X_CLEARING' ELSE NULL END;
 SELECT * INTO r FROM bitdx_v2_authority.dedicated_funding_claim_v1 x WHERE
 (x.funding_ref,x.custody_ref,x.lane,x.release_ref,x.release_epoch,x.owner_id,x.asset)
 =(NEW.independent_funding_evidence_ref,NEW.custody_ref,wanted_lane,NEW.release_ref,NEW.release_epoch,NEW.owner_id,'BI2XUSD');
 IF NOT FOUND OR wanted_lane IS NULL THEN RAISE EXCEPTION 'exact independent dedicated funding source claim required' USING ERRCODE='P8701'; END IF;
 IF TG_OP='UPDATE' THEN
  IF (NEW.independent_funding_evidence_ref,NEW.custody_ref,NEW.release_ref,NEW.release_epoch,NEW.owner_id) IS DISTINCT FROM
   (OLD.independent_funding_evidence_ref,OLD.custody_ref,OLD.release_ref,OLD.release_epoch,OLD.owner_id)
  THEN RAISE EXCEPTION 'dedicated claim cannot be rebound' USING ERRCODE='P8701'; END IF;
 ELSE
  IF r.approved_at>clock_timestamp() OR r.enrollment_expires_at<=clock_timestamp()
  THEN RAISE EXCEPTION 'dedicated enrollment approval no longer current' USING ERRCODE='P8701'; END IF;
  IF wanted_lane IN('STOCK_NINE','BI2X_ONLY') THEN
   IF NEW.asset<>'BI2XUSD' OR NEW.total_raw<>r.funded_raw OR NEW.held_raw<>0 OR NEW.revision<>1
   THEN RAISE EXCEPTION 'dedicated initial trader funding must equal exact separate source' USING ERRCODE='P8702'; END IF;
  ELSE
   IF (NEW.funded_raw::numeric,NEW.principal_raw::numeric,NEW.surplus_raw,NEW.version)
    IS DISTINCT FROM (r.funded_raw,r.funded_raw,0::bigint,1::bigint)
   THEN RAISE EXCEPTION 'dedicated initial clearing funding must equal exact separate source' USING ERRCODE='P8702'; END IF;
  END IF;
 END IF;
 RETURN NEW;
END $funding$;
CREATE TRIGGER atomic_v3_global_funding BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_dedicated_funding_claim_v1();
CREATE TRIGGER atomic_v3_clear_global_funding BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_clearing FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_dedicated_funding_claim_v1();
REVOKE ALL ON TABLE bitdx_v2_authority.dedicated_funding_claim_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.require_dedicated_funding_claim_v1() FROM PUBLIC;

-- A singleton physical lock row is only mutual-exclusion metadata, not
-- authority, approval, custody, lease or activate command.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_lane_lock_v4(symbol text PRIMARY KEY CHECK(symbol='BI2X-BI2XUSD'),revision bigint NOT NULL CHECK(revision>0));
INSERT INTO bitdx_v2_authority.bi2x_atomic_lane_lock_v4 VALUES('BI2X-BI2XUSD',1);
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_lock_revision_v4()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lock_guard$
BEGIN
 IF TG_OP='DELETE' OR NEW.symbol IS DISTINCT FROM OLD.symbol OR NEW.revision::numeric<>OLD.revision::numeric+1
 THEN RAISE EXCEPTION 'nonmonotonic BI2X native lock revision' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $lock_guard$;
CREATE TRIGGER bi2x_atomic_lane_lock_revision_v4 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_lane_lock_v4
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_lock_revision_v4();
CREATE FUNCTION bitdx_v2_authority.lock_bi2x_atomic_lane_v4()
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lock$
BEGIN
 -- Actual row write serialization, not just a read lock: an old MVCC
 -- snapshot cannot proceed under SERIALIZABLE after a competing commit.
 UPDATE bitdx_v2_authority.bi2x_atomic_lane_lock_v4 SET revision=revision+1 WHERE symbol='BI2X-BI2XUSD' AND revision<9223372036854775807;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact BI2X native lane lock unavailable' USING ERRCODE='P8701'; END IF;
END $lock$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_bi2x_lock_revision_v4() FROM PUBLIC;
REVOKE ALL ON TABLE bitdx_v2_authority.bi2x_atomic_lane_lock_v4 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.lock_bi2x_atomic_lane_v4() FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.bi2x_mode_order_identity_v4(book text,rel text,account text,client_arg text)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $id$
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' OR rel IS NULL OR account IS NULL OR client_arg IS NULL
 OR rel !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$' OR account !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$' OR client_arg !~ '^[A-Za-z0-9._:-]{1,64}$'
 THEN RAISE EXCEPTION 'invalid singleton BI2X identity' USING ERRCODE='P8703'; END IF;
 RETURN 'v2-'||encode(sha256(convert_to('['||to_json(book)::text||','||to_json(rel)::text||','||to_json(account)::text||','||to_json(client_arg)::text||']','UTF8')),'hex');
END $id$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.bi2x_mode_order_identity_v4(text,text,text,text) FROM PUBLIC;

CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_scope(
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 writer_id text NOT NULL CHECK(writer_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 generation bigint NOT NULL CHECK(generation>0), token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 approved_until timestamptz NOT NULL,lease_expires_at timestamptz NOT NULL CHECK(lease_expires_at<=approved_until),
 independent_release_approval_ref text NOT NULL CHECK(independent_release_approval_ref<>''),
 active boolean NOT NULL,
 source_seq bigint NOT NULL CHECK(source_seq>0),book_seq bigint NOT NULL CHECK(book_seq>0),
 outbox_seq bigint NOT NULL CHECK(outbox_seq>=0),
 custody_lane text NOT NULL CHECK(custody_lane='BI2X_ONLY'),
 host_ref text NOT NULL CHECK(host_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 reader_policy_digest bytea NOT NULL CHECK(octet_length(reader_policy_digest)=32),
 reader_issuer_key_digest bytea NOT NULL CHECK(octet_length(reader_issuer_key_digest)=32),
 mark_signer_ref text NOT NULL CHECK(mark_signer_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 mark_key_digest bytea NOT NULL CHECK(octet_length(mark_key_digest)=32 AND mark_key_digest<>reader_issuer_key_digest),
 PRIMARY KEY(release_ref,release_epoch,symbol),UNIQUE(symbol),UNIQUE(release_ref,release_epoch,custody_lane)
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_checkpoint(
 checkpoint_ref text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),source_seq bigint NOT NULL CHECK(source_seq>0),
 book_seq bigint NOT NULL CHECK(book_seq>0),source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),
 book_digest bytea NOT NULL CHECK(octet_length(book_digest)=32),approved_until timestamptz NOT NULL,
 independent_signer_ref text NOT NULL CHECK(independent_signer_ref<>''),
 signed_manifest_bytes bytea NOT NULL CHECK(octet_length(signed_manifest_bytes) BETWEEN 1 AND 8192),
 signer_public_key_digest bytea NOT NULL CHECK(octet_length(signer_public_key_digest)=32),
 signature_bytes bytea NOT NULL CHECK(octet_length(signature_bytes)=64),
 signed_manifest_digest bytea NOT NULL CHECK(signed_manifest_digest=sha256(signed_manifest_bytes)),
 UNIQUE(release_ref,release_epoch,symbol,source_seq),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_policy(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),policy_ref text NOT NULL,
 policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),
 independent_policy_evidence_ref text NOT NULL CHECK(independent_policy_evidence_ref<>''),
 approved_until timestamptz NOT NULL,active boolean NOT NULL,
 max_leverage bigint NOT NULL CHECK(max_leverage BETWEEN 1 AND 50),
 maker_rate bigint NOT NULL CHECK(maker_rate=0),taker_rate bigint NOT NULL CHECK(taker_rate=0),
 reserve_rate bigint NOT NULL CHECK(reserve_rate BETWEEN 0 AND 100000000),
 maintenance_rate bigint NOT NULL CHECK(maintenance_rate BETWEEN 1 AND 99999999),
 allow_ioc boolean NOT NULL,allow_fok boolean NOT NULL,allow_post_only boolean NOT NULL,allow_market boolean NOT NULL,allow_resting_gtc boolean NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,symbol,policy_ref),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope
);
-- This account-wide dedicated custody does not consult public.user_balances.
-- Only independently authorized funding/enrollment can create rows. No
-- default funds, imported balances or release of existing obligations.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_custody(
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),owner_id text NOT NULL,
 asset text NOT NULL CHECK(asset='BI2XUSD'),custody_ref text NOT NULL UNIQUE,
 independent_funding_evidence_ref text NOT NULL UNIQUE CHECK(independent_funding_evidence_ref<>''),
 total_raw numeric(38,0) NOT NULL CHECK(total_raw>=0 AND total_raw<=9223372036854775807),
 held_raw numeric(38,0) NOT NULL CHECK(held_raw>=0 AND held_raw<=total_raw),
 revision bigint NOT NULL CHECK(revision>0),
 custody_lane text NOT NULL CHECK(custody_lane='BI2X_ONLY'),
 PRIMARY KEY(release_ref,release_epoch,owner_id),
 FOREIGN KEY(release_ref,release_epoch,custody_lane) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope(release_ref,release_epoch,custody_lane)
);
-- Both activation paths and native mutation share the singleton lock.
-- This supplements, never replaces, actual external quiescence and
-- independent role/lease provisioning. Existing stock lane unchanged.
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_lease_overlap_v4()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $overlap$
BEGIN
 IF NEW.symbol<>'BI2X-BI2XUSD' THEN RETURN NEW; END IF;
 PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
 IF NEW.active AND least(NEW.approved_until,NEW.lease_expires_at)>clock_timestamp() THEN
  IF TG_TABLE_NAME='ordinary_hold_leases_v1' THEN
   IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE x.symbol=NEW.symbol AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
   THEN RAISE EXCEPTION 'active separate BI2X scope forbids old activation' USING ERRCODE='P8701'; END IF;
  ELSIF TG_TABLE_NAME='bi2x_atomic_v4_scope' THEN
   IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=NEW.symbol AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
   THEN RAISE EXCEPTION 'active old BI2X writer forbids new activation' USING ERRCODE='P8701'; END IF;
  ELSE RAISE EXCEPTION 'unknown BI2X lease guard source' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN NEW;
END $overlap$;
CREATE TRIGGER ordinary_hold_bi2x_lease_overlap_v4 BEFORE INSERT OR UPDATE ON bitdx_v2_authority.ordinary_hold_leases_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_lease_overlap_v4();
CREATE TRIGGER bi2x_atomic_lease_overlap_v4 BEFORE INSERT OR UPDATE ON bitdx_v2_authority.bi2x_atomic_v4_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_lease_overlap_v4();
CREATE TRIGGER bi2x_atomic_global_funding_v4 BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_dedicated_funding_claim_v1();
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_bi2x_atomic_lease_overlap_v4() FROM PUBLIC;

CREATE TABLE bitdx_v2_authority.bi2x_mode_plan_intake_v4(
 plan_ref text PRIMARY KEY CHECK(plan_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 order_id text NOT NULL UNIQUE,release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),account_id text NOT NULL,client_order_id text NOT NULL,
 writer_id text NOT NULL CHECK(writer_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 generation bigint NOT NULL CHECK(generation>0),
 checkpoint_ref text NOT NULL CHECK(checkpoint_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 intent_digest bytea NOT NULL CHECK(octet_length(intent_digest)=32),
 approval_ref text NOT NULL CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 independently_verified_owner_evidence_ref text NOT NULL CHECK(independently_verified_owner_evidence_ref<>'' AND length(independently_verified_owner_evidence_ref)<=120),
 observed_unix bigint NOT NULL CHECK(observed_unix>0),expires_unix bigint NOT NULL CHECK(expires_unix>observed_unix),
 plan_bytes bytea NOT NULL CHECK(octet_length(plan_bytes) BETWEEN 1 AND 131072),
 plan_digest bytea NOT NULL UNIQUE CHECK(octet_length(plan_digest)=32 AND plan_digest=sha256(plan_bytes)),
 mark_digest bytea NOT NULL CHECK(octet_length(mark_digest)=32),
 CHECK(order_id=bitdx_v2_authority.bi2x_mode_order_identity_v4(symbol,release_ref,account_id,client_order_id)),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope
);
CREATE FUNCTION bitdx_v2_authority.check_bi2x_mode_plan_intake_v4() RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $intake$
DECLARE outer_doc jsonb:=convert_from(NEW.plan_bytes,'UTF8')::jsonb; d jsonb:=outer_doc->'plan'; i jsonb:=d->'intent';
BEGIN
 IF jsonb_typeof(outer_doc) IS DISTINCT FROM 'object' OR jsonb_typeof(d) IS DISTINCT FROM 'object' OR jsonb_typeof(i) IS DISTINCT FROM 'object'
 OR (outer_doc->>'version',outer_doc->>'custodyLane',outer_doc->>'markSha256') IS DISTINCT FROM ('1','BI2X_ONLY',encode(NEW.mark_digest,'hex'))
 OR (d->>'version',d->>'planRef',d->>'writerId',d->>'writerGeneration',d->>'checkpointRef',
     d->>'intentSha256',d->>'approvalRef',d->>'approvalSha256',d->>'observedUnix',d->>'expiresUnix')
 IS DISTINCT FROM ('4',NEW.plan_ref,NEW.writer_id,NEW.generation::text,NEW.checkpoint_ref,encode(NEW.intent_digest,'hex'),
 NEW.approval_ref,encode(NEW.approval_digest,'hex'),NEW.observed_unix::text,NEW.expires_unix::text)
 OR (i->>'version',i->>'orderId',i->>'releaseRef',i->>'releaseEpoch',i->>'symbol',i->>'ownerId',i->>'clientId')
 IS DISTINCT FROM ('4',NEW.order_id,NEW.release_ref,NEW.release_epoch::text,NEW.symbol,NEW.account_id,NEW.client_order_id)
 THEN RAISE EXCEPTION 'immutable BI2X marked intake mismatch' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $intake$;
CREATE TRIGGER bi2x_mode_plan_intake_shape_v4 BEFORE INSERT ON bitdx_v2_authority.bi2x_mode_plan_intake_v4 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_mode_plan_intake_v4();
CREATE TRIGGER bi2x_mode_plan_intake_immutable_v4 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_mode_plan_intake_v4 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- New and old authorized BI2X admissions share the SAME canonical order
-- identity in this new registry. Existing pre-install admission rows
-- remain unmodified and are explicitly checked, never reclassified.
CREATE TABLE bitdx_v2_authority.bi2x_mode_identity_v4(
 order_id text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),account_id text NOT NULL,client_order_id text NOT NULL,
 protocol_version integer NOT NULL CHECK(protocol_version IN(2,4)),
 source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),
 v2_admission_order_id text UNIQUE REFERENCES bitdx_v2_authority.ordinary_owned_place_admissions_v1(order_id) DEFERRABLE INITIALLY DEFERRED,
 v4_plan_ref text UNIQUE REFERENCES bitdx_v2_authority.bi2x_mode_plan_intake_v4(plan_ref),
 CHECK(order_id=bitdx_v2_authority.bi2x_mode_order_identity_v4(symbol,release_ref,account_id,client_order_id)),
 CHECK((protocol_version=2 AND v2_admission_order_id IS NOT NULL AND v2_admission_order_id=order_id AND v4_plan_ref IS NULL)
 OR (protocol_version=4 AND v2_admission_order_id IS NULL AND v4_plan_ref IS NOT NULL)),
 UNIQUE(release_ref,symbol,account_id,client_order_id)
);
CREATE TRIGGER bi2x_mode_identity_immutable_v4 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_mode_identity_v4
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.check_bi2x_mode_identity_lineage_v4()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lineage$
BEGIN
 IF NEW.protocol_version=2 THEN
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p WHERE p.order_id=NEW.order_id
    AND (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.command_digest,p.writer_id,p.generation)
    IS NOT DISTINCT FROM (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.account_id,NEW.client_order_id,NEW.source_digest,NEW.writer_id,NEW.generation))
  THEN RAISE EXCEPTION 'BI2X old actual admission missing' USING ERRCODE='P8701'; END IF;
 ELSE
  IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p WHERE p.order_id=NEW.order_id)
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_mode_plan_intake_v4 p WHERE p.plan_ref=NEW.v4_plan_ref
    AND (p.order_id,p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.plan_digest,p.writer_id,p.generation)
    IS NOT DISTINCT FROM (NEW.order_id,NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.account_id,NEW.client_order_id,NEW.source_digest,NEW.writer_id,NEW.generation))
  THEN RAISE EXCEPTION 'BI2X fresh identity collides or lacks exact intake' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN NULL;
END $lineage$;
CREATE CONSTRAINT TRIGGER bi2x_mode_identity_lineage_v4 AFTER INSERT ON bitdx_v2_authority.bi2x_mode_identity_v4
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_mode_identity_lineage_v4();
REVOKE ALL ON TABLE bitdx_v2_authority.bi2x_mode_identity_v4 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_bi2x_mode_identity_lineage_v4() FROM PUBLIC;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.require_ordinary_hold_lease_v1(rel text, epoch bigint, book text,
 generation_arg bigint, writer text, token bytea)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $lease$
BEGIN
 IF book='BI2X-BI2XUSD' THEN
  PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
  IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
  THEN RAISE EXCEPTION 'separate BI2X atomic writer active; old mutation denied' USING ERRCODE='P8701'; END IF;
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
CREATE OR REPLACE FUNCTION bitdx_v2_authority.claim_ordinary_v2_identity_v3(book text,rel text,ep bigint,account text,client_arg text,oid text,
 command_hash bytea,writer text,gen bigint,lease_hash bytea)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $claim$
BEGIN
 IF book='BI2X-BI2XUSD' THEN
  IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
  OR oid IS DISTINCT FROM bitdx_v2_authority.bi2x_mode_order_identity_v4(book,rel,account,client_arg) OR command_hash IS NULL OR octet_length(command_hash)<>32
  THEN RAISE EXCEPTION 'invalid old BI2X identity' USING ERRCODE='P8703'; END IF;
  PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
  INSERT INTO bitdx_v2_authority.bi2x_mode_identity_v4 VALUES(oid,rel,ep,book,account,client_arg,2,command_hash,writer,gen,oid,NULL) ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'BI2X identity already claimed; reconcile' USING ERRCODE='P8701'; END IF;
  RETURN;
 END IF;
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR oid IS DISTINCT FROM bitdx_v2_authority.ordinary_mode_order_identity_v3(book,rel,account,client_arg)
 OR command_hash IS NULL OR octet_length(command_hash)<>32
 THEN RAISE EXCEPTION 'invalid ordinary V2 identity capture' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
 INSERT INTO bitdx_v2_authority.ordinary_mode_identity_fence_v3
 VALUES(oid,rel,ep,book,account,client_arg,2,command_hash,writer,gen,oid,NULL)
 ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'ordinary order identity already claimed; reconcile' USING ERRCODE='P8701'; END IF;
END $claim$;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.assert_ordinary_v2_identity_v3(book text,rel text,ep bigint,account text,client_arg text,oid text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $assert$
DECLARE f bitdx_v2_authority.ordinary_mode_identity_fence_v3%ROWTYPE; b bitdx_v2_authority.bi2x_mode_identity_v4%ROWTYPE;
BEGIN
 IF book='BI2X-BI2XUSD' THEN
  IF oid IS DISTINCT FROM bitdx_v2_authority.bi2x_mode_order_identity_v4(book,rel,account,client_arg)
  THEN RAISE EXCEPTION 'old BI2X owned identity mismatch' USING ERRCODE='P8701'; END IF;
  SELECT * INTO b FROM bitdx_v2_authority.bi2x_mode_identity_v4 WHERE order_id=oid;
  -- Historical old pre-install admissions remain readable, never backfilled.
  -- New V4 cannot convert its marker to old absence.
  IF NOT FOUND THEN RETURN; END IF;
  IF b.protocol_version<>2 OR (b.release_ref,b.release_epoch,b.symbol,b.account_id,b.client_order_id) IS DISTINCT FROM(rel,ep,book,account,client_arg)
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p WHERE p.order_id=oid
    AND (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.command_digest,p.writer_id,p.generation)
    IS NOT DISTINCT FROM (b.release_ref,b.release_epoch,b.symbol,b.account_id,b.client_order_id,b.source_digest,b.writer_id,b.generation))
  THEN RAISE EXCEPTION 'BI2X identity unavailable to old V2; reconcile' USING ERRCODE='P8701'; END IF;
  RETURN;
 END IF;
 IF oid IS DISTINCT FROM bitdx_v2_authority.ordinary_mode_order_identity_v3(book,rel,account,client_arg)
 THEN RAISE EXCEPTION 'ordinary owned identity mismatch' USING ERRCODE='P8701'; END IF;
 SELECT * INTO f FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 WHERE order_id=oid;
 IF NOT FOUND THEN
  IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE order_id=oid)
  THEN RAISE EXCEPTION 'ordinary V2 identity evidence missing; reconcile' USING ERRCODE='P8701'; END IF;
  RETURN;
 END IF;
 IF f.protocol_version<>2 OR (f.release_ref,f.release_epoch,f.symbol,f.account_id,f.client_order_id)
   IS DISTINCT FROM (rel,ep,book,account,client_arg)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p WHERE p.order_id=oid
    AND (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.command_digest,p.writer_id,p.generation)
      IS NOT DISTINCT FROM (f.release_ref,f.release_epoch,f.symbol,f.account_id,f.client_order_id,f.source_digest,f.writer_id,f.generation))
 THEN RAISE EXCEPTION 'ordinary owned identity unavailable to V2; reconcile' USING ERRCODE='P8701'; END IF;
END $assert$;

CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_orders(
 order_id text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_mode_identity_v4,
 plan_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_mode_plan_intake_v4,
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 owner_id text NOT NULL,client_id text NOT NULL,side text NOT NULL CHECK(side IN('LONG','SHORT')),
 policy_ref text NOT NULL,policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),
 time_in_force text NOT NULL CHECK(time_in_force IN('IOC','FOK','GTC')),
 limit_raw bigint NOT NULL CHECK(limit_raw>=0),max_price_raw bigint NOT NULL CHECK(max_price_raw>0),
 leverage bigint NOT NULL CHECK(leverage BETWEEN 1 AND 50),
 qty_raw bigint NOT NULL CHECK(qty_raw>0),filled_raw bigint NOT NULL CHECK(filled_raw>=0),
 remaining_raw bigint NOT NULL CHECK(remaining_raw>=0),canceled_raw bigint NOT NULL CHECK(canceled_raw>=0),
 risk_raw bigint NOT NULL CHECK(risk_raw>=0),fee_raw bigint NOT NULL CHECK(fee_raw>=0),
 created_ns bigint NOT NULL CHECK(created_ns>0),version bigint NOT NULL CHECK(version>0),
 state text NOT NULL CHECK(state IN('OPEN','FILLED','CANCELED')),
 CHECK(filled_raw::numeric+remaining_raw+canceled_raw=qty_raw),
 CHECK((state='OPEN' AND remaining_raw>0 AND canceled_raw=0 AND risk_raw>0)
 OR (state='FILLED' AND filled_raw=qty_raw AND remaining_raw=0 AND canceled_raw=0 AND risk_raw=0 AND fee_raw=0)
 OR (state='CANCELED' AND remaining_raw=0 AND canceled_raw>0 AND risk_raw=0 AND fee_raw=0)),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope,
 FOREIGN KEY(release_ref,release_epoch,owner_id) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_custody,
 FOREIGN KEY(release_ref,release_epoch,symbol,policy_ref) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_policy
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_lots(
 lot_id text PRIMARY KEY,origin_order_id text NOT NULL REFERENCES bitdx_v2_authority.bi2x_atomic_v4_orders,
 effect_id text NOT NULL,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 owner_id text NOT NULL,side text NOT NULL CHECK(side IN('LONG','SHORT')),qty_raw bigint NOT NULL CHECK(qty_raw>0),
 entry_price_raw bigint NOT NULL CHECK(entry_price_raw>0),entry_notional_raw numeric(38,0) NOT NULL CHECK(entry_notional_raw>0),
 risk_raw bigint NOT NULL CHECK(risk_raw>0),fee_raw bigint NOT NULL CHECK(fee_raw>=0),version bigint NOT NULL CHECK(version>0),
 UNIQUE(effect_id,side),FOREIGN KEY(release_ref,release_epoch,owner_id) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_custody
);
-- Independent owner and policy authorities sign the exact plan under
-- distinct fixed domains. Actual key custody and original proofs are
-- separately verified before this owner-only row is provisioned; SQL binds
-- their exact commitments, the private Go adapter verifies the signatures.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_plan_authority(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_mode_plan_intake_v4,
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 owner_signer_ref text NOT NULL CHECK(owner_signer_ref<>''),
 policy_signer_ref text NOT NULL CHECK(policy_signer_ref<>'' AND policy_signer_ref<>owner_signer_ref),
 owner_key_digest bytea NOT NULL CHECK(octet_length(owner_key_digest)=32),
 policy_key_digest bytea NOT NULL CHECK(octet_length(policy_key_digest)=32 AND policy_key_digest<>owner_key_digest),
 owner_signature bytea NOT NULL CHECK(octet_length(owner_signature)=64),
 policy_signature bytea NOT NULL CHECK(octet_length(policy_signature)=64),
 approved_until timestamptz NOT NULL
);
CREATE TRIGGER bi2x_atomic_v4_plan_authority_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_plan_authority
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Actual trusted separately admitted standing reader lease. The owner must
-- independently verify exact signed lease bytes under approved reader issuer,
-- not synthesize a row from request/mark claims. No new lease is issued here.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_reader_lease(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 host_ref text NOT NULL,reader_policy_digest bytea NOT NULL CHECK(octet_length(reader_policy_digest)=32),
 issuer_key_digest bytea NOT NULL CHECK(octet_length(issuer_key_digest)=32),
 generation bigint NOT NULL CHECK(generation>0),start_ms bigint NOT NULL CHECK(start_ms BETWEEN 1000000000000 AND 9999999999999),
 end_ms bigint NOT NULL CHECK(end_ms>start_ms AND end_ms-start_ms<=900000 AND end_ms<=9999999999999),
 signed_lease_bytes bytea NOT NULL CHECK(octet_length(signed_lease_bytes) BETWEEN 1 AND 8192),
 lease_digest bytea NOT NULL CHECK(lease_digest=sha256(signed_lease_bytes)),
 independent_reader_approval_ref text NOT NULL CHECK(independent_reader_approval_ref<>''),
 active boolean NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,symbol), FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope
);
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_reader_lease() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $reader_guard$
BEGIN
 IF TG_OP='DELETE' OR (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.host_ref,NEW.reader_policy_digest,NEW.issuer_key_digest)
 IS DISTINCT FROM (OLD.release_ref,OLD.release_epoch,OLD.symbol,OLD.host_ref,OLD.reader_policy_digest,OLD.issuer_key_digest)
 OR NEW.generation<OLD.generation OR (NOT OLD.active AND NEW.active)
 OR (NEW.generation=OLD.generation AND (to_jsonb(NEW)-'active') IS DISTINCT FROM (to_jsonb(OLD)-'active'))
 OR (NEW.generation>OLD.generation AND NEW.lease_digest=OLD.lease_digest)
 THEN RAISE EXCEPTION 'nonmonotonic BI2X standing reader scope' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $reader_guard$;
CREATE TRIGGER bi2x_atomic_v4_reader_lease_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_reader_lease
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_reader_lease();
-- Compare the original standingmark envelope and claims to the independently
-- verified typed row. Signature authenticity itself remains an independent
-- protected owner prerequisite; shape or a hash alone is not signature proof.
CREATE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_reader_lease_bytes() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $reader_bytes$
DECLARE e jsonb:=convert_from(NEW.signed_lease_bytes,'UTF8')::jsonb; c jsonb; s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;
BEGIN
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' OR NOT(e ? 'claims' AND e ? 'signature') OR (SELECT count(*) FROM jsonb_object_keys(e))<>2
 OR e->>'claims' IS NULL OR e->>'signature' IS NULL OR octet_length(decode(e->>'signature','base64'))<>64
 THEN RAISE EXCEPTION 'exact signed BI2X reader envelope required' USING ERRCODE='P8701'; END IF;
 c:=convert_from(decode(e->>'claims','base64'),'UTF8')::jsonb;
 IF jsonb_typeof(c) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(c))<>9
 OR (c->>'version',c->>'role',c->>'hostRef',c->>'releaseRef',c->>'policySha256',c->>'generation',c->>'notBeforeUnixMs',c->>'expiresUnixMs')
 IS DISTINCT FROM ('1','BI2X_MARK_READER',NEW.host_ref,NEW.release_ref,encode(NEW.reader_policy_digest,'hex'),NEW.generation::text,NEW.start_ms::text,NEW.end_ms::text)
 OR coalesce(c->>'status','') NOT IN('active','revoked') OR (NEW.active AND c->>'status'<>'active')
 THEN RAISE EXCEPTION 'exact signed BI2X reader claims differ' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.symbol);
 IF (NEW.host_ref,NEW.reader_policy_digest,NEW.issuer_key_digest) IS DISTINCT FROM (s.host_ref,s.reader_policy_digest,s.reader_issuer_key_digest)
 THEN RAISE EXCEPTION 'standing reader approval differs from BI2X scope' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $reader_bytes$;
CREATE TRIGGER bi2x_atomic_v4_reader_lease_shape BEFORE INSERT OR UPDATE ON bitdx_v2_authority.bi2x_atomic_v4_reader_lease
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_reader_lease_bytes();

-- Fixed per-plan original native mark. No signing or credentials here; actual
-- signed mark and original reader observation/lease evidence must be admitted
-- independently (same trust boundary as original checkpoint/maker approval).
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_mark_proof(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_mode_plan_intake_v4,
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 mark_bytes bytea NOT NULL CHECK(octet_length(mark_bytes) BETWEEN 1 AND 8192),
 mark_digest bytea NOT NULL CHECK(mark_digest=sha256(convert_to('BITDX_FUTURES_BI2X_ATOMIC_NATIVE_MARK_V1'||chr(10),'UTF8')||mark_bytes)),
 mark_signer_ref text NOT NULL CHECK(mark_signer_ref<>''),
 mark_key_digest bytea NOT NULL CHECK(octet_length(mark_key_digest)=32),
 mark_signature bytea NOT NULL CHECK(octet_length(mark_signature)=64),
 reader_lease_digest bytea NOT NULL CHECK(octet_length(reader_lease_digest)=32),
 independent_mark_evidence_ref text NOT NULL CHECK(independent_mark_evidence_ref<>''),
 approved_until timestamptz NOT NULL
);
CREATE TRIGGER bi2x_atomic_v4_mark_proof_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_mark_proof
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Structural validation and exact protected row comparison, not Ed25519 in SQL.
-- Native protected caller verifies original signatures under independent pins.
-- Fresh branch checks current standing lease and native DB clock again at
-- deferred commit; historical exact replay compares original signed bytes
-- under current wallet scope without pretending the old mark is fresh.
CREATE FUNCTION bitdx_v2_authority.require_bi2x_atomic_v4_mark(p bitdx_v2_authority.bi2x_mode_plan_intake_v4,
 s bitdx_v2_authority.bi2x_atomic_v4_scope,fresh boolean)
RETURNS bitdx_v2_authority.bi2x_atomic_v4_mark_proof LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $mark$
DECLARE a bitdx_v2_authority.bi2x_atomic_v4_mark_proof%ROWTYPE; r bitdx_v2_authority.bi2x_atomic_v4_reader_lease%ROWTYPE;
 d jsonb:=convert_from(p.plan_bytes,'UTF8')::jsonb; x jsonb:=d->'plan'; m jsonb;
 now_ms bigint:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;
 obs bigint; read_ms bigint; expires_ms bigint; expected_start_ms bigint; expected_end_ms bigint;
BEGIN
 IF fresh IS NULL OR (s.release_ref,s.release_epoch,s.symbol,s.custody_lane) IS DISTINCT FROM (p.release_ref,p.release_epoch,p.symbol,'BI2X_ONLY')
 THEN RAISE EXCEPTION 'singleton BI2X mark scope required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.bi2x_atomic_v4_mark_proof z WHERE z.plan_ref=p.plan_ref AND z.plan_digest=p.plan_digest
 AND z.mark_digest=p.mark_digest AND (z.mark_signer_ref,z.mark_key_digest)=(s.mark_signer_ref,s.mark_key_digest);
 IF NOT FOUND THEN RAISE EXCEPTION 'independent original BI2X mark proof unavailable' USING ERRCODE='P8701'; END IF;
 m:=convert_from(a.mark_bytes,'UTF8')::jsonb;
 IF jsonb_typeof(m) IS DISTINCT FROM 'object' OR m IS DISTINCT FROM d->'mark' OR encode(a.mark_digest,'hex') IS DISTINCT FROM d->>'markSha256'
 OR replace(encode(a.mark_signature,'base64'),E'\n','') IS DISTINCT FROM d->>'markSignature'
 OR (m->>'version',m->>'custodyLane',m->>'symbol',m->>'asset',m->>'quote',m->>'redisKey',m->>'source')
 IS DISTINCT FROM ('1','BI2X_ONLY','BI2X-BI2XUSD','BI2X','BI2XUSD','v2mark:BI2X','bitdxfeed:BI2X')
 OR (m->>'hostRef',m->>'releaseRef',m->>'releaseEpoch',m->>'writerId',m->>'writerGeneration',m->>'checkpointRef',
     m->>'sourceSequence',m->>'bookSequence',m->>'sourceHeadSha256',m->>'bookHeadSha256',m->>'readerPolicySha256',m->>'markSignerRef')
 IS DISTINCT FROM (s.host_ref,p.release_ref,p.release_epoch::text,p.writer_id,p.generation::text,p.checkpoint_ref,
     x->>'checkpointSequence',x->>'bookSequence',x->>'sourceHeadSha256',x->>'bookHeadSha256',encode(s.reader_policy_digest,'hex'),s.mark_signer_ref)
 OR coalesce(m->>'rawFrameSha256','') !~ '^[a-f0-9]{64}$' OR coalesce(m->>'priceRaw','') !~ '^[1-9][0-9]{0,18}$'
 OR coalesce(m->>'readerLeaseGeneration','') !~ '^[1-9][0-9]{0,19}$'
 OR coalesce(m->>'originalTimestampMillis','') !~ '^[1-9][0-9]{12}$' OR coalesce(m->>'readAtMillis','') !~ '^[1-9][0-9]{12}$'
 OR coalesce(m->>'expiresMillis','') !~ '^[1-9][0-9]{12}$' OR coalesce(m->>'readerLeaseStartMillis','') !~ '^[1-9][0-9]{12}$'
 OR coalesce(m->>'readerLeaseEndMillis','') !~ '^[1-9][0-9]{12}$'
 THEN RAISE EXCEPTION 'exact independent BI2X mark shape or scope differs' USING ERRCODE='P8701'; END IF;
 obs:=(m->>'originalTimestampMillis')::bigint; read_ms:=(m->>'readAtMillis')::bigint; expires_ms:=(m->>'expiresMillis')::bigint;
 expected_start_ms:=(m->>'readerLeaseStartMillis')::bigint; expected_end_ms:=(m->>'readerLeaseEndMillis')::bigint;
 IF (m->>'priceRaw')::numeric>9223372036854775807 OR (m->>'readerLeaseGeneration')::numeric>9223372036854775807
 OR read_ms<obs OR read_ms<expected_start_ms OR read_ms>=expected_end_ms OR expected_end_ms-expected_start_ms>900000
 OR expires_ms<=read_ms OR expires_ms>expected_end_ms OR expires_ms-obs>4000
 OR p.observed_unix<read_ms/1000 OR p.expires_unix>expires_ms/1000 OR extract(epoch FROM a.approved_until)*1000>expires_ms
 THEN RAISE EXCEPTION 'BI2X original mark lifetime or atoms invalid' USING ERRCODE='P8701'; END IF;
 IF fresh THEN
  SELECT * INTO r FROM bitdx_v2_authority.bi2x_atomic_v4_reader_lease z
  WHERE (z.release_ref,z.release_epoch,z.symbol,z.host_ref,z.reader_policy_digest,z.issuer_key_digest)=(p.release_ref,p.release_epoch,p.symbol,s.host_ref,s.reader_policy_digest,s.reader_issuer_key_digest)
  AND z.generation::text=m->>'readerLeaseGeneration' AND z.start_ms=expected_start_ms AND z.end_ms=expected_end_ms AND z.lease_digest=a.reader_lease_digest AND z.active FOR SHARE;
  IF NOT FOUND OR read_ms>now_ms OR expires_ms<=now_ms OR expected_end_ms<=now_ms OR a.approved_until<=clock_timestamp()
  THEN RAISE EXCEPTION 'current BI2X protected standing mark or reader lease withheld' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN a;
END $mark$;
-- Original independently approved command bytes and actual maker consent.
-- A separately authorized source supplies these before execution, and the
-- fixed executor compares them against exact typed native command fields.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_effect_approvals(
 effect_id text PRIMARY KEY,plan_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_mode_plan_intake_v4,
 kind text NOT NULL CHECK(kind IN('reserve','execute','cancel')),command_bytes bytea NOT NULL CHECK(octet_length(command_bytes) BETWEEN 1 AND 4096),
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32 AND command_digest=sha256(command_bytes)),
 qty_raw bigint NOT NULL CHECK(qty_raw>0),price_raw bigint NOT NULL CHECK(price_raw>=0),
 maker_order_id text,maker_owner_id text,maker_version bigint,maker_custody_version bigint,
 maker_consent_ref text,maker_consent_digest bytea,
 maker_signer_ref text,maker_key_digest bytea,maker_signature bytea,
 trade_id text,evidence_id text,evidence_digest bytea,
 approved_until timestamptz NOT NULL,independent_effect_evidence_ref text NOT NULL CHECK(independent_effect_evidence_ref<>''),
 CHECK((kind='execute' AND price_raw>0 AND maker_order_id IS NOT NULL AND maker_owner_id IS NOT NULL
 AND maker_version IS NOT NULL AND maker_version>0 AND maker_custody_version IS NOT NULL AND maker_custody_version>0 AND maker_consent_ref IS NOT NULL AND maker_consent_ref<>''
 AND maker_consent_digest IS NOT NULL AND octet_length(maker_consent_digest)=32
 AND maker_signer_ref IS NOT NULL AND maker_signer_ref<>'' AND maker_key_digest IS NOT NULL AND octet_length(maker_key_digest)=32
 AND maker_signature IS NOT NULL AND octet_length(maker_signature)=64 AND trade_id IS NOT NULL
 AND evidence_id IS NOT NULL AND evidence_digest IS NOT NULL AND octet_length(evidence_digest)=32)
 OR (kind IN('reserve','cancel') AND maker_order_id IS NULL AND maker_owner_id IS NULL AND maker_version IS NULL
 AND maker_custody_version IS NULL AND maker_consent_ref IS NULL AND maker_consent_digest IS NULL
 AND maker_signer_ref IS NULL AND maker_key_digest IS NULL AND maker_signature IS NULL
 AND trade_id IS NULL AND evidence_id IS NULL AND evidence_digest IS NULL))
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_receipts(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_atomic_v4_effect_approvals,
 plan_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_mode_plan_intake_v4,plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 command_bytes bytea NOT NULL,command_digest bytea NOT NULL CHECK(command_digest=sha256(command_bytes)),
 receipt_bytes bytea NOT NULL CHECK(octet_length(receipt_bytes) BETWEEN 1 AND 4096),
 receipt_digest bytea NOT NULL CHECK(receipt_digest=sha256(receipt_bytes)),writer_generation bigint NOT NULL CHECK(writer_generation>0),
 tx_id xid8 NOT NULL
);
-- Reuse only the common immutable effect-ID registry, not stock custody,
-- plan, receipt or authority. A BI2X opening effect cannot duplicate a
-- stock opening/exit effect ID. Fresh enrollment has no history/backfill.
CREATE FUNCTION bitdx_v2_authority.claim_bi2x_open_effect_identity_v4()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $global_effect$
BEGIN
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(NEW.effect_id,'OPEN',pg_current_xact_id());RETURN NEW;
END $global_effect$;
CREATE TRIGGER bi2x_atomic_v4_global_effect BEFORE INSERT ON bitdx_v2_authority.bi2x_atomic_v4_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.claim_bi2x_open_effect_identity_v4();
REVOKE ALL ON FUNCTION bitdx_v2_authority.claim_bi2x_open_effect_identity_v4() FROM PUBLIC;

ALTER TABLE bitdx_v2_authority.bi2x_atomic_v4_lots ADD FOREIGN KEY(effect_id) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_receipts(effect_id)
 DEFERRABLE INITIALLY DEFERRED;
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_outcomes(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_mode_plan_intake_v4,
 order_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.bi2x_mode_identity_v4,
 plan_digest bytea NOT NULL UNIQUE CHECK(octet_length(plan_digest)=32),
 outcome_bytes bytea NOT NULL CHECK(octet_length(outcome_bytes) BETWEEN 1 AND 524288),
 outcome_digest bytea NOT NULL CHECK(outcome_digest=sha256(outcome_bytes)),
 outcome text NOT NULL CHECK(outcome IN('COMMITTED','REFUSED')),tx_id xid8 NOT NULL
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_publication_grants(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 destination text NOT NULL CHECK(destination ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 grant_epoch bigint NOT NULL CHECK(grant_epoch>0),publisher_role name NOT NULL,
 grant_digest bytea NOT NULL CHECK(octet_length(grant_digest)=32),
 independent_destination_approval_ref text NOT NULL CHECK(independent_destination_approval_ref<>''),
 expires_at timestamptz NOT NULL,active boolean NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,symbol),FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_outbox(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_atomic_v4_outcomes,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 dispatch_no bigint NOT NULL CHECK(dispatch_no>0),destination text NOT NULL,grant_epoch bigint NOT NULL,
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),outcome_digest bytea NOT NULL CHECK(octet_length(outcome_digest)=32),
 event_bytes bytea NOT NULL CHECK(octet_length(event_bytes) BETWEEN 1 AND 16384),
 event_digest bytea NOT NULL CHECK(event_digest=sha256(event_bytes)),tx_id xid8 NOT NULL,
 UNIQUE(release_ref,release_epoch,symbol,dispatch_no)
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_witness(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_atomic_v4_outcomes,plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 outcome_digest bytea NOT NULL CHECK(octet_length(outcome_digest)=32),tx_id xid8 NOT NULL,
 pre_source_seq bigint NOT NULL,pre_book_seq bigint NOT NULL,pre_source_digest bytea NOT NULL CHECK(octet_length(pre_source_digest)=32),
 pre_book_digest bytea NOT NULL CHECK(octet_length(pre_book_digest)=32),
 post_source_seq bigint NOT NULL,post_book_seq bigint NOT NULL,post_source_bytes bytea NOT NULL,post_book_bytes bytea NOT NULL,
 post_source_digest bytea NOT NULL CHECK(post_source_digest=sha256(post_source_bytes)),
 post_book_digest bytea NOT NULL CHECK(post_book_digest=sha256(post_book_bytes)),
 CHECK(post_source_seq=pre_source_seq+1 AND post_book_seq BETWEEN pre_book_seq AND pre_book_seq+1)
);
CREATE TRIGGER bi2x_atomic_v4_checkpoint_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_checkpoint FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_effect_approval_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_effect_approvals FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_receipt_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_outcome_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_outcomes FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_outbox_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_outbox FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_witness FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Policies may be terminally revoked, not changed under a pinned digest.
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_policy()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $policy$
BEGIN
 IF TG_OP='DELETE' OR (to_jsonb(NEW)-'active') IS DISTINCT FROM (to_jsonb(OLD)-'active') OR (NEW.active AND NOT OLD.active)
 THEN RAISE EXCEPTION 'dedicated policy is immutable except revocation' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $policy$;
CREATE TRIGGER bi2x_atomic_v4_policy_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_policy FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_policy();
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_publication_grant()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $grant$
BEGIN
 IF TG_OP='DELETE' OR (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.destination) IS DISTINCT FROM (OLD.release_ref,OLD.release_epoch,OLD.symbol,OLD.destination)
 OR NEW.grant_epoch<OLD.grant_epoch OR (NEW.grant_epoch=OLD.grant_epoch AND ((to_jsonb(NEW)-'active') IS DISTINCT FROM (to_jsonb(OLD)-'active') OR (NEW.active AND NOT OLD.active)))
 OR (NEW.grant_epoch>OLD.grant_epoch AND NEW.grant_digest=OLD.grant_digest)
 THEN RAISE EXCEPTION 'nonmonotonic dedicated publication grant' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $grant$;
CREATE TRIGGER bi2x_atomic_v4_publication_grant_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_publication_grants FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_publication_grant();
-- Lease identity cannot rotate with the same generation or replay a token.
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_scope()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.custody_lane,NEW.host_ref,NEW.reader_policy_digest,NEW.reader_issuer_key_digest,NEW.mark_signer_ref,NEW.mark_key_digest) IS DISTINCT FROM (OLD.release_ref,OLD.release_epoch,OLD.symbol,OLD.custody_lane,OLD.host_ref,OLD.reader_policy_digest,OLD.reader_issuer_key_digest,OLD.mark_signer_ref,OLD.mark_key_digest)
 OR NEW.generation<OLD.generation OR (NEW.generation=OLD.generation AND (NEW.writer_id,NEW.token_digest) IS DISTINCT FROM (OLD.writer_id,OLD.token_digest))
 OR (NEW.generation>OLD.generation AND NEW.token_digest=OLD.token_digest)
 OR (NEW.generation=OLD.generation AND NEW.active AND NOT OLD.active)
 OR NEW.source_seq<OLD.source_seq OR NEW.book_seq<OLD.book_seq OR NEW.outbox_seq<OLD.outbox_seq
 THEN RAISE EXCEPTION 'nonmonotonic dedicated atomic scope' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER bi2x_atomic_v4_scope_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_scope();

CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c bitdx_v2_authority.bi2x_atomic_v4_custody)
RETURNS bytea LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $hash$
 SELECT sha256(convert_to(jsonb_build_object('custodyLane',c.custody_lane,'releaseRef',c.release_ref,'releaseEpoch',c.release_epoch,'ownerId',c.owner_id,
 'asset',c.asset,'custodyRef',c.custody_ref,'version',c.revision,'totalRaw',c.total_raw,'heldRaw',c.held_raw,
 'fundingRef',c.independent_funding_evidence_ref)::text,'UTF8'))
$hash$;

-- Native original bytes: hash the exact bytes, never reconstruct in matcher.
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_book_image(rel text,ep bigint,book text,seq bigint)
RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE rows jsonb; raw bytea;
BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_orders o WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN'))>512
 THEN RAISE EXCEPTION 'dedicated Book exceeds bounded recovery' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.order_id,'account',o.owner_id,'clientId',o.client_id,
 'side',o.side,'priceRaw',o.limit_raw,'maxPriceRaw',o.max_price_raw,'qtyRaw',o.qty_raw,'filledRaw',o.filled_raw,
 'remainingRaw',o.remaining_raw,'leverage',o.leverage,'heldRaw',o.risk_raw::numeric+o.fee_raw,
 'heldRiskRaw',o.risk_raw,'heldFeeRaw',o.fee_raw,'createdNS',o.created_ns,'version',o.version,'policyRef',o.policy_ref,
 'policySha256',encode(o.policy_digest,'hex'),'custodyRef',c.custody_ref,'custodyVersion',c.revision,
 'custodySha256',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex')) ORDER BY o.created_ns,o.order_id),'[]'::jsonb)
 INTO rows FROM bitdx_v2_authority.bi2x_atomic_v4_orders o JOIN bitdx_v2_authority.bi2x_atomic_v4_custody c USING(release_ref,release_epoch,owner_id)
 WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN');
 raw:=convert_to(jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'bookSequence',seq,'orders',rows)::text,'UTF8');
 IF octet_length(raw)>524288 THEN RAISE EXCEPTION 'dedicated Book byte boundary' USING ERRCODE='P8701'; END IF;
 RETURN raw;
END $image$;
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_source_image(s bitdx_v2_authority.bi2x_atomic_v4_scope,book_digest bytea)
RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE raw bytea; custody jsonb; positions jsonb; effects jsonb; outcomes jsonb; outbox jsonb;
BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_custody c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol))>1024
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_receipts r JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes o JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 THEN RAISE EXCEPTION 'dedicated source exceeds bounded recovery' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('ownerId',c.owner_id,'custodyRef',c.custody_ref,'version',c.revision,
 'custodySha256',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex')) ORDER BY c.owner_id),'[]'::jsonb) INTO custody
 FROM bitdx_v2_authority.bi2x_atomic_v4_custody c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch);
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.lot_id,'account',l.owner_id,'side',l.side,'qtyRaw',l.qty_raw,'entryPriceRaw',l.entry_price_raw,
 'entryNotionalRaw',l.entry_notional_raw,'riskRaw',l.risk_raw,'feeRaw',l.fee_raw,'version',l.version,'originOrderId',l.origin_order_id) ORDER BY l.lot_id),'[]'::jsonb) INTO positions
 FROM bitdx_v2_authority.bi2x_atomic_v4_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',r.effect_id,'planSha256',encode(r.plan_digest,'hex'),'receiptSha256',encode(r.receipt_digest,'hex')) ORDER BY r.effect_id),'[]'::jsonb) INTO effects
 FROM bitdx_v2_authority.bi2x_atomic_v4_receipts r JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('planSha256',encode(o.plan_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex')) ORDER BY o.plan_ref),'[]'::jsonb) INTO outcomes
 FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes o JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('planSha256',encode(o.plan_digest,'hex'),'eventSha256',encode(o.event_digest,'hex')) ORDER BY o.dispatch_no),'[]'::jsonb) INTO outbox
 FROM bitdx_v2_authority.bi2x_atomic_v4_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 raw:=convert_to(jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',s.release_ref,'releaseEpoch',s.release_epoch,'symbol',s.symbol,
 'writerId',s.writer_id,'writerGeneration',s.generation,'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'bookSha256',encode(book_digest,'hex'),
 'custody',custody,'positions',positions,'effects',effects,'outcomes',outcomes,'outbox',outbox)::text,'UTF8');
 IF octet_length(raw)>1048576 THEN RAISE EXCEPTION 'dedicated source byte boundary' USING ERRCODE='P8701'; END IF;
 RETURN raw;
END $image$;

-- Exact existing narrow ordinary risk/fee-reserve arithmetic. No unapproved
-- maker/taker execution fees; explicit approved reserve rate, never default.
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_hold(q bigint,px bigint,lev bigint,rate bigint,entry boolean,
 OUT notional numeric,OUT risk bigint,OUT fee bigint)
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $hold$
DECLARE r numeric; f numeric;
BEGIN
 IF q<1 OR px<1 OR lev NOT BETWEEN 1 AND 50 OR rate NOT BETWEEN 0 AND 100000000
 THEN RAISE EXCEPTION 'invalid dedicated hold atoms' USING ERRCODE='P8703'; END IF;
 notional:=CASE WHEN entry THEN div(q::numeric*px,10000000000) ELSE div(q::numeric*px+9999999999,10000000000) END;
 r:=div(notional+lev-1,lev); f:=div(notional*rate+99999999,100000000);
 IF notional<=0 OR notional>9223372036854775807 OR r<=0 OR r+f>9223372036854775807 THEN RAISE EXCEPTION 'dedicated hold outside atom range' USING ERRCODE='P8702'; END IF;
 risk:=r::bigint; fee:=f::bigint;
END $hold$;
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_check_custody(c bitdx_v2_authority.bi2x_atomic_v4_custody)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $custody$
DECLARE known numeric;
BEGIN
 SELECT coalesce(sum(o.risk_raw::numeric+o.fee_raw),0)+
 (SELECT coalesce(sum(l.risk_raw::numeric+l.fee_raw),0) FROM bitdx_v2_authority.bi2x_atomic_v4_lots l
 WHERE (l.release_ref,l.release_epoch,l.owner_id)=(c.release_ref,c.release_epoch,c.owner_id))
 INTO known FROM bitdx_v2_authority.bi2x_atomic_v4_orders o
 WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(c.release_ref,c.release_epoch,c.owner_id,'OPEN');
 IF known<>c.held_raw OR c.total_raw<c.held_raw OR c.held_raw<0 THEN RAISE EXCEPTION 'dedicated held custody not reconciled' USING ERRCODE='P8701'; END IF;
END $custody$;
-- Current stored native order is consumed at exact quantity/price. No funds
-- leave dedicated custody on opening, no opposite lot is permitted.
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_apply_leg(oid text,fill_id text,trade text,evidence text,q bigint,px bigint)
RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
DECLARE o bitdx_v2_authority.bi2x_atomic_v4_orders%ROWTYPE; c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;
 p bitdx_v2_authority.bi2x_atomic_v4_policy%ROWTYPE; ent record; left_hold record; left_q bigint; rr bigint:=0; ff bigint:=0; new_held numeric;
BEGIN
 SELECT * INTO STRICT o FROM bitdx_v2_authority.bi2x_atomic_v4_orders WHERE order_id=oid FOR UPDATE;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.bi2x_atomic_v4_custody WHERE (release_ref,release_epoch,owner_id)=(o.release_ref,o.release_epoch,o.owner_id) FOR UPDATE;
 PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(c);
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_atomic_v4_policy WHERE (release_ref,release_epoch,symbol,policy_ref)=(o.release_ref,o.release_epoch,o.symbol,o.policy_ref) FOR SHARE;
 IF o.state<>'OPEN' OR q<1 OR q>o.remaining_raw OR o.version=9223372036854775807 OR c.revision=9223372036854775807
 OR NOT p.active OR p.approved_until<=clock_timestamp() OR p.policy_digest<>o.policy_digest OR px>o.max_price_raw
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_lots l WHERE (l.release_ref,l.release_epoch,l.symbol,l.owner_id)=(o.release_ref,o.release_epoch,o.symbol,o.owner_id) AND l.side<>o.side)
 THEN RAISE EXCEPTION 'dedicated opening leg no longer authorized' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT ent FROM bitdx_v2_authority.bi2x_atomic_v4_hold(q,px,o.leverage,p.reserve_rate,true);
 left_q:=o.remaining_raw-q;
 IF left_q>0 THEN SELECT * INTO STRICT left_hold FROM bitdx_v2_authority.bi2x_atomic_v4_hold(left_q,o.max_price_raw,o.leverage,p.reserve_rate,false);
 rr:=left_hold.risk; ff:=left_hold.fee; END IF;
 IF ent.risk::numeric+rr>o.risk_raw OR ent.fee::numeric+ff>o.fee_raw THEN RAISE EXCEPTION 'dedicated one-atom/component hold shortfall' USING ERRCODE='P8702'; END IF;
 new_held:=c.held_raw-o.risk_raw-o.fee_raw+ent.risk+ent.fee+rr+ff;
 IF new_held<0 OR new_held>c.total_raw THEN RAISE EXCEPTION 'dedicated insufficient current custody' USING ERRCODE='P8702'; END IF;
 INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_lots VALUES(trade||':'||o.side,oid,fill_id,o.release_ref,o.release_epoch,o.symbol,o.owner_id,o.side,q,px,ent.notional,ent.risk,ent.fee,1);
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_orders SET remaining_raw=left_q,filled_raw=filled_raw+q,risk_raw=rr,fee_raw=ff,version=version+1,
 state=CASE WHEN left_q=0 THEN 'FILLED' ELSE 'OPEN' END WHERE order_id=oid;
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody SET held_raw=new_held,revision=revision+1 WHERE (release_ref,release_epoch,owner_id)=(o.release_ref,o.release_epoch,o.owner_id) RETURNING * INTO c;
 PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(c);
 RETURN o.version+1;
END $leg$;
-- Exact new canonical BI2X V4 economic command bytes. Independent intake must
-- provision these original bytes, not a digest manufactured after execution.
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_command_bytes(p bitdx_v2_authority.bi2x_mode_plan_intake_v4,kind text,effect text,
 maker_order text,maker_owner text,maker_version bigint,trade text,evidence text,q bigint,px bigint)
RETURNS bytea LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $wire$
BEGIN
 RETURN convert_to('{"version":4,"custodyLane":"BI2X_ONLY","planRef":'||to_json(p.plan_ref)::text||',"intentSha256":'||to_json(encode(p.intent_digest,'hex'))::text||',"markSha256":'||to_json(encode(p.mark_digest,'hex'))::text||
 ',"effectId":'||to_json(effect)::text||',"kind":'||to_json(kind)::text||',"symbol":'||to_json(p.symbol)::text||
 ',"releaseRef":'||to_json(p.release_ref)::text||',"releaseEpoch":'||p.release_epoch::text||',"writerGeneration":'||p.generation::text||
 ',"orderId":'||to_json(p.order_id)::text||',"ownerId":'||to_json(p.account_id)::text||
 ',"makerOrderId":'||to_json(maker_order)::text||',"makerOwnerId":'||to_json(maker_owner)::text||',"makerVersion":'||maker_version::text||
 ',"tradeId":'||to_json(trade)::text||',"evidenceId":'||to_json(evidence)::text||',"qtyRaw":'||q::text||',"priceRaw":'||px::text||'}','UTF8');
END $wire$;
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_check_effect(p bitdx_v2_authority.bi2x_mode_plan_intake_v4,spec jsonb,kind_arg text,
 maker_order text,maker_owner text,maker_version bigint,maker_custody bigint,trade text,evidence text,evidence_hash text,q bigint,px bigint)
RETURNS bitdx_v2_authority.bi2x_atomic_v4_effect_approvals LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $approval$
DECLARE a bitdx_v2_authority.bi2x_atomic_v4_effect_approvals%ROWTYPE; expected bytea;
BEGIN
 IF jsonb_typeof(spec) IS DISTINCT FROM 'object' OR q<1 OR px<0 OR coalesce(spec->>'commandSha256','') !~ '^[a-f0-9]{64}$'
 OR coalesce(spec->>'effectId','') !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 THEN RAISE EXCEPTION 'invalid dedicated effect specification' USING ERRCODE='P8703'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.bi2x_atomic_v4_effect_approvals e WHERE e.effect_id=spec->>'effectId'
 AND e.plan_ref=p.plan_ref AND e.kind=kind_arg AND e.qty_raw=q AND e.price_raw=px AND e.approved_until>clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'independent dedicated effect authorization unavailable' USING ERRCODE='P8701'; END IF;
 expected:=bitdx_v2_authority.bi2x_atomic_v4_command_bytes(p,kind_arg,a.effect_id,maker_order,maker_owner,maker_version,trade,evidence,q,px);
 IF (a.command_bytes,a.command_digest) IS DISTINCT FROM (expected,sha256(expected))
 OR encode(a.command_digest,'hex') IS DISTINCT FROM spec->>'commandSha256'
 OR (kind_arg='execute' AND (a.maker_order_id,a.maker_owner_id,a.maker_version,a.maker_custody_version,a.trade_id,a.evidence_id,encode(a.evidence_digest,'hex'))
   IS DISTINCT FROM (maker_order,maker_owner,maker_version,maker_custody,trade,evidence,evidence_hash))
 THEN RAISE EXCEPTION 'dedicated approved original effect bytes mismatch' USING ERRCODE='P8701'; END IF;
 RETURN a;
END $approval$;
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_record_receipt(p bitdx_v2_authority.bi2x_mode_plan_intake_v4,
 a bitdx_v2_authority.bi2x_atomic_v4_effect_approvals,receipt_version bigint)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $receipt$
DECLARE raw bytea; h bytea; effect_json text;
BEGIN
 IF receipt_version<1 OR a.approved_until<=clock_timestamp() THEN RAISE EXCEPTION 'dedicated effect no longer approved' USING ERRCODE='P8701'; END IF;
 raw:=convert_to('{"version":4,"effectId":'||to_json(a.effect_id)::text||',"kind":'||to_json(a.kind)::text||',"symbol":'||to_json(p.symbol)::text||
 ',"evidenceId":'||to_json(coalesce(a.evidence_id,''))::text||',"planSha256":'||to_json(encode(p.plan_digest,'hex'))::text||
 ',"commandSha256":'||to_json(encode(a.command_digest,'hex'))::text||',"writerGeneration":'||p.generation::text||
 ',"qtyRaw":'||a.qty_raw::text||',"receiptVersion":'||receipt_version::text||
 ',"status":"applied","replayed":false,"revenueRaw":0,"recoveredProfitRaw":0,"treasuryRaw":0,"unfundedRaw":0}','UTF8');
 h:=sha256(raw);
 INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_receipts VALUES(a.effect_id,p.plan_ref,p.plan_digest,a.command_bytes,a.command_digest,raw,h,p.generation,pg_current_xact_id());
 effect_json:='{"effectId":'||to_json(a.effect_id)::text||',"commandSha256":'||to_json(encode(a.command_digest,'hex'))::text||'}';
 RETURN '{"effect":'||effect_json||',"receiptBytes":'||to_json(replace(encode(raw,'base64'),E'\n',''))::text||
 ',"receiptSha256":'||to_json(encode(h,'hex'))::text||',"writerGeneration":'||p.generation::text||',"qtyRaw":'||a.qty_raw::text||'}';
END $receipt$;

-- One fixed executor, only a separately provisioned dedicated role may
-- execute. It claims identity and writes all custody/order/lot/receipt/outbox
-- effects in the single caller transaction; no per-effect role or GTC path.
CREATE FUNCTION bitdx_v2_authority.execute_bi2x_atomic_owner_mode_v4(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 owner_signer text,policy_signer text,owner_key bytea,policy_key bytea,owner_signature_hash bytea,policy_signature_hash bytea,
 maker_proofs_raw bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 mark_signer text,mark_key bytea,mark_message_hash bytea,mark_signature_hash bytea,reader_issuer_key bytea,reader_lease_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE
 p bitdx_v2_authority.bi2x_mode_plan_intake_v4%ROWTYPE; auth bitdx_v2_authority.bi2x_atomic_v4_plan_authority%ROWTYPE;
 s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; ss bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;
 chk bitdx_v2_authority.bi2x_atomic_v4_checkpoint%ROWTYPE; pol bitdx_v2_authority.bi2x_atomic_v4_policy%ROWTYPE; mp bitdx_v2_authority.bi2x_atomic_v4_policy%ROWTYPE;
 co bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE; mc bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE; m bitdx_v2_authority.bi2x_atomic_v4_orders%ROWTYPE;
 a bitdx_v2_authority.bi2x_atomic_v4_effect_approvals%ROWTYPE; f jsonb; outer_doc jsonb; d jsonb; i jsonb; mpf jsonb; maker_proofs jsonb; checkpoint_manifest jsonb;
 identity_row bitdx_v2_authority.bi2x_mode_identity_v4%ROWTYPE; marked bitdx_v2_authority.bi2x_atomic_v4_mark_proof%ROWTYPE;
 g bitdx_v2_authority.bi2x_atomic_v4_publication_grants%ROWTYPE;
 plan_hash bytea; pre_book bytea; pre_source bytea; post_book bytea; post_source bytea; result_bytes bytea; result_hash bytea; event_raw bytea; evidence_hash bytea;
 before_books jsonb:='{}'::jsonb; hold_result record; taker_order bitdx_v2_authority.bi2x_atomic_v4_orders%ROWTYPE;
 reserve_json text:='null'; fills_json text:='['; remainder_json text:='null'; outcome_kind text; refusal text;
 side_arg text; mode_arg text; tif text; qty bigint; left_q bigint; fill_qty bigint; index_arg int:=0; matching_qty bigint;
 lim bigint; cap bigint; bound bigint; lev bigint; best bigint:=0; post_only boolean; cross_flag boolean; actual_refusal text:='';
 filled bigint:=0;canceled bigint:=0;resting bigint:=0; created_ns bigint; decision_unix bigint; reserve_hold numeric;
 pre_s bigint; pre_b bigint; commit_ref text:='';
BEGIN
 IF session_user<>'bitdx_futures_bi2x_atomic_plan_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR raw_plan IS NULL OR octet_length(raw_plan) NOT BETWEEN 1 AND 131072
 OR lease_hash IS NULL OR octet_length(lease_hash)<>32 OR maker_proofs_raw IS NULL OR octet_length(maker_proofs_raw) NOT BETWEEN 2 AND 65536
 THEN RAISE EXCEPTION 'dedicated atomic executor scope required' USING ERRCODE='P8703'; END IF;
 outer_doc:=convert_from(raw_plan,'UTF8')::jsonb; d:=outer_doc->'plan'; i:=d->'intent'; plan_hash:=sha256(raw_plan);
 IF jsonb_typeof(outer_doc) IS DISTINCT FROM 'object' OR jsonb_typeof(d) IS DISTINCT FROM 'object'
 OR (outer_doc->>'version',outer_doc->>'custodyLane') IS DISTINCT FROM ('1','BI2X_ONLY')
 OR book IS DISTINCT FROM 'BI2X-BI2XUSD'
 THEN RAISE EXCEPTION 'exact singleton marked plan required' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
 maker_proofs:=convert_from(maker_proofs_raw,'UTF8')::jsonb;
 IF jsonb_typeof(maker_proofs) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'dedicated maker proof array required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO p FROM bitdx_v2_authority.bi2x_mode_plan_intake_v4 x WHERE x.plan_ref=d->>'planRef'
 AND x.plan_digest=plan_hash AND x.plan_bytes=raw_plan AND (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 IF NOT FOUND THEN RAISE EXCEPTION 'independently admitted exact atomic plan unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO auth FROM bitdx_v2_authority.bi2x_atomic_v4_plan_authority x WHERE x.plan_ref=p.plan_ref AND x.plan_digest=plan_hash
 AND (x.owner_signer_ref,x.policy_signer_ref,x.owner_key_digest,x.policy_key_digest,sha256(x.owner_signature),sha256(x.policy_signature))
 IS NOT DISTINCT FROM (owner_signer,policy_signer,owner_key,policy_key,owner_signature_hash,policy_signature_hash);
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independent plan signatures unavailable' USING ERRCODE='P8701'; END IF;
 -- Original independent pre-state proof must bind its exact signed bytes
 -- to the protected row and the original plan, including replay. Fresh
 -- execution separately checks current head/expiry; replay changes no state.
 SELECT * INTO chk FROM bitdx_v2_authority.bi2x_atomic_v4_checkpoint x WHERE x.checkpoint_ref=p.checkpoint_ref
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation)=(p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation)
 AND (x.independent_signer_ref,x.signer_public_key_digest,x.signed_manifest_digest,sha256(x.signature_bytes))
 IS NOT DISTINCT FROM (checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash)
 AND x.signer_public_key_digest NOT IN(auth.owner_key_digest,auth.policy_key_digest)
 AND x.independent_signer_ref NOT IN(auth.owner_signer_ref,auth.policy_signer_ref);
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independently verified checkpoint signature unavailable' USING ERRCODE='P8701'; END IF;
 checkpoint_manifest:=convert_from(chk.signed_manifest_bytes,'UTF8')::jsonb;
 IF checkpoint_manifest->>'custodyLane' IS DISTINCT FROM 'BI2X_ONLY'
 OR (checkpoint_manifest->>'version',checkpoint_manifest->>'checkpointRef',checkpoint_manifest->>'releaseRef',checkpoint_manifest->>'releaseEpoch',
 checkpoint_manifest->>'symbol',checkpoint_manifest->>'writerId',checkpoint_manifest->>'writerGeneration',
 checkpoint_manifest->>'sourceSequence',checkpoint_manifest->>'bookSequence',checkpoint_manifest->>'sourceSha256',checkpoint_manifest->>'bookSha256')
 IS DISTINCT FROM ('4',chk.checkpoint_ref,chk.release_ref,chk.release_epoch::text,chk.symbol,chk.writer_id,chk.generation::text,
 chk.source_seq::text,chk.book_seq::text,encode(chk.source_digest,'hex'),encode(chk.book_digest,'hex'))
 OR (checkpoint_manifest->>'sourceSequence',checkpoint_manifest->>'bookSequence',checkpoint_manifest->>'sourceSha256',checkpoint_manifest->>'bookSha256')
 IS DISTINCT FROM (d->>'checkpointSequence',d->>'bookSequence',d->>'sourceHeadSha256',d->>'bookHeadSha256')
 OR coalesce(checkpoint_manifest->>'observedUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR coalesce(checkpoint_manifest->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR (checkpoint_manifest->>'observedUnix')::bigint>p.observed_unix
 OR (checkpoint_manifest->>'expiresUnix')::bigint<p.expires_unix
 OR extract(epoch FROM chk.approved_until)<>(checkpoint_manifest->>'expiresUnix')::bigint
 THEN RAISE EXCEPTION 'exact independently signed checkpoint fields mismatch' USING ERRCODE='P8701'; END IF;
 -- Singleton BI2X-only custody; common old/new writer lock was taken above.
 -- Lock native source row before any custody revision or current Book read.
 -- Actual old held authority must be inactive under the shared lane fence.
 PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep)
 ORDER BY x.symbol FOR UPDATE;
 SELECT * INTO s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book)
 AND (x.writer_id,x.generation,x.token_digest)=(writer,gen,lease_hash) AND x.active
 AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active
 AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exclusive current dedicated writer lease required' USING ERRCODE='P8701'; END IF;
 marked:=bitdx_v2_authority.require_bi2x_atomic_v4_mark(p,s,false);
 IF (marked.mark_signer_ref,marked.mark_key_digest,marked.mark_digest,sha256(marked.mark_signature))
 IS DISTINCT FROM (mark_signer,mark_key,mark_message_hash,mark_signature_hash)
 OR (s.reader_issuer_key_digest,marked.reader_lease_digest) IS DISTINCT FROM (reader_issuer_key,reader_lease_hash)
 OR marked.mark_signer_ref IN(auth.owner_signer_ref,auth.policy_signer_ref,chk.independent_signer_ref)
 OR marked.mark_key_digest IN(auth.owner_key_digest,auth.policy_key_digest,chk.signer_public_key_digest,s.reader_issuer_key_digest)
 OR s.reader_issuer_key_digest IN(auth.owner_key_digest,auth.policy_key_digest,chk.signer_public_key_digest)
 THEN RAISE EXCEPTION 'independent BI2X marked signature not current protected proof' USING ERRCODE='P8701'; END IF;
 SELECT * INTO identity_row FROM bitdx_v2_authority.bi2x_mode_identity_v4 WHERE order_id=p.order_id;
 IF FOUND THEN
  IF identity_row.protocol_version<>4 OR identity_row.v4_plan_ref<>p.plan_ref OR identity_row.source_digest<>plan_hash
  THEN RAISE EXCEPTION 'cross-mode or changed plan identity; reconcile' USING ERRCODE='P8701'; END IF;
  SELECT o.outcome_bytes INTO result_bytes FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes o JOIN bitdx_v2_authority.bi2x_atomic_v4_witness w USING(plan_ref)
  WHERE o.plan_ref=p.plan_ref AND o.order_id=p.order_id AND o.plan_digest=plan_hash AND o.outcome_digest=sha256(o.outcome_bytes)
  AND (w.plan_digest,w.outcome_digest,w.tx_id)=(o.plan_digest,o.outcome_digest,o.tx_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'unresolved dedicated identity; reconcile' USING ERRCODE='P8701'; END IF;
  -- Exact original replay only. This does not assert that the old post
  -- snapshot is the current Book or that publication was delivered.
  RETURN result_bytes;
 END IF;
 PERFORM bitdx_v2_authority.require_bi2x_atomic_v4_mark(p,s,true);
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE order_id=p.order_id)
 THEN RAISE EXCEPTION 'existing ordinary/held admission; no fresh BI2X identity' USING ERRCODE='P8701'; END IF;
 IF (p.writer_id,p.generation) IS DISTINCT FROM (writer,gen) OR p.expires_unix<=extract(epoch FROM clock_timestamp())
 OR p.observed_unix>extract(epoch FROM clock_timestamp()) OR auth.approved_until<=clock_timestamp()
 OR coalesce(i->>'notBeforeUnix','') !~ '^[1-9][0-9]{0,11}$' OR coalesce(i->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR (i->>'notBeforeUnix')::bigint>p.observed_unix OR (i->>'expiresUnix')::bigint<p.expires_unix OR d->>'version' IS DISTINCT FROM '4' OR i->>'version' IS DISTINCT FROM '4'
 OR i->>'marginMode' IS DISTINCT FROM 'ISOLATED' OR i->>'reduceOnly' IS DISTINCT FROM 'false'
 OR i->>'lotId' IS DISTINCT FROM '' OR i->>'lotVersion' IS DISTINCT FROM '0' OR i->>'lotSide' IS DISTINCT FROM '' OR i->>'lotQtyRaw' IS DISTINCT FROM '0'
 THEN RAISE EXCEPTION 'dedicated opening-only current plan required' USING ERRCODE='P8701'; END IF;
 side_arg:=i->>'side'; mode_arg:=i->>'orderType'; tif:=i->>'timeInForce';
 qty:=(i->>'qtyRaw')::bigint; lim:=(i->>'limitPriceRaw')::bigint; cap:=(i->>'maxPriceRaw')::bigint;
 bound:=(i->>'marketWorstPriceRaw')::bigint; lev:=(i->>'leverage')::bigint; post_only:=(i->>'postOnly')::boolean;
 refusal:=d->>'refusalReason';
 IF side_arg IS NULL OR side_arg NOT IN('LONG','SHORT') OR qty IS NULL OR qty<1 OR lev IS NULL OR lev NOT BETWEEN 1 AND 50 OR cap IS NULL OR cap<1
 OR refusal IS NULL OR post_only IS NULL OR tif IS NULL OR mode_arg IS NULL OR jsonb_typeof(d->'fills') IS DISTINCT FROM 'array'
 OR jsonb_array_length(d->'fills')>64 OR jsonb_array_length(maker_proofs)<>jsonb_array_length(d->'fills') OR (post_only AND (mode_arg<>'LIMIT' OR tif<>'GTC'))
 OR (NOT post_only AND tif NOT IN('IOC','FOK','GTC')) OR (tif='GTC' AND mode_arg<>'LIMIT')
 THEN RAISE EXCEPTION 'invalid dedicated order mode' USING ERRCODE='P8703'; END IF;
 IF mode_arg='LIMIT' THEN
  IF lim IS NULL OR lim<1 OR bound IS DISTINCT FROM 0::bigint OR cap<lim OR (side_arg='LONG' AND cap<>lim)
  THEN RAISE EXCEPTION 'invalid approved limit bounds' USING ERRCODE='P8703'; END IF;
  bound:=lim;
 ELSIF mode_arg='MARKET' THEN
  IF tif<>'IOC' OR lim IS DISTINCT FROM 0::bigint OR bound IS NULL OR bound<1 OR cap<bound OR (side_arg='LONG' AND cap<>bound)
  THEN RAISE EXCEPTION 'invalid explicitly capped market bounds' USING ERRCODE='P8703'; END IF;
 ELSE RAISE EXCEPTION 'unsupported dedicated type' USING ERRCODE='P8703'; END IF;
 SELECT * INTO pol FROM bitdx_v2_authority.bi2x_atomic_v4_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref)=(rel,ep,book,i->>'policyRef')
 AND encode(z.policy_digest,'hex')=i->>'policySha256' AND z.active AND z.approved_until>clock_timestamp() FOR SHARE;
 IF NOT FOUND OR lev>pol.max_leverage OR pol.maintenance_rate>99999999/lev
 OR (mode_arg='MARKET' AND NOT pol.allow_market) OR (tif='IOC' AND NOT pol.allow_ioc)
 OR (tif='FOK' AND NOT pol.allow_fok) OR (post_only AND NOT pol.allow_post_only) OR (tif='GTC' AND NOT post_only AND NOT pol.allow_resting_gtc)
 THEN RAISE EXCEPTION 'independent specific zero-fee mode policy unavailable' USING ERRCODE='P8701'; END IF;

 -- Every affected account is locked before any mutation; all makers' plan
 -- CAS values refer to the same actual pre-state (including shared owners).
 PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_custody c WHERE (c.release_ref,c.release_epoch)=(rel,ep)
 AND (c.owner_id=p.account_id OR c.owner_id IN(SELECT el->>'makerOwnerId' FROM jsonb_array_elements(d->'fills') el))
 ORDER BY c.owner_id FOR UPDATE;
 SELECT * INTO co FROM bitdx_v2_authority.bi2x_atomic_v4_custody c WHERE (c.release_ref,c.release_epoch,c.owner_id)=(rel,ep,p.account_id);
 IF NOT FOUND OR co.custody_ref IS DISTINCT FROM i->>'custodyRef' OR co.revision::text IS DISTINCT FROM i->>'custodyVersion'
 OR encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(co),'hex') IS DISTINCT FROM i->>'custodySha256'
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_lots l WHERE (l.release_ref,l.release_epoch,l.symbol,l.owner_id)=(rel,ep,book,p.account_id) AND l.side<>side_arg)
 THEN RAISE EXCEPTION 'dedicated owner custody or opposite position mismatch' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(co);
 pre_s:=s.source_seq;pre_b:=s.book_seq;
 pre_book:=bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,book,pre_b);
 pre_source:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(pre_book));
 SELECT * INTO chk FROM bitdx_v2_authority.bi2x_atomic_v4_checkpoint c WHERE c.checkpoint_ref=p.checkpoint_ref
 AND (c.release_ref,c.release_epoch,c.symbol,c.writer_id,c.generation,c.source_seq,c.book_seq)=(rel,ep,book,writer,gen,pre_s,pre_b)
 AND c.source_digest=sha256(pre_source) AND c.book_digest=sha256(pre_book) AND c.approved_until>clock_timestamp();
 IF NOT FOUND OR pre_s::text IS DISTINCT FROM d->>'checkpointSequence' OR pre_b::text IS DISTINCT FROM d->>'bookSequence'
 OR encode(sha256(pre_source),'hex') IS DISTINCT FROM d->>'sourceHeadSha256' OR encode(sha256(pre_book),'hex') IS DISTINCT FROM d->>'bookHeadSha256'
 THEN RAISE EXCEPTION 'current independently approved dedicated source and Book required' USING ERRCODE='P8701'; END IF;
 -- Preserve the exact pre projections for all release-wide accounts' Books.
 FOR ss IN SELECT * FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex'));
 END LOOP;
 -- The authoritative Book, not a caller's ranking, determines every maker
 -- and whether a post-only or FOK refusal is actually supported.
 SELECT o.limit_raw INTO best FROM bitdx_v2_authority.bi2x_atomic_v4_orders o
 WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN') AND o.side<>side_arg
 ORDER BY CASE WHEN side_arg='LONG' THEN o.limit_raw ELSE -o.limit_raw END,o.created_ns,o.order_id LIMIT 1;
 best:=coalesce(best,0);
 left_q:=qty;
 IF post_only OR tif='GTC' THEN
  cross_flag:=best>0 AND ((side_arg='LONG' AND best<=bound) OR (side_arg='SHORT' AND best>=bound));
  IF cross_flag AND NOT post_only THEN RAISE EXCEPTION 'BI2X noncrossing GTC cannot execute crossing order' USING ERRCODE='P8701'; END IF;
  IF cross_flag THEN actual_refusal:='POST_ONLY_CROSS'; END IF;
  IF best::text IS DISTINCT FROM d->>'bestOpposingPriceRaw' OR d->>'matchableQtyRaw' IS DISTINCT FROM '0'
  OR jsonb_array_length(d->'fills')<>0 THEN RAISE EXCEPTION 'post-only current Book decision changed' USING ERRCODE='P8701'; END IF;
 ELSE
  IF d->>'bestOpposingPriceRaw' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'invalid immediate Book projection' USING ERRCODE='P8703'; END IF;
  FOR m IN SELECT * FROM bitdx_v2_authority.bi2x_atomic_v4_orders o
   WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN') AND o.side<>side_arg
   ORDER BY CASE WHEN side_arg='LONG' THEN o.limit_raw ELSE -o.limit_raw END,o.created_ns,o.order_id FOR UPDATE LOOP
   EXIT WHEN left_q=0 OR (side_arg='LONG' AND m.limit_raw>bound) OR (side_arg='SHORT' AND m.limit_raw<bound);
   IF m.limit_raw>cap OR m.owner_id=p.account_id OR index_arg>=64 THEN RAISE EXCEPTION 'dedicated price cap, self-cross or plan capacity exceeded' USING ERRCODE='P8701'; END IF;
   fill_qty:=least(left_q,m.remaining_raw);
   IF fill_qty<1 THEN RAISE EXCEPTION 'invalid native maker remainder' USING ERRCODE='P8701'; END IF;
   IF refusal='' THEN
    f:=d->'fills'->index_arg;
    SELECT * INTO mc FROM bitdx_v2_authority.bi2x_atomic_v4_custody c WHERE (c.release_ref,c.release_epoch,c.owner_id)=(rel,ep,m.owner_id);
    SELECT * INTO mp FROM bitdx_v2_authority.bi2x_atomic_v4_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref)=(rel,ep,book,m.policy_ref)
     AND z.active AND z.approved_until>clock_timestamp() FOR SHARE;
    IF f IS NULL OR mc.owner_id IS NULL OR mp.policy_ref IS NULL OR m.policy_digest<>mp.policy_digest OR m.limit_raw>m.max_price_raw OR m.leverage>mp.max_leverage OR mp.maintenance_rate>99999999/m.leverage
    OR (m.order_id,m.owner_id,m.version::text,mc.revision::text,encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(mc),'hex'),encode(m.policy_digest,'hex'),
      m.side,m.remaining_raw::text,m.limit_raw::text,fill_qty::text)
      IS DISTINCT FROM (f->>'makerOrderId',f->>'makerOwnerId',f->>'makerOrderVersion',f->>'makerCustodyVersion',f->>'makerCustodySha256',
       f->>'makerPolicySha256',f->>'makerSide',f->>'makerAvailableQtyRaw',f->>'priceRaw',f->>'qtyRaw')
    OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_lots l WHERE (l.release_ref,l.release_epoch,l.symbol,l.owner_id)=(rel,ep,book,m.owner_id) AND l.side<>m.side)
    THEN RAISE EXCEPTION 'exact current maker plan, custody or policy mismatch' USING ERRCODE='P8701'; END IF;
    PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(mc);
    a:=bitdx_v2_authority.bi2x_atomic_v4_check_effect(p,f->'effect','execute',m.order_id,m.owner_id,m.version,mc.revision,
     f->>'tradeId',f->>'evidenceId',f->>'evidenceSha256',fill_qty,m.limit_raw);
    mpf:=maker_proofs->index_arg;
    IF (mpf->>'effectId',mpf->>'makerOwnerId',mpf->>'signerRef',mpf->>'keySha256',mpf->>'signatureSha256')
     IS DISTINCT FROM (a.effect_id,m.owner_id,a.maker_signer_ref,encode(a.maker_key_digest,'hex'),encode(sha256(a.maker_signature),'hex'))
    OR a.maker_signer_ref IN(chk.independent_signer_ref,marked.mark_signer_ref) OR a.maker_key_digest IN(chk.signer_public_key_digest,marked.mark_key_digest,s.reader_issuer_key_digest)
    OR a.maker_consent_digest<>sha256(convert_to('BITDX_FUTURES_BI2X_ATOMIC_MAKER_PLAN_V1'||chr(10)||a.effect_id||chr(10)||m.owner_id||chr(10),'UTF8')||raw_plan)
    THEN RAISE EXCEPTION 'exact independent maker plan consent unavailable' USING ERRCODE='P8701'; END IF;
   END IF;
   left_q:=left_q-fill_qty;
   index_arg:=index_arg+1;
  END LOOP;
  matching_qty:=qty-left_q;
  IF tif='FOK' AND left_q>0 THEN actual_refusal:='FOK_UNFILLABLE'; END IF;
  IF matching_qty::text IS DISTINCT FROM d->>'matchableQtyRaw' OR
   (actual_refusal='' AND index_arg<>jsonb_array_length(d->'fills'))
   OR (actual_refusal<>'' AND jsonb_array_length(d->'fills')<>0)
  THEN RAISE EXCEPTION 'current FIFO fill plan differs from approved atomic plan' USING ERRCODE='P8701'; END IF;
 END IF;
 IF refusal IS DISTINCT FROM actual_refusal THEN RAISE EXCEPTION 'actual atomic disposition differs from approved plan' USING ERRCODE='P8701'; END IF;
 -- Claim the shared namespace in the original transaction. A cross-mode
 -- collision refuses the whole transaction; the marker alone is no outcome.
 INSERT INTO bitdx_v2_authority.bi2x_mode_identity_v4
 VALUES(p.order_id,rel,ep,book,p.account_id,p.client_order_id,4,plan_hash,writer,gen,NULL,p.plan_ref) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'dedicated order identity already claimed' USING ERRCODE='P8701'; END IF;
 IF refusal<>'' THEN
  IF d->'reserve' IS DISTINCT FROM 'null'::jsonb OR d->'remainder' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'no-effect refusal cannot contain reserve or remainder' USING ERRCODE='P8701'; END IF;
  outcome_kind:='REFUSED';
 ELSE
  SELECT * INTO g FROM bitdx_v2_authority.bi2x_atomic_v4_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book)
   AND z.active AND z.expires_at>clock_timestamp() AND z.publisher_role='bitdx_futures_bi2x_atomic_publication_caller' AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_bi2x_atomic_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_bi2x_atomic_v4_publication_v1(text,bigint,text,bigint,bytea,bigint)','EXECUTE')) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated approved publication destination unavailable' USING ERRCODE='P8701'; END IF;
  a:=bitdx_v2_authority.bi2x_atomic_v4_check_effect(p,d->'reserve','reserve','','',0,0,'','','',qty,cap);
  SELECT * INTO STRICT hold_result FROM bitdx_v2_authority.bi2x_atomic_v4_hold(qty,cap,lev,pol.reserve_rate,false);
  reserve_hold:=hold_result.risk::numeric+hold_result.fee;
  IF co.held_raw+reserve_hold>co.total_raw OR co.revision=9223372036854775807
  THEN RAISE EXCEPTION 'dedicated opening reservation is not funded' USING ERRCODE='P8702'; END IF;
  SELECT greatest(floor(extract(epoch FROM clock_timestamp())*1000000000),coalesce(max(o.created_ns)::numeric+1,1))::bigint INTO created_ns FROM bitdx_v2_authority.bi2x_atomic_v4_orders o WHERE (o.release_ref,o.release_epoch,o.symbol)=(rel,ep,book);
  INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_orders VALUES(p.order_id,p.plan_ref,rel,ep,book,p.account_id,p.client_order_id,side_arg,
   pol.policy_ref,pol.policy_digest,tif,lim,cap,lev,qty,0,qty,0,hold_result.risk,hold_result.fee,created_ns,1,'OPEN');
  UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody SET held_raw=held_raw+reserve_hold,revision=revision+1 WHERE (release_ref,release_epoch,owner_id)=(rel,ep,p.account_id) RETURNING * INTO co;
  PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(co);
  reserve_json:=bitdx_v2_authority.bi2x_atomic_v4_record_receipt(p,a,1);
  -- Each already checked leg executes against its actual locked native order,
  -- and the taker is never made visible to another transaction mid-plan.
  FOR f IN SELECT el FROM jsonb_array_elements(d->'fills') el LOOP
   SELECT * INTO STRICT m FROM bitdx_v2_authority.bi2x_atomic_v4_orders o WHERE o.order_id=f->>'makerOrderId' FOR UPDATE;
   fill_qty:=(f->>'qtyRaw')::bigint;
   IF m.version::text IS DISTINCT FROM f->>'makerOrderVersion' OR m.remaining_raw::text IS DISTINCT FROM f->>'makerAvailableQtyRaw'
   THEN RAISE EXCEPTION 'locked native maker version changed' USING ERRCODE='P8701'; END IF;
   a:=bitdx_v2_authority.bi2x_atomic_v4_check_effect(p,f->'effect','execute',m.order_id,m.owner_id,m.version,
    (f->>'makerCustodyVersion')::bigint,f->>'tradeId',f->>'evidenceId',f->>'evidenceSha256',fill_qty,m.limit_raw);
   PERFORM bitdx_v2_authority.bi2x_atomic_v4_apply_leg(m.order_id,a.effect_id,a.trade_id,a.evidence_id,fill_qty,m.limit_raw);
   PERFORM bitdx_v2_authority.bi2x_atomic_v4_apply_leg(p.order_id,a.effect_id,a.trade_id,a.evidence_id,fill_qty,m.limit_raw);
   SELECT * INTO STRICT taker_order FROM bitdx_v2_authority.bi2x_atomic_v4_orders WHERE order_id=p.order_id;
   IF filled>0 THEN fills_json:=fills_json||','; END IF;
   fills_json:=fills_json||bitdx_v2_authority.bi2x_atomic_v4_record_receipt(p,a,taker_order.version);
   filled:=filled+fill_qty;
  END LOOP;
  SELECT * INTO STRICT taker_order FROM bitdx_v2_authority.bi2x_atomic_v4_orders WHERE order_id=p.order_id FOR UPDATE;
  IF post_only OR tif='GTC' THEN
   IF filled<>0 OR taker_order.state<>'OPEN' OR taker_order.remaining_raw<>qty OR d->'remainder' IS DISTINCT FROM 'null'::jsonb
   THEN RAISE EXCEPTION 'post-only may only rest an entire untouched order' USING ERRCODE='P8701'; END IF;
   resting:=qty;
  ELSIF taker_order.remaining_raw>0 THEN
   IF tif<>'IOC' THEN RAISE EXCEPTION 'FOK cannot commit residue' USING ERRCODE='P8701'; END IF;
   canceled:=taker_order.remaining_raw;
   a:=bitdx_v2_authority.bi2x_atomic_v4_check_effect(p,d->'remainder','cancel','','',0,0,'','','',canceled,0);
   SELECT * INTO STRICT co FROM bitdx_v2_authority.bi2x_atomic_v4_custody WHERE (release_ref,release_epoch,owner_id)=(rel,ep,p.account_id) FOR UPDATE;
   PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(co);
   IF taker_order.version=9223372036854775807 OR co.revision=9223372036854775807 THEN RAISE EXCEPTION 'dedicated remainder version exhausted' USING ERRCODE='P8701'; END IF;
   UPDATE bitdx_v2_authority.bi2x_atomic_v4_orders SET state='CANCELED',remaining_raw=0,canceled_raw=canceled,risk_raw=0,fee_raw=0,version=version+1 WHERE order_id=p.order_id;
   UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody SET held_raw=held_raw-taker_order.risk_raw-taker_order.fee_raw,revision=revision+1 WHERE (release_ref,release_epoch,owner_id)=(rel,ep,p.account_id) RETURNING * INTO co;
   PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(co);
   remainder_json:=bitdx_v2_authority.bi2x_atomic_v4_record_receipt(p,a,taker_order.version+1);
  ELSIF d->'remainder' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'unexpected terminal remainder spec' USING ERRCODE='P8701'; END IF;
  IF filled::numeric+canceled+resting<>qty THEN RAISE EXCEPTION 'dedicated exact order quantity conservation failed' USING ERRCODE='P8701'; END IF;
  outcome_kind:='COMMITTED'; commit_ref:='atomic-'||encode(plan_hash,'hex');
 END IF;
 fills_json:=fills_json||']';
 -- Recheck time before formatting original receipt/outcome bytes. Actual
 -- deferred end-of-transaction checks below protect the controlled executor.
 PERFORM bitdx_v2_authority.require_bi2x_atomic_v4_mark(p,s,true);
 decision_unix:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF decision_unix>=p.expires_unix OR chk.approved_until<=clock_timestamp() OR pol.approved_until<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated original approval expired' USING ERRCODE='P8701'; END IF;
 evidence_hash:=sha256(convert_to(jsonb_build_object('planSha256',encode(plan_hash,'hex'),'txId',pg_current_xact_id()::text,
 'preSourceSha256',encode(sha256(pre_source),'hex'),'preBookSha256',encode(sha256(pre_book),'hex'),
 'receiptDigests',(SELECT coalesce(jsonb_agg(encode(r.receipt_digest,'hex') ORDER BY r.effect_id),'[]'::jsonb)
 FROM bitdx_v2_authority.bi2x_atomic_v4_receipts r WHERE r.plan_ref=p.plan_ref),'decision',outcome_kind)::text,'UTF8'));
 result_bytes:=convert_to('{"version":1,"custodyLane":"BI2X_ONLY","outcome":{"version":4,"planSha256":'||to_json(encode(plan_hash,'hex'))::text||',"outcome":'||to_json(outcome_kind)::text||
 ',"refusalReason":'||to_json(refusal)::text||',"decisionUnix":'||decision_unix::text||',"writerGeneration":'||gen::text||
 ',"filledRaw":'||filled::text||',"canceledRaw":'||canceled::text||',"restingRaw":'||resting::text||
 ',"reserve":'||reserve_json||',"fills":'||fills_json||',"remainder":'||remainder_json||',"lot":null,"atomicCommitRef":'||to_json(commit_ref)::text||
 ',"decisionEvidenceSha256":'||to_json(encode(evidence_hash,'hex'))::text||'}}','UTF8');
 result_hash:=sha256(result_bytes);
 INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_outcomes VALUES(p.plan_ref,p.order_id,plan_hash,result_bytes,result_hash,outcome_kind,pg_current_xact_id());
 IF outcome_kind='COMMITTED' THEN
  IF s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated outbox exhausted' USING ERRCODE='P8701'; END IF;
  event_raw:=convert_to(jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','kind','owner-mode-outcome','releaseRef',rel,'releaseEpoch',ep,'symbol',book,
  'destination',g.destination,'planSha256',encode(plan_hash,'hex'),'outcomeSha256',encode(result_hash,'hex'),'writerId',writer,'writerGeneration',gen)::text,'UTF8');
  INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_outbox VALUES(p.plan_ref,rel,ep,book,s.outbox_seq+1,g.destination,g.grant_epoch,plan_hash,result_hash,event_raw,sha256(event_raw),pg_current_xact_id());
  UPDATE bitdx_v2_authority.bi2x_atomic_v4_scope x SET outbox_seq=outbox_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  IF ss.source_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated source sequence exhausted' USING ERRCODE='P8701'; END IF;
  IF before_books->>ss.symbol IS DISTINCT FROM encode(sha256(bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex') THEN
   IF ss.book_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated Book sequence exhausted' USING ERRCODE='P8701'; END IF;
   UPDATE bitdx_v2_authority.bi2x_atomic_v4_scope x SET source_seq=source_seq+1,book_seq=book_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol);
  ELSE UPDATE bitdx_v2_authority.bi2x_atomic_v4_scope x SET source_seq=source_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol); END IF;
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 post_book:=bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,book,s.book_seq);
 post_source:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(post_book));
 INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_witness VALUES(p.plan_ref,plan_hash,result_hash,pg_current_xact_id(),pre_s,pre_b,sha256(pre_source),sha256(pre_book),
 s.source_seq,s.book_seq,post_source,post_book,sha256(post_source),sha256(post_book));
 RETURN result_bytes;
END $execute$;

-- This deferred controlled-normal-executor constraint does not attest a
-- wall-clock instant after COMMIT or arbitrary SET CONSTRAINTS statements.
-- Every BI2X V4 identity must have its own original same-transaction decision
-- and witness. Replay can never create new effect rows or outbox bytes.
CREATE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_commit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.bi2x_mode_plan_intake_v4%ROWTYPE; o bitdx_v2_authority.bi2x_atomic_v4_outcomes%ROWTYPE;
 w bitdx_v2_authority.bi2x_atomic_v4_witness%ROWTYPE; s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; g bitdx_v2_authority.bi2x_atomic_v4_outbox%ROWTYPE;
 c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;
BEGIN
 IF NEW.protocol_version=2 THEN RETURN NULL; END IF;
 IF NEW.protocol_version<>4 THEN RAISE EXCEPTION 'exact BI2X identity lineage required' USING ERRCODE='P8701'; END IF;
 IF session_user<>'bitdx_futures_bi2x_atomic_plan_executor' OR current_setting('transaction_isolation')<>'serializable'
 THEN RAISE EXCEPTION 'dedicated controlled executor required at deferred check' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_mode_plan_intake_v4 WHERE plan_ref=NEW.v4_plan_ref;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.symbol)
 AND (x.writer_id,x.generation)=(NEW.writer_id,NEW.generation) AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 PERFORM bitdx_v2_authority.require_bi2x_atomic_v4_mark(p,s,true);
 SELECT * INTO STRICT o FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes WHERE plan_ref=p.plan_ref AND order_id=NEW.order_id AND plan_digest=NEW.source_digest AND tx_id=pg_current_xact_id();
 SELECT * INTO STRICT w FROM bitdx_v2_authority.bi2x_atomic_v4_witness WHERE plan_ref=p.plan_ref AND plan_digest=o.plan_digest AND outcome_digest=o.outcome_digest AND tx_id=o.tx_id;
 IF p.expires_unix<=extract(epoch FROM clock_timestamp()) OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_plan_authority a WHERE a.plan_ref=p.plan_ref AND a.plan_digest=p.plan_digest AND a.approved_until>clock_timestamp()) OR (s.source_seq,s.book_seq) IS DISTINCT FROM (w.post_source_seq,w.post_book_seq)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_checkpoint k WHERE k.checkpoint_ref=p.checkpoint_ref
  AND (k.release_ref,k.release_epoch,k.symbol,k.writer_id,k.generation,k.source_seq,k.book_seq,k.source_digest,k.book_digest)
  =(s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,w.pre_source_seq,w.pre_book_seq,w.pre_source_digest,w.pre_book_digest)
  AND k.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_receipts r JOIN bitdx_v2_authority.bi2x_atomic_v4_effect_approvals a USING(effect_id)
  WHERE r.plan_ref=p.plan_ref AND (r.tx_id<>o.tx_id OR a.approved_until<=clock_timestamp()))
 THEN RAISE EXCEPTION 'dedicated original evidence expired or changed before deferred check' USING ERRCODE='P8701'; END IF;
 -- Policy row locks do not freeze clock_timestamp. Recheck the exact
 -- selected taker and maker policy at the controlled deferred boundary.
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_policy z WHERE
 (z.release_ref,z.release_epoch,z.symbol,z.policy_ref,encode(z.policy_digest,'hex'))=(p.release_ref,p.release_epoch,p.symbol,
 convert_from(p.plan_bytes,'UTF8')::jsonb->'plan'->'intent'->>'policyRef',convert_from(p.plan_bytes,'UTF8')::jsonb->'plan'->'intent'->>'policySha256')
 AND z.active AND z.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM jsonb_array_elements(convert_from(p.plan_bytes,'UTF8')::jsonb->'plan'->'fills') f
 WHERE NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_orders m JOIN bitdx_v2_authority.bi2x_atomic_v4_policy z
 ON (z.release_ref,z.release_epoch,z.symbol,z.policy_ref)=(m.release_ref,m.release_epoch,m.symbol,m.policy_ref)
 WHERE (m.order_id,m.owner_id,m.release_ref,m.release_epoch,m.symbol)=(f->>'makerOrderId',f->>'makerOwnerId',p.release_ref,p.release_epoch,p.symbol)
 AND z.policy_digest=m.policy_digest AND encode(z.policy_digest,'hex')=f->>'makerPolicySha256' AND z.active AND z.approved_until>clock_timestamp()))
 THEN RAISE EXCEPTION 'dedicated original policy expired or changed before deferred check' USING ERRCODE='P8701'; END IF;
 IF o.outcome='COMMITTED' THEN
  SELECT * INTO STRICT g FROM bitdx_v2_authority.bi2x_atomic_v4_outbox WHERE plan_ref=p.plan_ref AND plan_digest=o.plan_digest AND outcome_digest=o.outcome_digest AND tx_id=o.tx_id;
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_publication_grants a WHERE (a.release_ref,a.release_epoch,a.symbol,a.destination,a.grant_epoch)
    =(g.release_ref,g.release_epoch,g.symbol,g.destination,g.grant_epoch) AND a.publisher_role='bitdx_futures_bi2x_atomic_publication_caller' AND a.active AND a.expires_at>clock_timestamp() AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_bi2x_atomic_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_bi2x_atomic_v4_publication_v1(text,bigint,text,bigint,bytea,bigint)','EXECUTE')))
  THEN RAISE EXCEPTION 'dedicated publication grant expired before deferred check' USING ERRCODE='P8701'; END IF;
 ELSIF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_receipts WHERE plan_ref=p.plan_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_outbox WHERE plan_ref=p.plan_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_orders WHERE plan_ref=p.plan_ref)
 THEN RAISE EXCEPTION 'no-effect refusal contains native effects' USING ERRCODE='P8701'; END IF;
 -- Reconcile the actual dedicated balances of the affected owners. Totals
 -- were never changed by this opening executor.
 FOR c IN SELECT x.* FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch)=(p.release_ref,p.release_epoch)
 AND (x.owner_id=p.account_id OR x.owner_id IN(SELECT f->>'makerOwnerId' FROM jsonb_array_elements(convert_from(p.plan_bytes,'UTF8')::jsonb->'plan'->'fills') f))
 LOOP PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(c); END LOOP;
 IF w.post_book_bytes IS DISTINCT FROM bitdx_v2_authority.bi2x_atomic_v4_book_image(s.release_ref,s.release_epoch,s.symbol,s.book_seq)
 OR w.post_source_bytes IS DISTINCT FROM bitdx_v2_authority.bi2x_atomic_v4_source_image(s,w.post_book_digest)
 THEN RAISE EXCEPTION 'dedicated post-state witness changed before deferred check' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER bi2x_atomic_v4_commit AFTER INSERT ON bitdx_v2_authority.bi2x_mode_identity_v4
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_commit();

-- Original outcome/witness and independently observed current heads from a
-- single read-only snapshot. This function does not sign, restore or publish.
CREATE FUNCTION bitdx_v2_authority.read_bi2x_atomic_v4_outcome_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,plan_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; o bitdx_v2_authority.bi2x_atomic_v4_outcomes%ROWTYPE;
 w bitdx_v2_authority.bi2x_atomic_v4_witness%ROWTYPE; b bytea; src bytea;
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' OR session_user<>'bitdx_futures_bi2x_atomic_recovery_reader' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'on' OR lease_hash IS NULL OR octet_length(lease_hash)<>32
 OR plan_hash IS NULL OR octet_length(plan_hash)<>32 THEN RAISE EXCEPTION 'dedicated recovery role required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exclusive current dedicated recovery scope required' USING ERRCODE='P8701'; END IF;
 SELECT x.* INTO o FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes x JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(rel,ep,book) AND x.plan_digest=plan_hash AND x.outcome_digest=sha256(x.outcome_bytes);
 IF NOT FOUND THEN RAISE EXCEPTION 'original atomic outcome unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO w FROM bitdx_v2_authority.bi2x_atomic_v4_witness x WHERE x.plan_ref=o.plan_ref
 AND (x.plan_digest,x.outcome_digest,x.tx_id)=(o.plan_digest,o.outcome_digest,o.tx_id)
 AND x.post_source_digest=sha256(x.post_source_bytes) AND x.post_book_digest=sha256(x.post_book_bytes);
 IF NOT FOUND THEN RAISE EXCEPTION 'original atomic witness unavailable' USING ERRCODE='P8701'; END IF;
 b:=bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,book,s.book_seq);
 src:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(b));
 RETURN jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,
 'planSha256',encode(o.plan_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex'),'outcomeBytes',replace(encode(o.outcome_bytes,'base64'),E'\n',''),
 'preSourceSequence',w.pre_source_seq,'preBookSequence',w.pre_book_seq,'preSourceSha256',encode(w.pre_source_digest,'hex'),'preBookSha256',encode(w.pre_book_digest,'hex'),
 'postSourceSequence',w.post_source_seq,'postBookSequence',w.post_book_seq,'postSourceSha256',encode(w.post_source_digest,'hex'),'postBookSha256',encode(w.post_book_digest,'hex'),
 'postSourceBytes',replace(encode(w.post_source_bytes,'base64'),E'\n',''),'postBookBytes',replace(encode(w.post_book_bytes,'base64'),E'\n',''),
 'currentSourceSequence',s.source_seq,'currentBookSequence',s.book_seq,'currentSourceSha256',encode(sha256(src),'hex'),'currentBookSha256',encode(sha256(b),'hex'));
END $read$;

-- Fixed publication reader. Original bytes only, no claims of broker ACK.
CREATE FUNCTION bitdx_v2_authority.read_bi2x_atomic_v4_publication_v1(rel text,ep bigint,book text,grant_gen bigint,grant_hash bytea,dispatch bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $publication$
DECLARE g bitdx_v2_authority.bi2x_atomic_v4_publication_grants%ROWTYPE; o bitdx_v2_authority.bi2x_atomic_v4_outbox%ROWTYPE;
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' OR session_user<>'bitdx_futures_bi2x_atomic_publication_caller' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'on' OR grant_hash IS NULL OR octet_length(grant_hash)<>32 OR dispatch IS NULL OR dispatch<1
 THEN RAISE EXCEPTION 'dedicated publication reader required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO g FROM bitdx_v2_authority.bi2x_atomic_v4_publication_grants x WHERE (x.release_ref,x.release_epoch,x.symbol,x.grant_epoch,x.grant_digest)=(rel,ep,book,grant_gen,grant_hash)
 AND x.publisher_role=session_user AND x.active AND x.expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'current publication grant required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO o FROM bitdx_v2_authority.bi2x_atomic_v4_outbox x WHERE (x.release_ref,x.release_epoch,x.symbol,x.dispatch_no,x.destination,x.grant_epoch)=(rel,ep,book,dispatch,g.destination,grant_gen)
 AND x.event_digest=sha256(x.event_bytes);
 IF NOT FOUND THEN RAISE EXCEPTION 'original publication event unavailable' USING ERRCODE='P8701'; END IF;
 RETURN jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'dispatchNo',dispatch,'destination',o.destination,
 'grantEpoch',grant_gen,'planSha256',encode(o.plan_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex'),
 'eventSha256',encode(o.event_digest,'hex'),'eventBytes',replace(encode(o.event_bytes,'base64'),E'\n',''));
END $publication$;

REVOKE ALL ON TABLE bitdx_v2_authority.bi2x_mode_plan_intake_v4,bitdx_v2_authority.bi2x_atomic_v4_reader_lease,bitdx_v2_authority.bi2x_atomic_v4_mark_proof,bitdx_v2_authority.bi2x_atomic_v4_scope,bitdx_v2_authority.bi2x_atomic_v4_checkpoint,bitdx_v2_authority.bi2x_atomic_v4_policy,
 bitdx_v2_authority.bi2x_atomic_v4_custody,bitdx_v2_authority.bi2x_atomic_v4_orders,bitdx_v2_authority.bi2x_atomic_v4_lots,
 bitdx_v2_authority.bi2x_atomic_v4_plan_authority,bitdx_v2_authority.bi2x_atomic_v4_effect_approvals,bitdx_v2_authority.bi2x_atomic_v4_receipts,bitdx_v2_authority.bi2x_atomic_v4_outcomes,
 bitdx_v2_authority.bi2x_atomic_v4_publication_grants,bitdx_v2_authority.bi2x_atomic_v4_outbox,bitdx_v2_authority.bi2x_atomic_v4_witness FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_bi2x_mode_plan_intake_v4(),bitdx_v2_authority.guard_bi2x_atomic_v4_reader_lease(),bitdx_v2_authority.check_bi2x_atomic_v4_reader_lease_bytes(),bitdx_v2_authority.require_bi2x_atomic_v4_mark(bitdx_v2_authority.bi2x_mode_plan_intake_v4,bitdx_v2_authority.bi2x_atomic_v4_scope,boolean),bitdx_v2_authority.guard_bi2x_atomic_v4_policy(),bitdx_v2_authority.guard_bi2x_atomic_v4_publication_grant(),bitdx_v2_authority.guard_bi2x_atomic_v4_scope(),bitdx_v2_authority.bi2x_atomic_v4_custody_digest(bitdx_v2_authority.bi2x_atomic_v4_custody),
 bitdx_v2_authority.bi2x_atomic_v4_book_image(text,bigint,text,bigint),bitdx_v2_authority.bi2x_atomic_v4_source_image(bitdx_v2_authority.bi2x_atomic_v4_scope,bytea),
 bitdx_v2_authority.bi2x_atomic_v4_hold(bigint,bigint,bigint,bigint,boolean),bitdx_v2_authority.bi2x_atomic_v4_check_custody(bitdx_v2_authority.bi2x_atomic_v4_custody),
 bitdx_v2_authority.bi2x_atomic_v4_apply_leg(text,text,text,text,bigint,bigint),
 bitdx_v2_authority.bi2x_atomic_v4_command_bytes(bitdx_v2_authority.bi2x_mode_plan_intake_v4,text,text,text,text,bigint,text,text,bigint,bigint),
 bitdx_v2_authority.bi2x_atomic_v4_check_effect(bitdx_v2_authority.bi2x_mode_plan_intake_v4,jsonb,text,text,text,bigint,bigint,text,text,text,bigint,bigint),
 bitdx_v2_authority.bi2x_atomic_v4_record_receipt(bitdx_v2_authority.bi2x_mode_plan_intake_v4,bitdx_v2_authority.bi2x_atomic_v4_effect_approvals,bigint),
 bitdx_v2_authority.execute_bi2x_atomic_owner_mode_v4(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea),bitdx_v2_authority.check_bi2x_atomic_v4_commit(),
 bitdx_v2_authority.read_bi2x_atomic_v4_outcome_v1(text,bigint,text,text,bigint,bytea,bytea),
 bitdx_v2_authority.read_bi2x_atomic_v4_publication_v1(text,bigint,text,bigint,bytea,bigint) FROM PUBLIC;
COMMIT;
