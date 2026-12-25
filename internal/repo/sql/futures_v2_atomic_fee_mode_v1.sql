-- Full atomic fee protocol source successor, reviewed only as local code.
-- Both this and the prerequisite retain hard installation refusal until exact
-- complete Go/native/recovery integration and authorized isolated QA readiness.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
DO $review_stop$ BEGIN RAISE EXCEPTION 'fee-aware full source requires exact source integration review and native QA' USING ERRCODE='P8701'; END $review_stop$;
-- Exact already reviewed native predecessors, not arbitrary replacement.
DO $predecessors$
BEGIN
 IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.check_mode_identity_lineage_v3()')) IS DISTINCT FROM 'cb64e2a4dc0609c58ac16fb0162f21f098dd33568b44aa30a2f97d16da1b3935'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.check_atomic_v3_commit()')) IS DISTINCT FROM '80ea6dbacf86821d29fdf7f5381470a477881bd728a53af754f6c2600874dcb3'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.require_ordinary_hold_lease_v1(text,bigint,text,bigint,text,bytea)')) IS DISTINCT FROM '276a0579f0852d4daa63b192df050e8311830618d52dfc271a54e8aa2fd4cbce'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_apply_opening_leg(text,text,text,bytea)')) IS DISTINCT FROM '01f84925d4a128ce6257ed809166f60a112e95cdfef244127ceb5dfd17c44258'
 OR (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_credit(bitdx_v2_authority.atomic_fee_v1_leg_receipts,text,jsonb)')) IS DISTINCT FROM '3c5bff9c6f832eb19afc60c7f4bd55b075b998b4fb95ca0ac2e31d930c2ca17c'
 THEN RAISE EXCEPTION 'exact reviewed predecessor source unavailable' USING ERRCODE='P8701';END IF;
END $predecessors$;
LOCK TABLE bitdx_v2_authority.atomic_v3_scope,bitdx_v2_authority.atomic_v3_custody,bitdx_v2_authority.atomic_v3_policy,bitdx_v2_authority.atomic_v3_orders,bitdx_v2_authority.atomic_v3_lots,
 bitdx_v2_authority.atomic_v3_receipts,bitdx_v2_authority.atomic_v3_exit_receipts,bitdx_v2_authority.atomic_fee_v1_scope,bitdx_v2_authority.atomic_fee_v1_plan,bitdx_v2_authority.atomic_fee_v1_recipients IN ACCESS EXCLUSIVE MODE;
DO $fresh$ BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_custody)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_policy) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_plan) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_recipients)
 THEN RAISE EXCEPTION 'fee integration requires exclusive uninitialized dedicated stock scope' USING ERRCODE='P8701';END IF;
END $fresh$;
-- Independent signed fee checkpoint is not a zero-fee V3 checkpoint.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_checkpoint(
 checkpoint_ref text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),source_seq bigint NOT NULL CHECK(source_seq>0),book_seq bigint NOT NULL CHECK(book_seq>0),
 source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),book_digest bytea NOT NULL CHECK(octet_length(book_digest)=32),approved_until timestamptz NOT NULL,
 independent_signer_ref text NOT NULL CHECK(independent_signer_ref<>''),signed_manifest_bytes bytea NOT NULL CHECK(octet_length(signed_manifest_bytes) BETWEEN 1 AND 8192),
 signer_public_key_digest bytea NOT NULL CHECK(octet_length(signer_public_key_digest)=32),signature_bytes bytea NOT NULL CHECK(octet_length(signature_bytes)=64),
 signed_manifest_digest bytea NOT NULL CHECK(signed_manifest_digest=sha256(signed_manifest_bytes)),
 UNIQUE(release_ref,release_epoch,symbol,source_seq),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_fee_v1_scope
);
CREATE TRIGGER atomic_fee_v1_checkpoint_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_checkpoint FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Separate actual native witness facts, captured directly from locked
-- pre-state and native RETURNING post-state, not decoded receipt claims.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_native_facts(
 plan_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_plan,effect_id text NOT NULL,
 role text NOT NULL CHECK(role IN('','MAKER','TAKER')),kind text NOT NULL CHECK(kind IN('reserve','cancel','execute','REFERRAL','TREASURY')),
 original_digest bytea NOT NULL UNIQUE CHECK(octet_length(original_digest)=32),
 fact_bytes bytea NOT NULL CHECK(octet_length(fact_bytes) BETWEEN 1 AND 16384),fact_digest bytea NOT NULL CHECK(fact_digest=sha256(fact_bytes)),tx_id xid8 NOT NULL,
 CHECK((kind IN('reserve','cancel') AND role='') OR (kind IN('execute','REFERRAL','TREASURY') AND role IN('MAKER','TAKER'))),
 PRIMARY KEY(effect_id,role,kind)
);
CREATE TRIGGER atomic_fee_v1_native_facts_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_native_facts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Exact native row projections used for dedicated conservation proof, not
-- authority reconstructed from a returned original receipt.
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_policy_fact(o bitdx_v2_authority.atomic_v3_orders,c bitdx_v2_authority.atomic_v3_custody,terms bytea,rate bigint)
 RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fact$
 SELECT jsonb_build_object('orderId',o.order_id,'ownerId',o.owner_id,'custodyRef',c.custody_ref,'side',o.side,'policyRef',o.policy_ref,'policySha256',encode(o.policy_digest,'hex'),
 'termsSha256',encode(terms,'hex'),'limitPriceRaw',o.limit_raw,'ceilingRaw',o.max_price_raw,'leverage',o.leverage,'positionReserveRateRaw8',rate);
$fact$;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_state_fact(o bitdx_v2_authority.atomic_v3_orders,c bitdx_v2_authority.atomic_v3_custody)
 RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fact$
 SELECT jsonb_build_object('orderVersion',coalesce(o.version,0),'custodyVersion',c.revision,'custodySha256',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),
 'totalRaw',c.total_raw::text,'heldRaw',c.held_raw::text,'remainingRaw',coalesce(o.remaining_raw,0),'riskRaw',coalesce(o.risk_raw,0),
 'positionFeeRaw',coalesce(o.fee_raw,0),'openingRaw',coalesce(o.opening_fee_raw,0));
$fact$;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_recipient_fact(r bitdx_v2_authority.atomic_fee_v1_recipients)
 RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fact$
 SELECT jsonb_build_object('recipient',jsonb_build_object('recipientId',r.recipient_id,'custodyRef',r.custody_ref,'custodyVersion',r.revision,
 'custodySha256',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,r.credited_raw,r.revision),'hex'),
 'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex')),'creditedRaw',r.credited_raw::text);
$fact$;
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_order_terms(
 order_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_v3_orders,
 terms_digest bytea NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_terms
);
CREATE TRIGGER atomic_fee_v1_order_terms_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_order_terms FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_order_receipts(
 plan_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_plan,effect_id text PRIMARY KEY,kind text NOT NULL CHECK(kind IN('reserve','cancel')),
 terms_digest bytea NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_terms,original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),
 original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),tx_id xid8 NOT NULL
);
CREATE TRIGGER atomic_fee_v1_order_receipts_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_order_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_publication_grants(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 destination text NOT NULL CHECK(destination<>''),grant_epoch bigint NOT NULL CHECK(grant_epoch>0),
 grant_digest bytea NOT NULL CHECK(octet_length(grant_digest)=32),
 publisher_role text NOT NULL CHECK(publisher_role='bitdx_futures_v3_fee_publication_caller'),
 active boolean NOT NULL,expires_at timestamptz NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_fee_v1_scope
);
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_outbox(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_v1_outcomes,
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,dispatch_no bigint NOT NULL CHECK(dispatch_no>0),
 destination text NOT NULL,grant_epoch bigint NOT NULL CHECK(grant_epoch>0),
 outer_digest bytea NOT NULL CHECK(octet_length(outer_digest)=32),outcome_digest bytea NOT NULL CHECK(octet_length(outcome_digest)=32),
 event_bytes bytea NOT NULL CHECK(octet_length(event_bytes) BETWEEN 1 AND 8192),event_digest bytea NOT NULL CHECK(event_digest=sha256(event_bytes)),tx_id xid8 NOT NULL,
 UNIQUE(release_ref,release_epoch,symbol,dispatch_no)
);
CREATE TRIGGER atomic_fee_v1_outbox_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_outbox FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- The same dedicated physical stock custody is used, but a persistent fee
-- admission excludes zero-mode economic mutations for the entire release.
CREATE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_scope_mode() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE rel text;ep bigint;belongs boolean;
BEGIN
 IF TG_OP='DELETE' THEN rel:=OLD.release_ref;ep:=OLD.release_epoch;ELSE rel:=NEW.release_ref;ep:=NEW.release_epoch;END IF;
 belongs:=EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(rel,ep));
 IF TG_OP='UPDATE' THEN belongs:=belongs OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(OLD.release_ref,OLD.release_epoch)); END IF;
 IF belongs AND session_user<>'bitdx_futures_v3_fee_atomic_executor' THEN
  IF TG_TABLE_NAME='atomic_v3_scope' AND TG_OP='UPDATE' THEN
   IF (NEW.source_seq,NEW.book_seq,NEW.outbox_seq) IS DISTINCT FROM (OLD.source_seq,OLD.book_seq,OLD.outbox_seq) THEN RAISE EXCEPTION 'fee scope cannot fall back to zero-mode source mutation' USING ERRCODE='P8701';END IF;
  ELSIF NOT (TG_TABLE_NAME IN('atomic_v3_scope','atomic_v3_custody') AND TG_OP='INSERT') THEN
   RAISE EXCEPTION 'fee scope excludes old economic mutation' USING ERRCODE='P8701';
  END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_fee_v1_scope_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_scope_mode();
CREATE TRIGGER atomic_fee_v1_custody_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_scope_mode();
CREATE TRIGGER atomic_fee_v1_order_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_orders FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_scope_mode();
CREATE TRIGGER atomic_fee_v1_lot_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_lots FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_scope_mode();
CREATE TRIGGER atomic_fee_v1_persistent_mode BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Owner-controlled initial fee enrollment has to precede stock funding,
-- checkpoints, plan intake and economic history for the entire shared
-- release. A completed installation alone never makes a later conversion
-- from an already-used zero-fee release legal. Actual external quiescence
-- and approved provisioning are separately mandatory.
CREATE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_fresh_enrollment() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $enroll$
BEGIN
 IF current_user<>'bitdx_futures_v2_wallet_authority' OR current_setting('transaction_isolation')<>'serializable'
 OR NOT NEW.active OR NEW.approved_until<=clock_timestamp()
 THEN RAISE EXCEPTION 'initial independently admitted fee enrollment requires controlled owner scope' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(NEW.release_ref,NEW.release_epoch) ORDER BY x.symbol FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.symbol))
 THEN RAISE EXCEPTION 'initial fee enrollment requires exact dedicated release scope' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol IN
 (SELECT x.symbol FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(NEW.release_ref,NEW.release_epoch)) ORDER BY z.symbol FOR UPDATE;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol IN
 (SELECT x.symbol FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 -- The old writer denial is permanent by symbol, not by release.
 -- Without an independently proved historical drain, reject ANY old
 -- ordinary identity/admission in affected symbols even if inactive;
 -- preserve those records and never strand earlier unresolved obligations.
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 z WHERE z.symbol IN
 (SELECT x.symbol FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(NEW.release_ref,NEW.release_epoch)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 z WHERE z.symbol IN
 (SELECT x.symbol FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(NEW.release_ref,NEW.release_epoch)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 z WHERE z.state='OPEN' AND z.symbol IN
 (SELECT x.symbol FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(NEW.release_ref,NEW.release_epoch)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_position_holds_v1 z WHERE z.position_locked_raw>0 AND z.symbol IN
 (SELECT x.symbol FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(NEW.release_ref,NEW.release_epoch)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_policy z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_clearing z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_checkpoint z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_receipts r JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 z USING(plan_ref) WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_outcomes r JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 z USING(plan_ref) WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_witness r JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 z USING(plan_ref) WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_intake z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_plan z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_checkpoint z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_recipients z WHERE (z.release_ref,z.release_epoch)=(NEW.release_ref,NEW.release_epoch))
 THEN RAISE EXCEPTION 'fee enrollment cannot reinterpret current, funded or historical ordinary custody' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $enroll$;
CREATE TRIGGER atomic_fee_v1_fresh_enrollment BEFORE INSERT ON bitdx_v2_authority.atomic_fee_v1_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_fresh_enrollment();
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_fresh_enrollment() FROM PUBLIC;


CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_book_image(rel text,ep bigint,book text,seq bigint)
RETURNS bytea LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE rows jsonb; raw bytea;
BEGIN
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
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_source_image(s bitdx_v2_authority.atomic_v3_scope,book_digest bytea)
 RETURNS bytea LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE raw bytea; custody jsonb; positions jsonb; recipients jsonb; effects jsonb; postings jsonb; outcomes jsonb; outbox jsonb;
BEGIN
 IF ((SELECT count(*) FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch))+
 (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_clearing c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch)))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol))>1024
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
 FROM bitdx_v2_authority.atomic_v3_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('symbol',r.symbol,'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),
 'creditedRaw',r.credited_raw::text,'version',r.revision,'custodySha256',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,r.credited_raw,r.revision),'hex')) ORDER BY r.symbol,r.recipient_id),'[]'::jsonb) INTO recipients
 FROM bitdx_v2_authority.atomic_fee_v1_recipients r WHERE (r.release_ref,r.release_epoch)=(s.release_ref,s.release_epoch);
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',q.effect_id,'kind',q.kind,'role',q.role,'outerPlanSha256',encode(q.outer_digest,'hex'),'receiptSha256',encode(q.digest,'hex')) ORDER BY q.effect_id,q.role,q.kind),'[]'::jsonb) INTO effects
 FROM (SELECT r.effect_id,r.kind,''::text role,p.outer_digest,r.original_digest digest FROM bitdx_v2_authority.atomic_fee_v1_order_receipts r JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT l.effect_id,'execute'::text,l.role,p.outer_digest,l.original_digest FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts l JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)) q;
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',z.effect_id,'role',z.role,'kind',z.kind,'recipientId',z.recipient_id,'custodyRef',z.custody_ref,
 'creditRaw',z.amount_raw,'versionAfter',z.revision_after,'outerPlanSha256',encode(p.outer_digest,'hex'),'postingSha256',encode(z.original_digest,'hex')) ORDER BY z.effect_id,z.role,z.kind),'[]'::jsonb) INTO postings
 FROM bitdx_v2_authority.atomic_fee_v1_postings z JOIN bitdx_v2_authority.atomic_fee_v1_leg_receipts l USING(effect_id,role)
 JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (z.release_ref,z.release_epoch,z.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('outerPlanSha256',encode(o.outer_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex')) ORDER BY o.plan_ref),'[]'::jsonb) INTO outcomes
 FROM bitdx_v2_authority.atomic_fee_v1_outcomes o JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('outerPlanSha256',encode(o.outer_digest,'hex'),'eventSha256',encode(o.event_digest,'hex')) ORDER BY o.dispatch_no),'[]'::jsonb) INTO outbox
 FROM bitdx_v2_authority.atomic_fee_v1_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',s.release_ref,'releaseEpoch',s.release_epoch,'symbol',s.symbol,
 'writerId',s.writer_id,'writerGeneration',s.generation,'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'bookSha256',encode(book_digest,'hex'),
 'custody',custody,'positions',positions,'feeRecipients',recipients,'effects',effects,'feePostings',postings,'outcomes',outcomes,'outbox',outbox)::text,'UTF8');
 IF octet_length(raw)>2097152 THEN RAISE EXCEPTION 'fee-aware source byte boundary' USING ERRCODE='P8701';END IF;RETURN raw;
END $image$;

-- Fee-lot lineage cannot manufacture a zero-fee receipt merely to satisfy
-- the original stock FK. Original stock effect_id FK remains in force.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_effects(
 effect_id text PRIMARY KEY,plan_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_plan,
 maker_digest bytea NOT NULL CHECK(octet_length(maker_digest)=32),taker_digest bytea NOT NULL CHECK(octet_length(taker_digest)=32),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 65536),
 original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),tx_id xid8 NOT NULL
);
CREATE TRIGGER atomic_fee_v1_effects_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_effects
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.claim_atomic_fee_v1_effect_identity() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $claim$
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR NEW.tx_id<>pg_current_xact_id()
 THEN RAISE EXCEPTION 'fixed fee effect identity required' USING ERRCODE='P8701';END IF;
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(NEW.effect_id,'OPEN',NEW.tx_id);RETURN NEW;
END $claim$;
CREATE TRIGGER atomic_fee_v1_effect_global BEFORE INSERT ON bitdx_v2_authority.atomic_fee_v1_effects FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.claim_atomic_fee_v1_effect_identity();
CREATE TRIGGER atomic_fee_v1_order_effect_global BEFORE INSERT ON bitdx_v2_authority.atomic_fee_v1_order_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.claim_atomic_fee_v1_effect_identity();
ALTER TABLE bitdx_v2_authority.atomic_v3_lots ALTER COLUMN effect_id DROP NOT NULL,
 ADD COLUMN fee_v1_effect_id text REFERENCES bitdx_v2_authority.atomic_fee_v1_effects(effect_id) DEFERRABLE INITIALLY DEFERRED,
 ADD CONSTRAINT atomic_v3_lot_exact_execution_family CHECK((effect_id IS NULL)<>(fee_v1_effect_id IS NULL)),
 ADD CONSTRAINT atomic_v3_fee_lot_unique_side UNIQUE(fee_v1_effect_id,side);
-- Keep original fee-specific stored terms on resting orders; fee-aware
-- current proof must equal this admitted immutable original terms row.
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_order_only(plan_arg text,kind_arg text) RETURNS bytea
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $order$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE; ip bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 t bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE; pol bitdx_v2_authority.atomic_v3_policy%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; after_c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;
 before_order bitdx_v2_authority.atomic_v3_orders%ROWTYPE;after_order bitdx_v2_authority.atomic_v3_orders%ROWTYPE; a bitdx_v2_authority.atomic_v3_effect_approvals%ROWTYPE;
 outer_doc jsonb; i jsonb; d jsonb; termdoc jsonb; qty bigint;cap bigint;lev bigint;opening bigint;created_ns bigint;h record;hold_sum numeric;original bytea;fact bytea;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR kind_arg NOT IN('reserve','cancel') THEN RAISE EXCEPTION 'fixed fee order helper required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=plan_arg AND approved_until>clock_timestamp();
 SELECT * INTO STRICT ip FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_ref=p.plan_ref AND plan_digest=p.inner_digest;
 outer_doc:=convert_from(p.outer_bytes,'UTF8')::jsonb;d:=convert_from(ip.plan_bytes,'UTF8')::jsonb;i:=d->'intent';
 SELECT * INTO STRICT t FROM bitdx_v2_authority.atomic_fee_v1_terms z WHERE encode(z.terms_digest,'hex')=outer_doc->>'takerTermsSha256'
 AND z.terms_bytes=decode(outer_doc->>'takerTerms','base64') AND z.signer_key_digest=p.outer_policy_key_digest AND z.approved_until>clock_timestamp() FOR SHARE;
 termdoc:=convert_from(t.terms_bytes,'UTF8')::jsonb;
 IF (t.release_ref,t.release_epoch,t.symbol,t.owner_id,t.policy_ref,encode(t.policy_digest,'hex'))
 IS DISTINCT FROM (p.release_ref,p.release_epoch,p.symbol,p.owner_id,i->>'policyRef',i->>'policySha256')
 OR coalesce((termdoc->>'expiresUnix')::numeric,0)<=extract(epoch FROM clock_timestamp()) THEN RAISE EXCEPTION 'exact taker fee terms unavailable' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT pol FROM bitdx_v2_authority.atomic_v3_policy z WHERE
 (z.release_ref,z.release_epoch,z.symbol,z.policy_ref,z.policy_digest)=(t.release_ref,t.release_epoch,t.symbol,t.policy_ref,t.policy_digest)
 AND z.active AND z.approved_until>clock_timestamp() FOR SHARE;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(p.release_ref,p.release_epoch,p.owner_id) FOR UPDATE;
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);
 IF c.revision=9223372036854775807 THEN RAISE EXCEPTION 'fee order custody revision exhausted' USING ERRCODE='P8701';END IF;
 cap:=(i->>'maxPriceRaw')::bigint;lev:=(i->>'leverage')::bigint;
 IF kind_arg='reserve' THEN
  qty:=(i->>'qtyRaw')::bigint;
  IF (c.custody_ref,c.revision::text,encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'))
   IS DISTINCT FROM (i->>'custodyRef',i->>'custodyVersion',i->>'custodySha256')
  THEN RAISE EXCEPTION 'fee reservation exact current custody required' USING ERRCODE='P8701';END IF;
  a:=bitdx_v2_authority.atomic_v3_check_effect(ip,d->'reserve','reserve','','',0,0,'','','',qty,cap);
  SELECT * INTO STRICT h FROM bitdx_v2_authority.atomic_v3_hold(qty,cap,lev,pol.reserve_rate,false);
  opening:=bitdx_v2_authority.atomic_fee_v1_reserve(termdoc,qty,cap);
  IF opening::text IS DISTINCT FROM outer_doc->>'openingFeeReserveRaw' THEN RAISE EXCEPTION 'native opening fee reserve differs from approved plan' USING ERRCODE='P8701';END IF;
  hold_sum:=h.risk::numeric+h.fee+opening;
  IF c.held_raw+hold_sum>c.total_raw THEN RAISE EXCEPTION 'unfunded exact fee order reservation' USING ERRCODE='P8702';END IF;
  SELECT greatest(floor(extract(epoch FROM clock_timestamp())*1000000000),coalesce(max(o.created_ns)::numeric+1,1))::bigint INTO created_ns
   FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.symbol)=(p.release_ref,p.release_epoch,p.symbol);
  INSERT INTO bitdx_v2_authority.atomic_v3_orders
   VALUES(p.order_id,p.plan_ref,p.release_ref,p.release_epoch,p.symbol,p.owner_id,ip.client_order_id,i->>'side',pol.policy_ref,pol.policy_digest,
   i->>'timeInForce',(i->>'limitPriceRaw')::bigint,cap,lev,qty,0,qty,0,h.risk,h.fee,created_ns,1,'OPEN',opening) RETURNING * INTO after_order;
  INSERT INTO bitdx_v2_authority.atomic_fee_v1_order_terms VALUES(p.order_id,t.terms_digest);
  UPDATE bitdx_v2_authority.atomic_v3_custody SET held_raw=held_raw+hold_sum,revision=revision+1
   WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO after_c;
 ELSE
  SELECT * INTO STRICT before_order FROM bitdx_v2_authority.atomic_v3_orders z WHERE z.order_id=p.order_id AND z.state='OPEN'
   AND z.plan_ref=p.plan_ref AND z.time_in_force='IOC' FOR UPDATE;
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_terms z WHERE z.order_id=p.order_id AND z.terms_digest=t.terms_digest)
   OR before_order.version=9223372036854775807 THEN RAISE EXCEPTION 'fee terminal remainder lost original owned terms' USING ERRCODE='P8701';END IF;
  qty:=before_order.remaining_raw;
  a:=bitdx_v2_authority.atomic_v3_check_effect(ip,d->'remainder','cancel','','',0,0,'','','',qty,0);
  hold_sum:=before_order.risk_raw::numeric+before_order.fee_raw+before_order.opening_fee_raw;
  UPDATE bitdx_v2_authority.atomic_v3_orders SET state='CANCELED',remaining_raw=0,canceled_raw=qty,risk_raw=0,fee_raw=0,opening_fee_raw=0,version=version+1
   WHERE order_id=p.order_id RETURNING * INTO after_order;
  UPDATE bitdx_v2_authority.atomic_v3_custody SET held_raw=held_raw-hold_sum,revision=revision+1
   WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO after_c;
 END IF;
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(after_c);
 IF after_c.total_raw<>c.total_raw THEN RAISE EXCEPTION 'reserve or remainder cannot create fee revenue' USING ERRCODE='P8701';END IF;
 original:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),
 'effectId',a.effect_id,'kind',kind_arg,'termsSha256',encode(t.terms_digest,'hex'),'orderId',p.order_id,'ownerId',p.owner_id,'custodyRef',c.custody_ref,
 'qtyRaw',qty,'priceRaw',a.price_raw,'orderVersionBefore',coalesce(before_order.version,0),'orderVersionAfter',after_order.version,
 'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,
 'custodySha256Before',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),'custodySha256After',encode(bitdx_v2_authority.atomic_v3_custody_digest(after_c),'hex'),
 'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,
 'remainingBeforeRaw',coalesce(before_order.remaining_raw,0),'remainingAfterRaw',after_order.remaining_raw,'ceilingRaw',cap,'leverage',lev,'positionReserveRateRaw8',pol.reserve_rate,
 'riskBeforeRaw',coalesce(before_order.risk_raw,0),'riskAfterRaw',after_order.risk_raw,'positionFeeBeforeRaw',coalesce(before_order.fee_raw,0),'positionFeeAfterRaw',after_order.fee_raw,
 'openingBeforeRaw',coalesce(before_order.opening_fee_raw,0),'openingAfterRaw',after_order.opening_fee_raw,'feeRaw',0,'referralRaw',0,'treasuryRaw',0)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_order_receipts VALUES(p.plan_ref,a.effect_id,kind_arg,t.terms_digest,original,sha256(original),pg_current_xact_id());
 fact:=convert_to(jsonb_build_object('originalSha256',encode(sha256(original),'hex'),'kind',kind_arg,
 'policy',bitdx_v2_authority.atomic_fee_v1_policy_fact(after_order,after_c,t.terms_digest,pol.reserve_rate),
 'before',bitdx_v2_authority.atomic_fee_v1_state_fact(before_order,c),'after',bitdx_v2_authority.atomic_fee_v1_state_fact(after_order,after_c))::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_native_facts VALUES(p.plan_ref,a.effect_id,'',kind_arg,sha256(original),fact,sha256(fact),pg_current_xact_id());
 RETURN original;
END $order$;

ALTER TABLE bitdx_v2_authority.atomic_fee_v1_witness
 ADD COLUMN pre_source_seq bigint NOT NULL CHECK(pre_source_seq>0),ADD COLUMN pre_book_seq bigint NOT NULL CHECK(pre_book_seq>0),
 ADD COLUMN post_source_seq bigint NOT NULL CHECK(post_source_seq>pre_source_seq),ADD COLUMN post_book_seq bigint NOT NULL CHECK(post_book_seq>=pre_book_seq),
 ADD COLUMN conservation_bytes bytea NOT NULL CHECK(octet_length(conservation_bytes) BETWEEN 1 AND 2097152),
 ADD COLUMN conservation_digest bytea NOT NULL CHECK(conservation_digest=sha256(conservation_bytes));
-- Exact fixed native readers, not broker acknowledgements or signed proofs.
CREATE FUNCTION bitdx_v2_authority.read_atomic_fee_v1_publication(rel text,ep bigint,book text,grant_gen bigint,grant_hash bytea,dispatch bigint)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $publication$
DECLARE g bitdx_v2_authority.atomic_fee_v1_publication_grants%ROWTYPE;o bitdx_v2_authority.atomic_fee_v1_outbox%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_publication_caller' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on' OR octet_length(grant_hash) IS DISTINCT FROM 32 OR dispatch<1
 THEN RAISE EXCEPTION 'explicit fee publication role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_fee_v1_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol,z.grant_epoch,z.grant_digest)=(rel,ep,book,grant_gen,grant_hash) AND z.active AND z.expires_at>clock_timestamp();
 SELECT * INTO o FROM bitdx_v2_authority.atomic_fee_v1_outbox z WHERE (z.release_ref,z.release_epoch,z.symbol,z.dispatch_no,z.destination,z.grant_epoch)=(rel,ep,book,dispatch,g.destination,grant_gen);
 IF NOT FOUND THEN RETURN NULL;END IF;
 RETURN jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'dispatchNo',o.dispatch_no,'destination',o.destination,
 'outerPlanSha256',encode(o.outer_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex'),'eventSha256',encode(o.event_digest,'hex'),'eventBytes',replace(encode(o.event_bytes,'base64'),chr(10),''));
END $publication$;
CREATE FUNCTION bitdx_v2_authority.read_atomic_fee_v1_outcome(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,plan_hash bytea)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;o bitdx_v2_authority.atomic_fee_v1_outcomes%ROWTYPE;w bitdx_v2_authority.atomic_fee_v1_witness%ROWTYPE;b bytea;src bytea;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_recovery_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR octet_length(lease_hash) IS DISTINCT FROM 32 OR octet_length(plan_hash) IS DISTINCT FROM 32 THEN RAISE EXCEPTION 'explicit fee recovery role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp();
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book) AND z.active AND z.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=book AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exclusive current fee recovery scope required' USING ERRCODE='P8701';END IF;
 SELECT z.* INTO STRICT o FROM bitdx_v2_authority.atomic_fee_v1_outcomes z JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol,z.outer_digest)=(rel,ep,book,plan_hash) AND z.outcome_digest=sha256(z.outcome_bytes);
 SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_fee_v1_witness z WHERE (z.plan_ref,z.outer_digest,z.outcome_digest,z.tx_id)=(o.plan_ref,o.outer_digest,o.outcome_digest,o.tx_id);
 b:=bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,book,s.book_seq); src:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(b));
 RETURN jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,
 'outerPlanSha256',encode(o.outer_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex'),'outcomeBytes',replace(encode(o.outcome_bytes,'base64'),chr(10),''),
 'preSourceSequence',w.pre_source_seq,'preBookSequence',w.pre_book_seq,'preSourceSha256',encode(w.pre_source_digest,'hex'),'preBookSha256',encode(w.pre_book_digest,'hex'),
 'postSourceSequence',w.post_source_seq,'postBookSequence',w.post_book_seq,'postSourceSha256',encode(w.post_source_digest,'hex'),'postBookSha256',encode(w.post_book_digest,'hex'),
 'postSourceBytes',replace(encode(w.post_source_bytes,'base64'),chr(10),''),'postBookBytes',replace(encode(w.post_book_bytes,'base64'),chr(10),''),
 'currentSourceSequence',s.source_seq,'currentBookSequence',s.book_seq,'currentSourceSha256',encode(sha256(src),'hex'),'currentBookSha256',encode(sha256(b),'hex'),
 'conservationBytes',replace(encode(w.conservation_bytes,'base64'),chr(10),''),'conservationSha256',encode(w.conservation_digest,'hex'));
END $read$;


-- Preserve common deterministic identity and old V2/zero fee lineage.
-- Exact installed constraint names must be verified by native catalog
-- review before removing the hard stop; no broad dropping of constraints.
ALTER TABLE bitdx_v2_authority.ordinary_mode_identity_fence_v3 ADD COLUMN fee_plan_ref text UNIQUE REFERENCES bitdx_v2_authority.atomic_fee_v1_plan(plan_ref);
DO $identity_constraints$
DECLARE names text[];
BEGIN
 SELECT array_agg(c.conname::text) INTO names FROM pg_catalog.pg_constraint c
 WHERE c.conrelid='bitdx_v2_authority.ordinary_mode_identity_fence_v3'::regclass AND c.contype='c'
 AND pg_catalog.pg_get_constraintdef(c.oid)='CHECK ((protocol_version = ANY (ARRAY[2, 3])))';
 IF cardinality(names) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'exact original protocol check unavailable' USING ERRCODE='P8701';END IF;
 EXECUTE format('ALTER TABLE bitdx_v2_authority.ordinary_mode_identity_fence_v3 DROP CONSTRAINT %I',names[1]);
 SELECT array_agg(c.conname::text) INTO names FROM pg_catalog.pg_constraint c
 WHERE c.conrelid='bitdx_v2_authority.ordinary_mode_identity_fence_v3'::regclass AND c.contype='c'
 AND pg_catalog.pg_get_constraintdef(c.oid)='CHECK ((((protocol_version = 2) AND (v2_admission_order_id IS NOT NULL) AND (v2_admission_order_id = order_id) AND (v3_plan_ref IS NULL)) OR ((protocol_version = 3) AND (v2_admission_order_id IS NULL) AND (v3_plan_ref IS NOT NULL))))';
 IF cardinality(names) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'exact original identity family check unavailable' USING ERRCODE='P8701';END IF;
 EXECUTE format('ALTER TABLE bitdx_v2_authority.ordinary_mode_identity_fence_v3 DROP CONSTRAINT %I',names[1]);
END $identity_constraints$;
ALTER TABLE bitdx_v2_authority.ordinary_mode_identity_fence_v3
 ADD CONSTRAINT ordinary_mode_identity_fee_protocol_v5 CHECK(protocol_version IN(2,3,5)),
 ADD CONSTRAINT ordinary_mode_identity_fee_family_v5 CHECK(
 (protocol_version=2 AND v2_admission_order_id IS NOT NULL AND v2_admission_order_id=order_id AND v3_plan_ref IS NULL AND fee_plan_ref IS NULL)
 OR (protocol_version=3 AND v2_admission_order_id IS NULL AND v3_plan_ref IS NOT NULL AND fee_plan_ref IS NULL)
 OR (protocol_version=5 AND v2_admission_order_id IS NULL AND v3_plan_ref IS NULL AND fee_plan_ref IS NOT NULL));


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

-- Fee recipient custody is nonfunded and cannot reuse a trader/clearing
-- source ref. Reciprocal guard under serializable independently controlled
-- enrollment. Full actual provisioning remains exclusive and separately
-- reviewed (source locks do not establish quiescence).
CREATE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_funding_ref() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $funding$
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' THEN RAISE EXCEPTION 'dedicated enrollment must be controlled serializable' USING ERRCODE='P8701';END IF;
 IF TG_TABLE_NAME='dedicated_funding_claim_v1' THEN
  LOCK TABLE bitdx_v2_authority.atomic_fee_v1_recipients IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_recipients r WHERE r.custody_ref=NEW.custody_ref)
  THEN RAISE EXCEPTION 'funding custody ref collides with nonspendable recipient' USING ERRCODE='P8701';END IF;
 ELSE
  LOCK TABLE bitdx_v2_authority.dedicated_funding_claim_v1 IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS(SELECT FROM bitdx_v2_authority.dedicated_funding_claim_v1 r WHERE r.custody_ref=NEW.custody_ref)
  THEN RAISE EXCEPTION 'nonspendable recipient custody ref collides with funding claim' USING ERRCODE='P8701';END IF;
 END IF;
 RETURN NEW;
END $funding$;
CREATE TRIGGER atomic_fee_v1_funding_ref_guard BEFORE INSERT ON bitdx_v2_authority.dedicated_funding_claim_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_funding_ref();
CREATE TRIGGER atomic_fee_v1_recipient_ref_guard BEFORE INSERT ON bitdx_v2_authority.atomic_fee_v1_recipients FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_funding_ref();

CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_credit(rec bitdx_v2_authority.atomic_fee_v1_leg_receipts,kind_arg text,terms jsonb)
 RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $credit$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE; r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;
 expected jsonb;amt bigint;pre_amount numeric;pre_revision bigint;after_amount numeric;after_revision bigint;original bytea;fact bytea;actual bitdx_v2_authority.atomic_fee_v1_leg_receipts%ROWTYPE;after_r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR rec.tx_id<>pg_current_xact_id()
 OR kind_arg NOT IN('REFERRAL','TREASURY') THEN RAISE EXCEPTION 'fixed native fee credit required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO STRICT actual FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts z
 WHERE (z.effect_id,z.role,z.original_digest,z.tx_id)=(rec.effect_id,rec.role,rec.original_digest,rec.tx_id);
 IF actual IS DISTINCT FROM rec THEN RAISE EXCEPTION 'fee credit argument is not original immutable leg row' USING ERRCODE='P8701'; END IF;
 rec:=actual;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=rec.plan_ref;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_terms z WHERE z.terms_digest=rec.terms_digest AND convert_from(z.terms_bytes,'UTF8')::jsonb=terms
 AND z.approved_until>clock_timestamp()) THEN RAISE EXCEPTION 'actual admitted recipient terms changed' USING ERRCODE='P8701'; END IF;
 expected:=CASE WHEN kind_arg='REFERRAL' THEN terms->'referral' ELSE terms->'treasury' END;
 amt:=CASE WHEN kind_arg='REFERRAL' THEN rec.referral_raw ELSE rec.treasury_raw END;
 IF kind_arg='REFERRAL' AND expected='null'::jsonb THEN
  IF amt<>0 THEN RAISE EXCEPTION 'missing independently admitted referral recipient' USING ERRCODE='P8701'; END IF;
  RETURN;
 END IF;
 SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_fee_v1_recipients a
 WHERE (a.release_ref,a.release_epoch,a.symbol,a.recipient_id,a.custody_ref,a.approval_ref,encode(a.approval_digest,'hex'))=
 (p.release_ref,p.release_epoch,p.symbol,expected->>'recipientId',expected->>'custodyRef',expected->>'approvalRef',expected->>'approvalSha256')
 AND a.active AND a.approved_until>clock_timestamp() FOR UPDATE;
 IF r.custody_ref='' OR amt<0 OR r.revision=9223372036854775807 THEN RAISE EXCEPTION 'invalid native fee recipient credit' USING ERRCODE='P8702'; END IF;
 SELECT z.credited_before,z.revision_before INTO pre_amount,pre_revision FROM bitdx_v2_authority.atomic_fee_v1_postings z
 WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id,z.tx_id)=(p.release_ref,p.release_epoch,p.symbol,r.recipient_id,rec.tx_id)
 ORDER BY z.revision_before,z.credited_before,z.effect_id,z.role,z.kind LIMIT 1;
 IF NOT FOUND THEN pre_amount:=r.credited_raw;pre_revision:=r.revision; END IF;
 IF pre_revision::text IS DISTINCT FROM expected->>'custodyVersion'
 OR encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,pre_amount,pre_revision),'hex') IS DISTINCT FROM expected->>'custodySha256'
 THEN RAISE EXCEPTION 'fee recipient independent prehead changed' USING ERRCODE='P8701'; END IF;
 after_amount:=r.credited_raw+amt;after_revision:=r.revision+CASE WHEN amt>0 THEN 1 ELSE 0 END;
 IF amt>0 THEN UPDATE bitdx_v2_authority.atomic_fee_v1_recipients a SET credited_raw=after_amount,revision=after_revision
 WHERE (a.release_ref,a.release_epoch,a.symbol,a.recipient_id)=(r.release_ref,r.release_epoch,r.symbol,r.recipient_id) RETURNING * INTO after_r;
 ELSE after_r:=r; END IF;
 IF after_r.credited_raw<>after_amount OR after_r.revision<>after_revision THEN RAISE EXCEPTION 'actual native fee recipient post-state mismatch' USING ERRCODE='P8701';END IF;
 original:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'effectId',rec.effect_id,'role',rec.role,'kind',kind_arg,
 'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),
 'custodyVersionBefore',r.revision,'custodyVersionAfter',after_revision,'custodySha256Before',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,r.credited_raw,r.revision),'hex'),
 'custodySha256After',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(after_r,after_r.credited_raw,after_r.revision),'hex'),
 'creditedBeforeRaw',r.credited_raw::text,'creditedAfterRaw',after_amount::text,'creditRaw',amt)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_postings VALUES(rec.effect_id,rec.role,kind_arg,r.release_ref,r.release_epoch,r.symbol,r.recipient_id,r.custody_ref,r.approval_digest,
 r.credited_raw,after_r.credited_raw,amt,r.revision,after_r.revision,original,sha256(original),rec.tx_id);
 fact:=convert_to(jsonb_build_object('originalSha256',encode(sha256(original),'hex'),'recipientBefore',bitdx_v2_authority.atomic_fee_v1_recipient_fact(r),'recipientAfter',bitdx_v2_authority.atomic_fee_v1_recipient_fact(after_r))::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_native_facts VALUES(rec.plan_ref,rec.effect_id,rec.role,kind_arg,sha256(original),fact,sha256(fact),rec.tx_id);
END $credit$;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_apply_opening_leg(plan_arg text,effect_arg text,role_arg text,lease_hash bytea)
 RETURNS bitdx_v2_authority.atomic_fee_v1_leg_receipts LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE; ip bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 sc bitdx_v2_authority.atomic_v3_scope%ROWTYPE; fs bitdx_v2_authority.atomic_fee_v1_scope%ROWTYPE;
 l bitdx_v2_authority.atomic_fee_v1_legs%ROWTYPE; terms bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;
 o bitdx_v2_authority.atomic_v3_orders%ROWTYPE; c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; after_c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; pol bitdx_v2_authority.atomic_v3_policy%ROWTYPE;
 outer_json jsonb; inner_json jsonb; fill jsonb; fee_fill jsonb; t jsonb; alloc record; actual_approval bitdx_v2_authority.atomic_v3_effect_approvals%ROWTYPE;
 entry_hold record; left_hold record; left_q bigint;rr bigint:=0;ff bigint:=0;oo bigint:=0;new_held numeric;new_total numeric;
 original bytea; fact bytea;after_o bitdx_v2_authority.atomic_v3_orders%ROWTYPE;actual_lot bitdx_v2_authority.atomic_v3_lots%ROWTYPE;
 rec bitdx_v2_authority.atomic_fee_v1_leg_receipts%ROWTYPE; prior_count bigint;first_version bigint;first_digest text;last_version bigint;last_digest text;reserve_original jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR lease_hash IS NULL OR octet_length(lease_hash)<>32 OR role_arg NOT IN('MAKER','TAKER')
 THEN RAISE EXCEPTION 'fixed scoped fee executor required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=plan_arg AND lease_digest=lease_hash AND approved_until>clock_timestamp();
 SELECT * INTO STRICT ip FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_ref=p.plan_ref AND plan_digest=p.inner_digest
 AND (release_ref,release_epoch,symbol,order_id,account_id,writer_id,generation)=(p.release_ref,p.release_epoch,p.symbol,p.order_id,p.owner_id,p.writer_id,p.generation);
 SELECT * INTO STRICT sc FROM bitdx_v2_authority.atomic_v3_scope WHERE (release_ref,release_epoch,symbol,writer_id,generation,token_digest)=
 (p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,lease_hash) AND active AND least(approved_until,lease_expires_at)>clock_timestamp() FOR UPDATE;
 SELECT * INTO STRICT fs FROM bitdx_v2_authority.atomic_fee_v1_scope WHERE (release_ref,release_epoch,symbol)=(p.release_ref,p.release_epoch,p.symbol)
 AND active AND approved_until>clock_timestamp() FOR SHARE;
 SELECT * INTO STRICT l FROM bitdx_v2_authority.atomic_fee_v1_legs x WHERE (x.plan_ref,x.effect_id,x.role)=(p.plan_ref,effect_arg,role_arg);
 SELECT * INTO STRICT terms FROM bitdx_v2_authority.atomic_fee_v1_terms WHERE terms_digest=l.terms_digest AND signer_key_digest=p.outer_policy_key_digest AND approved_until>clock_timestamp() FOR SHARE;
 outer_json:=convert_from(p.outer_bytes,'UTF8')::jsonb;inner_json:=convert_from(ip.plan_bytes,'UTF8')::jsonb;t:=convert_from(terms.terms_bytes,'UTF8')::jsonb;
 IF (outer_json->>'version',outer_json->>'lane',outer_json->>'innerPlanSha256') IS DISTINCT FROM ('1','STOCK_FEE_V1',encode(p.inner_digest,'hex'))
 OR decode(outer_json->>'innerPlan','base64') IS DISTINCT FROM ip.plan_bytes OR ip.expires_unix<=extract(epoch FROM clock_timestamp()) THEN
  RAISE EXCEPTION 'fee outer and original inner plan identity mismatch' USING ERRCODE='P8701';
 END IF;
 SELECT x INTO STRICT fill FROM jsonb_array_elements(inner_json->'fills') x WHERE x->'effect'->>'effectId'=effect_arg;
 SELECT x INTO STRICT fee_fill FROM jsonb_array_elements(outer_json->'fills') x WHERE x->>'effectId'=effect_arg;
 IF (l.qty_raw::text,l.price_raw::text) IS DISTINCT FROM (fill->>'qtyRaw',fill->>'priceRaw') OR
 (role_arg='MAKER' AND (l.order_id,l.owner_id,encode(l.terms_digest,'hex')) IS DISTINCT FROM (fill->>'makerOrderId',fill->>'makerOwnerId',fee_fill->>'makerTermsSha256')) OR
 (role_arg='TAKER' AND (l.order_id,l.owner_id,encode(l.terms_digest,'hex')) IS DISTINCT FROM (p.order_id,p.owner_id,outer_json->>'takerTermsSha256'))
 OR decode(CASE WHEN role_arg='MAKER' THEN fee_fill->>'makerTerms' ELSE outer_json->>'takerTerms' END,'base64') IS DISTINCT FROM terms.terms_bytes THEN
  RAISE EXCEPTION 'fee leg not bound to approved exact ordered fill and terms' USING ERRCODE='P8701';
 END IF;
 SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_v3_orders x WHERE (x.order_id,x.owner_id,x.release_ref,x.release_epoch,x.symbol,x.version)=
 (l.order_id,l.owner_id,p.release_ref,p.release_epoch,p.symbol,l.expected_order_version) AND x.state='OPEN' FOR UPDATE;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id,x.revision)=(p.release_ref,p.release_epoch,o.owner_id,l.expected_custody_version) FOR UPDATE;
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_terms z WHERE z.order_id=o.order_id AND z.terms_digest=l.terms_digest)
 THEN RAISE EXCEPTION 'fee fill must consume original admitted order terms' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT pol FROM bitdx_v2_authority.atomic_v3_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref,x.policy_digest)=
 (o.release_ref,o.release_epoch,o.symbol,o.policy_ref,o.policy_digest) AND x.active AND x.approved_until>clock_timestamp() FOR SHARE;
 IF (terms.release_ref,terms.release_epoch,terms.symbol,terms.owner_id,terms.policy_ref,terms.policy_digest) IS DISTINCT FROM
 (o.release_ref,o.release_epoch,o.symbol,o.owner_id,o.policy_ref,o.policy_digest) OR
 (t->>'releaseRef',t->>'releaseEpoch',t->>'symbol',t->>'ownerId',t->>'policyRef',t->>'policySha256') IS DISTINCT FROM
 (o.release_ref,o.release_epoch::text,o.symbol,o.owner_id,o.policy_ref,encode(o.policy_digest,'hex'))
 OR coalesce((t->>'expiresUnix')::numeric,0)<=extract(epoch FROM clock_timestamp()) OR l.qty_raw>o.remaining_raw OR l.price_raw>o.max_price_raw
 OR o.version=9223372036854775807 OR c.revision=9223372036854775807
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_live_lots x WHERE (x.release_ref,x.release_epoch,x.symbol,x.owner_id)=(o.release_ref,o.release_epoch,o.symbol,o.owner_id) AND x.side<>o.side)
 THEN RAISE EXCEPTION 'fee leg actual custody or original economic scope changed' USING ERRCODE='P8701'; END IF;
 actual_approval:=bitdx_v2_authority.atomic_v3_check_effect(ip,fill->'effect','execute',fill->>'makerOrderId',fill->>'makerOwnerId',
 (fill->>'makerOrderVersion')::bigint,(fill->>'makerCustodyVersion')::bigint,fill->>'tradeId',fill->>'evidenceId',fill->>'evidenceSha256',l.qty_raw,l.price_raw);
 SELECT count(*),min(z.custody_version_before),max(z.custody_version_after) INTO prior_count,first_version,last_version FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts z
 WHERE (z.plan_ref,z.owner_id,z.role,z.tx_id)=(p.plan_ref,o.owner_id,role_arg,pg_current_xact_id());
 IF prior_count>0 THEN
  SELECT convert_from(z.original_bytes,'UTF8')::jsonb->>'custodySha256Before' INTO STRICT first_digest FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts z
   WHERE (z.plan_ref,z.owner_id,z.role,z.tx_id,z.custody_version_before)=(p.plan_ref,o.owner_id,role_arg,pg_current_xact_id(),first_version);
  SELECT convert_from(z.original_bytes,'UTF8')::jsonb->>'custodySha256After' INTO STRICT last_digest FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts z
   WHERE (z.plan_ref,z.owner_id,z.role,z.tx_id,z.custody_version_after)=(p.plan_ref,o.owner_id,role_arg,pg_current_xact_id(),last_version);
  IF last_version::numeric-first_version<>prior_count OR c.revision<>last_version OR encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex')<>last_digest
  THEN RAISE EXCEPTION 'same-Tx fee custody chain broken' USING ERRCODE='P8701'; END IF;
 ELSE first_version:=c.revision;first_digest:=encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'); END IF;
 IF role_arg='MAKER' THEN
  IF (o.version::text,first_version::text,first_digest,encode(o.policy_digest,'hex'),o.remaining_raw::text)
   IS DISTINCT FROM (fill->>'makerOrderVersion',fill->>'makerCustodyVersion',fill->>'makerCustodySha256',fill->>'makerPolicySha256',fill->>'makerAvailableQtyRaw')
   THEN RAISE EXCEPTION 'fee maker original prehead or same-Tx chain changed' USING ERRCODE='P8701'; END IF;
 ELSE
  SELECT convert_from(z.original_bytes,'UTF8')::jsonb INTO STRICT reserve_original FROM bitdx_v2_authority.atomic_fee_v1_order_receipts z
   WHERE z.plan_ref=p.plan_ref AND z.kind='reserve' AND z.tx_id=pg_current_xact_id();
  IF (reserve_original->>'custodyVersionBefore',reserve_original->>'custodySha256Before',first_version::text,first_digest)
   IS DISTINCT FROM (inner_json->'intent'->>'custodyVersion',inner_json->'intent'->>'custodySha256',reserve_original->>'custodyVersionAfter',reserve_original->>'custodySha256After')
  THEN RAISE EXCEPTION 'fee taker exact original reservation chain changed' USING ERRCODE='P8701'; END IF;
 END IF;
 SELECT * INTO STRICT alloc FROM bitdx_v2_authority.atomic_fee_v1_allocation(t,role_arg,l.qty_raw,l.price_raw);
 IF jsonb_build_object('notionalRaw',alloc.notional_raw,'effectiveRateRaw8',alloc.effective_rate,'feeRaw',alloc.fee_raw,'referralRaw',alloc.referral_raw,'treasuryRaw',alloc.treasury_raw)
 IS DISTINCT FROM CASE WHEN role_arg='MAKER' THEN fee_fill->'makerAllocation' ELSE fee_fill->'takerAllocation' END
 THEN RAISE EXCEPTION 'fee actual allocation differs from independent approved plan' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT entry_hold FROM bitdx_v2_authority.atomic_v3_hold(l.qty_raw,l.price_raw,o.leverage,pol.reserve_rate,true);
 left_q:=o.remaining_raw-l.qty_raw;
 IF left_q>0 THEN
  SELECT * INTO STRICT left_hold FROM bitdx_v2_authority.atomic_v3_hold(left_q,o.max_price_raw,o.leverage,pol.reserve_rate,false);
  rr:=left_hold.risk;ff:=left_hold.fee;oo:=bitdx_v2_authority.atomic_fee_v1_reserve(t,left_q,o.max_price_raw);
 END IF;
 IF entry_hold.risk::numeric+rr>o.risk_raw OR entry_hold.fee::numeric+ff>o.fee_raw OR alloc.fee_raw::numeric+oo>o.opening_fee_raw
 THEN RAISE EXCEPTION 'native fee opening component shortfall, including one atom' USING ERRCODE='P8702'; END IF;
 new_held:=c.held_raw-o.risk_raw-o.fee_raw-o.opening_fee_raw+entry_hold.risk+entry_hold.fee+rr+ff+oo;
 new_total:=c.total_raw-alloc.fee_raw;
 IF new_held<0 OR new_total<new_held THEN RAISE EXCEPTION 'fee would overdraw dedicated cash or other collateral' USING ERRCODE='P8702'; END IF;
 INSERT INTO bitdx_v2_authority.atomic_v3_lots(lot_id,origin_order_id,effect_id,release_ref,release_epoch,symbol,owner_id,side,qty_raw,entry_price_raw,entry_notional_raw,risk_raw,fee_raw,version,fee_v1_effect_id)
 VALUES(actual_approval.trade_id||':'||o.side,o.order_id,NULL,o.release_ref,o.release_epoch,o.symbol,o.owner_id,o.side,l.qty_raw,l.price_raw,entry_hold.notional,entry_hold.risk,entry_hold.fee,1,effect_arg) RETURNING * INTO actual_lot;
 UPDATE bitdx_v2_authority.atomic_v3_orders SET remaining_raw=left_q,filled_raw=filled_raw+l.qty_raw,risk_raw=rr,fee_raw=ff,opening_fee_raw=oo,version=version+1,
 state=CASE WHEN left_q=0 THEN 'FILLED' ELSE 'OPEN' END WHERE order_id=o.order_id RETURNING * INTO after_o;
 UPDATE bitdx_v2_authority.atomic_v3_custody SET total_raw=new_total,held_raw=new_held,revision=revision+1
 WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO after_c;
 -- Original native receipt exact bytes from actual locked inputs and updates.
 original:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),
 'effectId',effect_arg,'role',role_arg,'termsSha256',encode(l.terms_digest,'hex'),'orderId',o.order_id,'ownerId',o.owner_id,'custodyRef',c.custody_ref,
 'qtyRaw',l.qty_raw,'priceRaw',l.price_raw,'orderVersionBefore',o.version,'orderVersionAfter',o.version+1,'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,
 'custodySha256Before',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),'custodySha256After',encode(bitdx_v2_authority.atomic_v3_custody_digest(after_c),'hex'),
 'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,
 'remainingBeforeRaw',o.remaining_raw,'remainingAfterRaw',left_q,'ceilingRaw',o.max_price_raw,'leverage',o.leverage,'positionReserveRateRaw8',pol.reserve_rate,
 'riskBeforeRaw',o.risk_raw,'riskAfterRaw',rr,'positionFeeBeforeRaw',o.fee_raw,'positionFeeAfterRaw',ff,'openingBeforeRaw',o.opening_fee_raw,'openingAfterRaw',oo,
 'lotId',actual_approval.trade_id||':'||o.side,'lotVersionAfter',1,'lotEntryNotionalRaw',entry_hold.notional,'lotRiskRaw',entry_hold.risk,'lotFeeRaw',entry_hold.fee,
 'notionalRaw',alloc.notional_raw,'effectiveRateRaw8',alloc.effective_rate,
 'feeRaw',alloc.fee_raw,'referralRaw',alloc.referral_raw,'treasuryRaw',alloc.treasury_raw)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_leg_receipts VALUES(p.plan_ref,effect_arg,role_arg,l.terms_digest,o.order_id,o.owner_id,l.qty_raw,l.price_raw,
 o.version,o.version+1,c.revision,c.revision+1,c.total_raw,new_total,c.held_raw,new_held,o.opening_fee_raw,oo,
 alloc.notional_raw,alloc.effective_rate,alloc.fee_raw,alloc.referral_raw,alloc.treasury_raw,original,sha256(original),pg_current_xact_id()) RETURNING * INTO rec;
 fact:=convert_to(jsonb_build_object('originalSha256',encode(rec.original_digest,'hex'),
 'policy',bitdx_v2_authority.atomic_fee_v1_policy_fact(o,c,l.terms_digest,pol.reserve_rate),'before',bitdx_v2_authority.atomic_fee_v1_state_fact(o,c),
 'after',bitdx_v2_authority.atomic_fee_v1_state_fact(after_o,after_c),'lotId',actual_lot.lot_id,'lotVersionAfter',actual_lot.version,'lotEntryNotionalRaw',actual_lot.entry_notional_raw,
 'lotRiskRaw',actual_lot.risk_raw,'lotFeeRaw',actual_lot.fee_raw)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_native_facts VALUES(p.plan_ref,effect_arg,role_arg,'execute',rec.original_digest,fact,sha256(fact),rec.tx_id);
 PERFORM bitdx_v2_authority.atomic_fee_v1_credit(rec,'REFERRAL',t);
 PERFORM bitdx_v2_authority.atomic_fee_v1_credit(rec,'TREASURY',t);
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(o.release_ref,o.release_epoch,o.owner_id);
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);
 RETURN rec;
END $leg$;


CREATE TABLE bitdx_v2_authority.atomic_fee_v1_recipient_witness(
 plan_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_plan,recipient_id text NOT NULL,
 direction text NOT NULL CHECK(direction IN('HEAD','TAIL')),fact_bytes bytea NOT NULL CHECK(octet_length(fact_bytes) BETWEEN 1 AND 8192),
 fact_digest bytea NOT NULL CHECK(fact_digest=sha256(fact_bytes)),tx_id xid8 NOT NULL,
 PRIMARY KEY(plan_ref,recipient_id,direction)
);
CREATE TRIGGER atomic_fee_v1_recipient_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_recipient_witness FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_capture_recipient_heads(plan_arg text) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $heads$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;outer_doc jsonb;expected jsonb;fact jsonb;raw bytea;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable' THEN RAISE EXCEPTION 'fixed native fee recipient head role required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=plan_arg AND approved_until>clock_timestamp();
 outer_doc:=convert_from(p.outer_bytes,'UTF8')::jsonb;
 FOR expected IN
 WITH terms AS (SELECT convert_from(decode(outer_doc->>'takerTerms','base64'),'UTF8')::jsonb v
 UNION ALL SELECT convert_from(decode(q->>'makerTerms','base64'),'UTF8')::jsonb FROM jsonb_array_elements(outer_doc->'fills') q),
 needed AS(SELECT v->'treasury' r FROM terms UNION SELECT v->'referral' FROM terms WHERE v->'referral'<>'null'::jsonb)
 SELECT need.r FROM needed need ORDER BY need.r->>'recipientId' LOOP
  SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_fee_v1_recipients z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id)=(p.release_ref,p.release_epoch,p.symbol,expected->>'recipientId')
  AND z.active AND z.approved_until>clock_timestamp() FOR UPDATE;
  fact:=bitdx_v2_authority.atomic_fee_v1_recipient_fact(r);
  IF fact->'recipient' IS DISTINCT FROM expected THEN RAISE EXCEPTION 'fee independently approved recipient original prehead changed' USING ERRCODE='P8701'; END IF;
  raw:=convert_to(fact::text,'UTF8');
  INSERT INTO bitdx_v2_authority.atomic_fee_v1_recipient_witness VALUES(p.plan_ref,r.recipient_id,'HEAD',raw,sha256(raw),pg_current_xact_id());
 END LOOP;
END $heads$;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_capture_recipient_tails(plan_arg text) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $tails$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;head bitdx_v2_authority.atomic_fee_v1_recipient_witness%ROWTYPE;r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;raw bytea;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable' THEN RAISE EXCEPTION 'fixed native fee recipient tail role required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=plan_arg AND approved_until>clock_timestamp();
 FOR head IN SELECT z.* FROM bitdx_v2_authority.atomic_fee_v1_recipient_witness z WHERE z.plan_ref=p.plan_ref AND z.direction='HEAD' AND z.tx_id=pg_current_xact_id() ORDER BY z.recipient_id LOOP
  SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_fee_v1_recipients z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id)=(p.release_ref,p.release_epoch,p.symbol,head.recipient_id)
  AND z.active AND z.approved_until>clock_timestamp() FOR UPDATE;
  raw:=convert_to(bitdx_v2_authority.atomic_fee_v1_recipient_fact(r)::text,'UTF8');
  INSERT INTO bitdx_v2_authority.atomic_fee_v1_recipient_witness VALUES(p.plan_ref,r.recipient_id,'TAIL',raw,sha256(raw),pg_current_xact_id());
 END LOOP;
END $tails$;

-- Build original conservation witness solely from the separately retained
-- locked-row native facts. Actual original receipt/posting bytes/digests
-- remain separate. Every order/fill/credit fact must have the exact actual
-- same transaction identity; no deriving pre-state from receipt claims.
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_conservation(plan_arg text,outcome_hash bytea,tx xid8) RETURNS bytea
 LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $conserve$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;d jsonb;order_facts jsonb;leg_facts jsonb;posting_facts jsonb;heads jsonb;tails jsonb;post_heads jsonb;post_tails jsonb;raw bytea;
BEGIN
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=plan_arg;
 SELECT convert_from(z.plan_bytes,'UTF8')::jsonb INTO STRICT d FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 z WHERE z.plan_ref=plan_arg AND z.plan_digest=p.inner_digest;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_outcomes z WHERE (z.plan_ref,z.outer_digest,z.outcome_digest,z.tx_id)=(p.plan_ref,p.outer_digest,outcome_hash,tx))
 THEN RAISE EXCEPTION 'fee conservation requires exact stored original outcome' USING ERRCODE='P8701';END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_native_facts f WHERE f.plan_ref=plan_arg AND f.tx_id<>tx)
 THEN RAISE EXCEPTION 'fee native fact belongs to different transaction' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(convert_from(f.fact_bytes,'UTF8')::jsonb ORDER BY CASE f.kind WHEN 'reserve' THEN 1 ELSE 2 END),'[]'::jsonb)
 INTO order_facts FROM bitdx_v2_authority.atomic_fee_v1_native_facts f JOIN bitdx_v2_authority.atomic_fee_v1_order_receipts r ON (r.effect_id,r.plan_ref,r.kind,r.original_digest,r.tx_id)=(f.effect_id,f.plan_ref,f.kind,f.original_digest,f.tx_id)
 WHERE f.plan_ref=plan_arg AND f.tx_id=tx AND f.role='' AND f.kind IN('reserve','cancel');
 SELECT coalesce(jsonb_agg(convert_from(f.fact_bytes,'UTF8')::jsonb ORDER BY x.n,CASE f.role WHEN 'MAKER' THEN 1 ELSE 2 END),'[]'::jsonb)
 INTO leg_facts FROM jsonb_array_elements(d->'fills') WITH ORDINALITY x(v,n)
 JOIN bitdx_v2_authority.atomic_fee_v1_native_facts f ON f.effect_id=x.v->'effect'->>'effectId'
 JOIN bitdx_v2_authority.atomic_fee_v1_leg_receipts r ON (r.effect_id,r.plan_ref,r.role,r.original_digest,r.tx_id)=(f.effect_id,f.plan_ref,f.role,f.original_digest,f.tx_id)
 WHERE f.plan_ref=plan_arg AND f.tx_id=tx AND f.kind='execute';
 WITH q AS(
  SELECT x.n,CASE f.role WHEN 'MAKER' THEN 1 ELSE 2 END role_order,CASE f.kind WHEN 'REFERRAL' THEN 1 ELSE 2 END kind_order,
   convert_from(f.fact_bytes,'UTF8')::jsonb AS doc
  FROM jsonb_array_elements(d->'fills') WITH ORDINALITY x(v,n)
  JOIN bitdx_v2_authority.atomic_fee_v1_native_facts f ON f.effect_id=x.v->'effect'->>'effectId'
  JOIN bitdx_v2_authority.atomic_fee_v1_postings z ON (z.effect_id,z.role,z.kind,z.original_digest,z.tx_id)=(f.effect_id,f.role,f.kind,f.original_digest,f.tx_id)
  WHERE f.plan_ref=plan_arg AND f.tx_id=tx AND f.kind IN('REFERRAL','TREASURY')
 ), firsts AS(SELECT DISTINCT ON(doc->'recipientBefore'->'recipient'->>'recipientId') doc->'recipientBefore' AS fact FROM q
 ORDER BY doc->'recipientBefore'->'recipient'->>'recipientId',n,role_order,kind_order),
 lasts AS(SELECT DISTINCT ON(doc->'recipientAfter'->'recipient'->>'recipientId') doc->'recipientAfter' AS fact FROM q
 ORDER BY doc->'recipientAfter'->'recipient'->>'recipientId',n DESC,role_order DESC,kind_order DESC)
 SELECT (SELECT coalesce(jsonb_agg(jsonb_build_object('originalSha256',doc->>'originalSha256') ORDER BY n,role_order,kind_order),'[]'::jsonb) FROM q),
 (SELECT coalesce(jsonb_agg(fact ORDER BY fact->'recipient'->>'recipientId'),'[]'::jsonb) FROM firsts),
 (SELECT coalesce(jsonb_agg(fact ORDER BY fact->'recipient'->>'recipientId'),'[]'::jsonb) FROM lasts)
 INTO posting_facts,post_heads,post_tails;
 SELECT coalesce(jsonb_agg(convert_from(z.fact_bytes,'UTF8')::jsonb ORDER BY z.recipient_id),'[]'::jsonb) INTO heads
 FROM bitdx_v2_authority.atomic_fee_v1_recipient_witness z WHERE z.plan_ref=plan_arg AND z.direction='HEAD' AND z.tx_id=tx;
 SELECT coalesce(jsonb_agg(convert_from(z.fact_bytes,'UTF8')::jsonb ORDER BY z.recipient_id),'[]'::jsonb) INTO tails
 FROM bitdx_v2_authority.atomic_fee_v1_recipient_witness z WHERE z.plan_ref=plan_arg AND z.direction='TAIL' AND z.tx_id=tx;
 IF jsonb_array_length(heads)<>jsonb_array_length(tails)
 OR EXISTS(SELECT FROM jsonb_array_elements(heads) h WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(tails) t WHERE t->'recipient'->>'recipientId'=h->'recipient'->>'recipientId'))
 OR EXISTS(SELECT FROM jsonb_array_elements(post_heads) h WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(heads) z WHERE z=h))
 OR EXISTS(SELECT FROM jsonb_array_elements(post_tails) h WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(tails) z WHERE z=h))
 OR EXISTS(SELECT FROM jsonb_array_elements(heads) h WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(post_heads) z WHERE z->'recipient'->>'recipientId'=h->'recipient'->>'recipientId')
 AND NOT EXISTS(SELECT FROM jsonb_array_elements(tails) z WHERE z=h))
 THEN RAISE EXCEPTION 'actual independent fee recipient head/tail evidence chain mismatch' USING ERRCODE='P8701'; END IF;
 IF jsonb_array_length(order_facts)<>(SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_order_receipts r WHERE r.plan_ref=plan_arg AND r.tx_id=tx)
 OR jsonb_array_length(leg_facts)<>(SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts r WHERE r.plan_ref=plan_arg AND r.tx_id=tx)
 OR jsonb_array_length(posting_facts)<>(SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_postings z JOIN bitdx_v2_authority.atomic_fee_v1_leg_receipts r USING(effect_id,role) WHERE r.plan_ref=plan_arg AND r.tx_id=tx AND z.tx_id=tx)
 OR jsonb_array_length(order_facts)+jsonb_array_length(leg_facts)+jsonb_array_length(posting_facts)<>(SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_native_facts f WHERE f.plan_ref=plan_arg AND f.tx_id=tx)
 THEN RAISE EXCEPTION 'bounded complete native conservation fact roster required' USING ERRCODE='P8701';END IF;
 raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'outcomeSha256',encode(outcome_hash,'hex'),
 'orderEffects',order_facts,'legs',leg_facts,'postings',posting_facts,'recipientHeads',heads,'recipientTails',tails)::text,'UTF8');
 IF octet_length(raw)>2097152 THEN RAISE EXCEPTION 'fee conservation proof exceeds exact native bound' USING ERRCODE='P8701';END IF;RETURN raw;
END $conserve$;

CREATE FUNCTION bitdx_v2_authority.execute_atomic_fee_owner_mode_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 owner_signer text,policy_signer text,owner_key bytea,policy_key bytea,owner_signature_hash bytea,policy_signature_hash bytea,
 maker_proofs_raw bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 raw_fee bytea,outer_owner_signature_hash bytea,outer_policy_signature_hash bytea,taker_terms_signature_hash bytea,fee_maker_proofs_raw bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE
 p bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE; auth bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE;
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; ss bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 chk bitdx_v2_authority.atomic_fee_v1_checkpoint%ROWTYPE; pol bitdx_v2_authority.atomic_v3_policy%ROWTYPE; mp bitdx_v2_authority.atomic_v3_policy%ROWTYPE;
 co bitdx_v2_authority.atomic_v3_custody%ROWTYPE; mc bitdx_v2_authority.atomic_v3_custody%ROWTYPE; m bitdx_v2_authority.atomic_v3_orders%ROWTYPE;
 a bitdx_v2_authority.atomic_v3_effect_approvals%ROWTYPE; f jsonb; d jsonb; i jsonb; mpf jsonb; maker_proofs jsonb; checkpoint_manifest jsonb;
 identity_row bitdx_v2_authority.ordinary_mode_identity_fence_v3%ROWTYPE;
 g bitdx_v2_authority.atomic_fee_v1_publication_grants%ROWTYPE;
 fp bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE; ft bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE; fl bitdx_v2_authority.atomic_fee_v1_legs%ROWTYPE; fc jsonb; fm jsonb; fee_doc jsonb; fee_maker_proofs jsonb;
 outer_hash bytea; reserve_raw bytea; remainder_raw bytea; effect_raw bytea; conservation_raw bytea; maker_fee bitdx_v2_authority.atomic_fee_v1_leg_receipts%ROWTYPE;taker_fee bitdx_v2_authority.atomic_fee_v1_leg_receipts%ROWTYPE;
 fee_results jsonb:='[]'::jsonb; receipt_postings jsonb; fee_scope bitdx_v2_authority.atomic_fee_v1_scope%ROWTYPE;

 plan_hash bytea; pre_book bytea; pre_source bytea; post_book bytea; post_source bytea; result_bytes bytea; result_hash bytea; event_raw bytea; evidence_hash bytea;
 before_books jsonb:='{}'::jsonb; hold_result record; taker_order bitdx_v2_authority.atomic_v3_orders%ROWTYPE;
 reserve_json text:='null'; fills_json text:='['; remainder_json text:='null'; outcome_kind text; refusal text;
 side_arg text; mode_arg text; tif text; qty bigint; left_q bigint; fill_qty bigint; index_arg int:=0; matching_qty bigint;
 lim bigint; cap bigint; bound bigint; lev bigint; best bigint:=0; post_only boolean; cross_flag boolean; actual_refusal text:='';
 filled bigint:=0;canceled bigint:=0;resting bigint:=0; created_ns bigint; decision_unix bigint; reserve_hold numeric;
 pre_s bigint; pre_b bigint; commit_ref text:='';
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR raw_plan IS NULL OR octet_length(raw_plan) NOT BETWEEN 1 AND 131072
 OR raw_fee IS NULL OR octet_length(raw_fee) NOT BETWEEN 1 AND 1048576
 OR fee_maker_proofs_raw IS NULL OR octet_length(fee_maker_proofs_raw) NOT BETWEEN 2 AND 65536
 OR octet_length(outer_owner_signature_hash) IS DISTINCT FROM 32 OR octet_length(outer_policy_signature_hash) IS DISTINCT FROM 32
 OR octet_length(taker_terms_signature_hash) IS DISTINCT FROM 32
 OR lease_hash IS NULL OR octet_length(lease_hash)<>32 OR maker_proofs_raw IS NULL OR octet_length(maker_proofs_raw) NOT BETWEEN 2 AND 65536
 THEN RAISE EXCEPTION 'dedicated atomic executor scope required' USING ERRCODE='P8703'; END IF;
 d:=convert_from(raw_plan,'UTF8')::jsonb; i:=d->'intent'; plan_hash:=sha256(raw_plan);
 maker_proofs:=convert_from(maker_proofs_raw,'UTF8')::jsonb;
 fee_doc:=convert_from(raw_fee,'UTF8')::jsonb;outer_hash:=sha256(raw_fee);fee_maker_proofs:=convert_from(fee_maker_proofs_raw,'UTF8')::jsonb;
 IF (fee_doc->>'version',fee_doc->>'lane',fee_doc->>'innerPlanSha256') IS DISTINCT FROM ('1','STOCK_FEE_V1',encode(plan_hash,'hex'))
 OR decode(fee_doc->>'innerPlan','base64') IS DISTINCT FROM raw_plan OR jsonb_typeof(fee_doc->'fills') IS DISTINCT FROM 'array'
 OR jsonb_typeof(fee_maker_proofs) IS DISTINCT FROM 'array' OR jsonb_array_length(fee_doc->'fills')<>jsonb_array_length(d->'fills')
 OR jsonb_array_length(fee_maker_proofs)<>jsonb_array_length(d->'fills') THEN RAISE EXCEPTION 'exact fee outer-plan shape required' USING ERRCODE='P8703'; END IF;
 IF jsonb_typeof(maker_proofs) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'dedicated maker proof array required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 x WHERE x.plan_ref=d->>'planRef'
 AND x.plan_digest=plan_hash AND x.plan_bytes=raw_plan AND (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 IF NOT FOUND THEN RAISE EXCEPTION 'independently admitted exact atomic plan unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO auth FROM bitdx_v2_authority.atomic_v3_plan_authority x WHERE x.plan_ref=p.plan_ref AND x.plan_digest=plan_hash
 AND (x.owner_signer_ref,x.policy_signer_ref,x.owner_key_digest,x.policy_key_digest,sha256(x.owner_signature),sha256(x.policy_signature))
 IS NOT DISTINCT FROM (owner_signer,policy_signer,owner_key,policy_key,owner_signature_hash,policy_signature_hash);
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independent plan signatures unavailable' USING ERRCODE='P8701'; END IF;
 IF auth.actor_kind<>'OWNER' OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_intake b WHERE b.plan_ref=p.plan_ref)
 THEN RAISE EXCEPTION 'fee owner-only plan, not bot grant' USING ERRCODE='P8701';END IF;
 SELECT * INTO fp FROM bitdx_v2_authority.atomic_fee_v1_plan z WHERE
 (z.plan_ref,z.release_ref,z.release_epoch,z.symbol,z.order_id,z.owner_id,z.writer_id,z.generation,z.lease_digest,z.inner_digest,z.outer_bytes,z.outer_digest,
  z.outer_policy_key_digest,z.outer_owner_key_digest,sha256(z.outer_policy_signature),sha256(z.outer_owner_signature))=
 (p.plan_ref,rel,ep,book,p.order_id,p.account_id,writer,gen,lease_hash,plan_hash,raw_fee,outer_hash,policy_key,owner_key,outer_policy_signature_hash,outer_owner_signature_hash)
 AND z.approved_until>clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independently admitted fee outer signature unavailable' USING ERRCODE='P8701';END IF;
 SELECT * INTO ft FROM bitdx_v2_authority.atomic_fee_v1_terms z WHERE encode(z.terms_digest,'hex')=fee_doc->>'takerTermsSha256'
 AND z.terms_bytes=decode(fee_doc->>'takerTerms','base64') AND z.signer_key_digest=policy_key AND z.independent_signer_ref=policy_signer
 AND sha256(z.signature)=taker_terms_signature_hash AND z.approved_until>clock_timestamp()
 AND (z.release_ref,z.release_epoch,z.symbol,z.owner_id,z.policy_ref,encode(z.policy_digest,'hex'))=(rel,ep,book,p.account_id,i->>'policyRef',i->>'policySha256') FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independently signed taker fee terms unavailable' USING ERRCODE='P8701';END IF;
 -- Original independent pre-state proof must bind its exact signed bytes
 -- to the protected row and the original plan, including replay. Fresh
 -- execution separately checks current head/expiry; replay changes no state.
 SELECT * INTO chk FROM bitdx_v2_authority.atomic_fee_v1_checkpoint x WHERE x.checkpoint_ref=p.checkpoint_ref
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation)=(p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation)
 AND (x.independent_signer_ref,x.signer_public_key_digest,x.signed_manifest_digest,sha256(x.signature_bytes))
 IS NOT DISTINCT FROM (checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash)
 AND x.signer_public_key_digest NOT IN(auth.owner_key_digest,auth.policy_key_digest)
 AND x.independent_signer_ref NOT IN(auth.owner_signer_ref,auth.policy_signer_ref);
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independently verified checkpoint signature unavailable' USING ERRCODE='P8701'; END IF;
 checkpoint_manifest:=convert_from(chk.signed_manifest_bytes,'UTF8')::jsonb;
 IF (checkpoint_manifest->>'version',checkpoint_manifest->>'lane',checkpoint_manifest->>'checkpointRef',checkpoint_manifest->>'releaseRef',checkpoint_manifest->>'releaseEpoch',
 checkpoint_manifest->>'symbol',checkpoint_manifest->>'writerId',checkpoint_manifest->>'writerGeneration',
 checkpoint_manifest->>'sourceSequence',checkpoint_manifest->>'bookSequence',checkpoint_manifest->>'sourceSha256',checkpoint_manifest->>'bookSha256')
 IS DISTINCT FROM ('5','STOCK_FEE_V1',chk.checkpoint_ref,chk.release_ref,chk.release_epoch::text,chk.symbol,chk.writer_id,chk.generation::text,
 chk.source_seq::text,chk.book_seq::text,encode(chk.source_digest,'hex'),encode(chk.book_digest,'hex'))
 OR (checkpoint_manifest->>'sourceSequence',checkpoint_manifest->>'bookSequence',checkpoint_manifest->>'sourceSha256',checkpoint_manifest->>'bookSha256')
 IS DISTINCT FROM (d->>'checkpointSequence',d->>'bookSequence',d->>'sourceHeadSha256',d->>'bookHeadSha256')
 OR coalesce(checkpoint_manifest->>'observedUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR coalesce(checkpoint_manifest->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR (checkpoint_manifest->>'observedUnix')::bigint>p.observed_unix
 OR (checkpoint_manifest->>'expiresUnix')::bigint<p.expires_unix
 OR extract(epoch FROM chk.approved_until)<>(checkpoint_manifest->>'expiresUnix')::bigint
 THEN RAISE EXCEPTION 'exact independently signed checkpoint fields mismatch' USING ERRCODE='P8701'; END IF;
 -- Release-wide dedicated custody is shared across stock symbols. Lock all
 -- source rows in one fixed order to serialize its revisions and invalidate
 -- stale aggregate-account checkpoints. An independently approved fresh
 -- scope must not have a simultaneous active older ordinary V2 writer.
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep)
 ORDER BY x.symbol FOR UPDATE;
 SELECT * INTO s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book)
 AND (x.writer_id,x.generation,x.token_digest)=(writer,gen,lease_hash) AND x.active
 AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active
 AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exclusive current dedicated writer lease required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT fee_scope FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book) AND z.active AND z.approved_until>clock_timestamp() FOR SHARE;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope f WHERE (f.release_ref,f.release_epoch,f.symbol)=(x.release_ref,x.release_epoch,x.symbol) AND f.active AND f.approved_until>clock_timestamp()))
 THEN RAISE EXCEPTION 'shared stock custody requires one exclusive fee protocol across release' USING ERRCODE='P8701'; END IF;
 SELECT * INTO identity_row FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 WHERE order_id=p.order_id;
 IF FOUND THEN
  IF identity_row.protocol_version<>5 OR identity_row.fee_plan_ref<>p.plan_ref OR identity_row.source_digest<>outer_hash THEN
   RAISE EXCEPTION 'cross-mode or changed fee plan identity; reconcile' USING ERRCODE='P8701';END IF;
  SELECT o.outcome_bytes INTO result_bytes FROM bitdx_v2_authority.atomic_fee_v1_outcomes o JOIN bitdx_v2_authority.atomic_fee_v1_witness w USING(plan_ref)
  WHERE o.plan_ref=p.plan_ref AND o.outer_digest=outer_hash AND o.outcome_digest=sha256(o.outcome_bytes)
  AND (w.outer_digest,w.outcome_digest,w.tx_id)=(o.outer_digest,o.outcome_digest,o.tx_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'original fee identity without complete native witness; reconcile' USING ERRCODE='P8701';END IF;
  RETURN result_bytes;
 END IF;
 IF (p.writer_id,p.generation) IS DISTINCT FROM (writer,gen) OR p.expires_unix<=extract(epoch FROM clock_timestamp())
 OR p.observed_unix>extract(epoch FROM clock_timestamp()) OR auth.approved_until<=clock_timestamp()
 OR coalesce(i->>'notBeforeUnix','') !~ '^[1-9][0-9]{0,11}$' OR coalesce(i->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR (i->>'notBeforeUnix')::bigint>p.observed_unix OR (i->>'expiresUnix')::bigint<p.expires_unix OR d->>'version' IS DISTINCT FROM '3'
 OR i->>'marginMode' IS DISTINCT FROM 'ISOLATED' OR i->>'reduceOnly' IS DISTINCT FROM 'false'
 OR i->>'lotId' IS DISTINCT FROM '' OR i->>'lotVersion' IS DISTINCT FROM '0' OR i->>'lotSide' IS DISTINCT FROM '' OR i->>'lotQtyRaw' IS DISTINCT FROM '0'
 THEN RAISE EXCEPTION 'dedicated opening-only current plan required' USING ERRCODE='P8701'; END IF;
 side_arg:=i->>'side'; mode_arg:=i->>'orderType'; tif:=i->>'timeInForce';
 qty:=(i->>'qtyRaw')::bigint; lim:=(i->>'limitPriceRaw')::bigint; cap:=(i->>'maxPriceRaw')::bigint;
 bound:=(i->>'marketWorstPriceRaw')::bigint; lev:=(i->>'leverage')::bigint; post_only:=(i->>'postOnly')::boolean;
 refusal:=d->>'refusalReason';
 IF side_arg IS NULL OR side_arg NOT IN('LONG','SHORT') OR qty IS NULL OR qty<1 OR lev IS NULL OR lev NOT BETWEEN 1 AND 100 OR cap IS NULL OR cap<1
 OR refusal IS NULL OR post_only IS NULL OR tif IS NULL OR mode_arg IS NULL OR jsonb_typeof(d->'fills') IS DISTINCT FROM 'array'
 OR jsonb_array_length(d->'fills')>64 OR jsonb_array_length(maker_proofs)<>jsonb_array_length(d->'fills') OR (post_only AND (mode_arg<>'LIMIT' OR tif<>'GTC'))
 OR (NOT post_only AND tif NOT IN('IOC','FOK'))
 THEN RAISE EXCEPTION 'invalid dedicated order mode' USING ERRCODE='P8703'; END IF;
 IF mode_arg='LIMIT' THEN
  IF lim IS NULL OR lim<1 OR bound IS DISTINCT FROM 0::bigint OR cap<lim OR (side_arg='LONG' AND cap<>lim)
  THEN RAISE EXCEPTION 'invalid approved limit bounds' USING ERRCODE='P8703'; END IF;
  bound:=lim;
 ELSIF mode_arg='MARKET' THEN
  IF tif<>'IOC' OR lim IS DISTINCT FROM 0::bigint OR bound IS NULL OR bound<1 OR cap<bound OR (side_arg='LONG' AND cap<>bound)
  THEN RAISE EXCEPTION 'invalid explicitly capped market bounds' USING ERRCODE='P8703'; END IF;
 ELSE RAISE EXCEPTION 'unsupported dedicated type' USING ERRCODE='P8703'; END IF;
 SELECT * INTO pol FROM bitdx_v2_authority.atomic_v3_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref)=(rel,ep,book,i->>'policyRef')
 AND encode(z.policy_digest,'hex')=i->>'policySha256' AND z.active AND z.approved_until>clock_timestamp() FOR SHARE;
 IF NOT FOUND OR lev>pol.max_leverage OR pol.maintenance_rate>99999999/lev
 OR (mode_arg='MARKET' AND NOT pol.allow_market) OR (tif='IOC' AND NOT pol.allow_ioc)
 OR (tif='FOK' AND NOT pol.allow_fok) OR (post_only AND NOT pol.allow_post_only)
 THEN RAISE EXCEPTION 'independent specific zero-fee mode policy unavailable' USING ERRCODE='P8701'; END IF;

 -- Every affected account is locked before any mutation; all makers' plan
 -- CAS values refer to the same actual pre-state (including shared owners).
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)=(rel,ep)
 AND (c.owner_id=p.account_id OR c.owner_id IN(SELECT el->>'makerOwnerId' FROM jsonb_array_elements(d->'fills') el))
 ORDER BY c.owner_id FOR UPDATE;
 SELECT * INTO co FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch,c.owner_id)=(rel,ep,p.account_id);
 IF NOT FOUND OR co.custody_ref IS DISTINCT FROM i->>'custodyRef' OR co.revision::text IS DISTINCT FROM i->>'custodyVersion'
 OR encode(bitdx_v2_authority.atomic_v3_custody_digest(co),'hex') IS DISTINCT FROM i->>'custodySha256'
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots l WHERE (l.release_ref,l.release_epoch,l.symbol,l.owner_id)=(rel,ep,book,p.account_id) AND l.side<>side_arg AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_consumed_lots x WHERE x.lot_id=l.lot_id))
 THEN RAISE EXCEPTION 'dedicated owner custody or opposite position mismatch' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(co);
 pre_s:=s.source_seq;pre_b:=s.book_seq;
 pre_book:=bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,book,pre_b);
 pre_source:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(pre_book));
 SELECT * INTO chk FROM bitdx_v2_authority.atomic_fee_v1_checkpoint c WHERE c.checkpoint_ref=p.checkpoint_ref
 AND (c.release_ref,c.release_epoch,c.symbol,c.writer_id,c.generation,c.source_seq,c.book_seq)=(rel,ep,book,writer,gen,pre_s,pre_b)
 AND c.source_digest=sha256(pre_source) AND c.book_digest=sha256(pre_book) AND c.approved_until>clock_timestamp();
 IF NOT FOUND OR pre_s::text IS DISTINCT FROM d->>'checkpointSequence' OR pre_b::text IS DISTINCT FROM d->>'bookSequence'
 OR encode(sha256(pre_source),'hex') IS DISTINCT FROM d->>'sourceHeadSha256' OR encode(sha256(pre_book),'hex') IS DISTINCT FROM d->>'bookHeadSha256'
 THEN RAISE EXCEPTION 'current independently approved dedicated source and Book required' USING ERRCODE='P8701'; END IF;
 -- Preserve the exact pre projections for all release-wide accounts' Books.
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex'));
 END LOOP;
 -- The authoritative Book, not a caller's ranking, determines every maker
 -- and whether a post-only or FOK refusal is actually supported.
 SELECT o.limit_raw INTO best FROM bitdx_v2_authority.atomic_v3_orders o
 WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN') AND o.side<>side_arg
 ORDER BY CASE WHEN side_arg='LONG' THEN o.limit_raw ELSE -o.limit_raw END,o.created_ns,o.order_id LIMIT 1;
 best:=coalesce(best,0);
 left_q:=qty;
 IF post_only THEN
  cross_flag:=best>0 AND ((side_arg='LONG' AND best<=bound) OR (side_arg='SHORT' AND best>=bound));
  IF cross_flag THEN actual_refusal:='POST_ONLY_CROSS'; END IF;
  IF best::text IS DISTINCT FROM d->>'bestOpposingPriceRaw' OR d->>'matchableQtyRaw' IS DISTINCT FROM '0'
  OR jsonb_array_length(d->'fills')<>0 THEN RAISE EXCEPTION 'post-only current Book decision changed' USING ERRCODE='P8701'; END IF;
 ELSE
  IF d->>'bestOpposingPriceRaw' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'invalid immediate Book projection' USING ERRCODE='P8703'; END IF;
  FOR m IN SELECT * FROM bitdx_v2_authority.atomic_v3_orders o
   WHERE (o.release_ref,o.release_epoch,o.symbol,o.state)=(rel,ep,book,'OPEN') AND o.side<>side_arg
   ORDER BY CASE WHEN side_arg='LONG' THEN o.limit_raw ELSE -o.limit_raw END,o.created_ns,o.order_id FOR UPDATE LOOP
   EXIT WHEN left_q=0 OR (side_arg='LONG' AND m.limit_raw>bound) OR (side_arg='SHORT' AND m.limit_raw<bound);
   IF m.limit_raw>cap OR m.owner_id=p.account_id OR index_arg>=64 THEN RAISE EXCEPTION 'dedicated price cap, self-cross or plan capacity exceeded' USING ERRCODE='P8701'; END IF;
   fill_qty:=least(left_q,m.remaining_raw);
   IF fill_qty<1 THEN RAISE EXCEPTION 'invalid native maker remainder' USING ERRCODE='P8701'; END IF;
   IF refusal='' THEN
    f:=d->'fills'->index_arg;
    SELECT * INTO mc FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch,c.owner_id)=(rel,ep,m.owner_id);
    SELECT * INTO mp FROM bitdx_v2_authority.atomic_v3_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref)=(rel,ep,book,m.policy_ref)
     AND z.active AND z.approved_until>clock_timestamp() FOR SHARE;
    IF f IS NULL OR mc.owner_id IS NULL OR mp.policy_ref IS NULL OR m.policy_digest<>mp.policy_digest OR m.limit_raw>m.max_price_raw OR m.leverage>mp.max_leverage OR mp.maintenance_rate>99999999/m.leverage
    OR (m.order_id,m.owner_id,m.version::text,mc.revision::text,encode(bitdx_v2_authority.atomic_v3_custody_digest(mc),'hex'),encode(m.policy_digest,'hex'),
      m.side,m.remaining_raw::text,m.limit_raw::text,fill_qty::text)
      IS DISTINCT FROM (f->>'makerOrderId',f->>'makerOwnerId',f->>'makerOrderVersion',f->>'makerCustodyVersion',f->>'makerCustodySha256',
       f->>'makerPolicySha256',f->>'makerSide',f->>'makerAvailableQtyRaw',f->>'priceRaw',f->>'qtyRaw')
    OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots l WHERE (l.release_ref,l.release_epoch,l.symbol,l.owner_id)=(rel,ep,book,m.owner_id) AND l.side<>m.side AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_consumed_lots x WHERE x.lot_id=l.lot_id))
    THEN RAISE EXCEPTION 'exact current maker plan, custody or policy mismatch' USING ERRCODE='P8701'; END IF;
    PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(mc);
    a:=bitdx_v2_authority.atomic_v3_check_effect(p,f->'effect','execute',m.order_id,m.owner_id,m.version,mc.revision,
     f->>'tradeId',f->>'evidenceId',f->>'evidenceSha256',fill_qty,m.limit_raw);
    mpf:=maker_proofs->index_arg;
    IF (mpf->>'effectId',mpf->>'makerOwnerId',mpf->>'signerRef',mpf->>'keySha256',mpf->>'signatureSha256')
     IS DISTINCT FROM (a.effect_id,m.owner_id,a.maker_signer_ref,encode(a.maker_key_digest,'hex'),encode(sha256(a.maker_signature),'hex'))
    OR a.maker_signer_ref=chk.independent_signer_ref OR a.maker_key_digest=chk.signer_public_key_digest
    OR a.maker_consent_digest<>sha256(convert_to('BITDX_FUTURES_V3_MAKER_PLAN_V1'||chr(10)||a.effect_id||chr(10)||m.owner_id||chr(10),'UTF8')||raw_plan)
    THEN RAISE EXCEPTION 'exact independent maker plan consent unavailable' USING ERRCODE='P8701'; END IF;
    fc:=fee_doc->'fills'->index_arg;fm:=fee_maker_proofs->index_arg;
    SELECT * INTO STRICT fl FROM bitdx_v2_authority.atomic_fee_v1_legs z WHERE (z.plan_ref,z.effect_id,z.role,z.order_id,z.owner_id,z.qty_raw,z.price_raw)=
    (p.plan_ref,a.effect_id,'MAKER',m.order_id,m.owner_id,fill_qty,m.limit_raw);
    IF (fc->>'effectId',fm->>'effectId',fm->>'keySha256',fm->>'consentSignatureSha256',fc->>'makerTermsSha256') IS DISTINCT FROM
    (a.effect_id,a.effect_id,encode(fl.maker_key_digest,'hex'),encode(sha256(fl.maker_signature),'hex'),encode(fl.terms_digest,'hex'))
    OR fl.maker_key_digest<>a.maker_key_digest
    OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_terms z JOIN bitdx_v2_authority.atomic_fee_v1_order_terms q ON q.terms_digest=z.terms_digest
     WHERE z.terms_digest=fl.terms_digest AND q.order_id=m.order_id AND z.signer_key_digest=policy_key AND z.independent_signer_ref=policy_signer
      AND encode(sha256(z.signature),'hex')=fm->>'termsSignatureSha256' AND z.terms_bytes=decode(fc->>'makerTerms','base64')
      AND (z.release_ref,z.release_epoch,z.symbol,z.owner_id,z.policy_ref,z.policy_digest)=(rel,ep,book,m.owner_id,m.policy_ref,m.policy_digest) AND z.approved_until>clock_timestamp())
    OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_legs z WHERE (z.plan_ref,z.effect_id,z.role,z.order_id,z.owner_id,z.terms_digest,z.qty_raw,z.price_raw)
      =(p.plan_ref,a.effect_id,'TAKER',p.order_id,p.account_id,ft.terms_digest,fill_qty,m.limit_raw))
    THEN RAISE EXCEPTION 'exact independent maker fee terms and consent unavailable' USING ERRCODE='P8701';END IF;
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
 PERFORM bitdx_v2_authority.atomic_fee_v1_capture_recipient_heads(p.plan_ref);
 -- Claim the shared namespace in the original transaction. A cross-mode
 -- collision refuses the whole transaction; the marker alone is no outcome.
 INSERT INTO bitdx_v2_authority.ordinary_mode_identity_fence_v3
 VALUES(p.order_id,rel,ep,book,p.account_id,p.client_order_id,5,outer_hash,writer,gen,NULL,NULL,p.plan_ref) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'dedicated order identity already claimed' USING ERRCODE='P8701'; END IF;
 IF refusal<>'' THEN
  IF d->'reserve' IS DISTINCT FROM 'null'::jsonb OR d->'remainder' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'no-effect refusal cannot contain reserve or remainder' USING ERRCODE='P8701'; END IF;
  outcome_kind:='REFUSED';
 ELSE
  SELECT * INTO g FROM bitdx_v2_authority.atomic_fee_v1_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book)
   AND z.active AND z.expires_at>clock_timestamp() AND z.publisher_role='bitdx_futures_v3_fee_publication_caller' AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_v3_fee_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_fee_v1_publication(text,bigint,text,bigint,bytea,bigint)','EXECUTE')) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated approved publication destination unavailable' USING ERRCODE='P8701'; END IF;
  reserve_raw:=bitdx_v2_authority.atomic_fee_v1_order_only(p.plan_ref,'reserve');
  -- Each already checked leg executes against its actual locked native order,
  -- and the taker is never made visible to another transaction mid-plan.
  FOR f IN SELECT el FROM jsonb_array_elements(d->'fills') el LOOP
   SELECT * INTO STRICT m FROM bitdx_v2_authority.atomic_v3_orders o WHERE o.order_id=f->>'makerOrderId' FOR UPDATE;
   fill_qty:=(f->>'qtyRaw')::bigint;
   IF m.version::text IS DISTINCT FROM f->>'makerOrderVersion' OR m.remaining_raw::text IS DISTINCT FROM f->>'makerAvailableQtyRaw'
   THEN RAISE EXCEPTION 'locked native maker version changed' USING ERRCODE='P8701'; END IF;
   a:=bitdx_v2_authority.atomic_v3_check_effect(p,f->'effect','execute',m.order_id,m.owner_id,m.version,
    (f->>'makerCustodyVersion')::bigint,f->>'tradeId',f->>'evidenceId',f->>'evidenceSha256',fill_qty,m.limit_raw);
   maker_fee:=bitdx_v2_authority.atomic_fee_v1_apply_opening_leg(p.plan_ref,a.effect_id,'MAKER',lease_hash);
   taker_fee:=bitdx_v2_authority.atomic_fee_v1_apply_opening_leg(p.plan_ref,a.effect_id,'TAKER',lease_hash);
   SELECT coalesce(jsonb_agg(jsonb_build_object('originalBytes',replace(encode(z.original_bytes,'base64'),chr(10),''),'originalSha256',encode(z.original_digest,'hex'))
    ORDER BY CASE WHEN z.role='MAKER' THEN 1 ELSE 2 END,CASE WHEN z.kind='REFERRAL' THEN 1 ELSE 2 END),'[]'::jsonb) INTO receipt_postings
   FROM bitdx_v2_authority.atomic_fee_v1_postings z WHERE z.effect_id=a.effect_id AND z.tx_id=pg_current_xact_id();
   effect_raw:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(outer_hash,'hex'),'effectId',a.effect_id,'commandSha256',encode(a.command_digest,'hex'),
   'maker',jsonb_build_object('originalBytes',replace(encode(maker_fee.original_bytes,'base64'),chr(10),''),'originalSha256',encode(maker_fee.original_digest,'hex')),
   'taker',jsonb_build_object('originalBytes',replace(encode(taker_fee.original_bytes,'base64'),chr(10),''),'originalSha256',encode(taker_fee.original_digest,'hex')),
   'postings',receipt_postings)::text,'UTF8');
   INSERT INTO bitdx_v2_authority.atomic_fee_v1_effects VALUES(a.effect_id,p.plan_ref,maker_fee.original_digest,taker_fee.original_digest,effect_raw,sha256(effect_raw),pg_current_xact_id());
   fee_results:=fee_results||jsonb_build_array(jsonb_build_object('originalBytes',replace(encode(effect_raw,'base64'),chr(10),''),'originalSha256',encode(sha256(effect_raw),'hex')));
   filled:=filled+fill_qty;
  END LOOP;
  SELECT * INTO STRICT taker_order FROM bitdx_v2_authority.atomic_v3_orders WHERE order_id=p.order_id FOR UPDATE;
  IF post_only THEN
   IF filled<>0 OR taker_order.state<>'OPEN' OR taker_order.remaining_raw<>qty OR d->'remainder' IS DISTINCT FROM 'null'::jsonb
   THEN RAISE EXCEPTION 'post-only may only rest an entire untouched order' USING ERRCODE='P8701'; END IF;
   resting:=qty;
  ELSIF taker_order.remaining_raw>0 THEN
   IF tif<>'IOC' THEN RAISE EXCEPTION 'FOK cannot commit residue' USING ERRCODE='P8701'; END IF;
   canceled:=taker_order.remaining_raw;
   remainder_raw:=bitdx_v2_authority.atomic_fee_v1_order_only(p.plan_ref,'cancel');
  ELSIF d->'remainder' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'unexpected terminal remainder spec' USING ERRCODE='P8701'; END IF;
  IF filled::numeric+canceled+resting<>qty THEN RAISE EXCEPTION 'dedicated exact order quantity conservation failed' USING ERRCODE='P8701'; END IF;
  outcome_kind:='COMMITTED'; commit_ref:='fee-atomic-'||encode(outer_hash,'hex');
 END IF;
 decision_unix:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF decision_unix>=p.expires_unix OR chk.approved_until<=clock_timestamp() OR pol.approved_until<=clock_timestamp() OR fp.approved_until<=clock_timestamp()
 THEN RAISE EXCEPTION 'fee outcome approval expired' USING ERRCODE='P8701';END IF;
 evidence_hash:=sha256(convert_to(jsonb_build_object('outerPlanSha256',encode(outer_hash,'hex'),'txId',pg_current_xact_id()::text,
 'preSourceSha256',encode(sha256(pre_source),'hex'),'preBookSha256',encode(sha256(pre_book),'hex'),'fills',fee_results,
 'reserveSha256',CASE WHEN reserve_raw IS NULL THEN NULL ELSE encode(sha256(reserve_raw),'hex') END,
 'remainderSha256',CASE WHEN remainder_raw IS NULL THEN NULL ELSE encode(sha256(remainder_raw),'hex') END,'decision',outcome_kind)::text,'UTF8'));
 result_bytes:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(outer_hash,'hex'),'innerPlanSha256',encode(plan_hash,'hex'),
 'outcome',outcome_kind,'refusalReason',refusal,'decisionUnix',decision_unix,'writerGeneration',gen,'filledRaw',filled,'canceledRaw',canceled,'restingRaw',resting,
 'reserve',CASE WHEN reserve_raw IS NULL THEN NULL ELSE jsonb_build_object('originalBytes',replace(encode(reserve_raw,'base64'),chr(10),''),'originalSha256',encode(sha256(reserve_raw),'hex')) END,
 'fills',fee_results,'remainder',CASE WHEN remainder_raw IS NULL THEN NULL ELSE jsonb_build_object('originalBytes',replace(encode(remainder_raw,'base64'),chr(10),''),'originalSha256',encode(sha256(remainder_raw),'hex')) END,
 'atomicCommitRef',commit_ref,'decisionEvidenceSha256',encode(evidence_hash,'hex'))::text,'UTF8');
 result_hash:=sha256(result_bytes);
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_outcomes VALUES(p.plan_ref,outer_hash,result_bytes,result_hash,pg_current_xact_id());
 IF outcome_kind='COMMITTED' THEN
  IF s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated outbox exhausted' USING ERRCODE='P8701'; END IF;
  event_raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','kind','owner-fee-mode-outcome','releaseRef',rel,'releaseEpoch',ep,'symbol',book,
  'destination',g.destination,'outerPlanSha256',encode(outer_hash,'hex'),'outcomeSha256',encode(result_hash,'hex'),'writerId',writer,'writerGeneration',gen)::text,'UTF8');
  INSERT INTO bitdx_v2_authority.atomic_fee_v1_outbox VALUES(p.plan_ref,rel,ep,book,s.outbox_seq+1,g.destination,g.grant_epoch,outer_hash,result_hash,event_raw,sha256(event_raw),pg_current_xact_id());
  UPDATE bitdx_v2_authority.atomic_v3_scope x SET outbox_seq=outbox_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  IF ss.source_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated source sequence exhausted' USING ERRCODE='P8701'; END IF;
  IF before_books->>ss.symbol IS DISTINCT FROM encode(sha256(bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex') THEN
   IF ss.book_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated Book sequence exhausted' USING ERRCODE='P8701'; END IF;
   UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1,book_seq=book_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol);
  ELSE UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol); END IF;
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 post_book:=bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,book,s.book_seq);
 post_source:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(post_book));
 PERFORM bitdx_v2_authority.atomic_fee_v1_capture_recipient_tails(p.plan_ref);
 conservation_raw:=bitdx_v2_authority.atomic_fee_v1_conservation(p.plan_ref,result_hash,pg_current_xact_id());
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_witness(plan_ref,outer_digest,outcome_digest,pre_source_digest,pre_book_digest,post_source_bytes,post_book_bytes,post_source_digest,post_book_digest,tx_id,pre_source_seq,pre_book_seq,post_source_seq,post_book_seq,conservation_bytes,conservation_digest)
 VALUES(p.plan_ref,outer_hash,result_hash,sha256(pre_source),sha256(pre_book),post_source,post_book,sha256(post_source),sha256(post_book),pg_current_xact_id(),pre_s,pre_b,s.source_seq,s.book_seq,conservation_raw,sha256(conservation_raw));
 RETURN result_bytes;
END $execute$;

-- Complete identity decision guard: one originally committed plan and exact
-- order/paired effect/posting lineage; no selected or missing receipt counts.
CREATE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_identity_commit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;ip bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 o bitdx_v2_authority.atomic_fee_v1_outcomes%ROWTYPE;w bitdx_v2_authority.atomic_fee_v1_witness%ROWTYPE;s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 ot bitdx_v2_authority.atomic_v3_orders%ROWTYPE; g bitdx_v2_authority.atomic_fee_v1_outbox%ROWTYPE;c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;
 od jsonb;d jsonb;f jsonb;actual_effect bitdx_v2_authority.atomic_fee_v1_effects%ROWTYPE;effect_doc jsonb;receipt_ref jsonb;idx int:=0;postings jsonb;
 order_read bitdx_v2_authority.atomic_fee_v1_order_receipts%ROWTYPE;
BEGIN
 IF NEW.protocol_version<>5 THEN RETURN NULL;END IF;
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable'
 THEN RAISE EXCEPTION 'fixed fee identity commit role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan z WHERE z.plan_ref=NEW.fee_plan_ref AND z.outer_digest=NEW.source_digest AND z.approved_until>clock_timestamp();
 SELECT * INTO STRICT ip FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 z WHERE z.plan_ref=p.plan_ref AND z.plan_digest=p.inner_digest AND z.expires_unix>extract(epoch FROM clock_timestamp());
 SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_fee_v1_outcomes z WHERE z.plan_ref=p.plan_ref AND z.outer_digest=p.outer_digest AND z.tx_id=pg_current_xact_id();
 SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_fee_v1_witness z WHERE (z.plan_ref,z.outer_digest,z.outcome_digest,z.tx_id)=(o.plan_ref,o.outer_digest,o.outcome_digest,o.tx_id);
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.token_digest)=(p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,p.lease_digest)
 AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp();
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(p.release_ref,p.release_epoch,p.symbol) AND z.active AND z.approved_until>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_checkpoint z WHERE z.checkpoint_ref=ip.checkpoint_ref AND
 (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.source_seq,z.book_seq,z.source_digest,z.book_digest)
 =(p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,w.pre_source_seq,w.pre_book_seq,w.pre_source_digest,w.pre_book_digest) AND z.approved_until>clock_timestamp())
 OR (w.post_source_seq,w.post_book_seq) IS DISTINCT FROM (s.source_seq,s.book_seq)
 OR w.post_book_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_fee_v1_book_image(s.release_ref,s.release_epoch,s.symbol,s.book_seq)
 OR w.post_source_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_fee_v1_source_image(s,w.post_book_digest)
 OR w.conservation_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_fee_v1_conservation(p.plan_ref,o.outcome_digest,o.tx_id)
 THEN RAISE EXCEPTION 'fee exact current native source witness or scope changed' USING ERRCODE='P8701';END IF;
 d:=convert_from(ip.plan_bytes,'UTF8')::jsonb;od:=convert_from(o.outcome_bytes,'UTF8')::jsonb;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_plan_authority a WHERE a.plan_ref=ip.plan_ref AND a.plan_digest=ip.plan_digest AND a.actor_kind='OWNER' AND a.approved_until>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref,encode(z.policy_digest,'hex'))=(p.release_ref,p.release_epoch,p.symbol,d->'intent'->>'policyRef',d->'intent'->>'policySha256') AND z.active AND z.approved_until>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_terms t WHERE encode(t.terms_digest,'hex')=convert_from(p.outer_bytes,'UTF8')::jsonb->>'takerTermsSha256' AND t.approved_until>clock_timestamp()
   AND coalesce((convert_from(t.terms_bytes,'UTF8')::jsonb->>'expiresUnix')::numeric,0)>extract(epoch FROM clock_timestamp()))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_receipts r JOIN bitdx_v2_authority.atomic_v3_effect_approvals e USING(effect_id) WHERE r.plan_ref=p.plan_ref AND e.approved_until<=clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_effects r JOIN bitdx_v2_authority.atomic_v3_effect_approvals e USING(effect_id) WHERE r.plan_ref=p.plan_ref AND e.approved_until<=clock_timestamp())
 THEN RAISE EXCEPTION 'fee original independent policy or approvals expired at deferred check' USING ERRCODE='P8701';END IF;
 IF (od->>'version',od->>'lane',od->>'outerPlanSha256',od->>'innerPlanSha256',od->>'writerGeneration',od->>'refusalReason')
 IS DISTINCT FROM ('1','STOCK_FEE_V1',encode(p.outer_digest,'hex'),encode(p.inner_digest,'hex'),p.generation::text,d->>'refusalReason')
 OR jsonb_typeof(od->'fills') IS DISTINCT FROM 'array'
 THEN RAISE EXCEPTION 'fee original outcome identity mismatch' USING ERRCODE='P8701';END IF;
 IF od->>'outcome'='REFUSED' THEN
  IF coalesce(d->>'refusalReason','')='' OR jsonb_array_length(od->'fills')<>0 OR od->'reserve' IS DISTINCT FROM 'null'::jsonb OR od->'remainder' IS DISTINCT FROM 'null'::jsonb
  OR (od->>'filledRaw',od->>'canceledRaw',od->>'restingRaw') IS DISTINCT FROM ('0','0','0')
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders z WHERE z.plan_ref=p.plan_ref)
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_receipts z WHERE z.plan_ref=p.plan_ref)
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts z WHERE z.plan_ref=p.plan_ref)
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_effects z WHERE z.plan_ref=p.plan_ref)
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_outbox z WHERE z.plan_ref=p.plan_ref)
  THEN RAISE EXCEPTION 'fee refusal cannot contain economic effects' USING ERRCODE='P8701';END IF;
 ELSIF od->>'outcome'='COMMITTED' THEN
  SELECT * INTO STRICT ot FROM bitdx_v2_authority.atomic_v3_orders z WHERE z.order_id=p.order_id AND z.plan_ref=p.plan_ref;
  IF (ot.filled_raw::text,ot.canceled_raw::text,ot.remaining_raw::text) IS DISTINCT FROM (od->>'filledRaw',od->>'canceledRaw',od->>'restingRaw')
  OR jsonb_array_length(od->'fills')<>jsonb_array_length(d->'fills') OR coalesce(d->>'refusalReason','')<>''
  THEN RAISE EXCEPTION 'fee actual order/outcome quantity mismatch' USING ERRCODE='P8701';END IF;
  SELECT * INTO STRICT order_read FROM bitdx_v2_authority.atomic_fee_v1_order_receipts z WHERE (z.plan_ref,z.effect_id,z.kind,z.tx_id)=(p.plan_ref,d->'reserve'->>'effectId','reserve',o.tx_id);
  IF decode(od->'reserve'->>'originalBytes','base64') IS DISTINCT FROM order_read.original_bytes OR od->'reserve'->>'originalSha256' IS DISTINCT FROM encode(order_read.original_digest,'hex') THEN
   RAISE EXCEPTION 'fee actual original reserve receipt absent' USING ERRCODE='P8701';END IF;
  IF d->'remainder' IS DISTINCT FROM 'null'::jsonb THEN
   SELECT * INTO STRICT order_read FROM bitdx_v2_authority.atomic_fee_v1_order_receipts z WHERE (z.plan_ref,z.effect_id,z.kind,z.tx_id)=(p.plan_ref,d->'remainder'->>'effectId','cancel',o.tx_id);
   IF decode(od->'remainder'->>'originalBytes','base64') IS DISTINCT FROM order_read.original_bytes OR od->'remainder'->>'originalSha256' IS DISTINCT FROM encode(order_read.original_digest,'hex')
   THEN RAISE EXCEPTION 'fee actual original remainder receipt absent' USING ERRCODE='P8701';END IF;
  ELSIF od->'remainder' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'unexpected fee remainder receipt' USING ERRCODE='P8701';END IF;
  IF (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_order_receipts z WHERE z.plan_ref=p.plan_ref)<>CASE WHEN d->'remainder'='null'::jsonb THEN 1 ELSE 2 END
  OR (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts z WHERE z.plan_ref=p.plan_ref)<>2*jsonb_array_length(d->'fills')
  OR (SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_effects z WHERE z.plan_ref=p.plan_ref)<>jsonb_array_length(d->'fills')
  THEN RAISE EXCEPTION 'fee plan contains unexpected or missing native effects' USING ERRCODE='P8701';END IF;
  FOR f IN SELECT q FROM jsonb_array_elements(d->'fills') q LOOP
   SELECT * INTO STRICT actual_effect FROM bitdx_v2_authority.atomic_fee_v1_effects z WHERE (z.effect_id,z.plan_ref,z.tx_id)=(f->'effect'->>'effectId',p.plan_ref,o.tx_id);
   receipt_ref:=od->'fills'->idx;
   IF decode(receipt_ref->>'originalBytes','base64') IS DISTINCT FROM actual_effect.original_bytes OR receipt_ref->>'originalSha256' IS DISTINCT FROM encode(actual_effect.original_digest,'hex')
   THEN RAISE EXCEPTION 'fee outcome original effect bytes mismatch' USING ERRCODE='P8701';END IF;
   effect_doc:=convert_from(actual_effect.original_bytes,'UTF8')::jsonb;
   IF (effect_doc->>'effectId',effect_doc->>'outerPlanSha256',effect_doc->>'commandSha256') IS DISTINCT FROM
    (actual_effect.effect_id,encode(p.outer_digest,'hex'),f->'effect'->>'commandSha256')
   OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts r WHERE (r.effect_id,r.role,r.plan_ref,r.tx_id,r.original_digest)
    =(actual_effect.effect_id,'MAKER',p.plan_ref,o.tx_id,actual_effect.maker_digest) AND decode(effect_doc->'maker'->>'originalBytes','base64')=r.original_bytes
    AND effect_doc->'maker'->>'originalSha256'=encode(r.original_digest,'hex'))
   OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts r WHERE (r.effect_id,r.role,r.plan_ref,r.tx_id,r.original_digest)
    =(actual_effect.effect_id,'TAKER',p.plan_ref,o.tx_id,actual_effect.taker_digest) AND decode(effect_doc->'taker'->>'originalBytes','base64')=r.original_bytes
    AND effect_doc->'taker'->>'originalSha256'=encode(r.original_digest,'hex'))
   OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_lots l WHERE l.fee_v1_effect_id=actual_effect.effect_id)<>2
   THEN RAISE EXCEPTION 'fee paired actual original legs or lot lineage missing' USING ERRCODE='P8701';END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('originalBytes',replace(encode(z.original_bytes,'base64'),chr(10),''),'originalSha256',encode(z.original_digest,'hex'))
    ORDER BY CASE WHEN z.role='MAKER' THEN 1 ELSE 2 END,CASE WHEN z.kind='REFERRAL' THEN 1 ELSE 2 END),'[]'::jsonb) INTO postings
   FROM bitdx_v2_authority.atomic_fee_v1_postings z WHERE z.effect_id=actual_effect.effect_id AND z.tx_id=o.tx_id;
   IF effect_doc->'postings' IS DISTINCT FROM postings THEN RAISE EXCEPTION 'fee original posting lineage mismatch' USING ERRCODE='P8701';END IF;
   idx:=idx+1;
  END LOOP;
  SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_fee_v1_outbox z WHERE (z.plan_ref,z.outer_digest,z.outcome_digest,z.tx_id)=(p.plan_ref,p.outer_digest,o.outcome_digest,o.tx_id);
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol,z.destination,z.grant_epoch)=(p.release_ref,p.release_epoch,p.symbol,g.destination,g.grant_epoch)
   AND z.active AND z.expires_at>clock_timestamp() AND z.publisher_role='bitdx_futures_v3_fee_publication_caller' AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname=z.publisher_role AND r.rolcanlogin
    AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
    AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_fee_v1_publication(text,bigint,text,bigint,bytea,bigint)','EXECUTE')))
  THEN RAISE EXCEPTION 'fee publication approval expired before deferred check' USING ERRCODE='P8701';END IF;
 ELSE RAISE EXCEPTION 'unknown fee original outcome' USING ERRCODE='P8701';END IF;
 FOR c IN SELECT z.* FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch)=(p.release_ref,p.release_epoch)
 LOOP PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);END LOOP;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER atomic_fee_v1_identity_commit AFTER INSERT ON bitdx_v2_authority.ordinary_mode_identity_fence_v3
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_identity_commit();
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_fee_v1_recipient_witness,bitdx_v2_authority.atomic_fee_v1_native_facts,bitdx_v2_authority.atomic_fee_v1_checkpoint,bitdx_v2_authority.atomic_fee_v1_order_terms,
 bitdx_v2_authority.atomic_fee_v1_order_receipts,bitdx_v2_authority.atomic_fee_v1_effects,
 bitdx_v2_authority.atomic_fee_v1_publication_grants,bitdx_v2_authority.atomic_fee_v1_outbox FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_fee_v1_policy_fact(bitdx_v2_authority.atomic_v3_orders,bitdx_v2_authority.atomic_v3_custody,bytea,bigint),
 bitdx_v2_authority.atomic_fee_v1_state_fact(bitdx_v2_authority.atomic_v3_orders,bitdx_v2_authority.atomic_v3_custody),
 bitdx_v2_authority.atomic_fee_v1_recipient_fact(bitdx_v2_authority.atomic_fee_v1_recipients),
 bitdx_v2_authority.atomic_fee_v1_conservation(text,bytea,xid8),bitdx_v2_authority.atomic_fee_v1_capture_recipient_heads(text),bitdx_v2_authority.atomic_fee_v1_capture_recipient_tails(text),
 bitdx_v2_authority.guard_atomic_fee_v1_scope_mode(),bitdx_v2_authority.guard_atomic_fee_v1_funding_ref(),
 bitdx_v2_authority.atomic_fee_v1_order_only(text,text),bitdx_v2_authority.atomic_fee_v1_book_image(text,bigint,text,bigint),
 bitdx_v2_authority.atomic_fee_v1_source_image(bitdx_v2_authority.atomic_v3_scope,bytea),
 bitdx_v2_authority.claim_atomic_fee_v1_effect_identity(),bitdx_v2_authority.check_atomic_fee_v1_identity_commit(),
 bitdx_v2_authority.read_atomic_fee_v1_outcome(text,bigint,text,text,bigint,bytea,bytea),
 bitdx_v2_authority.read_atomic_fee_v1_publication(text,bigint,text,bigint,bytea,bigint),
 bitdx_v2_authority.execute_atomic_fee_owner_mode_v1(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
