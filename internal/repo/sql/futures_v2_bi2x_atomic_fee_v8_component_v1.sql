-- SOURCE ONLY. Distinct BI2X_FEE_V1 / native V8 ledger component.
-- Existing marked BI2X V4 and stock V5 remain strict. No role, funds, policy
-- rates, recipient, custody source, mark or deployment is created here.
-- This file cannot be installed before exact exclusive admission, protected
-- V8 plan/mark/checkpoint adapters, full atomic coordinator/recovery and native QA.
BEGIN;
DO $stop$ BEGIN RAISE EXCEPTION 'UNMOUNTED BI2X FEE V8: complete protected marked-plan/source/settlement integration required' USING ERRCODE='P8701';END $stop$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- Exact prior installed overlap guard must be retained, not replaced.
DO $predecessor$ BEGIN
 IF NOT EXISTS(SELECT FROM pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.guard_bi2x_atomic_lease_overlap_v4()') AND sha256(convert_to(prosrc,'UTF8'))=decode('87d0b83a77155962aa3e9d55507cbf15d356d532e2bf459b1dad13a23efba41f','hex'))
 THEN RAISE EXCEPTION 'BI2X fee predecessor old overlap guard mismatch' USING ERRCODE='P8701';END IF;
END $predecessor$;
-- Fresh fee-exclusive membership, not a migration of existing V4 holdings.
-- The source uses actual BI2X trader custody and its immutable global funding
-- claim, never stock custody. A separate V8 Book and fee recipient ledger.
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_scope(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 approval_ref text NOT NULL CHECK(approval_ref<>''),approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 approved_until timestamptz NOT NULL,active boolean NOT NULL,
 source_seq bigint NOT NULL CHECK(source_seq>0),book_seq bigint NOT NULL CHECK(book_seq>0),outbox_seq bigint NOT NULL CHECK(outbox_seq>=0),
 PRIMARY KEY(release_ref,release_epoch,symbol),UNIQUE(symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope
);
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_scope() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $scope$
BEGIN
 IF TG_OP='INSERT' THEN
  PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
  LOCK TABLE bitdx_v2_authority.ordinary_mode_identity_fence_v3,bitdx_v2_authority.ordinary_owned_place_admissions_v1,bitdx_v2_authority.ordinary_order_holds_v1,bitdx_v2_authority.ordinary_position_holds_v1,bitdx_v2_authority.ordinary_hold_leases_v1 IN SHARE MODE;
  IF NOT NEW.active OR NEW.approved_until<=clock_timestamp() OR NEW.source_seq<>1 OR NEW.book_seq<>1 OR NEW.outbox_seq<>0
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_mode_identity_v4)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_mode_plan_intake_v4)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_orders)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_lots)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_receipts)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_witness)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_exit_intake)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_custody)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_clearing)
  OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 l WHERE l.symbol='BI2X-BI2XUSD' AND l.active AND least(l.approved_until,l.lease_expires_at)>clock_timestamp())
  OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 l WHERE l.symbol='BI2X-BI2XUSD')
  OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 l WHERE l.symbol='BI2X-BI2XUSD')
  OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 l WHERE l.symbol='BI2X-BI2XUSD' AND l.state='OPEN')
  OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_position_holds_v1 l WHERE l.symbol='BI2X-BI2XUSD' AND l.position_locked_raw>0)
  THEN RAISE EXCEPTION 'BI2X fee mode requires independently authorized fresh exclusive custody and no prior V4 effects' USING ERRCODE='P8701';END IF;
  RETURN NEW;
 END IF;
 IF TG_OP='DELETE' OR (to_jsonb(NEW)-'active'-'source_seq'-'book_seq'-'outbox_seq') IS DISTINCT FROM (to_jsonb(OLD)-'active'-'source_seq'-'book_seq'-'outbox_seq')
 OR (NEW.active AND NOT OLD.active) OR NEW.source_seq<OLD.source_seq OR NEW.book_seq<OLD.book_seq OR NEW.outbox_seq<OLD.outbox_seq
 OR ((NEW.source_seq,NEW.book_seq,NEW.outbox_seq) IS DISTINCT FROM (OLD.source_seq,OLD.book_seq,OLD.outbox_seq) AND
 session_user NOT IN('bitdx_futures_bi2x_fee_atomic_executor','bitdx_futures_bi2x_fee_exit_executor'))
 THEN RAISE EXCEPTION 'immutable BI2X fee enrollment or monotonic source refusal' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $scope$;
CREATE TRIGGER bi2x_fee_v1_scope_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_scope();
-- Additive persistent old-held lease refusal, even after the V8 membership
-- is inactive. The prior independently pinned V4 overlap guard remains.
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_old_lease() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $deny$
BEGIN
 IF NEW.symbol<>'BI2X-BI2XUSD' THEN RETURN NEW;END IF;
 PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
 IF NEW.active AND EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_scope)
 THEN RAISE EXCEPTION 'persistent BI2X fee membership forbids old held activation' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $deny$;
CREATE TRIGGER bi2x_fee_v1_old_lease_guard BEFORE INSERT OR UPDATE ON bitdx_v2_authority.ordinary_hold_leases_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_old_lease();
-- Persistent membership blocks new zero-fee intake; the complete V8
-- coordinator must also fence every old read/writer and publish route.
CREATE FUNCTION bitdx_v2_authority.deny_bi2x_fee_v1_zero_intake() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $deny$
BEGIN
 PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
 IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_scope) THEN RAISE EXCEPTION 'persistent BI2X fee membership excludes zero-mode intake' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $deny$;
CREATE TRIGGER bi2x_fee_v1_zero_open_guard BEFORE INSERT ON bitdx_v2_authority.bi2x_mode_plan_intake_v4 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.deny_bi2x_fee_v1_zero_intake();
CREATE TRIGGER bi2x_fee_v1_zero_exit_guard BEFORE INSERT ON bitdx_v2_authority.bi2x_atomic_v4_exit_intake FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.deny_bi2x_fee_v1_zero_intake();

-- Separate, independently admitted ordinary margin policy. Fee terms
-- themselves are immutable approved per-account economic source, not V4's
-- zero fee columns. No default fee or actual configured rate is inferred.
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_policy(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),policy_ref text NOT NULL,
 policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),approval_ref text NOT NULL CHECK(approval_ref<>''),approved_until timestamptz NOT NULL,active boolean NOT NULL,
 max_leverage bigint NOT NULL CHECK(max_leverage BETWEEN 1 AND 50),reserve_rate bigint NOT NULL CHECK(reserve_rate BETWEEN 0 AND 100000000),
 maintenance_rate bigint NOT NULL CHECK(maintenance_rate BETWEEN 1 AND 99999999),allow_ioc boolean NOT NULL,allow_fok boolean NOT NULL,allow_post_only boolean NOT NULL,allow_market boolean NOT NULL,allow_resting_gtc boolean NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,symbol,policy_ref),FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_fee_v1_scope
);
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_policy() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR (to_jsonb(NEW)-'active') IS DISTINCT FROM (to_jsonb(OLD)-'active') OR (NEW.active AND NOT OLD.active)
 THEN RAISE EXCEPTION 'fee policy immutable except revocation' USING ERRCODE='P8701';END IF; RETURN NEW;
END $guard$;
CREATE TRIGGER bi2x_fee_v1_policy_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_policy FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_policy();
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_terms(
 terms_digest bytea PRIMARY KEY CHECK(octet_length(terms_digest)=32),terms_bytes bytea NOT NULL CHECK(octet_length(terms_bytes) BETWEEN 1 AND 8192 AND sha256(terms_bytes)=terms_digest),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),owner_id text NOT NULL,policy_ref text NOT NULL,policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),
 signer_ref text NOT NULL CHECK(signer_ref<>''),signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),approved_until timestamptz NOT NULL,
 FOREIGN KEY(release_ref,release_epoch,symbol,policy_ref) REFERENCES bitdx_v2_authority.bi2x_fee_v1_policy
);
CREATE TRIGGER bi2x_fee_v1_terms_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_terms FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Native exact V8 checkpoint and canonical original plan admission (owner
-- and policy signatures checked by the future separately restricted adapter).
-- A mark-bearing V4 inner envelope is not a V4 checkpoint authorization:
-- independently signed V8 source hashes and actual current marked reader
-- evidence must both be verified before inflight admission.
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_checkpoint(
 checkpoint_ref text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),
 source_seq bigint NOT NULL CHECK(source_seq>0),book_seq bigint NOT NULL CHECK(book_seq>0),source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),book_digest bytea NOT NULL CHECK(octet_length(book_digest)=32),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),signer_ref text NOT NULL,signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),approved_until timestamptz NOT NULL,
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_fee_v1_scope
);
CREATE TRIGGER bi2x_fee_v1_checkpoint_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_checkpoint FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_plan(
 plan_ref text PRIMARY KEY,kind text NOT NULL CHECK(kind IN('OPEN','CANCEL','CLOSE')),release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 owner_id text NOT NULL,writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 outer_bytes bytea NOT NULL CHECK(octet_length(outer_bytes) BETWEEN 1 AND 1048576),outer_digest bytea NOT NULL UNIQUE CHECK(outer_digest=sha256(outer_bytes)),
 inner_bytes bytea NOT NULL CHECK(octet_length(inner_bytes) BETWEEN 1 AND 131072),inner_digest bytea NOT NULL CHECK(inner_digest=sha256(inner_bytes)),checkpoint_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_fee_v1_checkpoint,
 approval_ref text NOT NULL CHECK(approval_ref<>''),approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 owner_signer_ref text NOT NULL,owner_key_digest bytea NOT NULL CHECK(octet_length(owner_key_digest)=32),owner_signature bytea NOT NULL CHECK(octet_length(owner_signature)=64),
 policy_signer_ref text NOT NULL,policy_key_digest bytea NOT NULL CHECK(octet_length(policy_key_digest)=32 AND policy_key_digest<>owner_key_digest),policy_signature bytea NOT NULL CHECK(octet_length(policy_signature)=64),
 mark_digest bytea,reader_lease_digest bytea,mark_expires_ms bigint,
 current_recipient_bytes bytea,current_recipient_digest bytea,current_recipient_signer_ref text,current_recipient_key_digest bytea,current_recipient_signature bytea,
 approved_until timestamptz NOT NULL,
 CHECK((kind='CANCEL' AND mark_digest IS NULL AND reader_lease_digest IS NULL AND mark_expires_ms IS NULL AND current_recipient_bytes IS NULL AND current_recipient_digest IS NULL AND current_recipient_signer_ref IS NULL AND current_recipient_key_digest IS NULL AND current_recipient_signature IS NULL)
 OR (kind IN('OPEN','CLOSE') AND mark_digest IS NOT NULL AND octet_length(mark_digest)=32 AND reader_lease_digest IS NOT NULL AND octet_length(reader_lease_digest)=32 AND mark_expires_ms IS NOT NULL
 AND current_recipient_bytes IS NOT NULL AND octet_length(current_recipient_bytes) BETWEEN 1 AND 262144 AND current_recipient_digest IS NOT NULL AND current_recipient_digest=sha256(current_recipient_bytes)
 AND current_recipient_signer_ref IS NOT NULL AND current_recipient_key_digest IS NOT NULL AND octet_length(current_recipient_key_digest)=32 AND current_recipient_key_digest<>owner_key_digest AND current_recipient_key_digest<>policy_key_digest AND current_recipient_signature IS NOT NULL AND octet_length(current_recipient_signature)=64)),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_fee_v1_scope
);
CREATE TRIGGER bi2x_fee_v1_plan_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_plan FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Each native effect leg is independently admitted from the exact plan and
-- immutable source versions. No caller-selected quantities or prices.
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_effect_approval(
 effect_id text NOT NULL,role text NOT NULL CHECK(role IN('OWNER','MAKER','TAKER')),plan_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_fee_v1_plan,
 kind text NOT NULL CHECK(kind IN('RESERVE','OPEN_FILL','CANCEL','CLOSE')),owner_id text NOT NULL,order_id text NOT NULL,lot_id text,
 terms_digest bytea NOT NULL REFERENCES bitdx_v2_authority.bi2x_fee_v1_terms,qty_raw bigint NOT NULL CHECK(qty_raw>0),price_raw bigint NOT NULL CHECK(price_raw>=0),
 expected_order_version bigint NOT NULL CHECK(expected_order_version>=0),expected_lot_version bigint NOT NULL CHECK(expected_lot_version>=0),
 expected_custody_version bigint NOT NULL CHECK(expected_custody_version>0),expected_custody_digest bytea NOT NULL CHECK(octet_length(expected_custody_digest)=32),
 independent_consent_digest bytea NOT NULL CHECK(octet_length(independent_consent_digest)=32),
 PRIMARY KEY(effect_id,role),UNIQUE(plan_ref,effect_id,role)
);
CREATE TRIGGER bi2x_fee_v1_effect_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_effect_approval FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Distinct fee-aware order and lot rows: no old zero-fee order row or
-- shared-stock collateral is used. Actual trader custody FK is BI2X-only.
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_orders(
 order_id text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),owner_id text NOT NULL,client_id text NOT NULL,side text NOT NULL CHECK(side IN('LONG','SHORT')),
 plan_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_fee_v1_plan,policy_ref text NOT NULL,policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),terms_digest bytea NOT NULL REFERENCES bitdx_v2_authority.bi2x_fee_v1_terms,
 order_type text NOT NULL CHECK(order_type IN('LIMIT','MARKET')),time_in_force text NOT NULL CHECK(time_in_force IN('GTC','IOC','FOK')),limit_raw bigint NOT NULL CHECK(limit_raw>=0),ceiling_raw bigint NOT NULL CHECK(ceiling_raw>0),leverage bigint NOT NULL CHECK(leverage BETWEEN 1 AND 50),qty_raw bigint NOT NULL CHECK(qty_raw>0),filled_raw bigint NOT NULL CHECK(filled_raw>=0),remaining_raw bigint NOT NULL CHECK(remaining_raw>=0),canceled_raw bigint NOT NULL CHECK(canceled_raw>=0),
 risk_raw bigint NOT NULL CHECK(risk_raw>=0),position_fee_raw bigint NOT NULL CHECK(position_fee_raw>=0),opening_fee_raw bigint NOT NULL CHECK(opening_fee_raw>=0),version bigint NOT NULL CHECK(version>0),created_ns bigint NOT NULL CHECK(created_ns>0),
 state text NOT NULL CHECK(state IN('OPEN','FILLED','CANCELED')),
 CHECK(qty_raw::numeric=filled_raw::numeric+remaining_raw+canceled_raw),
 CHECK((state='OPEN' AND remaining_raw>0 AND canceled_raw=0 AND risk_raw>0) OR (state='FILLED' AND remaining_raw=0 AND canceled_raw=0 AND risk_raw=0 AND position_fee_raw=0 AND opening_fee_raw=0) OR (state='CANCELED' AND remaining_raw=0 AND canceled_raw>0 AND risk_raw=0 AND position_fee_raw=0 AND opening_fee_raw=0)),
 UNIQUE(release_ref,release_epoch,owner_id,client_id),FOREIGN KEY(release_ref,release_epoch,owner_id) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_custody,
 FOREIGN KEY(release_ref,release_epoch,symbol,policy_ref) REFERENCES bitdx_v2_authority.bi2x_fee_v1_policy
);
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_lots(
 lot_id text PRIMARY KEY,origin_order_id text NOT NULL REFERENCES bitdx_v2_authority.bi2x_fee_v1_orders,
 effect_id text NOT NULL,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),owner_id text NOT NULL,side text NOT NULL CHECK(side IN('LONG','SHORT')),
 qty_raw bigint NOT NULL CHECK(qty_raw>=0),entry_raw bigint NOT NULL CHECK(entry_raw>=0),risk_raw bigint NOT NULL CHECK(risk_raw>=0),position_fee_raw bigint NOT NULL CHECK(position_fee_raw>=0),version bigint NOT NULL CHECK(version>0),
 CHECK((qty_raw=0 AND entry_raw=0 AND risk_raw=0 AND position_fee_raw=0) OR (qty_raw>0 AND entry_raw>0 AND risk_raw>0)),
 UNIQUE(effect_id,side),FOREIGN KEY(release_ref,release_epoch,owner_id) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_custody
);
-- Positive fees are actual nonspendable separate recipient allocations, not
-- ordinary clearing or funded balances. Cross-partition custody refs collide.
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_recipients(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 recipient_id text NOT NULL,custody_ref text NOT NULL UNIQUE CHECK(custody_ref<>''),asset text NOT NULL CHECK(asset='BI2XUSD'),
 approval_ref text NOT NULL CHECK(approval_ref<>''),approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 approved_until timestamptz NOT NULL,active boolean NOT NULL,credited_raw numeric(38,0) NOT NULL CHECK(credited_raw>=0),revision bigint NOT NULL CHECK(revision>0),
 PRIMARY KEY(release_ref,release_epoch,symbol,recipient_id),FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_fee_v1_scope
);
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_recipient_collision() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $collision$
BEGIN
 -- Reciprocal actual native claim and stock fee insert checks. Any lock
 -- conflict fails/retries; no possibility of successful competing claims.
 LOCK TABLE bitdx_v2_authority.dedicated_funding_claim_v1,bitdx_v2_authority.atomic_fee_v1_recipients,bitdx_v2_authority.bi2x_fee_v1_recipients IN SHARE ROW EXCLUSIVE MODE;
 IF (TG_TABLE_NAME<>'bi2x_fee_v1_recipients' AND EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_recipients x WHERE x.custody_ref=NEW.custody_ref))
 OR (TG_TABLE_NAME='bi2x_fee_v1_recipients' AND (EXISTS(SELECT FROM bitdx_v2_authority.dedicated_funding_claim_v1 x WHERE x.custody_ref=NEW.custody_ref) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_recipients x WHERE x.custody_ref=NEW.custody_ref)))
 THEN RAISE EXCEPTION 'BI2X recipient custody is separate from funded/stock fee claims' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $collision$;
CREATE TRIGGER bi2x_fee_v1_funding_collision BEFORE INSERT ON bitdx_v2_authority.dedicated_funding_claim_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_recipient_collision();
CREATE TRIGGER bi2x_fee_v1_stock_recipient_collision BEFORE INSERT ON bitdx_v2_authority.atomic_fee_v1_recipients FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_recipient_collision();
CREATE TRIGGER bi2x_fee_v1_recipient_collision BEFORE INSERT ON bitdx_v2_authority.bi2x_fee_v1_recipients FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_recipient_collision();
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_recipient() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='INSERT' THEN IF NEW.credited_raw<>0 OR NEW.revision<>1 THEN RAISE EXCEPTION 'BI2X allocation source starts empty' USING ERRCODE='P8701';END IF;RETURN NEW;END IF;
 IF TG_OP='DELETE' OR (to_jsonb(NEW)-'credited_raw'-'revision'-'active') IS DISTINCT FROM (to_jsonb(OLD)-'credited_raw'-'revision'-'active') OR (NEW.active AND NOT OLD.active) OR NEW.credited_raw<OLD.credited_raw
 OR (NEW.credited_raw<>OLD.credited_raw AND (session_user NOT IN('bitdx_futures_bi2x_fee_atomic_executor','bitdx_futures_bi2x_fee_exit_executor') OR NEW.revision<>OLD.revision+1)) OR (NEW.credited_raw=OLD.credited_raw AND NEW.revision<>OLD.revision)
 THEN RAISE EXCEPTION 'BI2X allocation source immutable/nonspendable' USING ERRCODE='P8701';END IF;RETURN NEW;
END $guard$;
CREATE TRIGGER bi2x_fee_v1_recipient_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_recipients FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_recipient();

-- The future one fixed fee executor inserts this marker only after exact
-- independently verified mark/lease/owner+maker+policy/V8 source and complete
-- FIFO/mode validation. No helper is granted standalone.
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_inflight(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_fee_v1_plan,tx_id xid8 NOT NULL UNIQUE,
 before_source bytea NOT NULL CHECK(octet_length(before_source) BETWEEN 1 AND 4194304),before_book bytea NOT NULL CHECK(octet_length(before_book) BETWEEN 1 AND 524288),
 before_source_digest bytea NOT NULL CHECK(before_source_digest=sha256(before_source)),before_book_digest bytea NOT NULL CHECK(before_book_digest=sha256(before_book))
);
CREATE TRIGGER bi2x_fee_v1_inflight_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_inflight FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_leg_receipts(
 effect_id text NOT NULL,role text NOT NULL,plan_ref text NOT NULL,owner_id text NOT NULL,terms_digest bytea NOT NULL,
 qty_raw bigint NOT NULL CHECK(qty_raw>0),fee_raw bigint NOT NULL CHECK(fee_raw>=0),referral_raw bigint NOT NULL CHECK(referral_raw>=0),treasury_raw bigint NOT NULL CHECK(treasury_raw>=0),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 16384),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),
 tx_id xid8 NOT NULL CHECK(fee_raw::numeric=referral_raw::numeric+treasury_raw),
 PRIMARY KEY(effect_id,role),FOREIGN KEY(plan_ref,effect_id,role) REFERENCES bitdx_v2_authority.bi2x_fee_v1_effect_approval(plan_ref,effect_id,role)
);
CREATE TRIGGER bi2x_fee_v1_leg_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_leg_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_postings(
 effect_id text NOT NULL,role text NOT NULL,kind text NOT NULL CHECK(kind IN('REFERRAL','TREASURY')),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),recipient_id text NOT NULL,amount_raw bigint NOT NULL CHECK(amount_raw>=0),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),tx_id xid8 NOT NULL,
 PRIMARY KEY(effect_id,role,kind),FOREIGN KEY(effect_id,role) REFERENCES bitdx_v2_authority.bi2x_fee_v1_leg_receipts,
 FOREIGN KEY(release_ref,release_epoch,symbol,recipient_id) REFERENCES bitdx_v2_authority.bi2x_fee_v1_recipients
);
CREATE TRIGGER bi2x_fee_v1_postings_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_postings FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_outcomes(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_fee_v1_plan,original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 2097152),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),tx_id xid8 NOT NULL
);
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_witness(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_fee_v1_outcomes,original_digest bytea NOT NULL CHECK(octet_length(original_digest)=32),
 post_source bytea NOT NULL CHECK(octet_length(post_source) BETWEEN 1 AND 4194304),post_source_digest bytea NOT NULL CHECK(post_source_digest=sha256(post_source)),
 post_book bytea NOT NULL CHECK(octet_length(post_book) BETWEEN 1 AND 524288),post_book_digest bytea NOT NULL CHECK(post_book_digest=sha256(post_book)),tx_id xid8 NOT NULL
);
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_outbox(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_fee_v1_outcomes,dispatch_no bigint NOT NULL CHECK(dispatch_no>0),original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),original_digest bytea NOT NULL CHECK(original_digest=sha256(original_bytes)),tx_id xid8 NOT NULL
);
CREATE TRIGGER bi2x_fee_v1_outcomes_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_outcomes FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_fee_v1_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_witness FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_fee_v1_outbox_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_outbox FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_effective(t jsonb,OUT maker_rate bigint,OUT taker_rate bigint)
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $rate$
DECLARE gm numeric; gt numeric; sm numeric; st numeric; disc numeric; cls text;
BEGIN
 IF t->>'version' IS DISTINCT FROM '1' OR t->>'lane' IS DISTINCT FROM 'BI2X_FEE_V1' OR t->>'symbol' IS DISTINCT FROM 'BI2X-BI2XUSD'
 OR (SELECT count(*) FROM jsonb_object_keys(t))<>27 THEN RAISE EXCEPTION 'exact fee terms required' USING ERRCODE='P8703'; END IF;
 gm:=(t->>'globalMakerRateRaw8')::numeric;gt:=(t->>'globalTakerRateRaw8')::numeric;
 sm:=(t->>'symbolMakerRateRaw8')::numeric;st:=(t->>'symbolTakerRateRaw8')::numeric;disc:=(t->>'discountRaw8')::numeric;cls:=t->>'accountClass';
 IF gm IS NULL OR gt IS NULL OR sm IS NULL OR st IS NULL OR disc IS NULL OR cls IS NULL
 OR gm NOT BETWEEN 0 AND 100000000 OR gt NOT BETWEEN 0 AND 100000000 OR sm NOT BETWEEN 0 AND 100000000 OR st NOT BETWEEN 0 AND 100000000 OR disc NOT BETWEEN 0 AND 100000000
 OR gm<>trunc(gm) OR gt<>trunc(gt) OR sm<>trunc(sm) OR st<>trunc(st) OR disc<>trunc(disc) OR cls NOT IN('NORMAL','TRUSTED_PLATFORM_MM','PROPFIRM_MASTER')
 THEN RAISE EXCEPTION 'invalid native fee rates or verified account class' USING ERRCODE='P8703'; END IF;
 IF sm>0 OR st>0 THEN gm:=sm;gt:=st; END IF;
 IF gm>5000000 OR gt>5000000 OR (cls='PROPFIRM_MASTER' AND t->>'ownerId' IS DISTINCT FROM 'propfirm-master')
 OR (cls='NORMAL' AND t->>'ownerId'='propfirm-master')
 OR (cls='TRUSTED_PLATFORM_MM' AND t->>'ownerId' IS DISTINCT FROM 'mm:'||regexp_replace(t->>'symbol','-BI2XUSD$','')||':futures')
 THEN RAISE EXCEPTION 'actual normal fee quote cap or exact verified account identity mismatch' USING ERRCODE='P8703'; END IF;
 IF cls='TRUSTED_PLATFORM_MM' THEN maker_rate:=0;taker_rate:=0;RETURN; END IF;
 IF cls='PROPFIRM_MASTER' THEN disc:=0; END IF;
 maker_rate:=div(gm*(100000000-disc),100000000)::bigint;
 taker_rate:=div(gt*(100000000-disc),100000000)::bigint;
END $rate$;
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_reserve(t jsonb,q bigint,ceiling bigint) RETURNS bigint
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $reserve$
DECLARE rates record;n numeric;f numeric;
BEGIN
 IF q<1 OR ceiling<1 THEN RAISE EXCEPTION 'invalid independent opening-fee quantity' USING ERRCODE='P8703'; END IF;
 SELECT * INTO STRICT rates FROM bitdx_v2_authority.bi2x_fee_v1_effective(t);
 n:=div(q::numeric*ceiling+9999999999,10000000000);
 f:=div(n*greatest(rates.maker_rate,rates.taker_rate)+99999999,100000000);
 IF n<1 OR n>9223372036854775807 OR f>9223372036854775807 THEN RAISE EXCEPTION 'fee reserve outside atom range' USING ERRCODE='P8702'; END IF;
 RETURN f::bigint;
END $reserve$;
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_allocation(t jsonb,role_arg text,q bigint,px bigint,
 OUT notional_raw bigint,OUT effective_rate bigint,OUT fee_raw bigint,OUT referral_raw bigint,OUT treasury_raw bigint)
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $allocation$
DECLARE rates record;n numeric;f numeric;share numeric;ref numeric;
BEGIN
 IF q<1 OR px<1 OR role_arg NOT IN('MAKER','TAKER') THEN RAISE EXCEPTION 'invalid exact fee allocation request' USING ERRCODE='P8703'; END IF;
 SELECT * INTO STRICT rates FROM bitdx_v2_authority.bi2x_fee_v1_effective(t);
 share:=(t->>'referralShareRaw4')::numeric;
 IF share IS NULL OR share<>trunc(share) OR share NOT BETWEEN 0 AND 10000
 OR (share=0 AND t->'referral' IS DISTINCT FROM 'null'::jsonb)
 OR (share>0 AND jsonb_typeof(t->'referral') IS DISTINCT FROM 'object')
 OR jsonb_typeof(t->'treasury') IS DISTINCT FROM 'object'
 THEN RAISE EXCEPTION 'independent recipient allocation required' USING ERRCODE='P8703'; END IF;
 effective_rate:=CASE WHEN role_arg='MAKER' THEN rates.maker_rate ELSE rates.taker_rate END;
 n:=div(q::numeric*px,10000000000);f:=div(n*effective_rate+99999999,100000000);
 ref:=div(f*share,10000);
 IF n<1 OR n>9223372036854775807 OR f>9223372036854775807 OR ref<0 OR ref>f THEN RAISE EXCEPTION 'fee split outside atom range' USING ERRCODE='P8702'; END IF;
 notional_raw:=n::bigint;fee_raw:=f::bigint;referral_raw:=ref::bigint;treasury_raw:=(f-ref)::bigint;
END $allocation$;
-- Native fee ledger must reconcile only its actual separately enrolled
-- BI2X trader row, order risk/position/execution escrow and residual lots.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_check_custody(c bitdx_v2_authority.bi2x_atomic_v4_custody) RETURNS void
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $custody$
DECLARE known numeric;
BEGIN
 IF c.asset<>'BI2XUSD' OR c.custody_lane<>'BI2X_ONLY' THEN RAISE EXCEPTION 'BI2X exclusive custody required' USING ERRCODE='P8701';END IF;
 SELECT coalesce(sum(o.risk_raw::numeric+o.position_fee_raw+o.opening_fee_raw),0)
 +(SELECT coalesce(sum(l.risk_raw::numeric+l.position_fee_raw),0) FROM bitdx_v2_authority.bi2x_fee_v1_lots l WHERE (l.release_ref,l.release_epoch,l.owner_id)=(c.release_ref,c.release_epoch,c.owner_id))
 INTO known FROM bitdx_v2_authority.bi2x_fee_v1_orders o WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(c.release_ref,c.release_epoch,c.owner_id,'OPEN');
 IF c.held_raw<>known OR c.held_raw<0 OR c.total_raw<c.held_raw THEN RAISE EXCEPTION 'BI2X fee held components do not reconcile' USING ERRCODE='P8702';END IF;
END $custody$;

-- Bound actual native protected transaction before any monetary mutation.
-- The independently authenticated V8 coordinator is still required to own
-- mark/current recipient signature verification and insert exact inflight
-- marker after complete FIFO/mode checks. Source refuses absent marker.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_require_plan(plan_arg text,lease_hash bytea,kind_arg text)
 RETURNS bitdx_v2_authority.bi2x_fee_v1_plan LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $gate$
DECLARE p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;f bitdx_v2_authority.bi2x_fee_v1_scope%ROWTYPE;s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;k bitdx_v2_authority.bi2x_fee_v1_checkpoint%ROWTYPE;inflight bitdx_v2_authority.bi2x_fee_v1_inflight%ROWTYPE;doc jsonb;inner jsonb;now_ms bigint;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR (kind_arg='OPEN' AND session_user<>'bitdx_futures_bi2x_fee_atomic_executor')
 OR (kind_arg IN('CLOSE','CANCEL') AND session_user<>'bitdx_futures_bi2x_fee_exit_executor') OR kind_arg NOT IN('OPEN','CLOSE','CANCEL')
 THEN RAISE EXCEPTION 'fixed BI2X fee executor role required' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_fee_v1_plan WHERE plan_ref=plan_arg AND kind=kind_arg AND lease_digest=lease_hash FOR SHARE;
 SELECT * INTO STRICT f FROM bitdx_v2_authority.bi2x_fee_v1_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(p.release_ref,p.release_epoch,p.symbol) FOR UPDATE;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(p.release_ref,p.release_epoch,p.symbol) FOR UPDATE;
 SELECT * INTO STRICT k FROM bitdx_v2_authority.bi2x_fee_v1_checkpoint x WHERE x.checkpoint_ref=p.checkpoint_ref FOR SHARE;
 SELECT * INTO STRICT inflight FROM bitdx_v2_authority.bi2x_fee_v1_inflight x WHERE x.plan_ref=p.plan_ref AND x.tx_id=pg_current_xact_id();
 IF NOT f.active OR NOT s.active OR (s.writer_id,s.generation,s.token_digest) IS DISTINCT FROM (p.writer_id,p.generation,lease_hash)
 OR (k.release_ref,k.release_epoch,k.symbol,k.writer_id,k.generation,k.source_seq,k.book_seq,k.source_digest,k.book_digest)
 IS DISTINCT FROM (p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,f.source_seq,f.book_seq,inflight.before_source_digest,inflight.before_book_digest)
 OR least(f.approved_until,s.approved_until,s.lease_expires_at,k.approved_until,p.approved_until)<=clock_timestamp()
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 l WHERE l.symbol='BI2X-BI2XUSD' AND l.active AND least(l.approved_until,l.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'actual current BI2X fee lane/lease/independent V8 checkpoint required' USING ERRCODE='P8701';END IF;
 doc:=convert_from(p.outer_bytes,'UTF8')::jsonb;inner:=convert_from(p.inner_bytes,'UTF8')::jsonb;
 IF (doc->>'version',doc->>'lane') IS DISTINCT FROM ('1','BI2X_FEE_V1') OR (inner->>'version',inner->>'custodyLane') IS DISTINCT FROM ('1','BI2X_ONLY')
 OR CASE WHEN p.kind='OPEN' THEN decode(doc->>'innerPlan','base64') IS DISTINCT FROM p.inner_bytes OR doc->>'innerPlanSha256' IS DISTINCT FROM encode(p.inner_digest,'hex')
 ELSE decode(doc->>'innerExitPlan','base64') IS DISTINCT FROM p.inner_bytes OR doc->>'innerExitPlanSha256' IS DISTINCT FROM encode(p.inner_digest,'hex') END
 THEN RAISE EXCEPTION 'exact distinct original fee and marked inner plan bytes required' USING ERRCODE='P8703';END IF;
 now_ms:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;
 IF p.kind IN('OPEN','CLOSE') THEN
  IF p.mark_digest IS NULL OR inner->>'markSha256' IS DISTINCT FROM encode(p.mark_digest,'hex') OR inner->'mark'->>'symbol' IS DISTINCT FROM 'BI2X-BI2XUSD'
  OR inner->'mark'->>'expiresMillis' IS DISTINCT FROM p.mark_expires_ms::text OR now_ms>=p.mark_expires_ms
  OR (convert_from(p.current_recipient_bytes,'UTF8')::jsonb->>'expiresUnix')::bigint<=floor(extract(epoch FROM clock_timestamp()))::bigint
  THEN RAISE EXCEPTION 'actual marked BI2X plan or current recipient horizon expired' USING ERRCODE='P8701';END IF;
 ELSE
  IF inner->'mark' IS DISTINCT FROM 'null'::jsonb OR inner->>'markSha256' IS DISTINCT FROM '' OR inner->'markSignature' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'mark-free safety cancel only' USING ERRCODE='P8703';END IF;
 END IF;
 RETURN p;
END $gate$;

-- Native recipient credit uses exact immutable observed leg receipt plus
-- original approved terms and independently authenticated current recipient
-- head. Current head first-use is verified against actual locked row;
-- repeated postings in this transaction must extend its actual predecessor.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_recipient_digest(r bitdx_v2_authority.bi2x_fee_v1_recipients) RETURNS bytea
 LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp
 AS $$ SELECT sha256(convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','releaseRef',r.release_ref,'releaseEpoch',r.release_epoch,'symbol',r.symbol,'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'asset',r.asset,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),'creditedRaw',r.credited_raw::text,'revision',r.revision)::text,'UTF8')) $$;
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_credit(effect_arg text,role_arg text,kind_arg text,lease_hash bytea) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $credit$
DECLARE leg bitdx_v2_authority.bi2x_fee_v1_leg_receipts%ROWTYPE; p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;t bitdx_v2_authority.bi2x_fee_v1_terms%ROWTYPE;
 r bitdx_v2_authority.bi2x_fee_v1_recipients%ROWTYPE;after_r bitdx_v2_authority.bi2x_fee_v1_recipients%ROWTYPE;d jsonb;want jsonb;head jsonb;pre bytea;orig bytea;amt bigint;before_amount numeric;before_revision bigint;
BEGIN
 SELECT * INTO STRICT leg FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts x WHERE (x.effect_id,x.role,x.tx_id)=(effect_arg,role_arg,pg_current_xact_id());
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_fee_v1_plan WHERE plan_ref=leg.plan_ref;
 p:=bitdx_v2_authority.bi2x_fee_v1_require_plan(p.plan_ref,lease_hash,p.kind);
 IF p.kind NOT IN('OPEN','CLOSE') OR leg.role NOT IN('MAKER','TAKER') OR kind_arg NOT IN('REFERRAL','TREASURY') THEN RAISE EXCEPTION 'no fee credit on reserve/cancel' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT t FROM bitdx_v2_authority.bi2x_fee_v1_terms WHERE terms_digest=leg.terms_digest AND approved_until>clock_timestamp();
 d:=convert_from(t.terms_bytes,'UTF8')::jsonb;
 IF kind_arg='REFERRAL' THEN want:=d->'referral';amt:=leg.referral_raw;IF want='null'::jsonb AND amt=0 THEN RETURN;END IF; ELSE want:=d->'treasury';amt:=leg.treasury_raw;END IF;
 SELECT * INTO STRICT r FROM bitdx_v2_authority.bi2x_fee_v1_recipients x WHERE (x.release_ref,x.release_epoch,x.symbol,x.recipient_id,x.custody_ref,x.approval_ref,x.approval_digest)
 =(p.release_ref,p.release_epoch,p.symbol,want->>'recipientId',want->>'custodyRef',want->>'approvalRef',decode(want->>'approvalSha256','hex')) AND x.active AND x.approved_until>clock_timestamp() FOR UPDATE;
 SELECT x INTO STRICT head FROM jsonb_array_elements(convert_from(p.current_recipient_bytes,'UTF8')::jsonb->'recipients') x WHERE x->>'recipientId'=r.recipient_id;
 IF (head->>'custodyRef',head->>'approvalRef',head->>'approvalSha256') IS DISTINCT FROM (r.custody_ref,r.approval_ref,encode(r.approval_digest,'hex'))
 OR NOT EXISTS(SELECT FROM jsonb_array_elements_text(head->'termsSha256s') z WHERE z=encode(t.terms_digest,'hex'))
 THEN RAISE EXCEPTION 'actual BI2X current recipient approval mismatch' USING ERRCODE='P8701';END IF;
 pre:=bitdx_v2_authority.bi2x_fee_v1_recipient_digest(r);before_amount:=r.credited_raw;before_revision:=r.revision;
 -- All prior same-XID postings for this recipient are immutable, exact
 -- original native increments; the current head must extend their last tail.
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_postings x JOIN bitdx_v2_authority.bi2x_fee_v1_leg_receipts y USING(effect_id,role)
 WHERE (x.release_ref,x.release_epoch,x.symbol,x.recipient_id,x.tx_id,y.plan_ref)=(p.release_ref,p.release_epoch,p.symbol,r.recipient_id,leg.tx_id,p.plan_ref)) THEN
  IF (head->>'custodyVersion',head->>'custodySha256',head->>'creditedRaw') IS DISTINCT FROM (r.revision::text,encode(pre,'hex'),r.credited_raw::text)
  THEN RAISE EXCEPTION 'actual independently signed BI2X first recipient head mismatch' USING ERRCODE='P8701';END IF;
 ELSE
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_postings x JOIN bitdx_v2_authority.bi2x_fee_v1_leg_receipts y USING(effect_id,role)
  WHERE (x.release_ref,x.release_epoch,x.symbol,x.recipient_id,x.tx_id,y.plan_ref)=(p.release_ref,p.release_epoch,p.symbol,r.recipient_id,leg.tx_id,p.plan_ref)
  AND (convert_from(x.original_bytes,'UTF8')::jsonb->>'custodyVersionAfter',convert_from(x.original_bytes,'UTF8')::jsonb->>'custodySha256After',convert_from(x.original_bytes,'UTF8')::jsonb->>'creditedAfterRaw')=(r.revision::text,encode(pre,'hex'),r.credited_raw::text))
  THEN RAISE EXCEPTION 'BI2X recipient current contiguous head mismatch' USING ERRCODE='P8701';END IF;
 END IF;
 after_r:=r;
 IF amt>0 THEN
  IF r.revision=9223372036854775807 OR r.credited_raw+amt>=10::numeric^38 THEN RAISE EXCEPTION 'BI2X recipient overflow' USING ERRCODE='P8702';END IF;
  UPDATE bitdx_v2_authority.bi2x_fee_v1_recipients x SET credited_raw=x.credited_raw+amt,revision=x.revision+1 WHERE (x.release_ref,x.release_epoch,x.symbol,x.recipient_id,x.revision)=(r.release_ref,r.release_epoch,r.symbol,r.recipient_id,r.revision) RETURNING * INTO STRICT after_r;
 END IF;
 orig:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'effectId',effect_arg,'role',role_arg,'kind',kind_arg,'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),'custodyVersionBefore',before_revision,'custodyVersionAfter',after_r.revision,'custodySha256Before',encode(pre,'hex'),'custodySha256After',encode(bitdx_v2_authority.bi2x_fee_v1_recipient_digest(after_r),'hex'),'creditedBeforeRaw',before_amount::text,'creditedAfterRaw',after_r.credited_raw::text,'creditRaw',amt)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_postings VALUES(effect_arg,role_arg,kind_arg,p.release_ref,p.release_epoch,p.symbol,r.recipient_id,amt,orig,sha256(orig),pg_current_xact_id());
END $credit$;

-- Actual same-XID order reserve/cancel native effect. Three separate
-- reserved components; external CANCEL never recomputes original fee terms.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_order_effect(plan_arg text,effect_arg text,lease_hash bytea) RETURNS bytea
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $order$
DECLARE p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;a bitdx_v2_authority.bi2x_fee_v1_effect_approval%ROWTYPE;t bitdx_v2_authority.bi2x_fee_v1_terms%ROWTYPE;
 c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;after_c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;o bitdx_v2_authority.bi2x_fee_v1_orders%ROWTYPE;after_o bitdx_v2_authority.bi2x_fee_v1_orders%ROWTYPE;pol bitdx_v2_authority.bi2x_fee_v1_policy%ROWTYPE;
 d jsonb;i jsonb;outer_doc jsonb;terms jsonb;hold record;opening bigint;new_h numeric;created bigint;orig bytea;before_order jsonb;
BEGIN
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_fee_v1_plan WHERE plan_ref=plan_arg;
 p:=bitdx_v2_authority.bi2x_fee_v1_require_plan(plan_arg,lease_hash,p.kind);
 SELECT * INTO STRICT a FROM bitdx_v2_authority.bi2x_fee_v1_effect_approval x WHERE (x.plan_ref,x.effect_id,x.role)=(plan_arg,effect_arg,'OWNER') AND x.kind IN('RESERVE','CANCEL');
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity x WHERE x.effect_id=a.effect_id AND x.tx_id=pg_current_xact_id() AND x.kind=CASE WHEN p.kind='OPEN' THEN 'OPEN' ELSE 'EXIT' END)
 THEN RAISE EXCEPTION 'actual global effect admission required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(p.release_ref,p.release_epoch,a.owner_id) FOR UPDATE;
 PERFORM bitdx_v2_authority.bi2x_fee_v1_check_custody(c);
 IF c.revision<>a.expected_custody_version OR bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c)<>a.expected_custody_digest OR c.revision=9223372036854775807 OR a.owner_id<>p.owner_id
 THEN RAISE EXCEPTION 'actual BI2X custody revision mismatch' USING ERRCODE='P8701';END IF;
 d:=convert_from(p.inner_bytes,'UTF8')::jsonb->'plan';outer_doc:=convert_from(p.outer_bytes,'UTF8')::jsonb;
 IF a.kind='RESERVE' THEN
  i:=d->'intent';
  IF p.kind<>'OPEN' OR a.expected_order_version<>0 OR a.expected_lot_version<>0 OR a.price_raw<>0
  OR (i->>'ownerId',i->>'orderId',d->'reserve'->>'effectId',i->>'qtyRaw',i->>'custodyRef',i->>'custodyVersion',i->>'custodySha256')
  IS DISTINCT FROM (a.owner_id,a.order_id,a.effect_id,a.qty_raw::text,c.custody_ref,c.revision::text,encode(a.expected_custody_digest,'hex'))
  OR a.order_id<>bitdx_v2_authority.bi2x_mode_order_identity_v4(p.symbol,p.release_ref,a.owner_id,i->>'clientId')
  OR i->>'marginMode' IS DISTINCT FROM 'ISOLATED' OR i->>'reduceOnly' IS DISTINCT FROM 'false'
  OR a.terms_digest<>decode(outer_doc->>'takerTermsSha256','hex')
  THEN RAISE EXCEPTION 'exact authorized BI2X fee reserve intent mismatch' USING ERRCODE='P8701';END IF;
  SELECT * INTO STRICT t FROM bitdx_v2_authority.bi2x_fee_v1_terms x WHERE x.terms_digest=a.terms_digest AND (x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.policy_ref,x.policy_digest)=(p.release_ref,p.release_epoch,p.symbol,a.owner_id,i->>'policyRef',decode(i->>'policySha256','hex')) AND x.approved_until>clock_timestamp();
  SELECT * INTO STRICT pol FROM bitdx_v2_authority.bi2x_fee_v1_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref,x.policy_digest)=(p.release_ref,p.release_epoch,p.symbol,t.policy_ref,t.policy_digest) AND x.active AND x.approved_until>clock_timestamp() FOR SHARE;
  terms:=convert_from(t.terms_bytes,'UTF8')::jsonb;
  IF (i->>'leverage')::bigint>pol.max_leverage OR (i->>'timeInForce'='IOC' AND NOT pol.allow_ioc) OR (i->>'timeInForce'='FOK' AND NOT pol.allow_fok)
  OR (i->>'postOnly'='true' AND NOT pol.allow_post_only) OR (i->>'orderType'='MARKET' AND NOT pol.allow_market)
  OR (i->>'timeInForce'='GTC' AND NOT pol.allow_resting_gtc)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_lots x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(p.release_ref,p.release_epoch,a.owner_id) AND x.qty_raw>0 AND x.side<>i->>'side')
  THEN RAISE EXCEPTION 'BI2X fee native ordinary margin policy refused' USING ERRCODE='P8701';END IF;
  SELECT * INTO STRICT hold FROM bitdx_v2_authority.bi2x_atomic_v4_hold(a.qty_raw,(i->>'maxPriceRaw')::bigint,(i->>'leverage')::bigint,pol.reserve_rate,false);
  opening:=bitdx_v2_authority.bi2x_fee_v1_reserve(terms,a.qty_raw,(i->>'maxPriceRaw')::bigint);
  IF (outer_doc->>'openingFeeReserveRaw')::bigint<>opening THEN RAISE EXCEPTION 'BI2X exact fee escrow plan mismatch' USING ERRCODE='P8703';END IF;
  new_h:=c.held_raw+hold.risk+hold.fee+opening;
  IF new_h>c.total_raw OR new_h<0 THEN RAISE EXCEPTION 'BI2X insufficient reserve including fee escrow' USING ERRCODE='P8702';END IF;
  SELECT greatest(coalesce(max(x.created_ns),0)+1,floor(extract(epoch FROM clock_timestamp())*1000000000)::bigint) INTO created FROM bitdx_v2_authority.bi2x_fee_v1_orders x;
  INSERT INTO bitdx_v2_authority.bi2x_fee_v1_orders VALUES(a.order_id,p.release_ref,p.release_epoch,p.symbol,a.owner_id,i->>'clientId',i->>'side',p.plan_ref,t.policy_ref,t.policy_digest,t.terms_digest,i->>'orderType',i->>'timeInForce',(i->>'limitPriceRaw')::bigint,(i->>'maxPriceRaw')::bigint,(i->>'leverage')::bigint,a.qty_raw,0,a.qty_raw,0,hold.risk,hold.fee,opening,1,created,'OPEN') RETURNING * INTO after_o;
  before_order:='null'::jsonb;
 ELSE
  SELECT * INTO STRICT o FROM bitdx_v2_authority.bi2x_fee_v1_orders x WHERE (x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.order_id)=(p.release_ref,p.release_epoch,p.symbol,a.owner_id,a.order_id) FOR UPDATE;
  IF o.state<>'OPEN' OR o.version<>a.expected_order_version OR a.qty_raw<>o.remaining_raw OR a.price_raw<>0 OR o.version=9223372036854775807 OR a.terms_digest<>o.terms_digest
  OR (p.kind='OPEN' AND (d->'remainder'->>'effectId' IS DISTINCT FROM a.effect_id OR d->'intent'->>'orderId' IS DISTINCT FROM o.order_id))
  OR (p.kind='CANCEL' AND ((d->>'effectId',d->'first'->>'orderId',d->'first'->>'ownerId',d->'first'->>'version',d->'first'->>'qtyRaw',d->'first'->>'riskRaw',d->'first'->>'feeRaw',outer_doc->>'cancelOriginalTermsSha256',outer_doc->>'cancelOpeningFeeRaw') IS DISTINCT FROM (a.effect_id,o.order_id,o.owner_id,o.version::text,o.remaining_raw::text,o.risk_raw::text,o.position_fee_raw::text,encode(o.terms_digest,'hex'),o.opening_fee_raw::text)))
  OR p.kind NOT IN('OPEN','CANCEL') OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref,x.policy_digest)=(o.release_ref,o.release_epoch,o.symbol,o.policy_ref,o.policy_digest) AND x.active AND x.approved_until>clock_timestamp())
  THEN RAISE EXCEPTION 'exact original BI2X fee remainder release mismatch' USING ERRCODE='P8701';END IF;
  new_h:=c.held_raw-o.risk_raw-o.position_fee_raw-o.opening_fee_raw;
  IF new_h<0 THEN RAISE EXCEPTION 'BI2X fee one atom remainder shortfall' USING ERRCODE='P8702';END IF;
  UPDATE bitdx_v2_authority.bi2x_fee_v1_orders SET state='CANCELED',canceled_raw=remaining_raw,remaining_raw=0,risk_raw=0,position_fee_raw=0,opening_fee_raw=0,version=version+1 WHERE order_id=o.order_id RETURNING * INTO after_o;
  before_order:=to_jsonb(o);
 END IF;
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody SET held_raw=new_h,revision=revision+1 WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO after_c;
 PERFORM bitdx_v2_authority.bi2x_fee_v1_check_custody(after_c);
 orig:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'effectId',a.effect_id,'kind',a.kind,'role','OWNER','ownerId',a.owner_id,'orderId',a.order_id,'termsSha256',encode(a.terms_digest,'hex'),'qtyRaw',a.qty_raw,'beforeOrder',before_order,'afterOrder',to_jsonb(after_o),'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,'custodySha256Before',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex'),'custodySha256After',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(after_c),'hex'),'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,'feeRaw',0,'referralRaw',0,'treasuryRaw',0)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_leg_receipts VALUES(effect_arg,'OWNER',p.plan_ref,a.owner_id,a.terms_digest,a.qty_raw,0,0,0,orig,sha256(orig),pg_current_xact_id());
 RETURN orig;
END $order$;

-- Actual opening leg cash debit and independent reserve components. The
-- complete coordinator must apply both exact FIFO legs in one transaction.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_apply_opening_leg(plan_arg text,effect_arg text,role_arg text,lease_hash bytea) RETURNS bytea
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fill$
DECLARE p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;a bitdx_v2_authority.bi2x_fee_v1_effect_approval%ROWTYPE;o bitdx_v2_authority.bi2x_fee_v1_orders%ROWTYPE;after_o bitdx_v2_authority.bi2x_fee_v1_orders%ROWTYPE;c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;after_c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;t bitdx_v2_authority.bi2x_fee_v1_terms%ROWTYPE;pol bitdx_v2_authority.bi2x_fee_v1_policy%ROWTYPE;
 f jsonb;d jsonb;terms jsonb;ent record;rest record;al record;remaining bigint;rr bigint:=0;rf bigint:=0;ro bigint:=0;new_h numeric;new_t numeric;l bitdx_v2_authority.bi2x_fee_v1_lots%ROWTYPE;orig bytea;
BEGIN
 p:=bitdx_v2_authority.bi2x_fee_v1_require_plan(plan_arg,lease_hash,'OPEN');
 IF role_arg NOT IN('MAKER','TAKER') OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity x WHERE x.effect_id=effect_arg AND x.tx_id=pg_current_xact_id() AND x.kind='OPEN')
 THEN RAISE EXCEPTION 'exact global BI2X fee fill identity required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.bi2x_fee_v1_effect_approval x WHERE (x.plan_ref,x.effect_id,x.role,x.kind)=(plan_arg,effect_arg,role_arg,'OPEN_FILL');
 d:=convert_from(p.inner_bytes,'UTF8')::jsonb->'plan';
 SELECT x INTO STRICT f FROM jsonb_array_elements(d->'fills') x WHERE x->'effect'->>'effectId'=effect_arg;
 IF (f->>'qtyRaw',f->>'priceRaw') IS DISTINCT FROM (a.qty_raw::text,a.price_raw::text)
 OR (role_arg='MAKER' AND (f->>'makerOrderId',f->>'makerOwnerId') IS DISTINCT FROM (a.order_id,a.owner_id))
 OR (role_arg='TAKER' AND (d->'intent'->>'orderId',d->'intent'->>'ownerId') IS DISTINCT FROM (a.order_id,a.owner_id))
 THEN RAISE EXCEPTION 'BI2X fee fill differs from exact native marked plan' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT o FROM bitdx_v2_authority.bi2x_fee_v1_orders x WHERE (x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.order_id)=(p.release_ref,p.release_epoch,p.symbol,a.owner_id,a.order_id) FOR UPDATE;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(o.release_ref,o.release_epoch,o.owner_id) FOR UPDATE;
 PERFORM bitdx_v2_authority.bi2x_fee_v1_check_custody(c);
 IF o.state<>'OPEN' OR o.version<>a.expected_order_version OR c.revision<>a.expected_custody_version OR bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c)<>a.expected_custody_digest OR a.qty_raw>o.remaining_raw OR a.qty_raw<1 OR a.price_raw<1 OR a.price_raw>o.ceiling_raw OR (o.order_type='LIMIT' AND ((o.side='LONG' AND a.price_raw>o.limit_raw) OR (o.side='SHORT' AND a.price_raw<o.limit_raw))) OR (role_arg='MAKER' AND (o.time_in_force<>'GTC' OR o.order_type<>'LIMIT' OR a.price_raw<>o.limit_raw))
 OR o.version=9223372036854775807 OR c.revision=9223372036854775807 OR a.terms_digest<>o.terms_digest OR a.lot_id IS DISTINCT FROM (f->>'tradeId')||':'||o.side
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_lots x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(p.release_ref,p.release_epoch,a.owner_id) AND x.qty_raw>0 AND x.side<>o.side)
 THEN RAISE EXCEPTION 'actual BI2X order/custody/lot revision or side mismatch' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT t FROM bitdx_v2_authority.bi2x_fee_v1_terms x WHERE x.terms_digest=o.terms_digest AND (x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.policy_ref,x.policy_digest)=(p.release_ref,p.release_epoch,p.symbol,o.owner_id,o.policy_ref,o.policy_digest) AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT pol FROM bitdx_v2_authority.bi2x_fee_v1_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref,x.policy_digest)=(p.release_ref,p.release_epoch,p.symbol,o.policy_ref,o.policy_digest) AND x.active AND x.approved_until>clock_timestamp() FOR SHARE;
 terms:=convert_from(t.terms_bytes,'UTF8')::jsonb;
 SELECT * INTO STRICT ent FROM bitdx_v2_authority.bi2x_atomic_v4_hold(a.qty_raw,a.price_raw,o.leverage,pol.reserve_rate,true);
 SELECT * INTO STRICT al FROM bitdx_v2_authority.bi2x_fee_v1_allocation(terms,role_arg,a.qty_raw,a.price_raw);
 remaining:=o.remaining_raw-a.qty_raw;
 IF remaining>0 THEN SELECT * INTO STRICT rest FROM bitdx_v2_authority.bi2x_atomic_v4_hold(remaining,o.ceiling_raw,o.leverage,pol.reserve_rate,false);rr:=rest.risk;rf:=rest.fee;
  ro:=bitdx_v2_authority.bi2x_fee_v1_reserve(terms,remaining,o.ceiling_raw);END IF;
 IF ent.risk::numeric+rr>o.risk_raw OR ent.fee::numeric+rf>o.position_fee_raw OR al.fee_raw::numeric+ro>o.opening_fee_raw
 THEN RAISE EXCEPTION 'BI2X fee one atom independent component shortfall' USING ERRCODE='P8702';END IF;
 new_h:=c.held_raw-o.risk_raw-o.position_fee_raw-o.opening_fee_raw+ent.risk+ent.fee+rr+rf+ro;new_t:=c.total_raw-al.fee_raw;
 IF new_h<0 OR new_t<new_h THEN RAISE EXCEPTION 'BI2X fee unavailable cash or held funds' USING ERRCODE='P8702';END IF;
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_lots VALUES(a.lot_id,o.order_id,effect_arg,o.release_ref,o.release_epoch,o.symbol,o.owner_id,o.side,a.qty_raw,ent.notional,ent.risk,ent.fee,1) RETURNING * INTO l;
 UPDATE bitdx_v2_authority.bi2x_fee_v1_orders SET remaining_raw=remaining,filled_raw=filled_raw+a.qty_raw,risk_raw=rr,position_fee_raw=rf,opening_fee_raw=ro,version=version+1,state=CASE WHEN remaining=0 THEN 'FILLED' ELSE 'OPEN' END WHERE order_id=o.order_id RETURNING * INTO after_o;
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody SET total_raw=new_t,held_raw=new_h,revision=revision+1 WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO after_c;
 PERFORM bitdx_v2_authority.bi2x_fee_v1_check_custody(after_c);
 orig:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'effectId',effect_arg,'kind','OPEN_FILL','role',role_arg,'ownerId',o.owner_id,'orderId',o.order_id,'termsSha256',encode(o.terms_digest,'hex'),'qtyRaw',a.qty_raw,'priceRaw',a.price_raw,'beforeOrder',to_jsonb(o),'afterOrder',to_jsonb(after_o),'lot',to_jsonb(l),'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,'custodySha256Before',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex'),'custodySha256After',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(after_c),'hex'),'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,'notionalRaw',al.notional_raw,'effectiveRateRaw8',al.effective_rate,'feeRaw',al.fee_raw,'referralRaw',al.referral_raw,'treasuryRaw',al.treasury_raw)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_leg_receipts VALUES(effect_arg,role_arg,p.plan_ref,o.owner_id,o.terms_digest,a.qty_raw,al.fee_raw,al.referral_raw,al.treasury_raw,orig,sha256(orig),pg_current_xact_id());
 PERFORM bitdx_v2_authority.bi2x_fee_v1_credit(effect_arg,role_arg,'REFERRAL',lease_hash);
 PERFORM bitdx_v2_authority.bi2x_fee_v1_credit(effect_arg,role_arg,'TREASURY',lease_hash);
 RETURN orig;
END $fill$;

-- Separate BI2X ordinary clearing principal/surplus, not trader funds or
-- fee recipient credits. Funding proof is the actual immutable global
-- BI2X_CLEARING claim; no fee cash may be credited here.
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_clearing(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),owner_id text NOT NULL,custody_ref text NOT NULL UNIQUE,
 funding_ref text NOT NULL UNIQUE,approval_ref text NOT NULL CHECK(approval_ref<>''),approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 approved_until timestamptz NOT NULL,active boolean NOT NULL,funded_raw bigint NOT NULL CHECK(funded_raw>0),principal_raw bigint NOT NULL CHECK(principal_raw>=0 AND principal_raw<=funded_raw),surplus_raw bigint NOT NULL CHECK(surplus_raw>=0 AND (surplus_raw=0 OR principal_raw=funded_raw)),version bigint NOT NULL CHECK(version>0),
 CHECK(principal_raw::numeric+surplus_raw<=9223372036854775807),
 PRIMARY KEY(release_ref,release_epoch,symbol),FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_fee_v1_scope
);
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_clearing() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $clearing$
DECLARE claim bitdx_v2_authority.dedicated_funding_claim_v1%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'no fee clearing history removal' USING ERRCODE='P8701';END IF;
 IF TG_TABLE_NAME='bi2x_atomic_v4_custody' THEN
  IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_clearing x WHERE x.owner_id=NEW.owner_id OR x.custody_ref=NEW.custody_ref OR x.funding_ref=NEW.independent_funding_evidence_ref)
  THEN RAISE EXCEPTION 'BI2X clearing cannot be trader custody' USING ERRCODE='P8701';END IF;RETURN NEW;
 END IF;
 SELECT * INTO STRICT claim FROM bitdx_v2_authority.dedicated_funding_claim_v1 x WHERE (x.funding_ref,x.custody_ref,x.lane,x.release_ref,x.release_epoch,x.owner_id,x.asset)=(NEW.funding_ref,NEW.custody_ref,'BI2X_CLEARING',NEW.release_ref,NEW.release_epoch,NEW.owner_id,'BI2XUSD') FOR SHARE;
 IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE x.owner_id=NEW.owner_id OR x.custody_ref=NEW.custody_ref OR x.independent_funding_evidence_ref=NEW.funding_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_clearing x WHERE x.custody_ref=NEW.custody_ref OR x.independent_funding_evidence_ref=NEW.funding_ref)
 THEN RAISE EXCEPTION 'BI2X fee clearing distinct from trader/old clearing' USING ERRCODE='P8701';END IF;
 IF TG_OP='INSERT' THEN
  IF claim.approved_at>clock_timestamp() OR claim.enrollment_expires_at<=clock_timestamp() OR NEW.funded_raw<>claim.funded_raw OR NEW.principal_raw<>NEW.funded_raw OR NEW.surplus_raw<>0 OR NEW.version<>1
  THEN RAISE EXCEPTION 'actual independently prefunded BI2X clearing enrollment required' USING ERRCODE='P8701';END IF;RETURN NEW;
 END IF;
 IF (to_jsonb(NEW)-'principal_raw'-'surplus_raw'-'version'-'active') IS DISTINCT FROM (to_jsonb(OLD)-'principal_raw'-'surplus_raw'-'version'-'active') OR (NEW.active AND NOT OLD.active)
 OR (NEW.version<>OLD.version AND (session_user<>'bitdx_futures_bi2x_fee_exit_executor' OR NEW.version<>OLD.version+1))
 OR ((NEW.principal_raw,NEW.surplus_raw) IS DISTINCT FROM (OLD.principal_raw,OLD.surplus_raw) AND NEW.version<>OLD.version+1)
 THEN RAISE EXCEPTION 'BI2X fee clearing immutable/monotonic role' USING ERRCODE='P8701';END IF;RETURN NEW;
END $clearing$;
CREATE TRIGGER bi2x_fee_v1_clearing_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_clearing FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_clearing();
CREATE TRIGGER bi2x_fee_v1_custody_clearing_guard BEFORE INSERT OR UPDATE ON bitdx_v2_authority.bi2x_atomic_v4_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_fee_v1_clearing();
CREATE TRIGGER bi2x_fee_v1_zero_clearing_guard BEFORE INSERT ON bitdx_v2_authority.bi2x_atomic_v4_clearing FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.deny_bi2x_fee_v1_zero_intake();
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_clearing_digest(r bitdx_v2_authority.bi2x_fee_v1_clearing) RETURNS bytea
 LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp
 AS $$ SELECT sha256(convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','releaseRef',r.release_ref,'releaseEpoch',r.release_epoch,'symbol',r.symbol,'ownerId',r.owner_id,'custodyRef',r.custody_ref,'fundingRef',r.funding_ref,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),'fundedRaw',r.funded_raw,'principalRaw',r.principal_raw,'surplusRaw',r.surplus_raw,'version',r.version)::text,'UTF8')) $$;
CREATE TABLE bitdx_v2_authority.bi2x_fee_v1_clearing_facts(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_fee_v1_plan,effect_id text NOT NULL,
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),tx_id xid8 NOT NULL
);
CREATE TRIGGER bi2x_fee_v1_clearing_fact_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_fee_v1_clearing_facts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Native current-residual partial/final lot allocation and exact fee debit.
-- This private helper is called only inside the paired common transaction.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_close_leg(plan_arg text,effect_arg text,role_arg text,lease_hash bytea)
RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $close$
DECLARE p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;a bitdx_v2_authority.bi2x_fee_v1_effect_approval%ROWTYPE;l bitdx_v2_authority.bi2x_fee_v1_lots%ROWTYPE;after_l bitdx_v2_authority.bi2x_fee_v1_lots%ROWTYPE;o bitdx_v2_authority.bi2x_fee_v1_orders%ROWTYPE;c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;after_c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;t bitdx_v2_authority.bi2x_fee_v1_terms%ROWTYPE;
 d jsonb;outer_doc jsonb;side_doc jsonb;alloc jsonb;terms jsonb;al record;entry_alloc bigint;risk_alloc bigint;position_alloc bigint;pnl bigint;new_t numeric;new_h numeric;orig bytea;
BEGIN
 p:=bitdx_v2_authority.bi2x_fee_v1_require_plan(plan_arg,lease_hash,'CLOSE');
 IF role_arg NOT IN('MAKER','TAKER') OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity x WHERE x.effect_id=effect_arg AND x.tx_id=pg_current_xact_id() AND x.kind='EXIT')
 THEN RAISE EXCEPTION 'actual paired BI2X fee exit identity required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.bi2x_fee_v1_effect_approval x WHERE (x.plan_ref,x.effect_id,x.role,x.kind)=(plan_arg,effect_arg,role_arg,'CLOSE');
 d:=convert_from(p.inner_bytes,'UTF8')::jsonb->'plan';outer_doc:=convert_from(p.outer_bytes,'UTF8')::jsonb;
 SELECT * INTO STRICT l FROM bitdx_v2_authority.bi2x_fee_v1_lots x WHERE (x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.lot_id)=(p.release_ref,p.release_epoch,p.symbol,a.owner_id,a.lot_id) FOR UPDATE;
 SELECT * INTO STRICT o FROM bitdx_v2_authority.bi2x_fee_v1_orders WHERE order_id=l.origin_order_id;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(l.release_ref,l.release_epoch,l.owner_id) FOR UPDATE;
 PERFORM bitdx_v2_authority.bi2x_fee_v1_check_custody(c);
 IF l.side='LONG' THEN side_doc:=d->'first';alloc:=outer_doc->'firstAllocation';ELSE side_doc:=d->'second';alloc:=outer_doc->'secondAllocation';END IF;
 IF (d->>'effectId',d->>'priceRaw',side_doc->>'lotId',side_doc->>'ownerId',side_doc->>'orderId',side_doc->>'version',side_doc->>'qtyRaw',side_doc->>'entryNotionalRaw',side_doc->>'riskRaw',side_doc->>'feeRaw',side_doc->>'custodyVersion',side_doc->>'custodySha256')
 IS DISTINCT FROM (effect_arg,a.price_raw::text,l.lot_id,l.owner_id,l.origin_order_id,l.version::text,l.qty_raw::text,l.entry_raw::text,l.risk_raw::text,l.position_fee_raw::text,c.revision::text,encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex'))
 OR a.order_id<>l.origin_order_id OR a.expected_lot_version<>l.version OR a.expected_custody_version<>c.revision OR a.expected_custody_digest<>bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c)
 OR (role_arg='MAKER')<>(d->>'makerSide'=l.side) OR a.qty_raw<1 OR a.qty_raw>l.qty_raw OR a.price_raw<1 OR l.version=9223372036854775807 OR c.revision=9223372036854775807
 OR (d->>'kind'='WHOLE_PAIRED_CLOSE' AND a.qty_raw<>l.qty_raw) OR (d->>'kind'='PARTIAL_PAIRED_CLOSE' AND (a.qty_raw>=l.qty_raw OR (d->>'closeQtyRaw')::bigint<>a.qty_raw))
 OR d->>'kind' NOT IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE')
 THEN RAISE EXCEPTION 'BI2X exact actual lot/custody/current slice mismatch' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT t FROM bitdx_v2_authority.bi2x_fee_v1_terms x WHERE x.terms_digest=a.terms_digest AND (x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.policy_ref,x.policy_digest)=(p.release_ref,p.release_epoch,p.symbol,l.owner_id,side_doc->>'policyRef',decode(side_doc->>'policySha256','hex')) AND x.approved_until>clock_timestamp();
 IF t.terms_digest<>decode(CASE WHEN l.side='LONG' THEN outer_doc->>'firstTermsSha256' ELSE outer_doc->>'secondTermsSha256' END,'hex')
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref,x.policy_digest)=(t.release_ref,t.release_epoch,t.symbol,t.policy_ref,t.policy_digest) AND x.active AND x.approved_until>clock_timestamp())
 THEN RAISE EXCEPTION 'exact current independently authorized close fee/policy required' USING ERRCODE='P8701';END IF;
 entry_alloc:=div(l.entry_raw::numeric*a.qty_raw,l.qty_raw)::bigint;
 risk_alloc:=div(l.risk_raw::numeric*a.qty_raw,l.qty_raw)::bigint;
 position_alloc:=div(l.position_fee_raw::numeric*a.qty_raw,l.qty_raw)::bigint;
 IF entry_alloc<=0 OR risk_alloc<=0 THEN RAISE EXCEPTION 'BI2X partial slice atom shortfall' USING ERRCODE='P8702';END IF;
 terms:=convert_from(t.terms_bytes,'UTF8')::jsonb;
 SELECT * INTO STRICT al FROM bitdx_v2_authority.bi2x_fee_v1_allocation(terms,role_arg,a.qty_raw,a.price_raw);
 pnl:=CASE WHEN l.side='LONG' THEN al.notional_raw-entry_alloc ELSE entry_alloc-al.notional_raw END;
 IF pnl< -risk_alloc OR alloc IS DISTINCT FROM jsonb_build_object('qtyRaw',a.qty_raw,'entryNotionalRaw',entry_alloc,'riskReleasedRaw',risk_alloc,'positionFeeReleasedRaw',position_alloc,'pnlRaw',pnl,'role',role_arg,
 'fee',jsonb_build_object('notionalRaw',al.notional_raw,'effectiveRateRaw8',al.effective_rate,'feeRaw',al.fee_raw,'referralRaw',al.referral_raw,'treasuryRaw',al.treasury_raw))
 THEN RAISE EXCEPTION 'BI2X exact allocated entry/risk/PnL/fee mismatch or loss beyond released risk' USING ERRCODE='P8702';END IF;
 new_h:=c.held_raw-risk_alloc-position_alloc;new_t:=c.total_raw+pnl-al.fee_raw;
 IF new_h<0 OR new_t<new_h OR new_t>9223372036854775807 THEN RAISE EXCEPTION 'BI2X exact fee or trading loss insufficient custody' USING ERRCODE='P8702';END IF;
 UPDATE bitdx_v2_authority.bi2x_fee_v1_lots SET qty_raw=qty_raw-a.qty_raw,entry_raw=entry_raw-entry_alloc,risk_raw=risk_raw-risk_alloc,position_fee_raw=position_fee_raw-position_alloc,version=version+1 WHERE lot_id=l.lot_id RETURNING * INTO after_l;
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody SET total_raw=new_t,held_raw=new_h,revision=revision+1 WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO after_c;
 PERFORM bitdx_v2_authority.bi2x_fee_v1_check_custody(after_c);
 orig:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'effectId',effect_arg,'kind','CLOSE','role',role_arg,'ownerId',l.owner_id,'orderId',l.origin_order_id,'lotId',l.lot_id,'termsSha256',encode(t.terms_digest,'hex'),'qtyRaw',a.qty_raw,'priceRaw',a.price_raw,'beforeLot',to_jsonb(l),'afterLot',to_jsonb(after_l),'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,'custodySha256Before',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex'),'custodySha256After',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(after_c),'hex'),'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,'allocation',alloc,'feeRaw',al.fee_raw,'referralRaw',al.referral_raw,'treasuryRaw',al.treasury_raw)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_leg_receipts VALUES(effect_arg,role_arg,p.plan_ref,l.owner_id,t.terms_digest,a.qty_raw,al.fee_raw,al.referral_raw,al.treasury_raw,orig,sha256(orig),pg_current_xact_id());
 PERFORM bitdx_v2_authority.bi2x_fee_v1_credit(effect_arg,role_arg,'REFERRAL',lease_hash);
 PERFORM bitdx_v2_authority.bi2x_fee_v1_credit(effect_arg,role_arg,'TREASURY',lease_hash);
 RETURN pnl;
END $close$;

-- Paired isolated ordinary full/partial/final close. Only exact independently
-- approved separately prefunded BI2X clearing principal/surplus pays net
-- trader PnL. Fees debit the individual trader and credit separate recipients.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_paired_close(plan_arg text,effect_arg text,lease_hash bytea) RETURNS bytea
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pair$
DECLARE p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;d jsonb;g jsonb;c bitdx_v2_authority.bi2x_fee_v1_clearing%ROWTYPE;after_c bitdx_v2_authority.bi2x_fee_v1_clearing%ROWTYPE;
 m bigint;t bigint;net numeric;principal numeric;surplus numeric;room numeric;debit numeric;orig bytea;
BEGIN
 p:=bitdx_v2_authority.bi2x_fee_v1_require_plan(plan_arg,lease_hash,'CLOSE');
 d:=convert_from(p.inner_bytes,'UTF8')::jsonb->'plan';g:=d->'clearing';
 IF d->>'effectId' IS DISTINCT FROM effect_arg OR (d->'first'->>'ownerId')=(d->'second'->>'ownerId') OR (d->'first'->>'lotId')=(d->'second'->>'lotId')
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_fee_v1_effect_approval x WHERE (x.plan_ref,x.effect_id,x.kind)=(p.plan_ref,effect_arg,'CLOSE') AND x.role IN('MAKER','TAKER'))<>2
 THEN RAISE EXCEPTION 'exact distinct paired BI2X close approval required' USING ERRCODE='P8701';END IF;
 PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch)=(p.release_ref,p.release_epoch) AND x.owner_id IN(d->'first'->>'ownerId',d->'second'->>'ownerId') ORDER BY x.owner_id FOR UPDATE;
 PERFORM 1 FROM bitdx_v2_authority.bi2x_fee_v1_lots x WHERE x.lot_id IN(d->'first'->>'lotId',d->'second'->>'lotId') ORDER BY x.lot_id FOR UPDATE;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.bi2x_fee_v1_clearing x WHERE (x.release_ref,x.release_epoch,x.symbol)=(p.release_ref,p.release_epoch,p.symbol) AND x.active AND x.approved_until>clock_timestamp() FOR UPDATE;
 IF (g->>'ownerId',g->>'custodyRef',g->>'version',g->>'custodySha256',g->>'fundedRaw',g->>'principalRaw',g->>'surplusRaw')
 IS DISTINCT FROM (c.owner_id,c.custody_ref,c.version::text,encode(bitdx_v2_authority.bi2x_fee_v1_clearing_digest(c),'hex'),c.funded_raw::text,c.principal_raw::text,c.surplus_raw::text) OR c.version=9223372036854775807
 THEN RAISE EXCEPTION 'actual independent BI2X clearing scope/current revision required' USING ERRCODE='P8701';END IF;
 m:=bitdx_v2_authority.bi2x_fee_v1_close_leg(plan_arg,effect_arg,'MAKER',lease_hash);
 t:=bitdx_v2_authority.bi2x_fee_v1_close_leg(plan_arg,effect_arg,'TAKER',lease_hash);
 net:=m::numeric+t;principal:=c.principal_raw;surplus:=c.surplus_raw;
 IF net>principal+surplus THEN RAISE EXCEPTION 'BI2X actual clearing one atom shortfall' USING ERRCODE='P8702';END IF;
 IF net>=0 THEN debit:=least(net,surplus);surplus:=surplus-debit;principal:=principal-(net-debit);
 ELSE room:=least(-net,c.funded_raw-principal);principal:=principal+room;surplus:=surplus-net-room;END IF;
 IF principal<0 OR surplus<0 OR principal+surplus>9223372036854775807 OR principal>c.funded_raw THEN RAISE EXCEPTION 'BI2X clearing atom bound' USING ERRCODE='P8702';END IF;
 UPDATE bitdx_v2_authority.bi2x_fee_v1_clearing SET principal_raw=principal,surplus_raw=surplus,version=version+1 WHERE (release_ref,release_epoch,symbol)=(c.release_ref,c.release_epoch,c.symbol) RETURNING * INTO after_c;
 orig:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'effectId',effect_arg,'netTradingPnLRaw',net::text,'clearingBefore',to_jsonb(c),'clearingAfter',to_jsonb(after_c),'clearingSha256Before',encode(bitdx_v2_authority.bi2x_fee_v1_clearing_digest(c),'hex'),'clearingSha256After',encode(bitdx_v2_authority.bi2x_fee_v1_clearing_digest(after_c),'hex'))::text,'UTF8');
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_clearing_facts VALUES(plan_arg,effect_arg,orig,sha256(orig),pg_current_xact_id());
 RETURN orig;
END $pair$;

-- Exact original native V8 Book/source bytes. Do not reconstruct them in Go
-- or reuse the old marked V4 or stock V5 image parser. Native source includes
-- whole physical custody and residual positions plus original receipt/event
-- digests and separate actual fee recipient/clearing records.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_book_image(f bitdx_v2_authority.bi2x_fee_v1_scope) RETURNS bytea
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $book$
DECLARE rows jsonb;raw bytea;
BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.bi2x_fee_v1_orders x WHERE (x.release_ref,x.release_epoch,x.symbol,x.state)=(f.release_ref,f.release_epoch,f.symbol,'OPEN'))>512
 THEN RAISE EXCEPTION 'BI2X fee Book bound' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('order',to_jsonb(o),'custodyVersion',c.revision,'custodySha256',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex')) ORDER BY o.created_ns,o.order_id COLLATE "C"),'[]'::jsonb)
 INTO rows FROM bitdx_v2_authority.bi2x_fee_v1_orders o JOIN bitdx_v2_authority.bi2x_atomic_v4_custody c USING(release_ref,release_epoch,owner_id)
 WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(f.release_ref,f.release_epoch,f.symbol,'OPEN');
 raw:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','custodyLane','BI2X_ONLY','releaseRef',f.release_ref,'releaseEpoch',f.release_epoch,'symbol',f.symbol,'bookSequence',f.book_seq,'orders',rows)::text,'UTF8');
 IF octet_length(raw)>524288 THEN RAISE EXCEPTION 'BI2X fee Book bytes bound' USING ERRCODE='P8701';END IF;RETURN raw;
END $book$;
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_source_image(f bitdx_v2_authority.bi2x_fee_v1_scope,book_digest bytea) RETURNS bytea
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;custody jsonb;positions jsonb;orders jsonb;recipients jsonb;clearing jsonb;effects jsonb;postings jsonb;outcomes jsonb;events jsonb;raw bytea;
BEGIN
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 IF octet_length(book_digest)<>32 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch)=(f.release_ref,f.release_epoch))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_fee_v1_lots x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol))>1024
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_fee_v1_orders x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_fee_v1_recipients x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts r JOIN bitdx_v2_authority.bi2x_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(f.release_ref,f.release_epoch,f.symbol))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_fee_v1_postings x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_fee_v1_outcomes r JOIN bitdx_v2_authority.bi2x_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(f.release_ref,f.release_epoch,f.symbol))>2048
 THEN RAISE EXCEPTION 'BI2X fee complete source bound' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('ownerId',x.owner_id,'custodyRef',x.custody_ref,'revision',x.revision,'custodySha256',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(x),'hex'),'totalRaw',x.total_raw::text,'heldRaw',x.held_raw::text) ORDER BY x.owner_id COLLATE "C"),'[]'::jsonb) INTO custody FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch)=(f.release_ref,f.release_epoch);
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.lot_id COLLATE "C"),'[]'::jsonb) INTO positions FROM bitdx_v2_authority.bi2x_fee_v1_lots x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.order_id COLLATE "C"),'[]'::jsonb) INTO orders FROM bitdx_v2_authority.bi2x_fee_v1_orders x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('recipientId',x.recipient_id,'custodyRef',x.custody_ref,'approvalRef',x.approval_ref,'approvalSha256',encode(x.approval_digest,'hex'),'creditedRaw',x.credited_raw::text,'revision',x.revision,'custodySha256',encode(bitdx_v2_authority.bi2x_fee_v1_recipient_digest(x),'hex')) ORDER BY x.recipient_id COLLATE "C"),'[]'::jsonb) INTO recipients FROM bitdx_v2_authority.bi2x_fee_v1_recipients x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('ownerId',x.owner_id,'custodyRef',x.custody_ref,'version',x.version,'fundedRaw',x.funded_raw,'principalRaw',x.principal_raw,'surplusRaw',x.surplus_raw,'custodySha256',encode(bitdx_v2_authority.bi2x_fee_v1_clearing_digest(x),'hex'))),'[]'::jsonb) INTO clearing FROM bitdx_v2_authority.bi2x_fee_v1_clearing x WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',r.effect_id,'role',r.role,'outerPlanSha256',encode(p.outer_digest,'hex'),'receiptSha256',encode(r.original_digest,'hex')) ORDER BY r.effect_id COLLATE "C",r.role COLLATE "C"),'[]'::jsonb) INTO effects FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts r JOIN bitdx_v2_authority.bi2x_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',r.effect_id,'role',r.role,'kind',r.kind,'recipientId',r.recipient_id,'amountRaw',r.amount_raw,'postingSha256',encode(r.original_digest,'hex')) ORDER BY r.effect_id COLLATE "C",r.role COLLATE "C",r.kind COLLATE "C"),'[]'::jsonb) INTO postings FROM bitdx_v2_authority.bi2x_fee_v1_postings r WHERE (r.release_ref,r.release_epoch,r.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('outerPlanSha256',encode(p.outer_digest,'hex'),'outcomeSha256',encode(r.original_digest,'hex')) ORDER BY p.plan_ref COLLATE "C"),'[]'::jsonb) INTO outcomes FROM bitdx_v2_authority.bi2x_fee_v1_outcomes r JOIN bitdx_v2_authority.bi2x_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('outerPlanSha256',encode(p.outer_digest,'hex'),'dispatchNo',r.dispatch_no,'eventSha256',encode(r.original_digest,'hex')) ORDER BY r.dispatch_no),'[]'::jsonb) INTO events FROM bitdx_v2_authority.bi2x_fee_v1_outbox r JOIN bitdx_v2_authority.bi2x_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(f.release_ref,f.release_epoch,f.symbol);
 raw:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','custodyLane','BI2X_ONLY','releaseRef',f.release_ref,'releaseEpoch',f.release_epoch,'symbol',f.symbol,'writerId',s.writer_id,'writerGeneration',s.generation,'sourceSequence',f.source_seq,'bookSequence',f.book_seq,'bookSha256',encode(book_digest,'hex'),'custody',custody,'orders',orders,'positions',positions,'feeRecipients',recipients,'clearing',clearing,'effects',effects,'feePostings',postings,'outcomes',outcomes,'outbox',events)::text,'UTF8');
 IF octet_length(raw)>4194304 THEN RAISE EXCEPTION 'BI2X fee source bytes bound' USING ERRCODE='P8701';END IF;RETURN raw;
END $image$;

-- Finalize only actual committed effect component rows; the complete
-- future protected coordinator must also verify each exact canonical FIFO
-- fill/order-mode outcome (including no-effect FOK/post-only refusals).
-- This helper never fabricates such a refusal or publishes to Kafka.
CREATE FUNCTION bitdx_v2_authority.bi2x_fee_v1_finalize(plan_arg text,lease_hash bytea) RETURNS bytea
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $final$
DECLARE p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;f bitdx_v2_authority.bi2x_fee_v1_scope%ROWTYPE;rs jsonb;ps jsonb;cf jsonb;orig bytea;oh bytea;event bytea;book bytea;source bytea;tx xid8:=pg_current_xact_id();
BEGIN
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_fee_v1_plan x WHERE x.plan_ref=plan_arg;
 p:=bitdx_v2_authority.bi2x_fee_v1_require_plan(plan_arg,lease_hash,p.kind);
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts x WHERE x.plan_ref=plan_arg AND x.tx_id=tx)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_effect_approval a WHERE a.plan_ref=plan_arg AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts r WHERE (r.plan_ref,r.effect_id,r.role,r.tx_id)=(a.plan_ref,a.effect_id,a.role,tx)))
 OR (p.kind='CLOSE' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_clearing_facts x WHERE x.plan_ref=plan_arg AND x.tx_id=tx))
 OR (p.kind<>'CLOSE' AND EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_clearing_facts x WHERE x.plan_ref=plan_arg))
 THEN RAISE EXCEPTION 'exact complete native BI2X effect receipt roster required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT f FROM bitdx_v2_authority.bi2x_fee_v1_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(p.release_ref,p.release_epoch,p.symbol) FOR UPDATE;
 IF greatest(f.source_seq,f.book_seq,f.outbox_seq)=9223372036854775807 THEN RAISE EXCEPTION 'BI2X fee source overflow' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',r.effect_id,'role',r.role,'originalBytes',replace(encode(r.original_bytes,'base64'),E'\n',''),'originalSha256',encode(r.original_digest,'hex')) ORDER BY r.effect_id COLLATE "C",r.role COLLATE "C"),'[]'::jsonb) INTO rs FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts r WHERE r.plan_ref=plan_arg AND r.tx_id=tx;
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',r.effect_id,'role',r.role,'kind',r.kind,'originalBytes',replace(encode(r.original_bytes,'base64'),E'\n',''),'originalSha256',encode(r.original_digest,'hex')) ORDER BY r.effect_id COLLATE "C",r.role COLLATE "C",r.kind COLLATE "C"),'[]'::jsonb) INTO ps FROM bitdx_v2_authority.bi2x_fee_v1_postings r JOIN bitdx_v2_authority.bi2x_fee_v1_leg_receipts x USING(effect_id,role) WHERE x.plan_ref=plan_arg AND r.tx_id=tx;
 SELECT jsonb_build_object('originalBytes',replace(encode(r.original_bytes,'base64'),E'\n',''),'originalSha256',encode(r.original_digest,'hex')) INTO cf FROM bitdx_v2_authority.bi2x_fee_v1_clearing_facts r WHERE r.plan_ref=plan_arg AND r.tx_id=tx;
 orig:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'innerPlanSha256',encode(p.inner_digest,'hex'),'planRef',p.plan_ref,'kind',p.kind,'releaseRef',p.release_ref,'releaseEpoch',p.release_epoch,'symbol',p.symbol,'writerId',p.writer_id,'writerGeneration',p.generation,'sourceSequence',f.source_seq+1,'bookSequence',f.book_seq+1,'receipts',rs,'postings',ps,'clearing',cf)::text,'UTF8');oh:=sha256(orig);
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_outcomes VALUES(plan_arg,orig,oh,tx);
 UPDATE bitdx_v2_authority.bi2x_fee_v1_scope x SET source_seq=x.source_seq+1,book_seq=x.book_seq+1,outbox_seq=x.outbox_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(f.release_ref,f.release_epoch,f.symbol) RETURNING * INTO f;
 event:=convert_to(jsonb_build_object('version',8,'lane','BI2X_FEE_V1','kind',p.kind,'releaseRef',p.release_ref,'releaseEpoch',p.release_epoch,'symbol',p.symbol,'dispatchNo',f.outbox_seq,'outerPlanSha256',encode(p.outer_digest,'hex'),'outcomeSha256',encode(oh,'hex'),'writerId',p.writer_id,'writerGeneration',p.generation)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_outbox VALUES(plan_arg,f.outbox_seq,event,sha256(event),tx);
 book:=bitdx_v2_authority.bi2x_fee_v1_book_image(f);source:=bitdx_v2_authority.bi2x_fee_v1_source_image(f,sha256(book));
 INSERT INTO bitdx_v2_authority.bi2x_fee_v1_witness VALUES(plan_arg,oh,source,sha256(source),book,sha256(book),tx);
 RETURN orig;
END $final$;

-- No partial fee mutation may commit without the exact original same-XID
-- native result, outbox and observed current images, all effect receipts
-- and exact recipient allocation. A controlled executor leaves checks
-- deferred; arbitrary transaction control is not a proven runtime.
CREATE FUNCTION bitdx_v2_authority.check_bi2x_fee_v1_commit() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;z bitdx_v2_authority.bi2x_fee_v1_scope%ROWTYPE;s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;k bitdx_v2_authority.bi2x_fee_v1_checkpoint%ROWTYPE;w bitdx_v2_authority.bi2x_fee_v1_witness%ROWTYPE;outcome bitdx_v2_authority.bi2x_fee_v1_outcomes%ROWTYPE;box bitdx_v2_authority.bi2x_fee_v1_outbox%ROWTYPE;i bitdx_v2_authority.bi2x_fee_v1_inflight%ROWTYPE;now_ms bigint;
BEGIN
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_fee_v1_plan WHERE plan_ref=NEW.plan_ref;
 SELECT * INTO STRICT z FROM bitdx_v2_authority.bi2x_fee_v1_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(p.release_ref,p.release_epoch,p.symbol);
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(p.release_ref,p.release_epoch,p.symbol);
 SELECT * INTO STRICT k FROM bitdx_v2_authority.bi2x_fee_v1_checkpoint WHERE checkpoint_ref=p.checkpoint_ref;
 SELECT * INTO STRICT k FROM bitdx_v2_authority.bi2x_fee_v1_checkpoint WHERE checkpoint_ref=p.checkpoint_ref;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.bi2x_fee_v1_inflight WHERE plan_ref=p.plan_ref;
 SELECT * INTO STRICT outcome FROM bitdx_v2_authority.bi2x_fee_v1_outcomes WHERE plan_ref=p.plan_ref;
 SELECT * INTO STRICT w FROM bitdx_v2_authority.bi2x_fee_v1_witness WHERE plan_ref=p.plan_ref;
 SELECT * INTO STRICT box FROM bitdx_v2_authority.bi2x_fee_v1_outbox WHERE plan_ref=p.plan_ref;
 IF current_setting('transaction_isolation')<>'serializable' OR (p.kind='OPEN' AND session_user<>'bitdx_futures_bi2x_fee_atomic_executor') OR (p.kind IN('CANCEL','CLOSE') AND session_user<>'bitdx_futures_bi2x_fee_exit_executor')
 OR i.tx_id<>pg_current_xact_id() OR outcome.tx_id<>i.tx_id OR w.tx_id<>i.tx_id OR box.tx_id<>i.tx_id OR w.original_digest<>outcome.original_digest
 OR NOT z.active OR NOT s.active OR (s.writer_id,s.generation,s.token_digest) IS DISTINCT FROM (p.writer_id,p.generation,p.lease_digest) OR least(z.approved_until,s.approved_until,s.lease_expires_at,k.approved_until,p.approved_until)<=clock_timestamp()
 OR z.source_seq<>k.source_seq+1 OR z.book_seq<>k.book_seq+1 OR z.outbox_seq<>box.dispatch_no OR w.post_book<>bitdx_v2_authority.bi2x_fee_v1_book_image(z) OR w.post_source<>bitdx_v2_authority.bi2x_fee_v1_source_image(z,w.post_book_digest)
 THEN RAISE EXCEPTION 'actual native BI2X original same-transaction source/receipt/current scope missing' USING ERRCODE='P8701';END IF;
 now_ms:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;
 IF p.kind IN('OPEN','CLOSE') AND (now_ms>=p.mark_expires_ms OR (convert_from(p.current_recipient_bytes,'UTF8')::jsonb->>'expiresUnix')::bigint<=floor(extract(epoch FROM clock_timestamp()))::bigint)
 THEN RAISE EXCEPTION 'actual BI2X price/fee approval expired at controlled deferred check' USING ERRCODE='P8701';END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_effect_approval a WHERE a.plan_ref=p.plan_ref AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts r JOIN bitdx_v2_authority.atomic_v3_effect_identity e ON e.effect_id=r.effect_id WHERE (r.plan_ref,r.effect_id,r.role,r.tx_id,e.tx_id)=(a.plan_ref,a.effect_id,a.role,i.tx_id,i.tx_id)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts r JOIN bitdx_v2_authority.bi2x_fee_v1_effect_approval a USING(plan_ref,effect_id,role)
 WHERE r.plan_ref=p.plan_ref AND (r.tx_id<>i.tx_id OR (a.kind IN('RESERVE','CANCEL') AND (r.fee_raw<>0 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_postings x WHERE (x.effect_id,x.role)=(r.effect_id,r.role))))
 OR (a.kind IN('OPEN_FILL','CLOSE') AND (coalesce((SELECT sum(x.amount_raw) FROM bitdx_v2_authority.bi2x_fee_v1_postings x WHERE (x.effect_id,x.role,x.tx_id)=(r.effect_id,r.role,i.tx_id)),0)<>r.fee_raw
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_postings x WHERE (x.effect_id,x.role,x.tx_id,x.kind,x.amount_raw)=(r.effect_id,r.role,i.tx_id,'TREASURY',r.treasury_raw))
 OR (r.referral_raw>0 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_postings x WHERE (x.effect_id,x.role,x.tx_id,x.kind,x.amount_raw)=(r.effect_id,r.role,i.tx_id,'REFERRAL',r.referral_raw)))))))
 OR (p.kind='CLOSE' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_clearing_facts x WHERE x.plan_ref=p.plan_ref AND x.tx_id=i.tx_id))
 THEN RAISE EXCEPTION 'BI2X complete paired effect and fee allocation facts required' USING ERRCODE='P8701';END IF;
 -- Repeat exact independently admitted original recipient identity and current
 -- policy/terms bounds at the controlled deferred check.
 IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts r JOIN bitdx_v2_authority.bi2x_fee_v1_effect_approval a USING(plan_ref,effect_id,role)
 JOIN bitdx_v2_authority.bi2x_fee_v1_terms t ON t.terms_digest=r.terms_digest
 WHERE r.plan_ref=p.plan_ref AND a.kind IN('RESERVE','OPEN_FILL','CLOSE','CANCEL') AND ((a.kind<>'CANCEL' AND t.approved_until<=clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_policy q WHERE (q.release_ref,q.release_epoch,q.symbol,q.policy_ref,q.policy_digest)=(t.release_ref,t.release_epoch,t.symbol,t.policy_ref,t.policy_digest) AND q.active AND q.approved_until>clock_timestamp())))
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_leg_receipts r JOIN bitdx_v2_authority.bi2x_fee_v1_effect_approval a USING(plan_ref,effect_id,role)
 JOIN bitdx_v2_authority.bi2x_fee_v1_orders o ON o.order_id=a.order_id
 WHERE r.plan_ref=p.plan_ref AND a.kind='CANCEL' AND (r.terms_digest<>o.terms_digest OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_policy q WHERE (q.release_ref,q.release_epoch,q.symbol,q.policy_ref,q.policy_digest)=(o.release_ref,o.release_epoch,o.symbol,o.policy_ref,o.policy_digest) AND q.active AND q.approved_until>clock_timestamp())))
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_postings x JOIN bitdx_v2_authority.bi2x_fee_v1_leg_receipts r USING(effect_id,role) JOIN bitdx_v2_authority.bi2x_fee_v1_terms t ON t.terms_digest=r.terms_digest
 CROSS JOIN LATERAL (SELECT CASE WHEN x.kind='TREASURY' THEN convert_from(t.terms_bytes,'UTF8')::jsonb->'treasury' ELSE convert_from(t.terms_bytes,'UTF8')::jsonb->'referral' END AS want) expected
 WHERE r.plan_ref=p.plan_ref AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_recipients c
 WHERE (c.release_ref,c.release_epoch,c.symbol,c.recipient_id,c.custody_ref,c.approval_ref,c.approval_digest)=(p.release_ref,p.release_epoch,p.symbol,expected.want->>'recipientId',expected.want->>'custodyRef',expected.want->>'approvalRef',decode(expected.want->>'approvalSha256','hex')) AND c.recipient_id=x.recipient_id AND c.active AND c.approved_until>clock_timestamp()
 AND x.amount_raw=CASE WHEN x.kind='TREASURY' THEN r.treasury_raw ELSE r.referral_raw END))
 OR (p.kind='CLOSE' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_fee_v1_clearing c JOIN bitdx_v2_authority.bi2x_fee_v1_clearing_facts g ON g.plan_ref=p.plan_ref AND g.tx_id=i.tx_id
 WHERE (c.release_ref,c.release_epoch,c.symbol)=(p.release_ref,p.release_epoch,p.symbol) AND c.active AND c.approved_until>clock_timestamp()
 AND convert_from(g.original_bytes,'UTF8')::jsonb->>'clearingSha256After'=encode(bitdx_v2_authority.bi2x_fee_v1_clearing_digest(c),'hex')))
 THEN RAISE EXCEPTION 'BI2X exact current fee recipient/policy/funded clearing eligibility required' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $commit$;
CREATE FUNCTION bitdx_v2_authority.check_bi2x_fee_v1_recipient_balance() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $balance$
DECLARE credited numeric;actual numeric;
BEGIN
 SELECT c.credited_raw INTO STRICT actual FROM bitdx_v2_authority.bi2x_fee_v1_recipients c WHERE (c.release_ref,c.release_epoch,c.symbol,c.recipient_id)=(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.recipient_id);
 SELECT coalesce(sum(x.amount_raw),0) INTO credited FROM bitdx_v2_authority.bi2x_fee_v1_postings x WHERE (x.release_ref,x.release_epoch,x.symbol,x.recipient_id)=(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.recipient_id);
 IF actual<>credited THEN RAISE EXCEPTION 'actual BI2X recipient balance must equal original postings' USING ERRCODE='P8701';END IF;RETURN NULL;
END $balance$;
CREATE CONSTRAINT TRIGGER bi2x_fee_v1_recipient_balance AFTER INSERT OR UPDATE ON bitdx_v2_authority.bi2x_fee_v1_recipients DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_fee_v1_recipient_balance();
CREATE CONSTRAINT TRIGGER bi2x_fee_v1_posting_balance AFTER INSERT ON bitdx_v2_authority.bi2x_fee_v1_postings DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_fee_v1_recipient_balance();

CREATE CONSTRAINT TRIGGER bi2x_fee_v1_inflight_commit AFTER INSERT ON bitdx_v2_authority.bi2x_fee_v1_inflight DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_fee_v1_commit();
CREATE CONSTRAINT TRIGGER bi2x_fee_v1_leg_commit AFTER INSERT ON bitdx_v2_authority.bi2x_fee_v1_leg_receipts DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_fee_v1_commit();

-- Native unsigned original/current observation. Independent V8 recovery
-- signer must bind this raw exact envelope after actual native installation.
-- Read never re-executes or adopts an old image as current.
CREATE FUNCTION bitdx_v2_authority.read_bi2x_fee_v1_original(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,plan_hash bytea) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE p bitdx_v2_authority.bi2x_fee_v1_plan%ROWTYPE;f bitdx_v2_authority.bi2x_fee_v1_scope%ROWTYPE;s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;i bitdx_v2_authority.bi2x_fee_v1_inflight%ROWTYPE;o bitdx_v2_authority.bi2x_fee_v1_outcomes%ROWTYPE;w bitdx_v2_authority.bi2x_fee_v1_witness%ROWTYPE;b bitdx_v2_authority.bi2x_fee_v1_outbox%ROWTYPE;k bitdx_v2_authority.bi2x_fee_v1_checkpoint%ROWTYPE;cw bytea;cs bytea;
BEGIN
 IF session_user<>'bitdx_futures_bi2x_fee_recovery_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on' OR book<>'BI2X-BI2XUSD' OR octet_length(plan_hash)<>32 OR octet_length(lease_hash)<>32
 THEN RAISE EXCEPTION 'exact BI2X fee read-only role scope required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT f FROM bitdx_v2_authority.bi2x_fee_v1_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash) AND x.active;
 IF NOT f.active OR least(f.approved_until,s.approved_until,s.lease_expires_at)<=clock_timestamp() THEN RAISE EXCEPTION 'current independent BI2X fee recovery lease unavailable' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_fee_v1_plan x WHERE (x.release_ref,x.release_epoch,x.symbol,x.outer_digest)=(rel,ep,book,plan_hash);
 SELECT * INTO STRICT i FROM bitdx_v2_authority.bi2x_fee_v1_inflight WHERE plan_ref=p.plan_ref;
 SELECT * INTO STRICT o FROM bitdx_v2_authority.bi2x_fee_v1_outcomes WHERE plan_ref=p.plan_ref;
 SELECT * INTO STRICT w FROM bitdx_v2_authority.bi2x_fee_v1_witness WHERE plan_ref=p.plan_ref;
 SELECT * INTO STRICT b FROM bitdx_v2_authority.bi2x_fee_v1_outbox WHERE plan_ref=p.plan_ref;
 IF (o.tx_id,w.tx_id,b.tx_id,w.original_digest) IS DISTINCT FROM (i.tx_id,i.tx_id,i.tx_id,o.original_digest) THEN RAISE EXCEPTION 'exact original BI2X fee receipt/witness/outbox lineage required' USING ERRCODE='P8701';END IF;
 cw:=bitdx_v2_authority.bi2x_fee_v1_book_image(f);cs:=bitdx_v2_authority.bi2x_fee_v1_source_image(f,sha256(cw));
 IF least(f.approved_until,s.approved_until,s.lease_expires_at)<=clock_timestamp() THEN RAISE EXCEPTION 'current read lease expired' USING ERRCODE='P8701';END IF;
 RETURN jsonb_build_object('version',8,'lane','BI2X_FEE_V1','custodyLane','BI2X_ONLY','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,'outerPlanSha256',encode(p.outer_digest,'hex'),'innerPlanSha256',encode(p.inner_digest,'hex'),'planRef',p.plan_ref,'kind',p.kind,'outcomeSha256',encode(o.original_digest,'hex'),'outcomeBytes',replace(encode(o.original_bytes,'base64'),E'\n',''),'eventSha256',encode(b.original_digest,'hex'),'eventBytes',replace(encode(b.original_bytes,'base64'),E'\n',''),'preSourceSequence',k.source_seq,'preBookSequence',k.book_seq,'postSourceSequence',k.source_seq+1,'postBookSequence',k.book_seq+1,'preSourceSha256',encode(i.before_source_digest,'hex'),'preBookSha256',encode(i.before_book_digest,'hex'),'postSourceSha256',encode(w.post_source_digest,'hex'),'postBookSha256',encode(w.post_book_digest,'hex'),'postSourceBytes',replace(encode(w.post_source,'base64'),E'\n',''),'postBookBytes',replace(encode(w.post_book,'base64'),E'\n',''),'currentSourceSequence',f.source_seq,'currentBookSequence',f.book_seq,'currentSourceSha256',encode(sha256(cs),'hex'),'currentBookSha256',encode(sha256(cw),'hex'));
END $read$;

-- No standalone helper grants: all V8 functions/producers remain source
-- components pending complete exclusive wallet and independent role review.
DO $revoke$ DECLARE r record;BEGIN
 FOR r IN SELECT p.oid::regprocedure AS proc FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='bitdx_v2_authority' AND (p.proname LIKE 'bi2x_fee_v1_%' OR p.proname LIKE 'guard_bi2x_fee_v1_%' OR p.proname IN('deny_bi2x_fee_v1_zero_intake','check_bi2x_fee_v1_commit','check_bi2x_fee_v1_recipient_balance','read_bi2x_fee_v1_original')) LOOP
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',r.proc);
 END LOOP;
END $revoke$;
COMMIT;
