-- REVIEW ONLY. Dedicated STOCK_CROSS_V1 protocol 6 locked producer and
-- reserve/cancel original native witness, rebased against actual 31ac8180bdf8123a2e4984fb9cd7dfacdd0680a6
-- (fee exit SQL SHA 85cff953604d94454871fb740288e55ab399a9b1a5fc84531278799136900fc0;
-- historical release dc6c03597c45ef4855167c3d183595aa4489b18c SQL SHA 38a428aeb2ddbaafc03ce8013dbb96e73661a53213eeb9a348c117c13ee99116).
-- New V6 logical Book separates shared custody head from per-symbol order
-- rows; V3/V5 current Book/source and old writers cannot operate this release.
-- Cross reservation rows are NOT matchable orders. No Cross fills, settlement,
-- native funding, roles/grants, seeds, activation or actual installation.
BEGIN;
DO $review_stop$ BEGIN RAISE EXCEPTION 'UNMOUNTED CROSS V6: exact protected adapter and independent checkpoint producer review required' USING ERRCODE='P8701'; END $review_stop$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
DO $cross_predecessors$
BEGIN
 IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.check_mode_identity_lineage_v3()')) IS DISTINCT FROM 'f5664a1c6fb3d86bac6d8241bacfbea0bf008883bcadc8cfe2fca38e9edc43bf'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.check_atomic_v3_commit()')) IS DISTINCT FROM 'dc74405c44fa611342e9a308f815ba05f53919120212d47eae762e87695d5abd'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.require_ordinary_hold_lease_v1(text,bigint,text,bigint,text,bytea)')) IS DISTINCT FROM 'a673e09015bf7944812da6135857c967ef60f6fed16ced63d5d2b7863366e143'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.guard_atomic_fee_v1_scope_mode()')) IS DISTINCT FROM 'af49fd019e8fc282104c59f5981695ec098876e8bab0b751c3cceb5b3b9638d0'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.atomic_v3_book_image(text,bigint,text,bigint)')) IS DISTINCT FROM 'd3c1919eca2ae4f8e52ed819421eb500ae5828e5fc33b6ac72e91ba98afca28a'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_book_image(text,bigint,text,bigint)')) IS DISTINCT FROM '52a133fd96f1b13424453ab330d55a50627450f7e79ce9679e145869d5824aa9'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.atomic_v3_source_image(bitdx_v2_authority.atomic_v3_scope,bytea)')) IS DISTINCT FROM 'e551d72e1f66b97a9b34d1b664591d9d3b5c4f40e5f129e5df7647d7794312a9'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_source_image(bitdx_v2_authority.atomic_v3_scope,bytea)')) IS DISTINCT FROM '33bf49bdeae03ce9781f4b5723971d6d54cb63e2bf2ec553532229c407f24cb9'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.guard_historical_release_mutation_v1()')) IS DISTINCT FROM '5b730bbbad5cabfb7b77fe1d7f96a15ddb0193ac0e37106f7182bdc1e4c40c19'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.guard_historical_release_lease_v1()')) IS DISTINCT FROM '53b670074c2c8f240d38f3318b97dd7d113c834cd3f6a8180d9ed12a70027653'
 THEN RAISE EXCEPTION 'exact V6 predecessor prosrc required' USING ERRCODE='P8701';END IF;
END $cross_predecessors$;

-- No role/enrollment provisioned by this migration. A durable admitted row
-- is an exclusive V6 release marker even after expiry/revocation; never old fallback.
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_release(
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),
 approval_ref text NOT NULL CHECK(approval_ref<>''),approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 approved_until timestamptz NOT NULL,active boolean NOT NULL,
 checkpoint_signer_ref text NOT NULL CHECK(checkpoint_signer_ref<>''),checkpoint_key_digest bytea NOT NULL CHECK(octet_length(checkpoint_key_digest)=32),
 mark_signer_ref text NOT NULL CHECK(mark_signer_ref<>''),mark_key_digest bytea NOT NULL CHECK(octet_length(mark_key_digest)=32 AND mark_key_digest<>checkpoint_key_digest),
 lock_revision bigint NOT NULL CHECK(lock_revision>0),lock_xid xid8,pending_action text,
 release_only_ref text,pending_safety_ref text,
 PRIMARY KEY(release_ref,release_epoch)
);
-- Separately independently authorized, CURRENT release-only grant for one
-- exact previously reserved hold in the historical custody partition. A
-- new current lease set is native scope, not a rewrite of old identity.
-- Original approval/signature and all nine current lease records MUST be
-- independently authenticated by protected release authority before admission.
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_safety_grant(
 grant_ref text PRIMARY KEY CHECK(grant_ref~'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 grant_bytes bytea NOT NULL CHECK(octet_length(grant_bytes) BETWEEN 1 AND 16384),
 grant_digest bytea NOT NULL UNIQUE CHECK(grant_digest=sha256(grant_bytes)),
 signer_ref text NOT NULL,signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,owner_id text NOT NULL,order_id text NOT NULL,
 cancel_action_ref text NOT NULL UNIQUE CHECK(cancel_action_ref~'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 custody_ref text NOT NULL,expected_custody_version bigint NOT NULL CHECK(expected_custody_version>0),expected_custody_digest bytea NOT NULL CHECK(octet_length(expected_custody_digest)=32),
 expected_order_version bigint NOT NULL CHECK(expected_order_version>0),
 original_policy_ref text NOT NULL,original_policy_digest bytea NOT NULL CHECK(octet_length(original_policy_digest)=32),
 original_fee_terms_digest bytea CHECK(original_fee_terms_digest IS NULL OR octet_length(original_fee_terms_digest)=32),
 original_reserve_receipt_digest bytea NOT NULL CHECK(octet_length(original_reserve_receipt_digest)=32),
 exact_hold_digest bytea NOT NULL CHECK(octet_length(exact_hold_digest)=32),
 lease_set_digest bytea NOT NULL CHECK(octet_length(lease_set_digest)=32),
 checkpoint_signer_ref text NOT NULL CHECK(checkpoint_signer_ref<>signer_ref),
 checkpoint_key_digest bytea NOT NULL CHECK(octet_length(checkpoint_key_digest)=32 AND checkpoint_key_digest<>signer_key_digest),
 issued_at timestamptz NOT NULL,approved_until timestamptz NOT NULL CHECK(approved_until>issued_at),
 FOREIGN KEY(release_ref,release_epoch) REFERENCES bitdx_v2_authority.atomic_cross_v1_release
);
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_safety_revocation(
 grant_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_cross_v1_safety_grant,
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),original_digest bytea NOT NULL CHECK(original_digest=sha256(original_bytes)),
 signer_ref text NOT NULL,signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),recorded_at timestamptz NOT NULL
);
CREATE TRIGGER atomic_cross_v1_safety_revocation_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_safety_revocation FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_safety_lease(
 grant_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_cross_v1_safety_grant,
 symbol text NOT NULL CHECK(symbol IN('ADA-BI2XUSD','AVAX-BI2XUSD','BTC-BI2XUSD','DOGE-BI2XUSD','ETH-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','TAO-BI2XUSD','XRP-BI2XUSD')),
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 approved_until timestamptz NOT NULL,lease_expires_at timestamptz NOT NULL CHECK(lease_expires_at<=approved_until),PRIMARY KEY(grant_ref,symbol)
);
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_safety_transition(
 grant_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_cross_v1_safety_grant,
 previous_pending_action text,previous_pending_safety_ref text REFERENCES bitdx_v2_authority.atomic_cross_v1_safety_grant,
 previous_heads bytea NOT NULL CHECK(octet_length(previous_heads) BETWEEN 1 AND 65536),previous_heads_digest bytea NOT NULL CHECK(previous_heads_digest=sha256(previous_heads)),
 new_heads bytea NOT NULL CHECK(octet_length(new_heads) BETWEEN 1 AND 65536),new_heads_digest bytea NOT NULL CHECK(new_heads_digest=sha256(new_heads)),
 actual_roster bytea NOT NULL CHECK(octet_length(actual_roster) BETWEEN 1 AND 4194304),actual_roster_digest bytea NOT NULL CHECK(actual_roster_digest=sha256(actual_roster)),
 tx_id xid8 NOT NULL,transition_ms bigint NOT NULL CHECK(transition_ms>0)
);
CREATE TRIGGER atomic_cross_v1_grant_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_safety_grant FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_cross_v1_safety_lease_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_safety_lease FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_cross_v1_safety_transition_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_safety_transition FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
ALTER TABLE bitdx_v2_authority.atomic_cross_v1_release ADD FOREIGN KEY(release_only_ref) REFERENCES bitdx_v2_authority.atomic_cross_v1_safety_grant,
 ADD FOREIGN KEY(pending_safety_ref) REFERENCES bitdx_v2_authority.atomic_cross_v1_safety_grant;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_current_until(z bitdx_v2_authority.atomic_cross_v1_release) RETURNS timestamptz
 LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $until$
 SELECT CASE WHEN z.release_only_ref IS NULL THEN CASE WHEN z.active THEN z.approved_until ELSE NULL END ELSE
 (SELECT q.approved_until FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=z.release_only_ref AND (q.release_ref,q.release_epoch)=(z.release_ref,z.release_epoch) AND q.issued_at<=clock_timestamp()
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_safety_revocation r WHERE r.grant_ref=q.grant_ref)) END
$until$;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(z bitdx_v2_authority.atomic_cross_v1_release) RETURNS text
 LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pin$
 SELECT CASE WHEN z.release_only_ref IS NULL THEN z.checkpoint_signer_ref ELSE (SELECT q.checkpoint_signer_ref FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=z.release_only_ref) END
$pin$;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z bitdx_v2_authority.atomic_cross_v1_release) RETURNS bytea
 LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pin$
 SELECT CASE WHEN z.release_only_ref IS NULL THEN z.checkpoint_key_digest ELSE (SELECT q.checkpoint_key_digest FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=z.release_only_ref) END
$pin$;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_admit_release_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $gate$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'persistent V6 release cannot be removed' USING ERRCODE='P8701';END IF;
 IF TG_OP='UPDATE' THEN
  IF (to_jsonb(NEW)-'active'-'lock_revision'-'lock_xid'-'pending_action'-'release_only_ref'-'pending_safety_ref') IS DISTINCT FROM
  (to_jsonb(OLD)-'active'-'lock_revision'-'lock_xid'-'pending_action'-'release_only_ref'-'pending_safety_ref') OR (NEW.active AND NOT OLD.active)
  THEN RAISE EXCEPTION 'immutable V6 trading release approval' USING ERRCODE='P8701';END IF;
  IF NEW.release_only_ref IS DISTINCT FROM OLD.release_only_ref THEN
   IF session_user<>'bitdx_futures_v6_cross_release_admitter' OR NEW.release_only_ref IS NULL OR NEW.pending_safety_ref IS DISTINCT FROM NEW.release_only_ref
   OR NEW.pending_action IS DISTINCT FROM OLD.pending_action OR NEW.lock_revision<>OLD.lock_revision+1 OR NEW.lock_xid IS DISTINCT FROM pg_current_xact_id()
   OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=NEW.release_only_ref AND (q.release_ref,q.release_epoch)=(OLD.release_ref,OLD.release_epoch) AND q.issued_at<=clock_timestamp() AND q.approved_until>clock_timestamp() AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_safety_revocation r WHERE r.grant_ref=q.grant_ref))
   OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
   THEN RAISE EXCEPTION 'distinct current release-only authority required' USING ERRCODE='P8701';END IF;
   RETURN NEW;
  END IF;
  IF (NEW.lock_revision,NEW.lock_xid,NEW.pending_action,NEW.pending_safety_ref) IS DISTINCT FROM (OLD.lock_revision,OLD.lock_xid,OLD.pending_action,OLD.pending_safety_ref)
  AND (session_user NOT IN('bitdx_futures_v6_cross_reserve_executor','bitdx_futures_v6_cross_checkpoint_admitter')
  OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
  OR NOT ((NEW.lock_revision=OLD.lock_revision+1 AND (NEW.pending_action,NEW.pending_safety_ref) IS NOT DISTINCT FROM (OLD.pending_action,OLD.pending_safety_ref))
  OR (NEW.lock_revision=OLD.lock_revision AND OLD.lock_xid=pg_current_xact_id() AND (NEW.pending_action,NEW.pending_safety_ref) IS DISTINCT FROM (OLD.pending_action,OLD.pending_safety_ref)))
  OR NEW.lock_xid IS DISTINCT FROM pg_current_xact_id())
  THEN RAISE EXCEPTION 'fixed V6 controlled revision required' USING ERRCODE='P8701';END IF;
  IF NEW.pending_safety_ref IS DISTINCT FROM OLD.pending_safety_ref AND (session_user<>'bitdx_futures_v6_cross_checkpoint_admitter' OR OLD.pending_safety_ref IS NULL OR NEW.pending_safety_ref IS NOT NULL OR NEW.pending_action IS NOT NULL)
  THEN RAISE EXCEPTION 'only complete safety transition checkpoint acknowledgement can clear pending' USING ERRCODE='P8701';END IF;
  IF NEW.pending_action IS DISTINCT FROM OLD.pending_action AND
   ((session_user='bitdx_futures_v6_cross_reserve_executor' AND (OLD.pending_action IS NOT NULL OR NEW.pending_action IS NULL OR OLD.pending_safety_ref IS NOT NULL))
    OR (session_user='bitdx_futures_v6_cross_checkpoint_admitter' AND (OLD.pending_action IS NULL OR NEW.pending_action IS NOT NULL)))
  THEN RAISE EXCEPTION 'V6 pending action transition denied' USING ERRCODE='P8701';END IF;
  RETURN NEW;
 END IF;
 -- Initial activation remains a separately controlled, exclusive owner operation.
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR NOT NEW.active OR NEW.approved_until<=clock_timestamp() OR NEW.lock_revision<>1 OR NEW.lock_xid IS NOT NULL OR NEW.pending_action IS NOT NULL OR NEW.release_only_ref IS NOT NULL OR NEW.pending_safety_ref IS NOT NULL
 THEN RAISE EXCEPTION 'fresh independently approved V6 release required' USING ERRCODE='P8701';END IF;
 LOCK TABLE bitdx_v2_authority.atomic_v3_scope,bitdx_v2_authority.atomic_v3_custody,bitdx_v2_authority.atomic_v3_orders,
 bitdx_v2_authority.atomic_v3_lots,bitdx_v2_authority.atomic_v3_lot_slices,bitdx_v2_authority.atomic_v3_consumed_lots,
 bitdx_v2_authority.ordinary_hold_leases_v1,bitdx_v2_authority.ordinary_mode_identity_fence_v3,bitdx_v2_authority.atomic_fee_v1_scope,
 bitdx_v2_authority.ordinary_owned_place_admissions_v1,bitdx_v2_authority.ordinary_order_holds_v1,bitdx_v2_authority.ordinary_position_holds_v1,
 bitdx_v2_authority.ordinary_hold_intents_v1,bitdx_v2_authority.ordinary_mode_plan_intake_v3,bitdx_v2_authority.atomic_v3_exit_intake,
 bitdx_v2_authority.atomic_v3_receipts,bitdx_v2_authority.atomic_v3_outcomes,bitdx_v2_authority.atomic_v3_witness,bitdx_v2_authority.atomic_v3_exit_receipts,
 bitdx_v2_authority.atomic_fee_v1_plan,bitdx_v2_authority.atomic_fee_v1_order_receipts,bitdx_v2_authority.atomic_fee_v1_effects,
 bitdx_v2_authority.atomic_fee_v1_exit_intake,
 bitdx_v2_authority.atomic_fee_v1_exit_inflight,
 bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness,
 bitdx_v2_authority.atomic_fee_v1_exit_receipts,
 bitdx_v2_authority.atomic_fee_v1_consumed_lots,
 bitdx_v2_authority.atomic_fee_v1_lot_slices,
 bitdx_v2_authority.atomic_fee_v1_exit_outbox,
 bitdx_v2_authority.atomic_fee_v1_exit_witness,
 bitdx_v2_authority.atomic_fee_v1_exit_instruction_refs,
 bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts,
 bitdx_v2_authority.atomic_fee_v1_exit_fee_postings,
 bitdx_v2_authority.atomic_fee_current_recipient_approval_v1,
 bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1,
 bitdx_v2_authority.dedicated_funding_claim_v1,bitdx_v2_authority.atomic_v3_clearing,bitdx_v2_authority.atomic_fee_v1_recipients,
 bitdx_v2_authority.historical_release_lease_v1,bitdx_v2_authority.historical_release_intake_v1,bitdx_v2_authority.historical_release_inflight_v1,
 bitdx_v2_authority.historical_release_receipts_v1,bitdx_v2_authority.historical_release_outbox_v1,bitdx_v2_authority.historical_release_witness_v1,
 bitdx_v2_authority.atomic_v3_effect_identity IN ACCESS EXCLUSIVE MODE;
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(NEW.release_ref,NEW.release_epoch)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())<>9
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol<>'BI2X-BI2XUSD' AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exact all-nine exclusive V6 source scope required' USING ERRCODE='P8701';END IF;
 -- This candidate can retain existing isolated obligations for measurement,
 -- but does not coexecute the old native writers after V6 admission. A later
 -- integrated V6 match/exit adapter is required for active isolated/Cross parity.
 -- Persistent denial of affected old symbols is global across releases.
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 x WHERE x.symbol<>'BI2X-BI2XUSD')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 x WHERE x.symbol<>'BI2X-BI2XUSD')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_intents_v1 x WHERE x.symbol<>'BI2X-BI2XUSD')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 x WHERE x.symbol<>'BI2X-BI2XUSD' AND x.state='OPEN')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_position_holds_v1 x WHERE x.symbol<>'BI2X-BI2XUSD' AND x.position_locked_raw>0)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_intake)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_outcomes)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_witness)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_plan)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_effects)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_intake)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_inflight)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_consumed_lots)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_lot_slices)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_outbox)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_witness)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_instruction_refs)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_approval_v1)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1)
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_lease_v1 x WHERE x.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1'))
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_intake_v1 i JOIN bitdx_v2_authority.historical_release_lease_v1 h USING(authority_ref) WHERE h.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1'))
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_inflight_v1 f JOIN bitdx_v2_authority.historical_release_intake_v1 i USING(action_ref) JOIN bitdx_v2_authority.historical_release_lease_v1 h USING(authority_ref) WHERE h.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1'))
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_receipts_v1 r WHERE r.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1'))
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_outbox_v1 r WHERE r.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1'))
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_witness_v1 w JOIN bitdx_v2_authority.historical_release_receipts_v1 r USING(action_ref) WHERE r.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1'))
 OR EXISTS(SELECT FROM bitdx_v2_authority.dedicated_funding_claim_v1 f WHERE f.lane IN('STOCK_NINE','STOCK_CLEARING') AND (f.release_ref,f.release_epoch)<>(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)<>(NEW.release_ref,NEW.release_epoch) OR c.revision<>1 OR c.held_raw<>0
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.dedicated_funding_claim_v1 f WHERE (f.release_ref,f.release_epoch,f.owner_id,f.custody_ref,f.funding_ref,f.lane,f.asset,f.funded_raw)
 =(c.release_ref,c.release_epoch,c.owner_id,c.custody_ref,c.independent_funding_evidence_ref,'STOCK_NINE',c.asset,c.total_raw)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_clearing c WHERE (c.release_ref,c.release_epoch)<>(NEW.release_ref,NEW.release_epoch) OR c.version<>1 OR c.principal_raw<>c.funded_raw OR c.surplus_raw<>0
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.dedicated_funding_claim_v1 f WHERE (f.release_ref,f.release_epoch,f.owner_id,f.custody_ref,f.funding_ref,f.lane,f.asset,f.funded_raw)=(c.release_ref,c.release_epoch,c.owner_id,c.custody_ref,c.independent_funding_evidence_ref,'STOCK_CLEARING',c.asset,c.funded_raw::numeric)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_recipients r WHERE (r.release_ref,r.release_epoch)<>(NEW.release_ref,NEW.release_epoch) OR r.revision<>1 OR r.credited_raw<>0)
 THEN RAISE EXCEPTION 'V6 initial scope cannot strand or reinterpret any affected historical admission, identity or obligation' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $gate$;
CREATE TRIGGER atomic_cross_v1_release_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_release
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_admit_release_guard();

CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_tx_holds_gate(rel text,ep bigint) RETURNS boolean LANGUAGE sql VOLATILE
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $held$
 SELECT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(rel,ep)
 AND bitdx_v2_authority.atomic_cross_v1_current_until(z)>clock_timestamp() AND z.lock_xid=pg_current_xact_id_if_assigned())
$held$;
-- This is the pre-scope MVCC revision fence. ALL V6 participating mutation
-- paths must take it before ANY symbol scope or account row; this source only
-- admits reserve/cancel, no other V6 writers. Never clear pending generically.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_lock_lane(rel text,ep bigint,ack text)
 RETURNS bitdx_v2_authority.atomic_cross_v1_release LANGUAGE plpgsql
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lock$
DECLARE z bitdx_v2_authority.atomic_cross_v1_release%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR NOT ((session_user='bitdx_futures_v6_cross_reserve_executor' AND ack IS NULL) OR
  session_user='bitdx_futures_v6_cross_checkpoint_admitter')
 THEN RAISE EXCEPTION 'fixed V6 gate caller required' USING ERRCODE='P8701';END IF;
 UPDATE bitdx_v2_authority.atomic_cross_v1_release x SET lock_revision=lock_revision+1,lock_xid=pg_current_xact_id()
 WHERE (x.release_ref,x.release_epoch)=(rel,ep) AND bitdx_v2_authority.atomic_cross_v1_current_until(x)>clock_timestamp()
 AND x.lock_revision<9223372036854775807 AND coalesce(x.pending_safety_ref,x.pending_action) IS NOT DISTINCT FROM ack RETURNING * INTO z;
 IF NOT FOUND THEN RAISE EXCEPTION 'V6 release unapproved, pending checkpoint or stale lane' USING ERRCODE='P8701';END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol COLLATE "C" FOR UPDATE;
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())<>9
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol<>'BI2X-BI2XUSD' AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'actual all-nine V6 scope/old-held exclusion unavailable' USING ERRCODE='P8701';END IF;
 RETURN z;
END $lock$;

-- Native old state may remain historically readable by original receipt
-- routes, never adopted as a current V6 Book/source. This guard is also
-- applied to all old custody/order/lot mutation tables with actual scope.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $deny$
DECLARE rel text; ep bigint; admitted boolean;
BEGIN
 IF TG_OP='DELETE' THEN rel:=OLD.release_ref;ep:=OLD.release_epoch; ELSE rel:=NEW.release_ref;ep:=NEW.release_epoch;END IF;
 admitted:=EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(rel,ep));
 IF TG_OP='UPDATE' THEN admitted:=admitted OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(OLD.release_ref,OLD.release_epoch));END IF;
 IF admitted AND TG_OP='UPDATE' AND TG_TABLE_NAME IN('atomic_v3_scope','atomic_fee_v1_scope') THEN
  IF TG_TABLE_NAME='atomic_v3_scope' THEN
  IF session_user='bitdx_futures_v6_cross_release_admitter' AND bitdx_v2_authority.atomic_cross_v1_tx_holds_gate(rel,ep)
  AND EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z JOIN bitdx_v2_authority.atomic_cross_v1_safety_lease l ON l.grant_ref=z.release_only_ref
  WHERE (z.release_ref,z.release_epoch,l.symbol,l.writer_id,l.generation,l.token_digest,l.approved_until,l.lease_expires_at)=(rel,ep,NEW.symbol,NEW.writer_id,NEW.generation,NEW.token_digest,NEW.approved_until,NEW.lease_expires_at))
  AND (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.source_seq,NEW.book_seq,NEW.outbox_seq)=(OLD.release_ref,OLD.release_epoch,OLD.symbol,OLD.source_seq+1,OLD.book_seq,OLD.outbox_seq)
  AND NEW.active AND NEW.generation>OLD.generation AND NEW.token_digest<>OLD.token_digest AND NEW.independent_release_approval_ref IS NOT DISTINCT FROM (SELECT z.release_only_ref FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(rel,ep)) THEN RETURN NEW;END IF;
  END IF;
  -- Preserve actual deactivation, never rotate or rewrite a live V6 source.
  IF OLD.active AND NOT NEW.active AND (to_jsonb(NEW)-'active') IS NOT DISTINCT FROM (to_jsonb(OLD)-'active') THEN RETURN NEW;END IF;
 END IF;
 IF admitted AND NOT (TG_OP='UPDATE' AND TG_TABLE_NAME IN('atomic_v3_scope','atomic_v3_custody')
 AND session_user='bitdx_futures_v6_cross_reserve_executor' AND bitdx_v2_authority.atomic_cross_v1_tx_holds_gate(rel,ep))
 THEN RAISE EXCEPTION 'old mutation cannot operate persistent V6 source' USING ERRCODE='P8701';END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $deny$;
CREATE TRIGGER atomic_cross_v1_scope_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
CREATE TRIGGER atomic_cross_v1_custody_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
CREATE TRIGGER atomic_cross_v1_old_orders_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_orders FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
CREATE TRIGGER atomic_cross_v1_old_lots_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_lots FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
CREATE TRIGGER atomic_cross_v1_old_clearing_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_clearing FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
CREATE TRIGGER atomic_cross_v1_old_fee_recipient_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_recipients FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
CREATE TRIGGER atomic_cross_v1_old_fee_scope_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
-- Newly actual fee exit routes have their own original role/inflight, but
-- none may operate an admitted V6 release or populate stale current proof.
CREATE TRIGGER atomic_cross_v1_old_fee_exit_1_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_intake FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
CREATE TRIGGER atomic_cross_v1_old_fee_exit_2_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_outbox FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();
CREATE TRIGGER atomic_cross_v1_old_fee_exit_3_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_fee_postings FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_guard_stock_rows();

-- Immutable, separately verified actual native plan and current witness
-- admission. No canonical role proof is generated here. Actual outer bytes
-- must be independently authenticated by the new protected typed adapter.
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_plan(
 action_ref text PRIMARY KEY CHECK(action_ref~'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 effect_id text NOT NULL UNIQUE CHECK(effect_id='cross-v6-'||encode(sha256(convert_to('BITDX_FUTURES_CROSS_V6_ACTION_V1'||chr(10)||action_ref,'UTF8')),'hex')),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,owner_id text NOT NULL,
 order_id text NOT NULL,client_order_id text NOT NULL,kind text NOT NULL CHECK(kind IN('RESERVE','CANCEL')),
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 plan_bytes bytea NOT NULL CHECK(octet_length(plan_bytes) BETWEEN 1 AND 16384),
 plan_digest bytea NOT NULL UNIQUE CHECK(octet_length(plan_digest)=32 AND plan_digest=sha256(plan_bytes)),
 witness_bytes bytea NOT NULL CHECK(octet_length(witness_bytes) BETWEEN 1 AND 4194304),
 witness_digest bytea NOT NULL CHECK(witness_digest=sha256(witness_bytes)),
 owner_proof_bytes bytea NOT NULL CHECK(octet_length(owner_proof_bytes) BETWEEN 1 AND 8192),
 owner_proof_digest bytea NOT NULL CHECK(octet_length(owner_proof_digest)=32 AND owner_proof_digest=sha256(owner_proof_bytes)),
 policy_proof_bytes bytea NOT NULL CHECK(octet_length(policy_proof_bytes) BETWEEN 1 AND 8192),
 policy_proof_digest bytea NOT NULL CHECK(octet_length(policy_proof_digest)=32 AND policy_proof_digest=sha256(policy_proof_bytes) AND policy_proof_digest<>owner_proof_digest),
 owner_signer_ref text NOT NULL,owner_key_digest bytea NOT NULL CHECK(octet_length(owner_key_digest)=32),owner_signature bytea NOT NULL CHECK(octet_length(owner_signature)=64),
 policy_signer_ref text NOT NULL CHECK(policy_signer_ref<>owner_signer_ref),policy_key_digest bytea NOT NULL CHECK(octet_length(policy_key_digest)=32 AND policy_key_digest<>owner_key_digest),policy_signature bytea NOT NULL CHECK(octet_length(policy_signature)=64),
 witness_signer_ref text NOT NULL CHECK(witness_signer_ref<>owner_signer_ref AND witness_signer_ref<>policy_signer_ref),
 witness_key_digest bytea NOT NULL CHECK(octet_length(witness_key_digest)=32 AND witness_key_digest<>owner_key_digest AND witness_key_digest<>policy_key_digest),
 witness_signature bytea NOT NULL CHECK(octet_length(witness_signature)=64),
 fee_terms_digest bytea REFERENCES bitdx_v2_authority.atomic_fee_v1_terms(terms_digest),
 fee_proof_digest bytea CHECK(fee_proof_digest IS NULL OR octet_length(fee_proof_digest)=32),
 CHECK((fee_terms_digest IS NULL)=(fee_proof_digest IS NULL)),
 approved_until timestamptz NOT NULL,
 -- Expiry supplied only after independently verifying minimum across every
 -- applicable owner, policy, custody, checkpoint and actual authority horizon.
 independently_verified_until timestamptz NOT NULL CHECK(independently_verified_until<=approved_until),
 FOREIGN KEY(release_ref,release_epoch) REFERENCES bitdx_v2_authority.atomic_cross_v1_release,
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_v3_scope,
 FOREIGN KEY(release_ref,release_epoch,owner_id) REFERENCES bitdx_v2_authority.atomic_v3_custody,
 CHECK(order_id=bitdx_v2_authority.ordinary_mode_order_identity_v3(symbol,release_ref,owner_id,client_order_id))
);
CREATE TRIGGER atomic_cross_v1_plan_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_plan FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Distinct protocol lineage retains one global deterministic order marker.
-- Only exact names from actual fee V5 successor may be replaced.
ALTER TABLE bitdx_v2_authority.ordinary_mode_identity_fence_v3 ADD COLUMN cross_plan_ref text UNIQUE REFERENCES bitdx_v2_authority.atomic_cross_v1_plan(action_ref);
ALTER TABLE bitdx_v2_authority.ordinary_mode_identity_fence_v3 DROP CONSTRAINT ordinary_mode_identity_fee_protocol_v5,
 DROP CONSTRAINT ordinary_mode_identity_fee_family_v5,
 ADD CONSTRAINT ordinary_mode_identity_cross_protocol_v6 CHECK(protocol_version IN(2,3,5,6)),
 ADD CONSTRAINT ordinary_mode_identity_cross_family_v6 CHECK(
 (protocol_version=2 AND v2_admission_order_id IS NOT NULL AND v2_admission_order_id=order_id AND v3_plan_ref IS NULL AND fee_plan_ref IS NULL AND cross_plan_ref IS NULL)
 OR(protocol_version=3 AND v2_admission_order_id IS NULL AND v3_plan_ref IS NOT NULL AND fee_plan_ref IS NULL AND cross_plan_ref IS NULL)
 OR(protocol_version=5 AND v2_admission_order_id IS NULL AND v3_plan_ref IS NULL AND fee_plan_ref IS NOT NULL AND cross_plan_ref IS NULL)
 OR(protocol_version=6 AND v2_admission_order_id IS NULL AND v3_plan_ref IS NULL AND fee_plan_ref IS NULL AND cross_plan_ref IS NOT NULL));
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_orders(
 order_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_mode_identity_fence_v3,
 reserve_action text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.atomic_cross_v1_plan(action_ref),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,owner_id text NOT NULL,
 side text NOT NULL CHECK(side IN('LONG','SHORT')),margin_mode text NOT NULL CHECK(margin_mode='CROSS'),
 policy_ref text NOT NULL,policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),fee_terms_digest bytea REFERENCES bitdx_v2_authority.atomic_fee_v1_terms,
 qty_raw bigint NOT NULL CHECK(qty_raw>0),remaining_raw bigint NOT NULL CHECK(remaining_raw>=0),ceiling_raw bigint NOT NULL CHECK(ceiling_raw>0),
 leverage bigint NOT NULL CHECK(leverage BETWEEN 1 AND 100),risk_raw bigint NOT NULL CHECK(risk_raw>=0),position_fee_raw bigint NOT NULL CHECK(position_fee_raw>=0),opening_fee_raw bigint NOT NULL CHECK(opening_fee_raw>=0),
 version bigint NOT NULL CHECK(version>0),state text NOT NULL CHECK(state IN('RESERVED_ONLY','CANCELED')),
 cancel_action text UNIQUE REFERENCES bitdx_v2_authority.atomic_cross_v1_plan(action_ref),
 CHECK((state='RESERVED_ONLY' AND remaining_raw=qty_raw AND risk_raw>0 AND version=1 AND cancel_action IS NULL)
 OR(state='CANCELED' AND remaining_raw=0 AND risk_raw=0 AND position_fee_raw=0 AND opening_fee_raw=0 AND version=2 AND cancel_action IS NOT NULL)),
 CHECK(fee_terms_digest IS NOT NULL OR opening_fee_raw=0),
 FOREIGN KEY(release_ref,release_epoch,owner_id) REFERENCES bitdx_v2_authority.atomic_v3_custody,
 FOREIGN KEY(release_ref,release_epoch,symbol,policy_ref) REFERENCES bitdx_v2_authority.atomic_v3_policy
);
-- Separate future actual Cross lot and funding encumbrance sources. This
-- reserve-only candidate INSERTS NO LOT or other encumbrance. Future producer
-- needs separate same-XID original receipt and terminal/partial lineage.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_order_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR session_user<>'bitdx_futures_v6_cross_reserve_executor' OR NOT bitdx_v2_authority.atomic_cross_v1_tx_holds_gate(NEW.release_ref,NEW.release_epoch)
 THEN RAISE EXCEPTION 'fixed V6 reservation transaction required' USING ERRCODE='P8701';END IF;
 IF TG_OP='UPDATE' AND ((to_jsonb(NEW)-'remaining_raw'-'risk_raw'-'position_fee_raw'-'opening_fee_raw'-'version'-'state'-'cancel_action') IS DISTINCT FROM
 (to_jsonb(OLD)-'remaining_raw'-'risk_raw'-'position_fee_raw'-'opening_fee_raw'-'version'-'state'-'cancel_action') OR OLD.state<>'RESERVED_ONLY' OR NEW.state<>'CANCELED')
 THEN RAISE EXCEPTION 'V6 reserve-only order lineage immutable' USING ERRCODE='P8701';END IF;
 IF TG_OP='INSERT' AND NEW.state<>'RESERVED_ONLY' THEN RAISE EXCEPTION 'V6 new hold must be reserved only' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_cross_v1_order_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_orders FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_order_guard();
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_lots(
 lot_id text PRIMARY KEY,origin_order_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_cross_v1_orders,
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,owner_id text NOT NULL,
 side text NOT NULL CHECK(side IN('LONG','SHORT')),margin_mode text NOT NULL CHECK(margin_mode='CROSS'),
 policy_ref text NOT NULL,policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),
 qty_raw bigint NOT NULL CHECK(qty_raw>0),entry_notional_raw numeric(38,0) NOT NULL CHECK(entry_notional_raw>0),
 risk_raw bigint NOT NULL CHECK(risk_raw>0),position_fee_raw bigint NOT NULL CHECK(position_fee_raw>=0),
 version bigint NOT NULL CHECK(version>0),
 FOREIGN KEY(release_ref,release_epoch,owner_id) REFERENCES bitdx_v2_authority.atomic_v3_custody,
 FOREIGN KEY(release_ref,release_epoch,symbol,policy_ref) REFERENCES bitdx_v2_authority.atomic_v3_policy
);
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_funding_holds(
 hold_ref text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,owner_id text NOT NULL,
 evidence_digest bytea NOT NULL CHECK(octet_length(evidence_digest)=32),revision bigint NOT NULL CHECK(revision>0),
 amount_raw numeric(38,0) NOT NULL CHECK(amount_raw>0),
 FOREIGN KEY(release_ref,release_epoch,owner_id) REFERENCES bitdx_v2_authority.atomic_v3_custody
);
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_deny_unimplemented() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $deny$
BEGIN RAISE EXCEPTION 'no admitted V6 lot or non-order encumbrance producer in reserve-only source' USING ERRCODE='P8701';END $deny$;
CREATE TRIGGER atomic_cross_v1_no_lot_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_lots FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_deny_unimplemented();
CREATE TRIGGER atomic_cross_v1_no_funding_hold_write BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_funding_holds FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_deny_unimplemented();
-- Actual source row projections: both old strict isolated/fee and V6 Cross,
-- never infer Cross from mutable user-config, never include clearing/recipients.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_order_rows(rel text,ep bigint,acct text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $rows$
DECLARE rows jsonb;
BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(rel,ep,acct,'OPEN'))
 +(SELECT count(*) FROM bitdx_v2_authority.atomic_cross_v1_orders o WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(rel,ep,acct,'RESERVED_ONLY'))>4096
 THEN RAISE EXCEPTION 'V6 complete order roster too large' USING ERRCODE='P8701';END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders o LEFT JOIN bitdx_v2_authority.atomic_fee_v1_order_terms t ON t.order_id=o.order_id
 WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(rel,ep,acct,'OPEN') AND o.opening_fee_raw>0 AND t.terms_digest IS NULL)
 THEN RAISE EXCEPTION 'actual old order opening escrow lacks exact terms' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(q.doc ORDER BY q.id COLLATE "C"),'[]'::jsonb) INTO rows FROM(
 SELECT o.order_id id,jsonb_build_object('OrderID',o.order_id,'Symbol',o.symbol,'Side',o.side,'Mode','ISOLATED','PolicyRef',o.policy_ref,'PolicySHA256',encode(o.policy_digest,'hex'),
 'FeeTermsSHA256',coalesce(encode(t.terms_digest,'hex'),''),'Version',o.version,'RemainingRaw',o.remaining_raw,'CeilingRaw',o.max_price_raw,'Leverage',o.leverage,
 'RiskRaw',o.risk_raw,'PositionFeeRaw',o.fee_raw,'OpeningFeeRaw',o.opening_fee_raw) doc
 FROM bitdx_v2_authority.atomic_v3_orders o LEFT JOIN bitdx_v2_authority.atomic_fee_v1_order_terms t ON t.order_id=o.order_id
 WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(rel,ep,acct,'OPEN')
 UNION ALL SELECT o.order_id,jsonb_build_object('OrderID',o.order_id,'Symbol',o.symbol,'Side',o.side,'Mode',o.margin_mode,'PolicyRef',o.policy_ref,'PolicySHA256',encode(o.policy_digest,'hex'),
 'FeeTermsSHA256',coalesce(encode(o.fee_terms_digest,'hex'),''),'Version',o.version,'RemainingRaw',o.remaining_raw,'CeilingRaw',o.ceiling_raw,'Leverage',o.leverage,
 'RiskRaw',o.risk_raw,'PositionFeeRaw',o.position_fee_raw,'OpeningFeeRaw',o.opening_fee_raw)
 FROM bitdx_v2_authority.atomic_cross_v1_orders o WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(rel,ep,acct,'RESERVED_ONLY')) q;
 RETURN rows;
END $rows$;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_lot_rows(rel text,ep bigint,acct text) RETURNS jsonb
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $rows$
DECLARE rows jsonb;
BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_live_lots l WHERE (l.release_ref,l.release_epoch,l.owner_id)=(rel,ep,acct))
 +(SELECT count(*) FROM bitdx_v2_authority.atomic_cross_v1_lots l WHERE (l.release_ref,l.release_epoch,l.owner_id)=(rel,ep,acct))>4096
 THEN RAISE EXCEPTION 'V6 complete lot roster too large' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(q.doc ORDER BY q.id COLLATE "C"),'[]'::jsonb) INTO rows FROM(
 SELECT l.lot_id id,jsonb_build_object('LotID',l.lot_id,'OriginOrderID',l.origin_order_id,'Symbol',l.symbol,'Side',l.side,'Mode','ISOLATED','PolicyRef',o.policy_ref,'PolicySHA256',encode(o.policy_digest,'hex'),
 'LotSHA256',encode(sha256(convert_to(to_jsonb(l)::text,'UTF8')),'hex'),'Version',l.version,'QtyRaw',l.qty_raw,'RiskRaw',l.risk_raw,'PositionFeeRaw',l.fee_raw,'EntryNotionalRaw',l.entry_notional_raw::text) doc
 FROM bitdx_v2_authority.atomic_v3_live_lots l JOIN bitdx_v2_authority.atomic_v3_orders o ON o.order_id=l.origin_order_id
 WHERE (l.release_ref,l.release_epoch,l.owner_id)=(rel,ep,acct)
 UNION ALL SELECT l.lot_id,jsonb_build_object('LotID',l.lot_id,'OriginOrderID',l.origin_order_id,'Symbol',l.symbol,'Side',l.side,'Mode',l.margin_mode,'PolicyRef',l.policy_ref,'PolicySHA256',encode(l.policy_digest,'hex'),
 'LotSHA256',encode(sha256(convert_to(to_jsonb(l)::text,'UTF8')),'hex'),'Version',l.version,'QtyRaw',l.qty_raw,'RiskRaw',l.risk_raw,'PositionFeeRaw',l.position_fee_raw,'EntryNotionalRaw',l.entry_notional_raw::text)
 FROM bitdx_v2_authority.atomic_cross_v1_lots l WHERE (l.release_ref,l.release_epoch,l.owner_id)=(rel,ep,acct)) q;
 RETURN rows;
END $rows$;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_account_roster(rel text,ep bigint,acct text) RETURNS jsonb
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $roster$
DECLARE c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;f bitdx_v2_authority.dedicated_funding_claim_v1%ROWTYPE;
 orders jsonb;lots jsonb;funding jsonb;scope_doc jsonb;roster jsonb;known numeric;
BEGIN
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id,z.asset)=(rel,ep,acct,'BI2XUSD');
 SELECT * INTO STRICT f FROM bitdx_v2_authority.dedicated_funding_claim_v1 z WHERE (z.release_ref,z.release_epoch,z.owner_id,z.asset,z.lane,z.custody_ref,z.funding_ref)
 =(rel,ep,acct,'BI2XUSD','STOCK_NINE',c.custody_ref,c.independent_funding_evidence_ref);
 orders:=bitdx_v2_authority.atomic_cross_v1_order_rows(rel,ep,acct);
 lots:=bitdx_v2_authority.atomic_cross_v1_lot_rows(rel,ep,acct);
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_cross_v1_funding_holds z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(rel,ep,acct))>4096
 THEN RAISE EXCEPTION 'V6 complete funding hold roster too large' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('Ref',z.hold_ref,'EvidenceSHA256',encode(z.evidence_digest,'hex'),'Version',z.revision,'AmountRaw',z.amount_raw::text)
 ORDER BY z.hold_ref COLLATE "C"),'[]'::jsonb) INTO funding FROM bitdx_v2_authority.atomic_cross_v1_funding_holds z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(rel,ep,acct);
 SELECT coalesce(sum((x->>'RiskRaw')::numeric+(x->>'PositionFeeRaw')::numeric+(x->>'OpeningFeeRaw')::numeric),0)
 +(SELECT coalesce(sum((y->>'RiskRaw')::numeric+(y->>'PositionFeeRaw')::numeric),0) FROM jsonb_array_elements(lots) y)
 +(SELECT coalesce(sum((y->>'AmountRaw')::numeric),0) FROM jsonb_array_elements(funding) y)
 INTO known FROM jsonb_array_elements(orders) x;
 IF known IS DISTINCT FROM c.held_raw OR c.total_raw<c.held_raw OR c.held_raw<0
 OR (SELECT count(*) FROM jsonb_array_elements(orders))<>(SELECT count(DISTINCT x->>'OrderID') FROM jsonb_array_elements(orders) x)
 OR (SELECT count(*) FROM jsonb_array_elements(lots))<>(SELECT count(DISTINCT x->>'LotID') FROM jsonb_array_elements(lots) x)
 THEN RAISE EXCEPTION 'V6 native custody full held/unique roster not reconciled' USING ERRCODE='P8702';END IF;
 scope_doc:=jsonb_build_object('ReleaseRef',rel,'Lane','STOCK_NINE','Asset',c.asset,'OwnerID',acct,'CustodyRef',c.custody_ref,'FundingEvidenceRef',f.funding_ref,
 'FundingEvidenceSHA256',encode(f.funding_digest,'hex'),'CustodySourceSHA256',encode(f.custody_source_digest,'hex'),'ReleaseEpoch',ep);
 roster:=jsonb_build_object('Version',1,'Scope',scope_doc,'CustodySHA256',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),
 'Revision',c.revision,'TotalRaw',c.total_raw::text,'HeldRaw',c.held_raw::text,'Orders',orders,'Lots',lots,'FundingHolds',funding);
 RETURN roster||jsonb_build_object('CompleteRosterSHA256',encode(sha256(convert_to(roster::text,'UTF8')),'hex'));
END $roster$;
-- Persistent V6 release excludes any newly active old stock hold lease.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_old_lease_guard() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $deny$
BEGIN
 IF NEW.active AND NEW.symbol<>'BI2X-BI2XUSD' AND EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z JOIN bitdx_v2_authority.atomic_v3_scope s USING(release_ref,release_epoch) WHERE s.symbol=NEW.symbol)
 THEN RAISE EXCEPTION 'persistent V6 release excludes old hold writer' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $deny$;
CREATE TRIGGER atomic_cross_v1_old_lease_write BEFORE INSERT OR UPDATE ON bitdx_v2_authority.ordinary_hold_leases_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_old_lease_guard();

-- Revocation is deny-only, separately independently authenticated; serializes
-- on the same release row before any current grant effect or pending ack.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_safety_revoke_guard() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $deny$
DECLARE g bitdx_v2_authority.atomic_cross_v1_safety_grant%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_release_admitter' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'fixed independently verified release revocation role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=NEW.grant_ref;
 PERFORM 1 FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(g.release_ref,g.release_epoch) FOR UPDATE;
 IF (NEW.signer_ref,NEW.signer_key_digest) IS DISTINCT FROM (g.signer_ref,g.signer_key_digest) OR NEW.recorded_at>clock_timestamp()
 OR convert_from(NEW.original_bytes,'UTF8')::jsonb IS DISTINCT FROM jsonb_build_object('version',1,'kind','REVOKE_RELEASE_ONLY','grantRef',g.grant_ref,'grantSha256',encode(g.grant_digest,'hex'),'recordedMS',floor(extract(epoch FROM NEW.recorded_at)*1000)::bigint)
 THEN RAISE EXCEPTION 'exact independent revocation original required' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $deny$;
CREATE TRIGGER atomic_cross_v1_safety_revoke_insert BEFORE INSERT ON bitdx_v2_authority.atomic_cross_v1_safety_revocation FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_safety_revoke_guard();

-- A historical stock release route is distinct and preserved for non-V6
-- releases. Persistent V6 initial marker cannot strand previous authorities;
-- no newly active old historical scope may compete after V6 admission.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_old_historical_lease_guard() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $deny$
BEGIN
 IF NEW.active AND NEW.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1') AND EXISTS(
 SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z JOIN bitdx_v2_authority.atomic_v3_scope s USING(release_ref,release_epoch) WHERE s.symbol=NEW.symbol)
 THEN RAISE EXCEPTION 'persistent V6 release excludes old historical stock writer; use distinct V6 safety proof' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $deny$;
CREATE TRIGGER atomic_cross_v1_old_historical_lease_write BEFORE INSERT OR UPDATE ON bitdx_v2_authority.historical_release_lease_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_old_historical_lease_guard();
-- Complete V6 logical Book: unlike V3/V5, per-symbol rows carry no shared
-- custody revision; that binding belongs to the signed V6 source below.
-- Cross reservations explicitly NOT matchable. No V3/V5 Book/reader fallback.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_book_image(rel text,ep bigint,sym text,seq bigint)
 RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE rows jsonb;out_bytes bytea;
BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,sym,'OPEN'))
 +(SELECT count(*) FROM bitdx_v2_authority.atomic_cross_v1_orders o WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,sym,'RESERVED_ONLY'))>512
 THEN RAISE EXCEPTION 'V6 logical Book exceeds boundary' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(q.doc ORDER BY q.id COLLATE "C"),'[]'::jsonb) INTO rows FROM (
 SELECT o.order_id id,jsonb_build_object('orderId',o.order_id,'kind','ISOLATED_RESTING','ownerId',o.owner_id,'clientId',o.client_id,'side',o.side,
 'marginMode','ISOLATED','qtyRaw',o.qty_raw,'remainingRaw',o.remaining_raw,'limitRaw',o.limit_raw,'ceilingRaw',o.max_price_raw,'createdNS',o.created_ns,
 'riskRaw',o.risk_raw,'positionFeeRaw',o.fee_raw,'openingFeeRaw',o.opening_fee_raw,'version',o.version,'policyRef',o.policy_ref,'policySha256',encode(o.policy_digest,'hex'),
 'feeTermsSha256',coalesce(encode(t.terms_digest,'hex'),'')) doc
 FROM bitdx_v2_authority.atomic_v3_orders o LEFT JOIN bitdx_v2_authority.atomic_fee_v1_order_terms t ON t.order_id=o.order_id WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,sym,'OPEN')
 UNION ALL SELECT o.order_id,jsonb_build_object('orderId',o.order_id,'kind','CROSS_RESERVED_ONLY','ownerId',o.owner_id,'side',o.side,'marginMode',o.margin_mode,
 'qtyRaw',o.qty_raw,'remainingRaw',o.remaining_raw,'ceilingRaw',o.ceiling_raw,'riskRaw',o.risk_raw,'positionFeeRaw',o.position_fee_raw,'openingFeeRaw',o.opening_fee_raw,
 'version',o.version,'policyRef',o.policy_ref,'policySha256',encode(o.policy_digest,'hex'),'feeTermsSha256',coalesce(encode(o.fee_terms_digest,'hex'),''),'reserveAction',o.reserve_action)
 FROM bitdx_v2_authority.atomic_cross_v1_orders o WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,sym,'RESERVED_ONLY')) q;
 out_bytes:=convert_to(jsonb_build_object('version',6,'lane','STOCK_CROSS_V1','releaseRef',rel,'releaseEpoch',ep,'symbol',sym,'bookSequence',seq,'orders',rows)::text,'UTF8');
 IF octet_length(out_bytes)>524288 THEN RAISE EXCEPTION 'V6 logical Book byte boundary' USING ERRCODE='P8701';END IF;RETURN out_bytes;
END $image$;

CREATE TABLE bitdx_v2_authority.atomic_cross_v1_receipts(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_cross_v1_plan,
 effect_id text NOT NULL UNIQUE,plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 16384),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),
 tx_id xid8 NOT NULL
);
CREATE TRIGGER atomic_cross_v1_receipt_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_witness(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_cross_v1_receipts,
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),original_digest bytea NOT NULL CHECK(octet_length(original_digest)=32),
 before_roster bytea NOT NULL CHECK(octet_length(before_roster) BETWEEN 1 AND 4194304),before_roster_digest bytea NOT NULL CHECK(before_roster_digest=sha256(before_roster)),
 after_roster bytea NOT NULL CHECK(octet_length(after_roster) BETWEEN 1 AND 4194304),after_roster_digest bytea NOT NULL CHECK(after_roster_digest=sha256(after_roster)),
 before_heads bytea NOT NULL CHECK(octet_length(before_heads) BETWEEN 1 AND 65536),before_heads_digest bytea NOT NULL CHECK(before_heads_digest=sha256(before_heads)),
 after_heads bytea NOT NULL CHECK(octet_length(after_heads) BETWEEN 1 AND 65536),after_heads_digest bytea NOT NULL CHECK(after_heads_digest=sha256(after_heads)),
 tx_id xid8 NOT NULL,decision_ms bigint NOT NULL CHECK(decision_ms>0)
);
CREATE TRIGGER atomic_cross_v1_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_witness FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_source_image(rel text,ep bigint,sym text,seq bigint,book_seq_arg bigint,book_hash bytea)
 RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE accounts jsonb;effects jsonb;clearing jsonb;recipients jsonb;out_bytes bytea;
BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)=(rel,ep))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_cross_v1_receipts r JOIN bitdx_v2_authority.atomic_cross_v1_plan p USING(action_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(rel,ep,sym))>2048
 THEN RAISE EXCEPTION 'V6 complete native source bounded roster exceeded' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('ownerId',c.owner_id,'custodyRef',c.custody_ref,'version',c.revision,'custodySha256',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),
 'completeRosterSha256',bitdx_v2_authority.atomic_cross_v1_account_roster(rel,ep,c.owner_id)->>'CompleteRosterSHA256') ORDER BY c.owner_id COLLATE "C"),'[]'::jsonb)
 INTO accounts FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)=(rel,ep);
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',r.effect_id,'actionRef',r.action_ref,'planSha256',encode(r.plan_digest,'hex'),'receiptSha256',encode(r.original_digest,'hex')) ORDER BY r.effect_id COLLATE "C"),'[]'::jsonb)
 INTO effects FROM bitdx_v2_authority.atomic_cross_v1_receipts r JOIN bitdx_v2_authority.atomic_cross_v1_plan p USING(action_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(rel,ep,sym);
 -- Initial fresh reserve-only release has no old order/lot lineages. Never
 -- pretend a historical economic effect is absent if native old receipts
 -- exist: block this initial contract, not reconstruct old protocol proof.
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_receipts r JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 p USING(plan_ref) WHERE (p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts r JOIN bitdx_v2_authority.atomic_v3_exit_intake p USING(action_ref) WHERE (p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_receipts r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_effects r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_intake r WHERE(r.release_ref,r.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_inflight r JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness r JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts r JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_consumed_lots r JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_lot_slices r JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_outbox r WHERE(r.release_ref,r.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_witness r JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_instruction_refs r JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts r JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings r WHERE(r.release_ref,r.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_approval_v1 r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE(p.release_ref,p.release_epoch)=(rel,ep))
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_receipts_v1 r WHERE (r.release_ref,r.release_epoch)=(rel,ep) AND r.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1'))
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_outbox_v1 r WHERE (r.release_ref,r.release_epoch)=(rel,ep) AND r.lane IN('STOCK_ZERO_V3','STOCK_FEE_V1'))
 THEN RAISE EXCEPTION 'old native economics require integrated V6 recovery before adoption' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('symbol',c.symbol,'ownerId',c.owner_id,'custodyRef',c.custody_ref,'version',c.version,'custodySha256',encode(bitdx_v2_authority.atomic_v3_clearing_digest(c),'hex')) ORDER BY c.symbol COLLATE "C"),'[]'::jsonb)
 INTO clearing FROM bitdx_v2_authority.atomic_v3_clearing c WHERE (c.release_ref,c.release_epoch)=(rel,ep);
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_recipients r WHERE (r.release_ref,r.release_epoch)=(rel,ep))>4096 THEN RAISE EXCEPTION 'V6 recipient hash roster too large' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('symbol',r.symbol,'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'version',r.revision,
 'custodySha256',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,r.credited_raw,r.revision),'hex')) ORDER BY r.symbol COLLATE "C",r.recipient_id COLLATE "C"),'[]'::jsonb)
 INTO recipients FROM bitdx_v2_authority.atomic_fee_v1_recipients r WHERE (r.release_ref,r.release_epoch)=(rel,ep);
 out_bytes:=convert_to(jsonb_build_object('version',6,'lane','STOCK_CROSS_V1','releaseRef',rel,'releaseEpoch',ep,'symbol',sym,
 'sourceSequence',seq,'bookSequence',book_seq_arg,'bookSha256',encode(book_hash,'hex'),'custody',accounts,'separateClearing',clearing,'nonspendableFeeRecipients',recipients,'crossOriginals',effects)::text,'UTF8');
 IF octet_length(out_bytes)>2097152 THEN RAISE EXCEPTION 'V6 source byte boundary' USING ERRCODE='P8701';END IF;RETURN out_bytes;
END $image$;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_capture_heads(rel text,ep bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $heads$
DECLARE s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;book_bytes bytea;source_bytes bytea;out_doc jsonb:='[]'::jsonb;
BEGIN
 FOR s IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(rel,ep) ORDER BY z.symbol COLLATE "C" LOOP
  book_bytes:=bitdx_v2_authority.atomic_cross_v1_book_image(rel,ep,s.symbol,s.book_seq);
  source_bytes:=bitdx_v2_authority.atomic_cross_v1_source_image(rel,ep,s.symbol,s.source_seq,s.book_seq,sha256(book_bytes));
  out_doc:=out_doc||jsonb_build_array(jsonb_build_object('Symbol',s.symbol,'WriterID',s.writer_id,'WriterGeneration',s.generation,
   'LeaseSHA256',encode(s.token_digest,'hex'),'SourceSequence',s.source_seq,'BookSequence',s.book_seq,'SourceSHA256',encode(sha256(source_bytes),'hex'),'BookSHA256',encode(sha256(book_bytes),'hex')));
 END LOOP;
 IF jsonb_array_length(out_doc)<>9 THEN RAISE EXCEPTION 'V6 exact stock-nine source heads unavailable' USING ERRCODE='P8701';END IF;
 RETURN out_doc;
END $heads$;

-- Checkpoint is externally signed by independently admitted source reader;
-- native never constructs signature bytes or claims a checkpoint at mutation.
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_checkpoint(
 checkpoint_ref text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL,lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),authority_ref text NOT NULL CHECK(authority_ref<>''),
 source_seq bigint NOT NULL CHECK(source_seq>0),book_seq bigint NOT NULL CHECK(book_seq>0),
 source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),book_digest bytea NOT NULL CHECK(octet_length(book_digest)=32),
 signer_ref text NOT NULL,signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),
 signed_bytes bytea NOT NULL CHECK(octet_length(signed_bytes) BETWEEN 1 AND 8192),signed_digest bytea NOT NULL UNIQUE CHECK(signed_digest=sha256(signed_bytes)),
 signature bytea NOT NULL CHECK(octet_length(signature)=64),approved_until timestamptz NOT NULL,
 attestation_revision bigint NOT NULL CHECK(attestation_revision>0),previous_checkpoint_ref text UNIQUE REFERENCES bitdx_v2_authority.atomic_cross_v1_checkpoint,
 CHECK((attestation_revision=1 AND previous_checkpoint_ref IS NULL) OR(attestation_revision>1 AND previous_checkpoint_ref IS NOT NULL)),
 UNIQUE(release_ref,release_epoch,symbol,source_seq,attestation_revision),FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_v3_scope
);
CREATE TRIGGER atomic_cross_v1_checkpoint_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_checkpoint FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_checkpoint_exact(c bitdx_v2_authority.atomic_cross_v1_checkpoint) RETURNS boolean
 LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pin$
 SELECT convert_from(c.signed_bytes,'UTF8')::jsonb IS NOT DISTINCT FROM jsonb_build_object('version',6,'lane','STOCK_CROSS_V1','checkpointRef',c.checkpoint_ref,
 'releaseRef',c.release_ref,'releaseEpoch',c.release_epoch,'symbol',c.symbol,'writerId',c.writer_id,'writerGeneration',c.generation,
 'leaseSha256',encode(c.lease_digest,'hex'),'authorityRef',c.authority_ref,'sourceSequence',c.source_seq,'bookSequence',c.book_seq,'sourceSha256',encode(c.source_digest,'hex'),'bookSha256',encode(c.book_digest,'hex'),
 'signerRef',c.signer_ref,'expiresMS',floor(extract(epoch FROM c.approved_until)*1000)::bigint,'attestationRevision',c.attestation_revision,'previousCheckpointRef',coalesce(c.previous_checkpoint_ref,''))
$pin$;

-- Real protected mark proof admission, not raw exchange/admin override. The
-- actual pinned producer independently verifies standing/native source bytes,
-- signer, source/frame, original time, lease and exact policy. No grant or
-- runtime signer introduced by this source artifact.
CREATE TABLE bitdx_v2_authority.atomic_cross_v1_mark_evidence(
 proof_digest bytea PRIMARY KEY CHECK(octet_length(proof_digest)=32),
 raw_proof bytea NOT NULL CHECK(octet_length(raw_proof) BETWEEN 1 AND 8192 AND sha256(raw_proof)=proof_digest),
 signature bytea NOT NULL CHECK(octet_length(signature)=64),signer_ref text NOT NULL,signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,checkpoint_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_cross_v1_checkpoint,
 writer_id text NOT NULL,generation bigint NOT NULL,lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 mark_frame_digest bytea NOT NULL CHECK(octet_length(mark_frame_digest)=32),
 policy_ref text NOT NULL,policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),
 price_raw bigint NOT NULL CHECK(price_raw>0),maintenance_rate bigint NOT NULL CHECK(maintenance_rate BETWEEN 1 AND 99999999),
 source_ms bigint NOT NULL CHECK(source_ms>0),observed_ms bigint NOT NULL CHECK(observed_ms>=source_ms),expires_ms bigint NOT NULL CHECK(expires_ms>observed_ms AND expires_ms-source_ms<=4000),
 FOREIGN KEY(release_ref,release_epoch,symbol,policy_ref) REFERENCES bitdx_v2_authority.atomic_v3_policy
);
CREATE TRIGGER atomic_cross_v1_mark_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_cross_v1_mark_evidence FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_mark_exact(m bitdx_v2_authority.atomic_cross_v1_mark_evidence) RETURNS boolean
 LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pin$
 SELECT convert_from(m.raw_proof,'UTF8')::jsonb IS NOT DISTINCT FROM jsonb_build_object('version',1,'lane','STOCK_CROSS_V1','releaseRef',m.release_ref,'releaseEpoch',m.release_epoch,'symbol',m.symbol,
 'checkpointRef',m.checkpoint_ref,'writerId',m.writer_id,'writerGeneration',m.generation,'leaseSha256',encode(m.lease_digest,'hex'),'markFrameSha256',encode(m.mark_frame_digest,'hex'),
 'policyRef',m.policy_ref,'policySha256',encode(m.policy_digest,'hex'),'priceRaw',m.price_raw,'maintenanceRateRaw8',m.maintenance_rate,
 'sourceMS',m.source_ms,'observedMS',m.observed_ms,'expiresMS',m.expires_ms,'signerRef',m.signer_ref)
$pin$;

-- Compare raw independently admitted witness to actual locked native roster
-- and source/checkpoints, with actual all-head authorization horizons.
-- Native verifies the exact admitted original proof commitments; cryptographic
-- signatures (domain, role, independent key) MUST be verified by the fixed
-- protected adapter before invoking this source; this is not signature issuance.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_check_pre(p bitdx_v2_authority.atomic_cross_v1_plan,z bitdx_v2_authority.atomic_cross_v1_release,roster jsonb,heads jsonb)
 RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pre$
DECLARE w jsonb;claim jsonb;head jsonb;checkrow bitdx_v2_authority.atomic_cross_v1_checkpoint%ROWTYPE;
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;pol bitdx_v2_authority.atomic_v3_policy%ROWTYPE;m bitdx_v2_authority.atomic_cross_v1_mark_evidence%ROWTYPE;
 now_ms bigint:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;until_ms bigint;n int:=0;requires_mark boolean;release_only boolean:=z.release_only_ref IS NOT NULL;g bitdx_v2_authority.atomic_cross_v1_safety_grant%ROWTYPE;
BEGIN
 w:=convert_from(p.witness_bytes,'UTF8')::jsonb;
 IF release_only THEN SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=z.release_only_ref AND (q.cancel_action_ref,q.owner_id,q.symbol,q.order_id)=(p.action_ref,p.owner_id,p.symbol,p.order_id);END IF;
 IF jsonb_typeof(w) IS DISTINCT FROM 'object' OR w-'Sources'-'ObservedMS'-'ExpiresMS' IS DISTINCT FROM(roster||jsonb_build_object('Version',CASE WHEN release_only THEN 2 ELSE 1 END))
 OR jsonb_typeof(w->'Sources') IS DISTINCT FROM 'array' OR jsonb_array_length(w->'Sources')<>9
 OR jsonb_typeof(w->'ObservedMS') IS DISTINCT FROM 'number' OR jsonb_typeof(w->'ExpiresMS') IS DISTINCT FROM 'number'
 OR (w->>'ObservedMS')::bigint<=0 OR (w->>'ObservedMS')::bigint>now_ms OR now_ms-(w->>'ObservedMS')::bigint>=4000
 OR (w->>'ExpiresMS')::bigint<=now_ms OR (w->>'ExpiresMS')::bigint-(w->>'ObservedMS')::bigint>4000
 OR (p.witness_signer_ref,p.witness_key_digest) IS DISTINCT FROM (bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(z),bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z))
 THEN RAISE EXCEPTION 'complete actual V6 account witness differs' USING ERRCODE='P8701';END IF;
 until_ms:=floor(extract(epoch FROM least(bitdx_v2_authority.atomic_cross_v1_current_until(z),p.approved_until,p.independently_verified_until))*1000)::bigint;
 FOR head IN SELECT x FROM jsonb_array_elements(heads) x LOOP
  claim:=w->'Sources'->n;n:=n+1;
  IF claim IS NULL OR claim-ARRAY['CheckpointRef','CustodyRevision','PolicyRef','PolicySHA256','ReleaseAuthorityRef','ReleaseAuthoritySHA256','MarkFrameSHA256','MarkProofSHA256','PriceRaw','MaintenanceRateRaw8','SourceMS','ObservedMS','ExpiresMS'] IS DISTINCT FROM head
  OR claim->>'CustodyRevision' IS DISTINCT FROM roster->>'Revision'
  THEN RAISE EXCEPTION 'V6 complete source head changed' USING ERRCODE='P8701';END IF;
  SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope q WHERE (q.release_ref,q.release_epoch,q.symbol)=(p.release_ref,p.release_epoch,head->>'Symbol');
  SELECT * INTO STRICT checkrow FROM bitdx_v2_authority.atomic_cross_v1_checkpoint c WHERE c.checkpoint_ref=claim->>'CheckpointRef'
  AND (c.release_ref,c.release_epoch,c.symbol,c.writer_id,c.generation,c.lease_digest,c.source_seq,c.book_seq,encode(c.source_digest,'hex'),encode(c.book_digest,'hex'),c.signer_ref,c.signer_key_digest)
  =(p.release_ref,p.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest,s.source_seq,s.book_seq,head->>'SourceSHA256',head->>'BookSHA256',bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(z),bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z))
  AND c.authority_ref=s.independent_release_approval_ref AND c.attestation_revision=(SELECT max(q.attestation_revision) FROM bitdx_v2_authority.atomic_cross_v1_checkpoint q WHERE (q.release_ref,q.release_epoch,q.symbol,q.source_seq)=(p.release_ref,p.release_epoch,s.symbol,s.source_seq));
  IF NOT bitdx_v2_authority.atomic_cross_v1_checkpoint_exact(checkrow) THEN RAISE EXCEPTION 'V6 original checkpoint fields differ' USING ERRCODE='P8701';END IF;
  IF NOT release_only THEN
  IF claim ? 'ReleaseAuthorityRef' OR claim ? 'ReleaseAuthoritySHA256' THEN RAISE EXCEPTION 'trading witness cannot carry release-only authority' USING ERRCODE='P8701';END IF;
  SELECT * INTO STRICT pol FROM bitdx_v2_authority.atomic_v3_policy q WHERE (q.release_ref,q.release_epoch,q.symbol,q.policy_ref,encode(q.policy_digest,'hex'))
  =(p.release_ref,p.release_epoch,s.symbol,claim->>'PolicyRef',claim->>'PolicySHA256') AND q.active AND q.approved_until>clock_timestamp() FOR SHARE;
  IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_policy q WHERE (q.release_ref,q.release_epoch,q.symbol)=(p.release_ref,p.release_epoch,s.symbol) AND q.active AND q.approved_until>clock_timestamp())<>1
  THEN RAISE EXCEPTION 'V6 mark scope requires sole actual current policy' USING ERRCODE='P8701';END IF;
  until_ms:=least(until_ms,floor(extract(epoch FROM least(s.approved_until,s.lease_expires_at,checkrow.approved_until,pol.approved_until))*1000)::bigint);
  ELSE
   IF (claim->>'PolicyRef',claim->>'PolicySHA256',claim->>'ReleaseAuthorityRef',claim->>'ReleaseAuthoritySHA256')
   IS DISTINCT FROM ('','',g.grant_ref,encode(g.grant_digest,'hex')) OR s.independent_release_approval_ref<>g.grant_ref
   THEN RAISE EXCEPTION 'historical release cannot use trading policy or another grant' USING ERRCODE='P8701';END IF;
   until_ms:=least(until_ms,floor(extract(epoch FROM least(s.approved_until,s.lease_expires_at,checkrow.approved_until,g.approved_until))*1000)::bigint);
  END IF;
  requires_mark:=NOT release_only AND p.kind='RESERVE' AND (s.symbol=p.symbol OR EXISTS(SELECT FROM jsonb_array_elements(roster->'Lots') l WHERE l->>'Mode'='CROSS' AND l->>'Symbol'=s.symbol));
  IF requires_mark THEN
   SELECT * INTO STRICT m FROM bitdx_v2_authority.atomic_cross_v1_mark_evidence q WHERE encode(q.proof_digest,'hex')=claim->>'MarkProofSHA256'
   AND (q.release_ref,q.release_epoch,q.symbol,q.checkpoint_ref,q.writer_id,q.generation,q.lease_digest,q.signer_ref,q.signer_key_digest,q.policy_ref,q.policy_digest)
   =(p.release_ref,p.release_epoch,s.symbol,checkrow.checkpoint_ref,s.writer_id,s.generation,s.token_digest,z.mark_signer_ref,z.mark_key_digest,pol.policy_ref,pol.policy_digest);
   IF NOT bitdx_v2_authority.atomic_cross_v1_mark_exact(m) OR (claim->>'MarkFrameSHA256',claim->>'PriceRaw',claim->>'MaintenanceRateRaw8',claim->>'SourceMS',claim->>'ObservedMS',claim->>'ExpiresMS')
      IS DISTINCT FROM (encode(m.mark_frame_digest,'hex'),m.price_raw::text,m.maintenance_rate::text,m.source_ms::text,m.observed_ms::text,m.expires_ms::text)
   OR m.maintenance_rate<>pol.maintenance_rate OR m.observed_ms>(w->>'ObservedMS')::bigint OR now_ms-m.source_ms>=4000 OR m.expires_ms<=now_ms
   THEN RAISE EXCEPTION 'V6 actual protected mark proof stale or mismatched' USING ERRCODE='P8701';END IF;
   until_ms:=least(until_ms,m.expires_ms);
  ELSE
   -- Safety cancel is exactly mark-free; unused reserve heads omit marks.
   IF (claim->>'MarkFrameSHA256',claim->>'MarkProofSHA256',claim->>'PriceRaw',claim->>'MaintenanceRateRaw8',claim->>'SourceMS',claim->>'ObservedMS',claim->>'ExpiresMS')
   IS DISTINCT FROM ('','','0','0','0','0','0')
   THEN RAISE EXCEPTION 'V6 unused mark fields must be absent-value projection' USING ERRCODE='P8701';END IF;
  END IF;
 END LOOP;
 IF (w->>'ExpiresMS')::bigint>until_ms OR until_ms<=now_ms THEN RAISE EXCEPTION 'V6 witness exceeds actual independent horizon' USING ERRCODE='P8701';END IF;
 RETURN w;
END $pre$;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_assert_risk(roster jsonb,w jsonb,held_override numeric) RETURNS void
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $risk$
DECLARE eq numeric;mmr numeric;n int;groups_count int;
BEGIN
 -- Current same-symbol/side aggregate marked notional floor and MMR ceil
 -- once; actual isolated risk and P&L and all other held components excluded.
 WITH groups AS (SELECT l->>'Symbol' sym,l->>'Side' side,sum((l->>'QtyRaw')::numeric) qty,
 sum((l->>'RiskRaw')::numeric) risk,sum((l->>'EntryNotionalRaw')::numeric) entry
 FROM jsonb_array_elements(roster->'Lots') l WHERE l->>'Mode'='CROSS' GROUP BY l->>'Symbol',l->>'Side'),
 marked AS (SELECT q.*,div(q.qty*(m->>'PriceRaw')::numeric,10000000000) marked,(m->>'MaintenanceRateRaw8')::numeric mmrate
 FROM groups q JOIN jsonb_array_elements(w->'Sources') m ON m->>'Symbol'=q.sym WHERE (m->>'PriceRaw')::bigint>0)
 SELECT (roster->>'TotalRaw')::numeric-held_override+coalesce(sum(risk+CASE WHEN side='LONG' THEN marked-entry ELSE entry-marked END),0),
 coalesce(sum(div(marked*mmrate+99999999,100000000)),0),count(*),(SELECT count(*) FROM groups)
 INTO eq,mmr,n,groups_count FROM marked;
 IF n<>groups_count OR (n>0 AND eq<mmr) THEN RAISE EXCEPTION 'V6 Cross risk trigger or incomplete current group' USING ERRCODE='P8702';END IF;
END $risk$;

-- Current independent release-only authority transition. Same historical V6
-- custody partition and original identity, NEW actual all-nine current
-- separately signed lease set; no old expired trading lease reuse.
-- This is a non-economic current-source transition, not a cancel effect.
CREATE FUNCTION bitdx_v2_authority.activate_atomic_cross_v1_safety_grant(grant_arg text,verified_grant_digest bytea,verified_key_digest bytea,verified_signature_digest bytea)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $activate$
DECLARE g bitdx_v2_authority.atomic_cross_v1_safety_grant%ROWTYPE;z bitdx_v2_authority.atomic_cross_v1_release%ROWTYPE;
 old_order bitdx_v2_authority.atomic_cross_v1_orders%ROWTYPE;orig bitdx_v2_authority.atomic_cross_v1_receipts%ROWTYPE;orig_w bitdx_v2_authority.atomic_cross_v1_witness%ROWTYPE;
 original_policy bitdx_v2_authority.atomic_v3_policy%ROWTYPE;original_terms bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;original_terms_doc jsonb;terms_current boolean:=true;
 previous_w bitdx_v2_authority.atomic_cross_v1_witness%ROWTYPE;previous_p bitdx_v2_authority.atomic_cross_v1_plan%ROWTYPE;
 prev_transition bitdx_v2_authority.atomic_cross_v1_safety_transition%ROWTYPE;prev_grant bitdx_v2_authority.atomic_cross_v1_safety_grant%ROWTYPE;
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; l bitdx_v2_authority.atomic_cross_v1_safety_lease%ROWTYPE;
 doc jsonb;lease_set jsonb;roster jsonb;holdrow jsonb;old_heads jsonb;new_heads jsonb;head jsonb;nhead jsonb;before_bytes bytea;after_bytes bytea;roster_bytes bytea;
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_release_admitter' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'fixed independently authorized release-only current scope role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_cross_v1_safety_grant x WHERE x.grant_ref=grant_arg AND x.issued_at<=clock_timestamp() AND x.approved_until>clock_timestamp();
 IF (g.grant_digest,g.signer_key_digest,sha256(g.signature)) IS DISTINCT FROM(verified_grant_digest,verified_key_digest,verified_signature_digest)
 THEN RAISE EXCEPTION 'exact independently verified current safety grant required' USING ERRCODE='P8701';END IF;
 -- Role has no raw table grant. This exact controlled transition supersedes
 -- (does not renew) old trading authority, permanently safety-only.
 SELECT * INTO STRICT z FROM bitdx_v2_authority.atomic_cross_v1_release x WHERE (x.release_ref,x.release_epoch)=(g.release_ref,g.release_epoch) FOR UPDATE;
 IF z.lock_revision=9223372036854775807 OR z.release_only_ref IS NOT DISTINCT FROM g.grant_ref
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_safety_transition x WHERE x.grant_ref=g.grant_ref)
 THEN RAISE EXCEPTION 'release-only authority already consumed or lane revision exhausted' USING ERRCODE='P8701';END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(g.release_ref,g.release_epoch) ORDER BY x.symbol COLLATE "C" FOR UPDATE;
 old_heads:=bitdx_v2_authority.atomic_cross_v1_capture_heads(g.release_ref,g.release_epoch);
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol<>'BI2X-BI2XUSD' AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp()) THEN RAISE EXCEPTION 'old held writer overlaps release-only current scope' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT old_order FROM bitdx_v2_authority.atomic_cross_v1_orders x WHERE (x.order_id,x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.state,x.version)
 =(g.order_id,g.release_ref,g.release_epoch,g.symbol,g.owner_id,'RESERVED_ONLY',g.expected_order_version) FOR UPDATE;
 SELECT * INTO STRICT orig FROM bitdx_v2_authority.atomic_cross_v1_receipts x WHERE x.action_ref=old_order.reserve_action AND x.original_digest=g.original_reserve_receipt_digest;
 SELECT * INTO STRICT orig_w FROM bitdx_v2_authority.atomic_cross_v1_witness x WHERE x.action_ref=orig.action_ref AND (x.plan_digest,x.original_digest,x.tx_id)=(orig.plan_digest,orig.original_digest,orig.tx_id);
 IF (old_order.policy_ref,old_order.policy_digest,old_order.fee_terms_digest) IS DISTINCT FROM(g.original_policy_ref,g.original_policy_digest,g.original_fee_terms_digest)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity e WHERE (e.effect_id,e.tx_id,e.kind)=(orig.effect_id,orig.tx_id,'OPEN'))
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id,x.custody_ref,x.revision)=(g.release_ref,g.release_epoch,g.owner_id,g.custody_ref,g.expected_custody_version)
 AND bitdx_v2_authority.atomic_v3_custody_digest(x)=g.expected_custody_digest)
 THEN RAISE EXCEPTION 'original native reserved-only hold/current custody unavailable' USING ERRCODE='P8701';END IF;
 -- The owner option covers unavailable historical original authority,
 -- not retiring a normal V6 lane where current cancellation still works.
 -- V1 current cancellation already releases original stored escrow without
 -- rerating even when the immutable historic fee terms expired. Mere terms
 -- expiry alone is therefore NOT grounds for permanent safety transition.
 -- When normal release, all required leases and original policy remain
 -- current, normal exact cancellation stays available. Separate lane-wide drain
 -- authority has not been approved/implemented by this source.
 SELECT * INTO STRICT original_policy FROM bitdx_v2_authority.atomic_v3_policy q WHERE (q.release_ref,q.release_epoch,q.symbol,q.policy_ref,q.policy_digest)
 =(g.release_ref,g.release_epoch,g.symbol,g.original_policy_ref,g.original_policy_digest) FOR SHARE;
 IF g.original_fee_terms_digest IS NOT NULL THEN
  SELECT * INTO STRICT original_terms FROM bitdx_v2_authority.atomic_fee_v1_terms q WHERE q.terms_digest=g.original_fee_terms_digest
   AND (q.release_ref,q.release_epoch,q.symbol,q.owner_id,q.policy_ref,q.policy_digest)=(g.release_ref,g.release_epoch,g.symbol,g.owner_id,g.original_policy_ref,g.original_policy_digest);
  original_terms_doc:=convert_from(original_terms.terms_bytes,'UTF8')::jsonb;
  IF jsonb_typeof(original_terms_doc->'observedUnix') IS DISTINCT FROM 'number' OR jsonb_typeof(original_terms_doc->'expiresUnix') IS DISTINCT FROM 'number'
  THEN RAISE EXCEPTION 'exact immutable original fee term lifetime required' USING ERRCODE='P8701';END IF;
  terms_current:=original_terms.approved_until>clock_timestamp()
   AND (original_terms_doc->>'observedUnix')::bigint<=extract(epoch FROM clock_timestamp())
   AND (original_terms_doc->>'expiresUnix')::bigint>extract(epoch FROM clock_timestamp());
 END IF;
 IF z.release_only_ref IS NULL AND z.active AND z.approved_until>clock_timestamp() AND original_policy.active AND original_policy.approved_until>clock_timestamp()
 AND (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(g.release_ref,g.release_epoch) AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())=9
 THEN RAISE EXCEPTION 'fully current ordinary authority remains; use normal cancel, no permanent safety transition' USING ERRCODE='P8701';END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(g.release_ref,g.release_epoch,g.owner_id) FOR UPDATE;
 roster:=bitdx_v2_authority.atomic_cross_v1_account_roster(g.release_ref,g.release_epoch,g.owner_id);
 SELECT * INTO STRICT holdrow FROM jsonb_array_elements(roster->'Orders') h WHERE h->>'OrderID'=g.order_id;
 doc:=convert_from(g.grant_bytes,'UTF8')::jsonb;
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_cross_v1_safety_lease q WHERE q.grant_ref=g.grant_ref)<>9 THEN RAISE EXCEPTION 'complete new independently signed release-only lease set required' USING ERRCODE='P8701';END IF;
 SELECT jsonb_agg(jsonb_build_object('symbol',q.symbol,'writerId',q.writer_id,'generation',q.generation,'leaseSha256',encode(q.token_digest,'hex'),
 'approvedUntilMS',floor(extract(epoch FROM q.approved_until)*1000)::bigint,'leaseExpiresMS',floor(extract(epoch FROM q.lease_expires_at)*1000)::bigint) ORDER BY q.symbol COLLATE "C")
 INTO lease_set FROM bitdx_v2_authority.atomic_cross_v1_safety_lease q WHERE q.grant_ref=g.grant_ref;
 IF sha256(convert_to(lease_set::text,'UTF8'))<>g.lease_set_digest OR doc IS DISTINCT FROM jsonb_build_object(
 'version',1,'kind','HISTORICAL_RELEASE_ONLY','lane','STOCK_CROSS_V1','grantRef',g.grant_ref,'releaseRef',g.release_ref,'releaseEpoch',g.release_epoch,
 'symbol',g.symbol,'ownerId',g.owner_id,'orderId',g.order_id,'cancelActionRef',g.cancel_action_ref,'custodyRef',g.custody_ref,
 'custodyVersion',g.expected_custody_version,'custodySha256',encode(g.expected_custody_digest,'hex'),'orderVersion',g.expected_order_version,
 'originalPolicyRef',g.original_policy_ref,'originalPolicySha256',encode(g.original_policy_digest,'hex'),
 'originalFeeTermsSha256',coalesce(encode(g.original_fee_terms_digest,'hex'),''),'originalReserveReceiptSha256',encode(g.original_reserve_receipt_digest,'hex'),
 'exactHoldSha256',encode(g.exact_hold_digest,'hex'),'currentHold',holdrow,'leaseSetSha256',encode(g.lease_set_digest,'hex'),
 'checkpointSignerRef',g.checkpoint_signer_ref,'checkpointKeySha256',encode(g.checkpoint_key_digest,'hex'),'signerRef',g.signer_ref,
 'issuedMS',floor(extract(epoch FROM g.issued_at)*1000)::bigint,'expiresMS',floor(extract(epoch FROM g.approved_until)*1000)::bigint)
 THEN RAISE EXCEPTION 'release-only signed grant does not bind actual original hold/current scope' USING ERRCODE='P8701';END IF;
 -- If earlier economic effect committed but its current proof was pending,
 -- reconcile original native post bytes against actual current source before
 -- non-economic safety transition. Preserve all original evidence.
 IF z.pending_safety_ref IS NOT NULL THEN
  SELECT * INTO STRICT prev_transition FROM bitdx_v2_authority.atomic_cross_v1_safety_transition x WHERE x.grant_ref=z.pending_safety_ref;
  SELECT * INTO STRICT prev_grant FROM bitdx_v2_authority.atomic_cross_v1_safety_grant x WHERE x.grant_ref=prev_transition.grant_ref;
  IF prev_transition.new_heads<>convert_to(old_heads::text,'UTF8')
  OR prev_transition.actual_roster<>convert_to(bitdx_v2_authority.atomic_cross_v1_account_roster(g.release_ref,g.release_epoch,prev_grant.owner_id)::text,'UTF8')
  THEN RAISE EXCEPTION 'prior pending safety transition source changed; no inferred recovery' USING ERRCODE='P8701';END IF;
 ELSIF z.pending_action IS NOT NULL THEN
  SELECT * INTO STRICT previous_w FROM bitdx_v2_authority.atomic_cross_v1_witness x WHERE x.action_ref=z.pending_action;
  SELECT * INTO STRICT previous_p FROM bitdx_v2_authority.atomic_cross_v1_plan x WHERE x.action_ref=z.pending_action;
  IF previous_w.after_heads<>convert_to(old_heads::text,'UTF8')
  OR previous_w.after_roster<>convert_to(bitdx_v2_authority.atomic_cross_v1_account_roster(g.release_ref,g.release_epoch,previous_p.owner_id)::text,'UTF8')
  THEN RAISE EXCEPTION 'prior pending original effect source changed; no inferred recovery' USING ERRCODE='P8701';END IF;
 END IF;
 UPDATE bitdx_v2_authority.atomic_cross_v1_release x SET release_only_ref=g.grant_ref,pending_safety_ref=g.grant_ref,lock_revision=lock_revision+1,lock_xid=pg_current_xact_id()
 WHERE (x.release_ref,x.release_epoch,x.lock_revision)=(g.release_ref,g.release_epoch,z.lock_revision);
 IF NOT FOUND THEN RAISE EXCEPTION 'release-only gate revision CAS failed' USING ERRCODE='P8701';END IF;
 FOR s IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(g.release_ref,g.release_epoch) ORDER BY x.symbol COLLATE "C" LOOP
  SELECT * INTO STRICT l FROM bitdx_v2_authority.atomic_cross_v1_safety_lease q WHERE (q.grant_ref,q.symbol)=(g.grant_ref,s.symbol);
  IF l.generation<=s.generation OR l.token_digest=s.token_digest OR least(l.approved_until,l.lease_expires_at)<=clock_timestamp()
  OR l.approved_until>g.approved_until OR s.source_seq=9223372036854775807
  THEN RAISE EXCEPTION 'new release-only current scope must advance actual prior lease/source' USING ERRCODE='P8701';END IF;
  UPDATE bitdx_v2_authority.atomic_v3_scope x SET writer_id=l.writer_id,generation=l.generation,token_digest=l.token_digest,approved_until=l.approved_until,
  lease_expires_at=l.lease_expires_at,active=true,independent_release_approval_ref=g.grant_ref,source_seq=source_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(g.release_ref,g.release_epoch,s.symbol);
 END LOOP;
 new_heads:=bitdx_v2_authority.atomic_cross_v1_capture_heads(g.release_ref,g.release_epoch);
 FOR head IN SELECT x FROM jsonb_array_elements(old_heads) x LOOP
  SELECT * INTO STRICT nhead FROM jsonb_array_elements(new_heads) x WHERE x->>'Symbol'=head->>'Symbol';
  IF (nhead->>'BookSequence',nhead->>'BookSHA256') IS DISTINCT FROM(head->>'BookSequence',head->>'BookSHA256')
  OR (nhead->>'SourceSequence')::bigint<>(head->>'SourceSequence')::bigint+1 OR nhead->>'SourceSHA256'=head->>'SourceSHA256'
  THEN RAISE EXCEPTION 'release-only non-economic source transition must not alter logical Book' USING ERRCODE='P8701';END IF;
 END LOOP;
 IF roster IS DISTINCT FROM bitdx_v2_authority.atomic_cross_v1_account_roster(g.release_ref,g.release_epoch,g.owner_id)
 THEN RAISE EXCEPTION 'release-only authority transition cannot change custody/hold roster' USING ERRCODE='P8701';END IF;
 before_bytes:=convert_to(old_heads::text,'UTF8');after_bytes:=convert_to(new_heads::text,'UTF8');roster_bytes:=convert_to(roster::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_cross_v1_safety_transition VALUES(g.grant_ref,z.pending_action,z.pending_safety_ref,before_bytes,sha256(before_bytes),after_bytes,sha256(after_bytes),roster_bytes,sha256(roster_bytes),pg_current_xact_id(),floor(extract(epoch FROM clock_timestamp())*1000)::bigint);
END $activate$;
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_safety_transition_commit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE g bitdx_v2_authority.atomic_cross_v1_safety_grant%ROWTYPE;
BEGIN
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=NEW.grant_ref;
 IF session_user<>'bitdx_futures_v6_cross_release_admitter' OR NEW.tx_id<>pg_current_xact_id() OR g.approved_until<=clock_timestamp() OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_safety_revocation r WHERE r.grant_ref=g.grant_ref)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch,z.release_only_ref,z.pending_safety_ref,z.lock_xid)=(g.release_ref,g.release_epoch,g.grant_ref,g.grant_ref,NEW.tx_id))
 OR NEW.new_heads<>convert_to(bitdx_v2_authority.atomic_cross_v1_capture_heads(g.release_ref,g.release_epoch)::text,'UTF8')
 OR NEW.actual_roster<>convert_to(bitdx_v2_authority.atomic_cross_v1_account_roster(g.release_ref,g.release_epoch,g.owner_id)::text,'UTF8')
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_scope s WHERE (s.release_ref,s.release_epoch,s.independent_release_approval_ref)=(g.release_ref,g.release_epoch,g.grant_ref)
 AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp())<>9
 THEN RAISE EXCEPTION 'release-only current authority same-XID source transition unavailable' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER atomic_cross_v1_safety_transition_deferred AFTER INSERT ON bitdx_v2_authority.atomic_cross_v1_safety_transition
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_safety_transition_commit();
-- Fixed reserve/cancel executor. Only an independently authenticated
-- V6 protected adapter may call with the exact admitted original raw bytes
-- and proof commitments; no generic wallet, order, role or signer.
CREATE FUNCTION bitdx_v2_authority.execute_atomic_cross_v1_reserve_cancel(rel text,ep bigint,sym text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,proofs jsonb)
 RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE z bitdx_v2_authority.atomic_cross_v1_release%ROWTYPE; p bitdx_v2_authority.atomic_cross_v1_plan%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;after_c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;
 o bitdx_v2_authority.atomic_cross_v1_orders%ROWTYPE;pol bitdx_v2_authority.atomic_v3_policy%ROWTYPE;
 term bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;rates record;g bitdx_v2_authority.atomic_cross_v1_safety_grant%ROWTYPE;historical jsonb;release_only boolean;
 d jsonb;intent jsonb;w jsonb;old_roster jsonb;new_roster jsonb;old_heads jsonb;new_heads jsonb;receipt jsonb;
 head jsonb;scope_row bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 result_bytes bytea;before_bytes bytea;after_bytes bytea;before_heads_bytes bytea;after_heads_bytes bytea;
 qty bigint;ceiling bigint;lev bigint;risk bigint;pf bigint;ofee bigint;order_v bigint;n numeric;amount numeric;expected_held numeric;decision_ms bigint;
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_reserve_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin'
 OR raw_plan IS NULL OR octet_length(raw_plan) NOT BETWEEN 1 AND 16384 OR proofs IS NULL OR octet_length(convert_to(proofs::text,'UTF8'))>8192 OR lease_hash IS NULL OR octet_length(lease_hash)<>32
 OR NOT EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname=session_user AND r.rolcanlogin AND NOT(r.rolsuper OR r.rolcreaterole OR r.rolcreatedb OR r.rolreplication OR r.rolbypassrls))
 THEN RAISE EXCEPTION 'fixed V6 Cross reserve executor required' USING ERRCODE='P8701';END IF;
 d:=convert_from(raw_plan,'UTF8')::jsonb;
 release_only:=d->>'Version'='2';historical:=d->'HistoricalRelease';
 IF jsonb_typeof(d) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(d))<>CASE WHEN release_only THEN 22 ELSE 21 END
 OR NOT(d ?& ARRAY['Version','Scope','ActionRef','Kind','Symbol','PlanSHA256','PolicyRef','PolicySHA256','FeeKind','FeeTermsSHA256','OwnerProofSHA256','PolicyProofSHA256','FeeProofSHA256','CurrentRevision','MaxLeverage','ReserveRateRaw8','MakerRateRaw8','TakerRateRaw8','ObservedMS','ExpiresMS','Order'])
 OR (release_only AND (jsonb_typeof(historical) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(historical))<>7 OR NOT(historical ?& ARRAY['grantRef','grantSha256','originalPolicyRef','originalPolicySha256','originalFeeTermsSha256','originalReserveReceiptSha256','exactHoldSha256'])))
 OR (NOT release_only AND historical IS NOT NULL)
 OR EXISTS(SELECT FROM unnest(ARRAY['Version','CurrentRevision','MaxLeverage','ReserveRateRaw8','MakerRateRaw8','TakerRateRaw8','ObservedMS','ExpiresMS']) k WHERE jsonb_typeof(d->k) IS DISTINCT FROM 'number')
 THEN RAISE EXCEPTION 'V6 exact closed plan object required' USING ERRCODE='P8703';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_cross_v1_plan x WHERE x.action_ref=d->>'ActionRef' AND x.plan_bytes=raw_plan AND x.plan_digest=sha256(raw_plan)
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.lease_digest)=(rel,ep,sym,writer,gen,lease_hash)
 AND x.approved_until>clock_timestamp() AND x.independently_verified_until>clock_timestamp();
 IF proofs IS DISTINCT FROM jsonb_build_object('ownerKeySha256',encode(p.owner_key_digest,'hex'),'ownerSigSha256',encode(sha256(p.owner_signature),'hex'),
 'policyKeySha256',encode(p.policy_key_digest,'hex'),'policySigSha256',encode(sha256(p.policy_signature),'hex'),
 'witnessKeySha256',encode(p.witness_key_digest,'hex'),'witnessSigSha256',encode(sha256(p.witness_signature),'hex'),'witnessSha256',encode(p.witness_digest,'hex'))
 THEN RAISE EXCEPTION 'exact independently verified V6 proof commitments required' USING ERRCODE='P8701';END IF;
 IF d->>'Version' NOT IN('1','2') OR (release_only AND p.kind<>'CANCEL') OR d->>'Kind' IS DISTINCT FROM p.kind OR d->>'Symbol' IS DISTINCT FROM sym
 OR d->>'OwnerProofSHA256' IS DISTINCT FROM encode(p.owner_proof_digest,'hex') OR d->>'PolicyProofSHA256' IS DISTINCT FROM encode(p.policy_proof_digest,'hex')
 OR d->>'FeeProofSHA256' IS DISTINCT FROM coalesce(encode(p.fee_proof_digest,'hex'),'')
 OR d->>'FeeTermsSHA256' IS DISTINCT FROM coalesce(encode(p.fee_terms_digest,'hex'),'')
 OR (d->'Scope'->>'ReleaseRef',d->'Scope'->>'ReleaseEpoch',d->'Scope'->>'Lane',d->'Scope'->>'Asset',d->'Scope'->>'OwnerID')
 IS DISTINCT FROM(rel,ep::text,'STOCK_NINE','BI2XUSD',p.owner_id)
 OR (d->>'ObservedMS')::bigint<=0 OR (d->>'ExpiresMS')::bigint<=(d->>'ObservedMS')::bigint OR (d->>'ExpiresMS')::bigint-(d->>'ObservedMS')::bigint>4000
 THEN RAISE EXCEPTION 'exact Cross plan scope/pin mismatch' USING ERRCODE='P8703';END IF;
 -- Always acquire common lane before any symbol/custody lock.
 z:=bitdx_v2_authority.atomic_cross_v1_lock_lane(rel,ep,NULL);
 IF release_only IS DISTINCT FROM(z.release_only_ref IS NOT NULL) THEN RAISE EXCEPTION 'historical release authority never permits trading effect or old current cancel' USING ERRCODE='P8701';END IF;
 IF release_only THEN
  SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=z.release_only_ref
  AND (q.cancel_action_ref,q.owner_id,q.order_id,q.symbol,q.release_ref,q.release_epoch)=(p.action_ref,p.owner_id,p.order_id,sym,rel,ep)
  AND q.issued_at<=clock_timestamp() AND q.approved_until>clock_timestamp();
  IF historical IS DISTINCT FROM jsonb_build_object('grantRef',g.grant_ref,'grantSha256',encode(g.grant_digest,'hex'),'originalPolicyRef',g.original_policy_ref,'originalPolicySha256',encode(g.original_policy_digest,'hex'),
  'originalFeeTermsSha256',coalesce(encode(g.original_fee_terms_digest,'hex'),''),'originalReserveReceiptSha256',encode(g.original_reserve_receipt_digest,'hex'),'exactHoldSha256',encode(g.exact_hold_digest,'hex'))
  OR (d->>'PolicyRef',d->>'PolicySHA256') IS DISTINCT FROM(g.grant_ref,encode(g.grant_digest,'hex'))
  OR (d->>'CurrentRevision')::bigint<>g.expected_custody_version OR p.fee_terms_digest IS DISTINCT FROM g.original_fee_terms_digest
  OR convert_from(p.policy_proof_bytes,'UTF8')::jsonb IS DISTINCT FROM jsonb_build_object('version',1,'kind','CURRENT_RELEASE_GRANT_PROOF','grantSha256',encode(g.grant_digest,'hex'),
  'grantSignatureSha256',encode(sha256(g.signature),'hex'),'grantKeySha256',encode(g.signer_key_digest,'hex'),'grantSignerRef',g.signer_ref)
  OR (p.policy_signer_ref,p.policy_key_digest) IS DISTINCT FROM(g.signer_ref,g.signer_key_digest)
  OR (d->>'MaxLeverage',d->>'ReserveRateRaw8',d->>'MakerRateRaw8',d->>'TakerRateRaw8') IS DISTINCT FROM('0','0','0','0')
  THEN RAISE EXCEPTION 'exact independently signed current release-only grant and original proof required' USING ERRCODE='P8701';END IF;
 END IF;
 IF (p.witness_signer_ref,p.witness_key_digest) IS DISTINCT FROM (bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(z),bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z))
 OR p.owner_key_digest=bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z) OR p.policy_key_digest=bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z)
 OR p.owner_signer_ref=bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(z) OR p.policy_signer_ref=bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(z)
 OR (NOT release_only AND (p.owner_key_digest=z.mark_key_digest OR p.policy_key_digest=z.mark_key_digest OR p.owner_signer_ref=z.mark_signer_ref OR p.policy_signer_ref=z.mark_signer_ref))
 THEN RAISE EXCEPTION 'V6 independent current role keys not distinct' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT scope_row FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)
 =(rel,ep,sym,writer,gen,lease_hash) AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_receipts x WHERE x.action_ref=p.action_ref OR x.effect_id=p.effect_id)
 THEN RAISE EXCEPTION 'existing original V6 effect: use exact independent recovery read, never repeat' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id,x.asset)=(rel,ep,p.owner_id,'BI2XUSD')
 AND x.revision=(d->>'CurrentRevision')::bigint AND x.revision<9223372036854775807 FOR UPDATE;
 IF release_only AND (c.custody_ref,bitdx_v2_authority.atomic_v3_custody_digest(c)) IS DISTINCT FROM(g.custody_ref,g.expected_custody_digest) THEN RAISE EXCEPTION 'release-only current custody no longer equals exact approved version' USING ERRCODE='P8701';END IF;
 old_roster:=bitdx_v2_authority.atomic_cross_v1_account_roster(rel,ep,p.owner_id);
 old_heads:=bitdx_v2_authority.atomic_cross_v1_capture_heads(rel,ep);
 IF d->'Scope' IS DISTINCT FROM old_roster->'Scope' THEN RAISE EXCEPTION 'V6 actual owner/custody/funding lineage mismatch' USING ERRCODE='P8701';END IF;
 w:=bitdx_v2_authority.atomic_cross_v1_check_pre(p,z,old_roster,old_heads);
 IF (d->>'ObservedMS')::bigint<(w->>'ObservedMS')::bigint
 OR (d->>'ExpiresMS')::bigint>(w->>'ExpiresMS')::bigint OR (d->>'ObservedMS')::bigint>floor(extract(epoch FROM clock_timestamp())*1000)
 OR (d->>'ExpiresMS')::bigint<=floor(extract(epoch FROM clock_timestamp())*1000)
 THEN RAISE EXCEPTION 'V6 action expired or outside actual witness time' USING ERRCODE='P8701';END IF;
 IF release_only THEN
  -- The retired/expired original immutable row is lineage only; no original
  -- or current trading rate can authorize a new effect or be recalculated.
  SELECT * INTO STRICT pol FROM bitdx_v2_authority.atomic_v3_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref,x.policy_digest)
  =(rel,ep,sym,g.original_policy_ref,g.original_policy_digest) FOR SHARE;
 ELSE
  SELECT * INTO STRICT pol FROM bitdx_v2_authority.atomic_v3_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref,encode(x.policy_digest,'hex'))
  =(rel,ep,sym,d->>'PolicyRef',d->>'PolicySHA256') AND x.active AND x.approved_until>clock_timestamp() FOR SHARE;
  IF (d->>'MaxLeverage')::bigint<>pol.max_leverage OR (d->>'ReserveRateRaw8')::bigint<>pol.reserve_rate
  THEN RAISE EXCEPTION 'exact actual V6 position reserve policy required' USING ERRCODE='P8703';END IF;
 END IF;
 intent:=d->'Order';
 IF jsonb_typeof(intent) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(intent))<>14 OR NOT(intent ?& ARRAY['OrderID','Symbol','Side','Mode','PolicyRef','PolicySHA256','FeeTermsSHA256','Version','RemainingRaw','CeilingRaw','Leverage','RiskRaw','PositionFeeRaw','OpeningFeeRaw'])
 OR EXISTS(SELECT FROM unnest(ARRAY['Version','RemainingRaw','CeilingRaw','Leverage','RiskRaw','PositionFeeRaw','OpeningFeeRaw']) k WHERE jsonb_typeof(intent->k) IS DISTINCT FROM 'number')
 THEN RAISE EXCEPTION 'V6 exact closed reservation row required' USING ERRCODE='P8703';END IF;
 qty:=(intent->>'RemainingRaw')::bigint;ceiling:=(intent->>'CeilingRaw')::bigint;lev:=(intent->>'Leverage')::bigint;
 risk:=(intent->>'RiskRaw')::bigint;pf:=(intent->>'PositionFeeRaw')::bigint;ofee:=(intent->>'OpeningFeeRaw')::bigint;order_v:=(intent->>'Version')::bigint;
 IF jsonb_typeof(intent) IS DISTINCT FROM 'object' OR (intent->>'OrderID',intent->>'Symbol',intent->>'Mode',intent->>'PolicyRef',intent->>'PolicySHA256',intent->>'FeeTermsSHA256')
 IS DISTINCT FROM(p.order_id,sym,'CROSS',pol.policy_ref,encode(pol.policy_digest,'hex'),coalesce(encode(p.fee_terms_digest,'hex'),''))
 OR intent->>'Side' NOT IN('LONG','SHORT') OR (release_only AND order_v<>g.expected_order_version) OR qty<=0 OR ceiling<=0 OR lev NOT BETWEEN 1 AND 100 OR risk<=0 OR pf<0 OR ofee<0 OR order_v<>1
 THEN RAISE EXCEPTION 'only exact reserved-only Cross hold action supported' USING ERRCODE='P8703';END IF;
 IF d->>'FeeKind'='EXACT_ZERO' THEN
  IF p.fee_terms_digest IS NOT NULL OR p.fee_proof_digest IS NOT NULL OR ofee<>0 OR (NOT release_only AND (pol.maker_rate<>0 OR pol.taker_rate<>0))
  OR (d->>'MakerRateRaw8',d->>'TakerRateRaw8') IS DISTINCT FROM('0','0')
  THEN RAISE EXCEPTION 'exact zero execution fee policy mismatch' USING ERRCODE='P8703';END IF;
 ELSIF d->>'FeeKind'='STOCK_FEE_V1' THEN
  SELECT * INTO STRICT term FROM bitdx_v2_authority.atomic_fee_v1_terms x WHERE x.terms_digest=p.fee_terms_digest
  AND (x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.policy_ref,x.policy_digest)=(rel,ep,sym,p.owner_id,pol.policy_ref,pol.policy_digest);
  IF NOT release_only THEN SELECT * INTO STRICT rates FROM bitdx_v2_authority.atomic_fee_v1_effective(convert_from(term.terms_bytes,'UTF8')::jsonb);END IF;
  IF p.fee_proof_digest IS DISTINCT FROM sha256(convert_to(jsonb_build_object('termsSha256',encode(term.terms_digest,'hex'),'signerRef',term.independent_signer_ref,'keySha256',encode(term.signer_key_digest,'hex'),'signatureSha256',encode(sha256(term.signature),'hex'))::text,'UTF8'))
  OR (NOT release_only AND (d->>'MakerRateRaw8',d->>'TakerRateRaw8') IS DISTINCT FROM(rates.maker_rate::text,rates.taker_rate::text))
  OR (p.kind='RESERVE' AND (term.approved_until<=clock_timestamp() OR
   bitdx_v2_authority.atomic_fee_v1_reserve(convert_from(term.terms_bytes,'UTF8')::jsonb,qty,ceiling)<>ofee))
  THEN RAISE EXCEPTION 'exact admitted stock execution escrow mismatch' USING ERRCODE='P8703';END IF;
 ELSE RAISE EXCEPTION 'unsupported V6 fee policy' USING ERRCODE='P8703';END IF;
 amount:=risk::numeric+pf+ofee;
 IF p.kind='RESERVE' THEN
  IF lev>pol.max_leverage OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 x WHERE x.order_id=p.order_id)
  OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 x WHERE x.order_id=p.order_id)
  THEN RAISE EXCEPTION 'V6 order identity/policy collision' USING ERRCODE='P8701';END IF;
  n:=div(qty::numeric*ceiling+9999999999,10000000000);
  IF n<=0 OR n>9223372036854775807 OR risk::numeric<>div(n+lev-1,lev)
  OR pf::numeric<>div(n*pol.reserve_rate+99999999,100000000)
  THEN RAISE EXCEPTION 'exact V6 risk and distinct position reserve atoms required' USING ERRCODE='P8703';END IF;
  expected_held:=c.held_raw+amount;
  IF expected_held>c.total_raw THEN RAISE EXCEPTION 'V6 actual cash reservation insufficient; no unrealized or isolated-fee borrowing' USING ERRCODE='P8702';END IF;
  PERFORM bitdx_v2_authority.atomic_cross_v1_assert_risk(old_roster,w,c.held_raw);
  PERFORM bitdx_v2_authority.atomic_cross_v1_assert_risk(old_roster,w,expected_held);
  INSERT INTO bitdx_v2_authority.ordinary_mode_identity_fence_v3(order_id,release_ref,release_epoch,symbol,account_id,client_order_id,protocol_version,source_digest,writer_id,generation,v2_admission_order_id,v3_plan_ref,fee_plan_ref,cross_plan_ref)
  VALUES(p.order_id,rel,ep,sym,p.owner_id,p.client_order_id,6,p.plan_digest,writer,gen,NULL,NULL,NULL,p.action_ref);
  INSERT INTO bitdx_v2_authority.atomic_cross_v1_orders VALUES(p.order_id,p.action_ref,rel,ep,sym,p.owner_id,intent->>'Side','CROSS',pol.policy_ref,pol.policy_digest,p.fee_terms_digest,
  qty,qty,ceiling,lev,risk,pf,ofee,1,'RESERVED_ONLY',NULL);
 ELSE
  SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_cross_v1_orders x WHERE (x.order_id,x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.state,x.version)
  =(p.order_id,rel,ep,sym,p.owner_id,'RESERVED_ONLY',order_v) FOR UPDATE;
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 x WHERE x.order_id=o.order_id AND x.protocol_version=6 AND x.cross_plan_ref=o.reserve_action
  AND (x.release_ref,x.release_epoch,x.symbol,x.account_id,x.client_order_id)=(rel,ep,sym,p.owner_id,p.client_order_id))
  OR (o.side,o.margin_mode,o.policy_ref,o.policy_digest,o.fee_terms_digest,o.remaining_raw,o.ceiling_raw,o.leverage,o.risk_raw,o.position_fee_raw,o.opening_fee_raw)
  IS DISTINCT FROM(intent->>'Side','CROSS',pol.policy_ref,pol.policy_digest,p.fee_terms_digest,qty,ceiling,lev,risk,pf,ofee)
  THEN RAISE EXCEPTION 'V6 exact old owner/current reserved components required' USING ERRCODE='P8701';END IF;
  IF release_only AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_receipts r JOIN bitdx_v2_authority.atomic_cross_v1_witness w USING(action_ref)
  JOIN bitdx_v2_authority.atomic_v3_effect_identity e ON e.effect_id=r.effect_id WHERE r.action_ref=o.reserve_action AND r.original_digest=g.original_reserve_receipt_digest
  AND(r.plan_digest,r.original_digest,r.tx_id)=(w.plan_digest,w.original_digest,w.tx_id) AND (e.tx_id,e.kind)=(r.tx_id,'OPEN'))
  THEN RAISE EXCEPTION 'historical release original native reserve receipt proof missing' USING ERRCODE='P8701';END IF;
  expected_held:=c.held_raw-amount;
  IF expected_held<0 THEN RAISE EXCEPTION 'V6 cancel would release unrelated held assets' USING ERRCODE='P8702';END IF;
  UPDATE bitdx_v2_authority.atomic_cross_v1_orders x SET remaining_raw=0,risk_raw=0,position_fee_raw=0,opening_fee_raw=0,
  version=version+1,state='CANCELED',cancel_action=p.action_ref WHERE x.order_id=o.order_id AND x.version=o.version AND x.state='RESERVED_ONLY' RETURNING * INTO o;
  IF NOT FOUND THEN RAISE EXCEPTION 'V6 reservation cancellation CAS failed' USING ERRCODE='P8701';END IF;
 END IF;
 UPDATE bitdx_v2_authority.atomic_v3_custody x SET held_raw=expected_held,revision=revision+1
 WHERE (x.release_ref,x.release_epoch,x.owner_id,x.custody_ref,x.revision,x.total_raw,x.held_raw)
 =(rel,ep,p.owner_id,c.custody_ref,c.revision,c.total_raw,c.held_raw) RETURNING * INTO after_c;
 IF NOT FOUND OR after_c.total_raw<>c.total_raw THEN RAISE EXCEPTION 'V6 native custody revision CAS failed' USING ERRCODE='P8701';END IF;
 new_roster:=bitdx_v2_authority.atomic_cross_v1_account_roster(rel,ep,p.owner_id);
 IF new_roster->'Lots' IS DISTINCT FROM old_roster->'Lots' OR new_roster->'FundingHolds' IS DISTINCT FROM old_roster->'FundingHolds'
 OR (SELECT coalesce(jsonb_agg(x ORDER BY (x->>'OrderID') COLLATE "C"),'[]'::jsonb) FROM jsonb_array_elements(old_roster->'Orders') x WHERE x->>'OrderID'<>p.order_id)
 IS DISTINCT FROM(SELECT coalesce(jsonb_agg(x ORDER BY (x->>'OrderID') COLLATE "C"),'[]'::jsonb) FROM jsonb_array_elements(new_roster->'Orders') x WHERE x->>'OrderID'<>p.order_id)
 THEN RAISE EXCEPTION 'V6 unrelated native order, lot or funding hold changed' USING ERRCODE='P8701';END IF;
 decision_ms:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;
 IF decision_ms>=(d->>'ExpiresMS')::bigint OR decision_ms>=(w->>'ExpiresMS')::bigint OR bitdx_v2_authority.atomic_cross_v1_current_until(z)<=clock_timestamp()
 THEN RAISE EXCEPTION 'V6 approval expired before original receipt' USING ERRCODE='P8701';END IF;
 receipt:=jsonb_build_object('version',CASE WHEN release_only THEN 2 ELSE 1 END,'lane','STOCK_NINE','releaseRef',rel,'releaseEpoch',ep,'ownerId',p.owner_id,'asset',c.asset,'custodyRef',c.custody_ref,
 'actionRef',p.action_ref,'planSha256',encode(p.plan_digest,'hex'),'kind',p.kind,'symbol',sym,'orderId',p.order_id,
 'orderVersionBefore',CASE WHEN p.kind='RESERVE' THEN 0 ELSE order_v END,'orderVersionAfter',CASE WHEN p.kind='RESERVE' THEN 1 ELSE order_v+1 END,
 'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,'custodySha256Before',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),
 'custodySha256After',encode(bitdx_v2_authority.atomic_v3_custody_digest(after_c),'hex'),'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,
 'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,'quantityRaw',qty,'riskRaw',risk,'positionFeeRaw',pf,'openingFeeRaw',ofee,'revenueRaw',0);
 IF release_only THEN receipt:=receipt||jsonb_build_object('historicalRelease',historical);END IF;
 result_bytes:=convert_to(receipt::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(p.effect_id,CASE WHEN p.kind='RESERVE' THEN 'OPEN' ELSE 'EXIT' END,pg_current_xact_id());
 INSERT INTO bitdx_v2_authority.atomic_cross_v1_receipts VALUES(p.action_ref,p.effect_id,p.plan_digest,result_bytes,sha256(result_bytes),pg_current_xact_id());
 -- Logical V6 Book of other symbols has no shared custody head, so only
 -- target Book changes, while every account-wide source seq advances.
 FOR scope_row IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol COLLATE "C" LOOP
  SELECT * INTO STRICT head FROM jsonb_array_elements(old_heads) h WHERE h->>'Symbol'=scope_row.symbol;
  IF ((head->>'BookSHA256') IS DISTINCT FROM encode(sha256(bitdx_v2_authority.atomic_cross_v1_book_image(rel,ep,scope_row.symbol,scope_row.book_seq)),'hex'))<>(scope_row.symbol=sym)
  OR scope_row.source_seq=9223372036854775807 OR (scope_row.symbol=sym AND scope_row.book_seq=9223372036854775807)
  THEN RAISE EXCEPTION 'V6 exact logical Book change and all-source sequence required' USING ERRCODE='P8701';END IF;
  UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1,book_seq=book_seq+CASE WHEN x.symbol=sym THEN 1 ELSE 0 END
  WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,scope_row.symbol);
 END LOOP;
 new_heads:=bitdx_v2_authority.atomic_cross_v1_capture_heads(rel,ep);
 before_bytes:=convert_to(old_roster::text,'UTF8');after_bytes:=convert_to(new_roster::text,'UTF8');
 before_heads_bytes:=convert_to(old_heads::text,'UTF8');after_heads_bytes:=convert_to(new_heads::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_cross_v1_witness VALUES(p.action_ref,p.plan_digest,sha256(result_bytes),before_bytes,sha256(before_bytes),after_bytes,sha256(after_bytes),
 before_heads_bytes,sha256(before_heads_bytes),after_heads_bytes,sha256(after_heads_bytes),pg_current_xact_id(),decision_ms);
 -- No post checkpoint is fabricated in this transaction. Later independently
 -- verified current checkpoint admission is mandatory before another effect.
 UPDATE bitdx_v2_authority.atomic_cross_v1_release x SET pending_action=p.action_ref WHERE (x.release_ref,x.release_epoch)=(rel,ep)
 AND x.lock_xid=pg_current_xact_id() AND x.pending_action IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'V6 post-checkpoint pending CAS failed' USING ERRCODE='P8701';END IF;
 RETURN result_bytes;
END $execute$;

CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_commit_check() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.atomic_cross_v1_plan%ROWTYPE;z bitdx_v2_authority.atomic_cross_v1_release%ROWTYPE;
 r bitdx_v2_authority.atomic_cross_v1_receipts%ROWTYPE;w bitdx_v2_authority.atomic_cross_v1_witness%ROWTYPE;actual jsonb;head jsonb;d jsonb;pre jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_reserve_executor' OR current_setting('transaction_isolation')<>'serializable' OR NEW.tx_id<>pg_current_xact_id()
 THEN RAISE EXCEPTION 'V6 deferred same-XID role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_cross_v1_plan q WHERE q.action_ref=NEW.action_ref;
 SELECT * INTO STRICT z FROM bitdx_v2_authority.atomic_cross_v1_release q WHERE (q.release_ref,q.release_epoch,q.lock_xid,q.pending_action)
 =(p.release_ref,p.release_epoch,pg_current_xact_id(),p.action_ref) AND bitdx_v2_authority.atomic_cross_v1_current_until(q)>clock_timestamp();
 SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_cross_v1_receipts q WHERE q.action_ref=p.action_ref AND q.plan_digest=p.plan_digest AND q.tx_id=pg_current_xact_id();
 SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_cross_v1_witness q WHERE q.action_ref=p.action_ref AND (q.plan_digest,q.original_digest,q.tx_id)=(r.plan_digest,r.original_digest,r.tx_id);
 d:=convert_from(p.plan_bytes,'UTF8')::jsonb;pre:=convert_from(p.witness_bytes,'UTF8')::jsonb;
 IF p.approved_until<=clock_timestamp() OR p.independently_verified_until<=clock_timestamp() OR (d->>'ExpiresMS')::bigint<=floor(extract(epoch FROM clock_timestamp())*1000)
 OR (pre->>'ExpiresMS')::bigint<=floor(extract(epoch FROM clock_timestamp())*1000)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity e WHERE (e.effect_id,e.tx_id,e.kind)=(p.effect_id,pg_current_xact_id(),CASE WHEN p.kind='RESERVE' THEN 'OPEN' ELSE 'EXIT' END))
 THEN RAISE EXCEPTION 'V6 original effect approval or common registry absent' USING ERRCODE='P8701';END IF;
 actual:=bitdx_v2_authority.atomic_cross_v1_account_roster(p.release_ref,p.release_epoch,p.owner_id);
 head:=bitdx_v2_authority.atomic_cross_v1_capture_heads(p.release_ref,p.release_epoch);
 IF convert_to(actual::text,'UTF8')<>w.after_roster OR convert_to(head::text,'UTF8')<>w.after_heads
 OR (pre-'Sources'-'ObservedMS'-'ExpiresMS') IS DISTINCT FROM(convert_from(w.before_roster,'UTF8')::jsonb||jsonb_build_object('Version',(pre->>'Version')::int))
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_orders o WHERE o.order_id=p.order_id AND
 ((p.kind='RESERVE' AND o.reserve_action=p.action_ref AND o.state='RESERVED_ONLY' AND o.version=1)
 OR(p.kind='CANCEL' AND o.cancel_action=p.action_ref AND o.state='CANCELED' AND o.version=2)))
 THEN RAISE EXCEPTION 'V6 original before/post native roster or heads not same-XID' USING ERRCODE='P8701';END IF;
 -- Actual all-symbol lease/approval horizons are checked again at commit;
 -- no original mutation can be validated from expiry at admission alone.
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(p.release_ref,p.release_epoch)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())<>9
 THEN RAISE EXCEPTION 'V6 current all-symbol lease expired before deferred commit' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER atomic_cross_v1_receipt_commit AFTER INSERT ON bitdx_v2_authority.atomic_cross_v1_receipts
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_commit_check();
CREATE CONSTRAINT TRIGGER atomic_cross_v1_witness_commit AFTER INSERT ON bitdx_v2_authority.atomic_cross_v1_witness
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_commit_check();

-- Exact pending current read: independent external signer reads protected
-- original bytes/current actual native heads; no generated signature here.
CREATE FUNCTION bitdx_v2_authority.read_atomic_cross_v1_pending(rel text,ep bigint,action_arg text,writer text,gen bigint,lease_hash bytea)
 RETURNS TABLE(plan_bytes bytea,original_bytes bytea,before_roster bytea,after_roster bytea,before_heads bytea,after_heads bytea)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE p bitdx_v2_authority.atomic_cross_v1_plan%ROWTYPE;w bitdx_v2_authority.atomic_cross_v1_witness%ROWTYPE;r bitdx_v2_authority.atomic_cross_v1_receipts%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_checkpoint_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch,z.pending_action)=(rel,ep,action_arg) AND z.pending_safety_ref IS NULL AND bitdx_v2_authority.atomic_cross_v1_current_until(z)>clock_timestamp())
 THEN RAISE EXCEPTION 'fixed independent V6 pending reader required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_cross_v1_plan x WHERE (x.release_ref,x.release_epoch,x.action_ref)=(rel,ep,action_arg);
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope s WHERE (s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest)=(rel,ep,p.symbol,writer,gen,lease_hash) AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'actual current V6 reader scope and lease required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_cross_v1_receipts x WHERE x.action_ref=p.action_ref;
 SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_cross_v1_witness x WHERE x.action_ref=p.action_ref AND (x.plan_digest,x.original_digest,x.tx_id)=(r.plan_digest,r.original_digest,r.tx_id);
 IF convert_to(bitdx_v2_authority.atomic_cross_v1_capture_heads(rel,ep)::text,'UTF8')<>w.after_heads
 OR convert_to(bitdx_v2_authority.atomic_cross_v1_account_roster(rel,ep,p.owner_id)::text,'UTF8')<>w.after_roster
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())<>9
 THEN RAISE EXCEPTION 'pending V6 source is not actual current whole lane' USING ERRCODE='P8701';END IF;
 RETURN QUERY SELECT p.plan_bytes,r.original_bytes,w.before_roster,w.after_roster,w.before_heads,w.after_heads;
END $read$;

-- After the independent protected adapter verifies every signed original
-- V6 checkpoint, those exact immutable rows are admitted by separate
-- authority (NOT this executor). Ack checks actual same current whole lane;
-- it never emits a signature, rewrites receipt, changes money or sets a TTL.
CREATE FUNCTION bitdx_v2_authority.ack_atomic_cross_v1_checkpoints(rel text,ep bigint,action_arg text,verified jsonb) RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $ack$
DECLARE z bitdx_v2_authority.atomic_cross_v1_release%ROWTYPE;p bitdx_v2_authority.atomic_cross_v1_plan%ROWTYPE;w bitdx_v2_authority.atomic_cross_v1_witness%ROWTYPE;
 tr bitdx_v2_authority.atomic_cross_v1_safety_transition%ROWTYPE;g bitdx_v2_authority.atomic_cross_v1_safety_grant%ROWTYPE;
 c bitdx_v2_authority.atomic_cross_v1_checkpoint%ROWTYPE;head jsonb;claim jsonb;raw_heads jsonb;idx int:=0;
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_checkpoint_admitter' OR jsonb_typeof(verified) IS DISTINCT FROM 'array' OR jsonb_array_length(verified)<>9
 OR octet_length(convert_to(verified::text,'UTF8'))>16384 THEN RAISE EXCEPTION 'fixed exact verified V6 checkpoint set required' USING ERRCODE='P8701';END IF;
 z:=bitdx_v2_authority.atomic_cross_v1_lock_lane(rel,ep,action_arg);
 raw_heads:=bitdx_v2_authority.atomic_cross_v1_capture_heads(rel,ep);
 IF z.pending_safety_ref IS NOT NULL THEN
  SELECT * INTO STRICT tr FROM bitdx_v2_authority.atomic_cross_v1_safety_transition x WHERE x.grant_ref=action_arg;
  SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_cross_v1_safety_grant x WHERE x.grant_ref=tr.grant_ref;
  IF tr.new_heads<>convert_to(raw_heads::text,'UTF8') OR tr.actual_roster<>convert_to(bitdx_v2_authority.atomic_cross_v1_account_roster(rel,ep,g.owner_id)::text,'UTF8')
  THEN RAISE EXCEPTION 'actual non-economic safety-transition post source differs' USING ERRCODE='P8701';END IF;
 ELSE
  SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_cross_v1_plan x WHERE (x.release_ref,x.release_epoch,x.action_ref)=(rel,ep,action_arg);
  SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_cross_v1_witness x WHERE x.action_ref=p.action_ref;
  IF convert_to(raw_heads::text,'UTF8')<>w.after_heads OR convert_to(bitdx_v2_authority.atomic_cross_v1_account_roster(rel,ep,p.owner_id)::text,'UTF8')<>w.after_roster
  THEN RAISE EXCEPTION 'actual pending source differs, remain blocked' USING ERRCODE='P8701';END IF;
 END IF;
 FOR head IN SELECT x FROM jsonb_array_elements(raw_heads) x LOOP
  claim:=verified->idx;idx:=idx+1;
  SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_cross_v1_checkpoint x WHERE x.checkpoint_ref=claim->>'checkpointRef'
  AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,encode(x.lease_digest,'hex'),x.source_seq,x.book_seq,encode(x.source_digest,'hex'),encode(x.book_digest,'hex'),x.signer_ref,x.signer_key_digest)
  =(rel,ep,head->>'Symbol',head->>'WriterID',(head->>'WriterGeneration')::bigint,head->>'LeaseSHA256',(head->>'SourceSequence')::bigint,(head->>'BookSequence')::bigint,head->>'SourceSHA256',head->>'BookSHA256',bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(z),bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z))
  AND x.authority_ref=(SELECT s.independent_release_approval_ref FROM bitdx_v2_authority.atomic_v3_scope s WHERE (s.release_ref,s.release_epoch,s.symbol)=(rel,ep,head->>'Symbol')) AND x.approved_until>clock_timestamp() AND x.attestation_revision=(SELECT max(q.attestation_revision) FROM bitdx_v2_authority.atomic_cross_v1_checkpoint q WHERE (q.release_ref,q.release_epoch,q.symbol,q.source_seq)=(rel,ep,head->>'Symbol',(head->>'SourceSequence')::bigint))
  AND x.approved_until<=(SELECT least(s.approved_until,s.lease_expires_at,bitdx_v2_authority.atomic_cross_v1_current_until(z)) FROM bitdx_v2_authority.atomic_v3_scope s WHERE (s.release_ref,s.release_epoch,s.symbol)=(rel,ep,head->>'Symbol'));
  IF NOT bitdx_v2_authority.atomic_cross_v1_checkpoint_exact(c) OR claim IS DISTINCT FROM jsonb_build_object('checkpointRef',c.checkpoint_ref,'signedSha256',encode(c.signed_digest,'hex'),'signatureSha256',encode(sha256(c.signature),'hex'),'keySha256',encode(c.signer_key_digest,'hex'))
  THEN RAISE EXCEPTION 'actual independently verified V6 checkpoint set mismatches' USING ERRCODE='P8701';END IF;
 END LOOP;
 UPDATE bitdx_v2_authority.atomic_cross_v1_release x SET pending_action=NULL,pending_safety_ref=NULL WHERE (x.release_ref,x.release_epoch,coalesce(x.pending_safety_ref,x.pending_action),x.lock_xid)=(rel,ep,action_arg,pg_current_xact_id());
 IF NOT FOUND THEN RAISE EXCEPTION 'V6 pending checkpoint CAS failed' USING ERRCODE='P8701';END IF;
END $ack$;

-- Read actual current pre-head for independently approved initial/current
-- checkpoint producer. No admission, signature, order or cash mutation.
CREATE FUNCTION bitdx_v2_authority.read_atomic_cross_v1_current(rel text,ep bigint,acct text,sym text,writer text,gen bigint,lease_hash bytea)
 RETURNS TABLE(roster_bytes bytea,head_bytes bytea)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_checkpoint_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(rel,ep) AND z.pending_action IS NULL AND z.pending_safety_ref IS NULL AND bitdx_v2_authority.atomic_cross_v1_current_until(z)>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope s WHERE (s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest)=(rel,ep,sym,writer,gen,lease_hash) AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp())
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_scope s WHERE (s.release_ref,s.release_epoch)=(rel,ep) AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp())<>9
 THEN RAISE EXCEPTION 'fixed independently authorized V6 current read required' USING ERRCODE='P8701';END IF;
 RETURN QUERY SELECT convert_to(bitdx_v2_authority.atomic_cross_v1_account_roster(rel,ep,acct)::text,'UTF8'),convert_to(bitdx_v2_authority.atomic_cross_v1_capture_heads(rel,ep)::text,'UTF8');
END $read$;

-- Identity alone may never commit as successful reservation; actual exact
-- same-XID receipt, witness, common effect and native order required.
CREATE FUNCTION bitdx_v2_authority.atomic_cross_v1_identity_commit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $check$
BEGIN
 IF NEW.protocol_version<>6 THEN RETURN NULL;END IF;
 IF session_user<>'bitdx_futures_v6_cross_reserve_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_plan p
 JOIN bitdx_v2_authority.atomic_cross_v1_receipts r USING(action_ref)
 JOIN bitdx_v2_authority.atomic_cross_v1_witness w USING(action_ref)
 JOIN bitdx_v2_authority.atomic_cross_v1_orders o ON o.reserve_action=p.action_ref
 WHERE (p.action_ref,p.order_id,p.plan_digest,p.kind,o.state,o.version)=(NEW.cross_plan_ref,NEW.order_id,NEW.source_digest,'RESERVE','RESERVED_ONLY',1::bigint)
 AND (r.plan_digest,r.original_digest,r.tx_id)=(w.plan_digest,w.original_digest,w.tx_id)
 AND r.tx_id=pg_current_xact_id() AND r.effect_id=p.effect_id)
 THEN RAISE EXCEPTION 'V6 common identity lacks exact same-XID original reservation/witness' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $check$;
CREATE CONSTRAINT TRIGGER atomic_cross_v1_identity_commit AFTER INSERT ON bitdx_v2_authority.ordinary_mode_identity_fence_v3
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_cross_v1_identity_commit();

-- Fixed admission from the separately authorized cryptographic adapter.
-- The original signed V6 checkpoint bytes are supplied, not recreated.
-- Protected adapter must verify signature/domain/current independently
-- pinned key and expiry BEFORE this database role is given its call.
CREATE FUNCTION bitdx_v2_authority.admit_atomic_cross_v1_checkpoint(rel text,ep bigint,ack text,raw_manifest bytea,signature_bytes bytea,verified_key bytea)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $admit$
DECLARE z bitdx_v2_authority.atomic_cross_v1_release%ROWTYPE;
 m jsonb;native_head jsonb;x bitdx_v2_authority.atomic_cross_v1_checkpoint%ROWTYPE;prev bitdx_v2_authority.atomic_cross_v1_checkpoint%ROWTYPE;s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_checkpoint_admitter' OR raw_manifest IS NULL OR octet_length(raw_manifest) NOT BETWEEN 1 AND 8192
 OR signature_bytes IS NULL OR octet_length(signature_bytes)<>64 OR verified_key IS NULL OR octet_length(verified_key)<>32
 THEN RAISE EXCEPTION 'fixed verified original checkpoint admission only' USING ERRCODE='P8701';END IF;
 z:=bitdx_v2_authority.atomic_cross_v1_lock_lane(rel,ep,ack);
 IF verified_key IS DISTINCT FROM bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z) THEN RAISE EXCEPTION 'V6 independent checkpoint key mismatch' USING ERRCODE='P8701';END IF;
 m:=convert_from(raw_manifest,'UTF8')::jsonb;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope q WHERE (q.release_ref,q.release_epoch,q.symbol)=(rel,ep,m->>'symbol')
 AND q.active AND least(q.approved_until,q.lease_expires_at)>clock_timestamp();
 SELECT * INTO STRICT native_head FROM jsonb_array_elements(bitdx_v2_authority.atomic_cross_v1_capture_heads(rel,ep)) h WHERE h->>'Symbol'=s.symbol;
 SELECT * INTO prev FROM bitdx_v2_authority.atomic_cross_v1_checkpoint q WHERE (q.release_ref,q.release_epoch,q.symbol,q.source_seq)=(rel,ep,s.symbol,s.source_seq) ORDER BY q.attestation_revision DESC LIMIT 1;
 x:=ROW(m->>'checkpointRef',rel,ep,s.symbol,s.writer_id,s.generation,s.token_digest,s.independent_release_approval_ref,s.source_seq,s.book_seq,decode(native_head->>'SourceSHA256','hex'),decode(native_head->>'BookSHA256','hex'),
 bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(z),bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(z),raw_manifest,sha256(raw_manifest),signature_bytes,(to_timestamp((m->>'expiresMS')::bigint/1000)+((m->>'expiresMS')::bigint%1000)*interval '1 millisecond'),(m->>'attestationRevision')::bigint,nullif(m->>'previousCheckpointRef',''))::bitdx_v2_authority.atomic_cross_v1_checkpoint;
 IF x.checkpoint_ref IS NULL OR x.checkpoint_ref!~'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 OR x.approved_until IS NULL OR x.approved_until<=clock_timestamp() OR x.approved_until>least(s.approved_until,s.lease_expires_at,bitdx_v2_authority.atomic_cross_v1_current_until(z))
 OR NOT bitdx_v2_authority.atomic_cross_v1_checkpoint_exact(x)
 THEN RAISE EXCEPTION 'original independently verified checkpoint differs from actual current source' USING ERRCODE='P8701';END IF;
 IF prev.checkpoint_ref IS NULL THEN
  IF x.attestation_revision<>1 OR x.previous_checkpoint_ref IS NOT NULL THEN RAISE EXCEPTION 'V6 first exact head attestation lineage required' USING ERRCODE='P8701';END IF;
 ELSE
  IF prev.attestation_revision=9223372036854775807 OR x.attestation_revision<>prev.attestation_revision+1 OR x.previous_checkpoint_ref IS DISTINCT FROM prev.checkpoint_ref
  OR (x.writer_id,x.generation,x.lease_digest,x.authority_ref,x.source_seq,x.book_seq,x.source_digest,x.book_digest,x.signer_ref,x.signer_key_digest)
  IS DISTINCT FROM(prev.writer_id,prev.generation,prev.lease_digest,prev.authority_ref,prev.source_seq,prev.book_seq,prev.source_digest,prev.book_digest,prev.signer_ref,prev.signer_key_digest)
  OR x.approved_until<=prev.approved_until OR x.signed_digest=prev.signed_digest OR x.signature=prev.signature
  THEN RAISE EXCEPTION 'V6 same-head immutable re-attestation must extend actual exact latest proof, no fork' USING ERRCODE='P8701';END IF;
 END IF;
 INSERT INTO bitdx_v2_authority.atomic_cross_v1_checkpoint SELECT (x).*;
END $admit$;

-- Historical original recovery is separate from current Book/source adoption.
-- Exact approved scope + original plan identity only, no new hold or replay
-- mutation, no claim that historical post-head is still current.
CREATE FUNCTION bitdx_v2_authority.read_atomic_cross_v1_original(rel text,ep bigint,sym text,writer text,gen bigint,lease_hash bytea,action_arg text,plan_hash bytea)
 RETURNS TABLE(original_bytes bytea,before_roster bytea,after_roster bytea,before_heads bytea,after_heads bytea)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_recovery_reader' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'on' OR plan_hash IS NULL OR octet_length(plan_hash)<>32 OR NOT EXISTS(
 SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,sym,writer,gen,lease_hash)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release x WHERE (x.release_ref,x.release_epoch)=(rel,ep) AND bitdx_v2_authority.atomic_cross_v1_current_until(x)>clock_timestamp())
 THEN RAISE EXCEPTION 'fixed current V6 original recovery role/lease required' USING ERRCODE='P8701';END IF;
 RETURN QUERY SELECT r.original_bytes,w.before_roster,w.after_roster,w.before_heads,w.after_heads FROM bitdx_v2_authority.atomic_cross_v1_plan p
 JOIN bitdx_v2_authority.atomic_cross_v1_receipts r USING(action_ref) JOIN bitdx_v2_authority.atomic_cross_v1_witness w USING(action_ref)
 JOIN bitdx_v2_authority.atomic_v3_effect_identity e ON e.effect_id=r.effect_id
 WHERE (p.release_ref,p.release_epoch,p.symbol,p.action_ref,p.plan_digest)=(rel,ep,sym,action_arg,plan_hash)
 AND (r.plan_digest,r.original_digest,r.tx_id)=(w.plan_digest,w.original_digest,w.tx_id)
 AND e.tx_id=r.tx_id AND r.plan_digest=p.plan_digest AND r.original_digest=sha256(r.original_bytes);
END $read$;

-- Separate current read of the actual non-economic authority transition,
-- never label an old expired pending effect's original post-head current.
CREATE FUNCTION bitdx_v2_authority.read_atomic_cross_v1_safety_pending(rel text,ep bigint,grant_arg text,sym text,writer text,gen bigint,lease_hash bytea)
 RETURNS TABLE(grant_original bytea,actual_roster bytea,previous_heads bytea,new_heads bytea)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE g bitdx_v2_authority.atomic_cross_v1_safety_grant%ROWTYPE;t bitdx_v2_authority.atomic_cross_v1_safety_transition%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v6_cross_checkpoint_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch,z.release_only_ref,z.pending_safety_ref)=(rel,ep,grant_arg,grant_arg)
 AND bitdx_v2_authority.atomic_cross_v1_current_until(z)>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope s WHERE (s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest,s.independent_release_approval_ref)=(rel,ep,sym,writer,gen,lease_hash,grant_arg)
 AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'fixed current release-only transition reader required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_cross_v1_safety_grant q WHERE q.grant_ref=grant_arg;
 SELECT * INTO STRICT t FROM bitdx_v2_authority.atomic_cross_v1_safety_transition q WHERE q.grant_ref=grant_arg;
 IF t.new_heads<>convert_to(bitdx_v2_authority.atomic_cross_v1_capture_heads(rel,ep)::text,'UTF8') OR t.actual_roster<>convert_to(bitdx_v2_authority.atomic_cross_v1_account_roster(rel,ep,g.owner_id)::text,'UTF8')
 THEN RAISE EXCEPTION 'actual release-only non-economic current head changed' USING ERRCODE='P8701';END IF;
 RETURN QUERY SELECT g.grant_bytes,t.actual_roster,t.previous_heads,t.new_heads;
END $read$;

-- Exact actual predecessor source replacements only under hard review stop.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.check_mode_identity_lineage_v3()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lineage$
BEGIN
 IF NEW.protocol_version=2 THEN
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p WHERE p.order_id=NEW.order_id
    AND (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.command_digest,p.writer_id,p.generation)
     IS NOT DISTINCT FROM (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.account_id,NEW.client_order_id,NEW.source_digest,NEW.writer_id,NEW.generation))
  THEN RAISE EXCEPTION 'ordinary V2 identity lacks actual matching admission' USING ERRCODE='P8701'; END IF;
 ELSIF NEW.protocol_version=5 THEN
  IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_plan f
   JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 p USING(plan_ref)
   WHERE f.plan_ref=NEW.fee_plan_ref AND (f.order_id,f.release_ref,f.release_epoch,f.symbol,f.owner_id,p.client_order_id,f.outer_digest,f.writer_id,f.generation)
   IS NOT DISTINCT FROM (NEW.order_id,NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.account_id,NEW.client_order_id,NEW.source_digest,NEW.writer_id,NEW.generation))
  THEN RAISE EXCEPTION 'fee identity lacks exact immutable original outer intake' USING ERRCODE='P8701';END IF;
 ELSIF NEW.protocol_version=6 THEN
  IF session_user<>'bitdx_futures_v6_cross_reserve_executor' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_plan p WHERE p.action_ref=NEW.cross_plan_ref AND p.kind='RESERVE'
   AND (p.order_id,p.release_ref,p.release_epoch,p.symbol,p.owner_id,p.client_order_id,p.plan_digest,p.writer_id,p.generation)
   IS NOT DISTINCT FROM(NEW.order_id,NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.account_id,NEW.client_order_id,NEW.source_digest,NEW.writer_id,NEW.generation))
  THEN RAISE EXCEPTION 'V6 common identity lacks exact original intake' USING ERRCODE='P8701';END IF;
 ELSE
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 p WHERE p.plan_ref=NEW.v3_plan_ref
    AND (p.order_id,p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.plan_digest,p.writer_id,p.generation)
     IS NOT DISTINCT FROM (NEW.order_id,NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.account_id,NEW.client_order_id,NEW.source_digest,NEW.writer_id,NEW.generation))
  THEN RAISE EXCEPTION 'ordinary V3 identity lacks exact immutable intake' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN NULL;
END $lineage$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.check_atomic_v3_commit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE; o bitdx_v2_authority.atomic_v3_outcomes%ROWTYPE;
 w bitdx_v2_authority.atomic_v3_witness%ROWTYPE; s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; g bitdx_v2_authority.atomic_v3_outbox%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; bot_auth bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE;
 bg bitdx_v2_authority.atomic_v3_bot_grant_intake%ROWTYPE;
BEGIN
 IF NEW.protocol_version=2 THEN RETURN NULL; END IF;
 IF NEW.protocol_version=6 THEN
  IF session_user<>'bitdx_futures_v6_cross_reserve_executor' OR NEW.cross_plan_ref IS NULL THEN RAISE EXCEPTION 'V6 identity not admitted to separate controlled executor' USING ERRCODE='P8701';END IF;
  RETURN NULL; -- actual separate V6 identity and original witness deferred checks.
 END IF;
 IF NEW.protocol_version=5 THEN
  IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR NEW.fee_plan_ref IS NULL THEN RAISE EXCEPTION 'fee identity not admitted to separate executor' USING ERRCODE='P8701';END IF;
  RETURN NULL; -- separate atomic_fee_v1_identity_commit enforces actual original fee outcome/witness.
 END IF;
 IF session_user NOT IN('bitdx_futures_v2_atomic_plan_executor','bitdx_futures_v2_atomic_bot_executor') OR current_setting('transaction_isolation')<>'serializable'
 THEN RAISE EXCEPTION 'dedicated controlled executor required at deferred check' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_ref=NEW.v3_plan_ref;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.symbol)
 AND (x.writer_id,x.generation)=(NEW.writer_id,NEW.generation) AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_v3_outcomes WHERE plan_ref=p.plan_ref AND order_id=NEW.order_id AND plan_digest=NEW.source_digest AND tx_id=pg_current_xact_id();
 SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_v3_witness WHERE plan_ref=p.plan_ref AND plan_digest=o.plan_digest AND outcome_digest=o.outcome_digest AND tx_id=o.tx_id;
 SELECT * INTO STRICT bot_auth FROM bitdx_v2_authority.atomic_v3_plan_authority WHERE plan_ref=p.plan_ref AND plan_digest=p.plan_digest;
 IF bot_auth.actor_kind='BOT' THEN
  IF session_user<>'bitdx_futures_v2_atomic_bot_executor' THEN RAISE EXCEPTION 'dedicated bot executor required at deferred check' USING ERRCODE='P8701'; END IF;
  SELECT * INTO STRICT bg FROM bitdx_v2_authority.atomic_v3_bot_grant_intake WHERE plan_ref=p.plan_ref AND plan_digest=p.plan_digest;
  IF bg.expires_unix<=extract(epoch FROM clock_timestamp()) OR bg.issued_unix>extract(epoch FROM clock_timestamp())
  OR convert_from(bg.grant_bytes,'UTF8')::jsonb->>'writerLeaseSha256' IS DISTINCT FROM encode(s.token_digest,'hex')
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_consumption c WHERE c.plan_ref=p.plan_ref
    AND (c.plan_digest,c.evidence_digest,c.issuer_ref,c.nonce,c.grant_ref,c.outcome_digest,c.tx_id)
    =(p.plan_digest,bg.evidence_digest,bg.issuer_ref,bg.nonce,bg.grant_ref,o.outcome_digest,o.tx_id))
  THEN RAISE EXCEPTION 'same-transaction bot grant consumption missing or expired at deferred check' USING ERRCODE='P8701'; END IF;
 ELSIF bot_auth.actor_kind<>'OWNER' OR session_user<>'bitdx_futures_v2_atomic_plan_executor'
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_intake x WHERE x.plan_ref=p.plan_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_consumption x WHERE x.plan_ref=p.plan_ref)
 THEN RAISE EXCEPTION 'ordinary owner actor-kind or bot evidence mismatch at deferred check' USING ERRCODE='P8701'; END IF;
 IF p.expires_unix<=extract(epoch FROM clock_timestamp()) OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_plan_authority a WHERE a.plan_ref=p.plan_ref AND a.plan_digest=p.plan_digest AND a.approved_until>clock_timestamp()) OR (s.source_seq,s.book_seq) IS DISTINCT FROM (w.post_source_seq,w.post_book_seq)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_checkpoint k WHERE k.checkpoint_ref=p.checkpoint_ref
  AND (k.release_ref,k.release_epoch,k.symbol,k.writer_id,k.generation,k.source_seq,k.book_seq,k.source_digest,k.book_digest)
  =(s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,w.pre_source_seq,w.pre_book_seq,w.pre_source_digest,w.pre_book_digest)
  AND k.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_receipts r JOIN bitdx_v2_authority.atomic_v3_effect_approvals a USING(effect_id)
  WHERE r.plan_ref=p.plan_ref AND (r.tx_id<>o.tx_id OR a.approved_until<=clock_timestamp()))
 THEN RAISE EXCEPTION 'dedicated original evidence expired or changed before deferred check' USING ERRCODE='P8701'; END IF;
 -- Policy row locks do not freeze clock_timestamp. Recheck the exact
 -- selected taker and maker policy at the controlled deferred boundary.
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_policy z WHERE
 (z.release_ref,z.release_epoch,z.symbol,z.policy_ref,encode(z.policy_digest,'hex'))=(p.release_ref,p.release_epoch,p.symbol,
 convert_from(p.plan_bytes,'UTF8')::jsonb->'intent'->>'policyRef',convert_from(p.plan_bytes,'UTF8')::jsonb->'intent'->>'policySha256')
 AND z.active AND z.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM jsonb_array_elements(convert_from(p.plan_bytes,'UTF8')::jsonb->'fills') f
 WHERE NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders m JOIN bitdx_v2_authority.atomic_v3_policy z
 ON (z.release_ref,z.release_epoch,z.symbol,z.policy_ref)=(m.release_ref,m.release_epoch,m.symbol,m.policy_ref)
 WHERE (m.order_id,m.owner_id,m.release_ref,m.release_epoch,m.symbol)=(f->>'makerOrderId',f->>'makerOwnerId',p.release_ref,p.release_epoch,p.symbol)
 AND z.policy_digest=m.policy_digest AND encode(z.policy_digest,'hex')=f->>'makerPolicySha256' AND z.active AND z.approved_until>clock_timestamp()))
 THEN RAISE EXCEPTION 'dedicated original policy expired or changed before deferred check' USING ERRCODE='P8701'; END IF;
 IF o.outcome='COMMITTED' THEN
  SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_v3_outbox WHERE plan_ref=p.plan_ref AND plan_digest=o.plan_digest AND outcome_digest=o.outcome_digest AND tx_id=o.tx_id;
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_publication_grants a WHERE (a.release_ref,a.release_epoch,a.symbol,a.destination,a.grant_epoch)
    =(g.release_ref,g.release_epoch,g.symbol,g.destination,g.grant_epoch) AND a.publisher_role='bitdx_futures_v2_atomic_publication_caller' AND a.active AND a.expires_at>clock_timestamp() AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_v2_atomic_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_v3_publication_v1(text,bigint,text,bigint,bytea,bigint)','EXECUTE')))
  THEN RAISE EXCEPTION 'dedicated publication grant expired before deferred check' USING ERRCODE='P8701'; END IF;
 ELSIF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_receipts WHERE plan_ref=p.plan_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_outbox WHERE plan_ref=p.plan_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders WHERE plan_ref=p.plan_ref)
 THEN RAISE EXCEPTION 'no-effect refusal contains native effects' USING ERRCODE='P8701'; END IF;
 -- Reconcile the actual dedicated balances of the affected owners. Totals
 -- were never changed by this opening executor.
 FOR c IN SELECT x.* FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch)=(p.release_ref,p.release_epoch)
 AND (x.owner_id=p.account_id OR x.owner_id IN(SELECT f->>'makerOwnerId' FROM jsonb_array_elements(convert_from(p.plan_bytes,'UTF8')::jsonb->'fills') f))
 LOOP PERFORM bitdx_v2_authority.atomic_v3_check_custody(c); END LOOP;
 IF w.post_book_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_v3_book_image(s.release_ref,s.release_epoch,s.symbol,s.book_seq)
 OR w.post_source_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_v3_source_image(s,w.post_book_digest)
 THEN RAISE EXCEPTION 'dedicated post-state witness changed before deferred check' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $commit$;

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
  IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z JOIN bitdx_v2_authority.atomic_v3_scope s USING(release_ref,release_epoch) WHERE s.symbol=book)
  THEN RAISE EXCEPTION 'persistent V6 cross release excludes old ordinary writer' USING ERRCODE='P8701';END IF;
  IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE z.symbol=book)
  THEN RAISE EXCEPTION 'persistent separately admitted fee scope excludes old ordinary writer' USING ERRCODE='P8701';END IF;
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

CREATE OR REPLACE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_scope_mode() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE rel text;ep bigint;belongs boolean;
BEGIN
 IF TG_OP='DELETE' THEN rel:=OLD.release_ref;ep:=OLD.release_epoch;ELSE rel:=NEW.release_ref;ep:=NEW.release_epoch;END IF;
 belongs:=EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(rel,ep));
 IF TG_OP='UPDATE' THEN belongs:=belongs OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(OLD.release_ref,OLD.release_epoch)); END IF;
 IF belongs AND session_user='bitdx_futures_v2_historical_release_executor' THEN
 IF TG_OP<>'UPDATE' OR TG_TABLE_NAME NOT IN('atomic_v3_scope','atomic_v3_custody','atomic_v3_orders') OR NOT EXISTS(SELECT FROM bitdx_v2_authority.historical_release_inflight_v1 f JOIN bitdx_v2_authority.historical_release_intake_v1 i USING(action_ref) JOIN bitdx_v2_authority.historical_release_lease_v1 h USING(authority_ref) WHERE f.tx_id=pg_current_xact_id() AND h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch)=(rel,ep)) THEN RAISE EXCEPTION 'no exact historical fee cancellation mutation authority' USING ERRCODE='P8701'; END IF;
 ELSIF belongs AND session_user='bitdx_futures_v3_fee_exit_executor' THEN
  IF TG_OP<>'UPDATE' OR TG_TABLE_NAME NOT IN('atomic_v3_scope','atomic_v3_custody','atomic_v3_orders')
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_inflight z JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake q USING(action_ref) WHERE z.tx_id=pg_current_xact_id() AND (q.release_ref,q.release_epoch)=(rel,ep))
  THEN RAISE EXCEPTION 'no exact native fee exit mutation authority' USING ERRCODE='P8701';END IF;
 ELSIF belongs AND session_user<>'bitdx_futures_v3_fee_atomic_executor'
 AND NOT(TG_OP='UPDATE' AND ((TG_TABLE_NAME IN('atomic_v3_scope','atomic_v3_custody') AND session_user='bitdx_futures_v6_cross_reserve_executor')
 OR(TG_TABLE_NAME='atomic_v3_scope' AND session_user='bitdx_futures_v6_cross_release_admitter'))
 AND bitdx_v2_authority.atomic_cross_v1_tx_holds_gate(rel,ep)) THEN
  IF TG_TABLE_NAME='atomic_v3_scope' AND TG_OP='UPDATE' THEN
   IF (NEW.source_seq,NEW.book_seq,NEW.outbox_seq) IS DISTINCT FROM (OLD.source_seq,OLD.book_seq,OLD.outbox_seq) THEN RAISE EXCEPTION 'fee scope cannot fall back to zero-mode source mutation' USING ERRCODE='P8701';END IF;
  ELSIF NOT (TG_TABLE_NAME IN('atomic_v3_scope','atomic_v3_custody') AND TG_OP='INSERT') THEN
   RAISE EXCEPTION 'fee scope excludes old economic mutation' USING ERRCODE='P8701';
  END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $guard$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_v3_book_image(rel text,ep bigint,book text,seq bigint)
RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE rows jsonb; raw bytea;
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(rel,ep))
 THEN RAISE EXCEPTION 'old Book version not a current V6 Book' USING ERRCODE='P8701';END IF;
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN'))>512
 THEN RAISE EXCEPTION 'dedicated Book exceeds bounded recovery' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.order_id,'account',o.owner_id,'clientId',o.client_id,
 'side',o.side,'priceRaw',o.limit_raw,'maxPriceRaw',o.max_price_raw,'qtyRaw',o.qty_raw,'filledRaw',o.filled_raw,
 'remainingRaw',o.remaining_raw,'leverage',o.leverage,'heldRaw',o.risk_raw::numeric+o.fee_raw,
 'heldRiskRaw',o.risk_raw,'heldFeeRaw',o.fee_raw,'createdNS',o.created_ns,'version',o.version,'policyRef',o.policy_ref,
 'policySha256',encode(o.policy_digest,'hex'),'custodyRef',c.custody_ref,'custodyVersion',c.revision,
 'custodySha256',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex')) ORDER BY o.created_ns,o.order_id),'[]'::jsonb)
 INTO rows FROM bitdx_v2_authority.atomic_v3_orders o JOIN bitdx_v2_authority.atomic_v3_custody c USING(release_ref,release_epoch,owner_id)
 WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN');
 raw:=convert_to(jsonb_build_object('version',3,'releaseRef',rel,'releaseEpoch',ep,'symbol',book,'bookSequence',seq,'orders',rows)::text,'UTF8');
 IF octet_length(raw)>524288 THEN RAISE EXCEPTION 'dedicated Book byte boundary' USING ERRCODE='P8701'; END IF;
 RETURN raw;
END $image$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_book_image(rel text,ep bigint,book text,seq bigint)
RETURNS bytea LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE rows jsonb; raw bytea;
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(rel,ep))
 THEN RAISE EXCEPTION 'old Book version not a current V6 Book' USING ERRCODE='P8701';END IF;
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN'))>512
 THEN RAISE EXCEPTION 'dedicated Book exceeds bounded recovery' USING ERRCODE='P8701'; END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN') AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_terms t WHERE t.order_id=o.order_id)) THEN RAISE EXCEPTION 'fee Book contains unbound order' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.order_id,'account',o.owner_id,'clientId',o.client_id,
 'side',o.side,'priceRaw',o.limit_raw,'maxPriceRaw',o.max_price_raw,'qtyRaw',o.qty_raw,'filledRaw',o.filled_raw,
 'remainingRaw',o.remaining_raw,'leverage',o.leverage,'heldRaw',o.risk_raw::numeric+o.fee_raw+o.opening_fee_raw,
 'heldRiskRaw',o.risk_raw,'heldFeeRaw',o.fee_raw,'heldOpeningFeeRaw',o.opening_fee_raw,'openingFeeTermsSha256',encode(t.terms_digest,'hex'),'createdNS',o.created_ns,'version',o.version,'policyRef',o.policy_ref,
 'policySha256',encode(o.policy_digest,'hex'),'custodyRef',c.custody_ref,'custodyVersion',c.revision,
 'custodySha256',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex')) ORDER BY o.created_ns,o.order_id),'[]'::jsonb)
 INTO rows FROM bitdx_v2_authority.atomic_v3_orders o JOIN bitdx_v2_authority.atomic_v3_custody c USING(release_ref,release_epoch,owner_id) JOIN bitdx_v2_authority.atomic_fee_v1_order_terms t ON t.order_id=o.order_id
 WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN');
 raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'bookSequence',seq,'orders',rows)::text,'UTF8');
 IF octet_length(raw)>524288 THEN RAISE EXCEPTION 'dedicated Book byte boundary' USING ERRCODE='P8701'; END IF;
 RETURN raw;
END $image$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_v3_source_image(s bitdx_v2_authority.atomic_v3_scope,book_digest bytea)
RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE raw bytea; custody jsonb; positions jsonb; effects jsonb; outcomes jsonb; outbox jsonb;
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(s.release_ref,s.release_epoch))
 THEN RAISE EXCEPTION 'old source version cannot serve current V6 proof' USING ERRCODE='P8701';END IF;
 IF ((SELECT count(*) FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch))+(SELECT count(*) FROM bitdx_v2_authority.atomic_v3_clearing c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch)))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol))>1024
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_exit_receipts e JOIN bitdx_v2_authority.atomic_v3_exit_intake q USING(action_ref) WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol))+(SELECT count(*) FROM bitdx_v2_authority.atomic_v3_receipts r JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_exit_receipts e JOIN bitdx_v2_authority.atomic_v3_exit_intake q USING(action_ref) WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol))+(SELECT count(*) FROM bitdx_v2_authority.atomic_v3_outcomes o JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_exit_outbox e WHERE (e.release_ref,e.release_epoch,e.symbol)=(s.release_ref,s.release_epoch,s.symbol))+(SELECT count(*) FROM bitdx_v2_authority.atomic_v3_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 THEN RAISE EXCEPTION 'dedicated source exceeds bounded recovery' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('ownerId',c.owner_id,'custodyRef',c.custody_ref,'version',c.revision,'custodySha256',encode(c.digest,'hex')) ORDER BY c.owner_id),'[]'::jsonb) INTO custody
 FROM (SELECT x.owner_id,x.custody_ref,x.revision,bitdx_v2_authority.atomic_v3_custody_digest(x) digest FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch)=(s.release_ref,s.release_epoch)
 UNION ALL SELECT y.owner_id,y.custody_ref,y.version,bitdx_v2_authority.atomic_v3_clearing_digest(y) FROM bitdx_v2_authority.atomic_v3_clearing y WHERE (y.release_ref,y.release_epoch)=(s.release_ref,s.release_epoch)) c;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.lot_id,'account',l.owner_id,'side',l.side,'qtyRaw',l.qty_raw,'entryPriceRaw',l.entry_price_raw,
 'entryNotionalRaw',l.entry_notional_raw,'riskRaw',l.risk_raw,'feeRaw',l.fee_raw,'version',l.version,'originOrderId',l.origin_order_id) ORDER BY l.lot_id),'[]'::jsonb) INTO positions
 FROM bitdx_v2_authority.atomic_v3_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',r.effect_id,'planSha256',encode(r.plan_digest,'hex'),'receiptSha256',encode(r.receipt_digest,'hex')) ORDER BY r.effect_id),'[]'::jsonb) INTO effects
 FROM (SELECT r.effect_id,r.plan_digest,r.receipt_digest FROM bitdx_v2_authority.atomic_v3_receipts r JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.effect_id,e.plan_digest,e.receipt_digest FROM bitdx_v2_authority.atomic_v3_exit_receipts e JOIN bitdx_v2_authority.atomic_v3_exit_intake q USING(action_ref)
 WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.effect_id,h.plan_digest,h.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 h WHERE h.lane='STOCK_ZERO_V3' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) r;
 SELECT coalesce(jsonb_agg(jsonb_build_object('planSha256',encode(o.plan_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex')) ORDER BY o.ref,o.plan_digest),'[]'::jsonb) INTO outcomes
 FROM (SELECT o.plan_ref ref,o.plan_digest,o.outcome_digest FROM bitdx_v2_authority.atomic_v3_outcomes o JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.action_ref,e.plan_digest,e.receipt_digest FROM bitdx_v2_authority.atomic_v3_exit_receipts e JOIN bitdx_v2_authority.atomic_v3_exit_intake q USING(action_ref)
 WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.action_ref,h.plan_digest,h.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 h WHERE h.lane='STOCK_ZERO_V3' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 SELECT coalesce(jsonb_agg(jsonb_build_object('planSha256',encode(o.plan_digest,'hex'),'eventSha256',encode(o.event_digest,'hex')) ORDER BY o.dispatch_no),'[]'::jsonb) INTO outbox
 FROM (SELECT o.dispatch_no,o.plan_digest,o.event_digest FROM bitdx_v2_authority.atomic_v3_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.dispatch_no,e.plan_digest,e.event_digest FROM bitdx_v2_authority.atomic_v3_exit_outbox e WHERE (e.release_ref,e.release_epoch,e.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.dispatch_no,h.plan_digest,h.event_digest FROM bitdx_v2_authority.historical_release_outbox_v1 h WHERE h.lane='STOCK_ZERO_V3' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 raw:=convert_to(jsonb_build_object('version',3,'releaseRef',s.release_ref,'releaseEpoch',s.release_epoch,'symbol',s.symbol,
 'writerId',s.writer_id,'writerGeneration',s.generation,'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'bookSha256',encode(book_digest,'hex'),
 'custody',custody,'positions',positions,'effects',effects,'outcomes',outcomes,'outbox',outbox)::text,'UTF8');
 IF jsonb_array_length(effects)>2048 OR jsonb_array_length(outcomes)>2048 OR jsonb_array_length(outbox)>2048 OR octet_length(raw)>1048576 THEN RAISE EXCEPTION 'dedicated source byte boundary' USING ERRCODE='P8701'; END IF;
 RETURN raw;
END $image$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_source_image(s bitdx_v2_authority.atomic_v3_scope,book_digest bytea)
 RETURNS bytea LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE raw bytea; custody jsonb; positions jsonb; recipients jsonb; effects jsonb; postings jsonb; outcomes jsonb; outbox jsonb;
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release z WHERE (z.release_ref,z.release_epoch)=(s.release_ref,s.release_epoch))
 THEN RAISE EXCEPTION 'old source version cannot serve current V6 proof' USING ERRCODE='P8701';END IF;
 IF ((SELECT count(*) FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch))+
 (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_clearing c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch)))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol))>1024
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_recipients r WHERE (r.release_ref,r.release_epoch)=(s.release_ref,s.release_epoch))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_order_receipts r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_postings r WHERE (r.release_ref,r.release_epoch,r.symbol)=(s.release_ref,s.release_epoch,s.symbol))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_outcomes r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 THEN RAISE EXCEPTION 'fee-aware complete source exceeds bounded recovery' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('ownerId',c.owner_id,'custodyRef',c.custody_ref,'version',c.revision,'custodySha256',encode(c.digest,'hex')) ORDER BY c.owner_id),'[]'::jsonb) INTO custody
 FROM (SELECT x.owner_id,x.custody_ref,x.revision,bitdx_v2_authority.atomic_v3_custody_digest(x) digest FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch)=(s.release_ref,s.release_epoch)
 UNION ALL SELECT y.owner_id,y.custody_ref,y.version,bitdx_v2_authority.atomic_v3_clearing_digest(y) FROM bitdx_v2_authority.atomic_v3_clearing y WHERE (y.release_ref,y.release_epoch)=(s.release_ref,s.release_epoch)) c;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.lot_id,'account',l.owner_id,'side',l.side,'qtyRaw',l.qty_raw,'entryPriceRaw',l.entry_price_raw,
 'entryNotionalRaw',l.entry_notional_raw,'riskRaw',l.risk_raw,'feeRaw',l.fee_raw,'version',l.version,'originOrderId',l.origin_order_id) ORDER BY l.lot_id),'[]'::jsonb) INTO positions
 FROM bitdx_v2_authority.atomic_fee_v1_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('symbol',r.symbol,'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),
 'creditedRaw',r.credited_raw::text,'version',r.revision,'custodySha256',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,r.credited_raw,r.revision),'hex')) ORDER BY r.symbol,r.recipient_id),'[]'::jsonb) INTO recipients
 FROM bitdx_v2_authority.atomic_fee_v1_recipients r WHERE (r.release_ref,r.release_epoch)=(s.release_ref,s.release_epoch);
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',q.effect_id,'kind',q.kind,'role',q.role,'outerPlanSha256',encode(q.outer_digest,'hex'),'receiptSha256',encode(q.digest,'hex')) ORDER BY q.effect_id,q.role,q.kind),'[]'::jsonb) INTO effects
 FROM (SELECT r.effect_id,r.kind,''::text role,p.outer_digest,r.original_digest digest FROM bitdx_v2_authority.atomic_fee_v1_order_receipts r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT l.effect_id,'execute'::text,l.role,p.outer_digest,l.original_digest FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts l JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.effect_id,'cancel'::text,''::text,h.plan_digest,h.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 h WHERE h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.effect_id,CASE WHEN e.kind='CANCEL' THEN 'exit-cancel' ELSE 'exit-close' END,''::text,e.plan_digest,e.receipt_digest
 FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts e JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake z USING(action_ref) WHERE (z.release_ref,z.release_epoch,z.symbol)=(s.release_ref,s.release_epoch,s.symbol)) q;
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',z.effect_id,'role',z.role,'kind',z.kind,'recipientId',z.recipient_id,'custodyRef',z.custody_ref,
 'creditRaw',z.amount_raw,'versionAfter',z.revision_after,'outerPlanSha256',encode(z.outer_digest,'hex'),'postingSha256',encode(z.original_digest,'hex')) ORDER BY z.effect_id,z.role,z.kind),'[]'::jsonb) INTO postings
 FROM (SELECT z.effect_id,z.role,z.kind,z.recipient_id,z.custody_ref,z.amount_raw,z.revision_after,p.outer_digest,z.original_digest
 FROM bitdx_v2_authority.atomic_fee_v1_postings z JOIN bitdx_v2_authority.atomic_fee_v1_leg_receipts l USING(effect_id,role)
 JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (z.release_ref,z.release_epoch,z.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.effect_id,z.role,z.kind,z.recipient_id,z.custody_ref,z.amount_raw,z.revision_after,e.plan_digest,z.original_digest
 FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z JOIN bitdx_v2_authority.atomic_fee_v1_exit_receipts e USING(action_ref) WHERE (z.release_ref,z.release_epoch,z.symbol)=(s.release_ref,s.release_epoch,s.symbol)) z;
 SELECT coalesce(jsonb_agg(jsonb_build_object('outerPlanSha256',encode(o.outer_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex')) ORDER BY o.plan_ref),'[]'::jsonb) INTO outcomes
 FROM (SELECT o.plan_ref,o.outer_digest,o.outcome_digest FROM bitdx_v2_authority.atomic_fee_v1_outcomes o JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.action_ref,h.plan_digest,h.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 h WHERE h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.action_ref,e.plan_digest,e.receipt_digest FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts e JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake z USING(action_ref)
 WHERE (z.release_ref,z.release_epoch,z.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 SELECT coalesce(jsonb_agg(jsonb_build_object('outerPlanSha256',encode(o.outer_digest,'hex'),'eventSha256',encode(o.event_digest,'hex')) ORDER BY o.dispatch_no),'[]'::jsonb) INTO outbox
 FROM (SELECT o.dispatch_no,o.outer_digest,o.event_digest FROM bitdx_v2_authority.atomic_fee_v1_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.dispatch_no,h.plan_digest,h.event_digest FROM bitdx_v2_authority.historical_release_outbox_v1 h WHERE h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.dispatch_no,e.plan_digest,e.event_digest FROM bitdx_v2_authority.atomic_fee_v1_exit_outbox e WHERE (e.release_ref,e.release_epoch,e.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',s.release_ref,'releaseEpoch',s.release_epoch,'symbol',s.symbol,
 'writerId',s.writer_id,'writerGeneration',s.generation,'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'bookSha256',encode(book_digest,'hex'),
 'custody',custody,'positions',positions,'feeRecipients',recipients,'effects',effects,'feePostings',postings,'outcomes',outcomes,'outbox',outbox)::text,'UTF8');
 IF jsonb_array_length(effects)>4096 OR jsonb_array_length(outcomes)>2048 OR jsonb_array_length(outbox)>2048 OR octet_length(raw)>2097152 THEN RAISE EXCEPTION 'fee-aware source byte boundary' USING ERRCODE='P8701';END IF;RETURN raw;
END $image$;

-- No grants or role creation. All V6 tables/function entrypoints private.
REVOKE ALL ON TABLE
 bitdx_v2_authority.atomic_cross_v1_release,bitdx_v2_authority.atomic_cross_v1_plan,bitdx_v2_authority.atomic_cross_v1_orders,
 bitdx_v2_authority.atomic_cross_v1_lots,bitdx_v2_authority.atomic_cross_v1_funding_holds,bitdx_v2_authority.atomic_cross_v1_receipts,
 bitdx_v2_authority.atomic_cross_v1_witness,bitdx_v2_authority.atomic_cross_v1_checkpoint,bitdx_v2_authority.atomic_cross_v1_mark_evidence,
 bitdx_v2_authority.atomic_cross_v1_safety_grant,bitdx_v2_authority.atomic_cross_v1_safety_lease,bitdx_v2_authority.atomic_cross_v1_safety_transition,bitdx_v2_authority.atomic_cross_v1_safety_revocation FROM PUBLIC;
REVOKE ALL ON FUNCTION
 bitdx_v2_authority.atomic_cross_v1_admit_release_guard(),
 bitdx_v2_authority.atomic_cross_v1_tx_holds_gate(text,bigint),
 bitdx_v2_authority.atomic_cross_v1_lock_lane(text,bigint,text),
 bitdx_v2_authority.atomic_cross_v1_guard_stock_rows(),
 bitdx_v2_authority.atomic_cross_v1_order_guard(),
 bitdx_v2_authority.atomic_cross_v1_deny_unimplemented(),
 bitdx_v2_authority.atomic_cross_v1_old_lease_guard(),
 bitdx_v2_authority.atomic_cross_v1_order_rows(text,bigint,text),
 bitdx_v2_authority.atomic_cross_v1_lot_rows(text,bigint,text),
 bitdx_v2_authority.atomic_cross_v1_account_roster(text,bigint,text),
 bitdx_v2_authority.atomic_cross_v1_book_image(text,bigint,text,bigint),
 bitdx_v2_authority.atomic_cross_v1_source_image(text,bigint,text,bigint,bigint,bytea),
 bitdx_v2_authority.atomic_cross_v1_capture_heads(text,bigint),
 bitdx_v2_authority.atomic_cross_v1_checkpoint_exact(bitdx_v2_authority.atomic_cross_v1_checkpoint),
 bitdx_v2_authority.atomic_cross_v1_mark_exact(bitdx_v2_authority.atomic_cross_v1_mark_evidence),
 bitdx_v2_authority.atomic_cross_v1_check_pre(bitdx_v2_authority.atomic_cross_v1_plan,bitdx_v2_authority.atomic_cross_v1_release,jsonb,jsonb),
 bitdx_v2_authority.atomic_cross_v1_assert_risk(jsonb,jsonb,numeric),
 bitdx_v2_authority.execute_atomic_cross_v1_reserve_cancel(text,bigint,text,text,bigint,bytea,bytea,jsonb),
 bitdx_v2_authority.atomic_cross_v1_commit_check(),
 bitdx_v2_authority.read_atomic_cross_v1_pending(text,bigint,text,text,bigint,bytea),
 bitdx_v2_authority.ack_atomic_cross_v1_checkpoints(text,bigint,text,jsonb),
 bitdx_v2_authority.read_atomic_cross_v1_current(text,bigint,text,text,text,bigint,bytea),
 bitdx_v2_authority.atomic_cross_v1_identity_commit(),
 bitdx_v2_authority.admit_atomic_cross_v1_checkpoint(text,bigint,text,bytea,bytea,bytea),
 bitdx_v2_authority.read_atomic_cross_v1_original(text,bigint,text,text,bigint,bytea,text,bytea),
 bitdx_v2_authority.atomic_cross_v1_current_until(bitdx_v2_authority.atomic_cross_v1_release),
 bitdx_v2_authority.atomic_cross_v1_current_checkpoint_ref(bitdx_v2_authority.atomic_cross_v1_release),
 bitdx_v2_authority.atomic_cross_v1_current_checkpoint_key(bitdx_v2_authority.atomic_cross_v1_release),
 bitdx_v2_authority.activate_atomic_cross_v1_safety_grant(text,bytea,bytea,bytea),
 bitdx_v2_authority.atomic_cross_v1_safety_transition_commit(),
 bitdx_v2_authority.read_atomic_cross_v1_safety_pending(text,bigint,text,text,text,bigint,bytea),
 bitdx_v2_authority.atomic_cross_v1_safety_revoke_guard(),
 bitdx_v2_authority.atomic_cross_v1_old_historical_lease_guard()
 FROM PUBLIC;
COMMIT;
