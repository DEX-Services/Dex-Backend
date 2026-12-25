-- REVIEW CANDIDATE ONLY. Exact fresh BI2X singleton exit parity successor.
-- Derived from actual stock final exit source ad1b94cd and actual committed
-- BI2X native opening 7b9ba5a0866027619d8a36d09ee615549e721aae.
-- No installation, seed, custody transfer, role or grant here. This hard
-- review-stop must remain until exact full native/peer role and proof review.
BEGIN;
DO $review_stop$ BEGIN RAISE EXCEPTION 'UNMOUNTED BI2X EXIT SOURCE, REVIEW REQUIRED'; END $review_stop$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
-- Independently review exact original opening procedure bodies before replacing
-- only the five live-residual/publication projections. No stock procedure changed.
DO $opening_pin$
BEGIN
 IF (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.bi2x_atomic_v4_source_image(bitdx_v2_authority.bi2x_atomic_v4_scope,bytea)')) IS DISTINCT FROM 'bf65d967efd9381c04423bda7d38b45b0232c89bdee909dad091f124fba2aa3e'
 OR (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.bi2x_atomic_v4_check_custody(bitdx_v2_authority.bi2x_atomic_v4_custody)')) IS DISTINCT FROM 'a0dedefde2433f9507f1f14069bed6fd00e3dcaf8080be44657b1bf01b078edc'
 OR (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.bi2x_atomic_v4_apply_leg(text,text,text,text,bigint,bigint)')) IS DISTINCT FROM '27cc1902aa7f03ea2798e7a14ff893316a9703c521e02e70b2b93a796503965a'
 OR (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.execute_bi2x_atomic_owner_mode_v4(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea)')) IS DISTINCT FROM 'b2638a2e9f0bf3bb391217626fc6f688cb9a2c79bf657e8df2a9234a0708e799'
 OR (SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') FROM pg_catalog.pg_proc p
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.read_bi2x_atomic_v4_publication_v1(text,bigint,text,bigint,bytea,bigint)')) IS DISTINCT FROM 'a25673cdfb9dbad9850aaa2a2a951ef6b574fb61849edfe2c30072c2d591ccc3'
 THEN RAISE EXCEPTION 'exact committed BI2X opening source prerequisite required' USING ERRCODE='P8701'; END IF;
END $opening_pin$;
LOCK TABLE bitdx_v2_authority.bi2x_atomic_v4_scope,bitdx_v2_authority.bi2x_atomic_v4_custody,bitdx_v2_authority.bi2x_atomic_v4_checkpoint,bitdx_v2_authority.bi2x_mode_plan_intake_v4,bitdx_v2_authority.bi2x_atomic_v4_mark_proof,bitdx_v2_authority.bi2x_atomic_v4_orders,bitdx_v2_authority.bi2x_atomic_v4_lots,bitdx_v2_authority.bi2x_atomic_v4_outcomes,bitdx_v2_authority.bi2x_atomic_v4_receipts,bitdx_v2_authority.bi2x_atomic_v4_outbox,bitdx_v2_authority.bi2x_atomic_v4_witness,bitdx_v2_authority.ordinary_hold_leases_v1 IN ACCESS EXCLUSIVE MODE;
DO $fresh_exit$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_scope WHERE active)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_custody)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_checkpoint)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_mode_plan_intake_v4)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_mark_proof)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol='BI2X-BI2XUSD' AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp()) OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_orders)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_lots) OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes)
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_receipts) OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_outbox) OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_witness)
 THEN RAISE EXCEPTION 'fresh quiescent dedicated exit schema required' USING ERRCODE='P8701'; END IF;
END $fresh_exit$;

-- Separate independently prefunded same-contract clearing custody, never
-- enrolled in trader custody. Initial principal must equal actual separately
-- evidenced funding. The normal executor never inserts or refills rows.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_clearing(
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 asset text NOT NULL CHECK(asset='BI2XUSD'),custody_lane text NOT NULL CHECK(custody_lane='BI2X_CLEARING'),
 owner_id text NOT NULL UNIQUE,custody_ref text NOT NULL UNIQUE,
 independent_funding_evidence_ref text NOT NULL UNIQUE,
 independent_clearing_approval_ref text NOT NULL,approved_until timestamptz NOT NULL,active boolean NOT NULL,
 funded_raw bigint NOT NULL CHECK(funded_raw>0),principal_raw bigint NOT NULL CHECK(principal_raw>=0 AND principal_raw<=funded_raw),
 surplus_raw bigint NOT NULL CHECK(surplus_raw>=0 AND (surplus_raw=0 OR principal_raw=funded_raw)),
 version bigint NOT NULL CHECK(version>0), CHECK(principal_raw::numeric+surplus_raw<=9223372036854775807),
 CHECK(owner_id<>'' AND custody_ref<>'' AND independent_funding_evidence_ref<>'' AND independent_clearing_approval_ref<>''),
 PRIMARY KEY(release_ref,release_epoch,symbol),FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope
);
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_clearing_owner()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $owners$
BEGIN
 IF TG_TABLE_NAME='bi2x_atomic_v4_clearing' THEN
  IF TG_OP='DELETE' THEN RAISE EXCEPTION 'dedicated clearing cannot be removed' USING ERRCODE='P8701'; END IF;
  IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_custody c WHERE c.owner_id=NEW.owner_id OR c.custody_ref=NEW.custody_ref OR c.independent_funding_evidence_ref=NEW.independent_funding_evidence_ref)
  THEN RAISE EXCEPTION 'dedicated trader/clearing source overlap' USING ERRCODE='P8701'; END IF;
  IF TG_OP='INSERT' AND (NEW.version<>1 OR NEW.principal_raw<>NEW.funded_raw OR NEW.surplus_raw<>0)
  THEN RAISE EXCEPTION 'independent clearing allocation must equal original funding' USING ERRCODE='P8701'; END IF;
  IF TG_OP='UPDATE' AND ((to_jsonb(NEW)-'principal_raw'-'surplus_raw'-'version'-'active') IS DISTINCT FROM (to_jsonb(OLD)-'principal_raw'-'surplus_raw'-'version'-'active')
  OR (NEW.active AND NOT OLD.active) OR ((NEW.principal_raw,NEW.surplus_raw) IS DISTINCT FROM (OLD.principal_raw,OLD.surplus_raw) AND NEW.version<>OLD.version+1)
  OR (NEW.version<>OLD.version AND NEW.version<>OLD.version+1))
  THEN RAISE EXCEPTION 'nonmonotonic clearing update' USING ERRCODE='P8701'; END IF;
 ELSE
  IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_clearing c WHERE c.owner_id=NEW.owner_id OR c.custody_ref=NEW.custody_ref OR c.independent_funding_evidence_ref=NEW.independent_funding_evidence_ref)
  THEN RAISE EXCEPTION 'dedicated clearing cannot be a trader' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN NEW;
END $owners$;
CREATE TRIGGER bi2x_atomic_v4_clearing_owner BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_clearing FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_clearing_owner();
CREATE TRIGGER bi2x_atomic_v4_trader_owner BEFORE INSERT OR UPDATE ON bitdx_v2_authority.bi2x_atomic_v4_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_clearing_owner();
-- Actual immutable common funding claim, whose existing selector recognizes BI2X_CLEARING.
CREATE TRIGGER bi2x_atomic_v4_clear_global_funding BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_clearing FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_dedicated_funding_claim_v1();

CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_clearing_digest(c bitdx_v2_authority.bi2x_atomic_v4_clearing)
RETURNS bytea LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $digest$
 SELECT sha256(convert_to(jsonb_build_object('custodyLane',c.custody_lane,'asset',c.asset,'releaseRef',c.release_ref,'releaseEpoch',c.release_epoch,'symbol',c.symbol,
 'ownerId',c.owner_id,'custodyRef',c.custody_ref,'version',c.version,'fundedRaw',c.funded_raw,'principalRaw',c.principal_raw,
 'surplusRaw',c.surplus_raw,'fundingRef',c.independent_funding_evidence_ref,'approvalRef',c.independent_clearing_approval_ref)::text,'UTF8'))
$digest$;

-- Canonical plan and original independently supplied role-separated signed
-- proofs are retained by the separately admitted owner. Scope/roles aren't
-- selected by mutable request headers. No proof rows created by executor.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_exit_intake(
 action_ref text PRIMARY KEY,effect_id text NOT NULL UNIQUE,kind text NOT NULL CHECK(kind IN('CANCEL','WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE')),
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),
 checkpoint_ref text NOT NULL,observed_unix bigint NOT NULL CHECK(observed_unix>0),expires_unix bigint NOT NULL CHECK(expires_unix>observed_unix),
 mark_digest bytea CHECK((kind='CANCEL' AND mark_digest IS NULL) OR (kind<>'CANCEL' AND mark_digest IS NOT NULL AND octet_length(mark_digest)=32)),
 approval_ref text NOT NULL,approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),approved_until timestamptz NOT NULL,
 plan_bytes bytea NOT NULL CHECK(octet_length(plan_bytes) BETWEEN 1 AND 32768),
 plan_digest bytea NOT NULL UNIQUE CHECK(plan_digest=sha256(plan_bytes)),
 proof_bytes bytea NOT NULL CHECK(octet_length(proof_bytes) BETWEEN 1 AND 8192),proof_digest bytea NOT NULL CHECK(proof_digest=sha256(proof_bytes)),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.bi2x_atomic_v4_scope
);
-- Actual independent standing mark evidence for price-sensitive closes only.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_atomic_v4_exit_intake,
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 mark_bytes bytea NOT NULL CHECK(octet_length(mark_bytes) BETWEEN 1 AND 8192),
 mark_digest bytea NOT NULL CHECK(mark_digest=sha256(convert_to('BITDX_FUTURES_BI2X_ATOMIC_NATIVE_MARK_V1'||chr(10),'UTF8')||mark_bytes)),
 mark_signer_ref text NOT NULL CHECK(mark_signer_ref<>''),mark_key_digest bytea NOT NULL CHECK(octet_length(mark_key_digest)=32),
 mark_signature bytea NOT NULL CHECK(octet_length(mark_signature)=64),reader_lease_digest bytea NOT NULL CHECK(octet_length(reader_lease_digest)=32),
 independent_mark_evidence_ref text NOT NULL CHECK(independent_mark_evidence_ref<>''),approved_until timestamptz NOT NULL
);
CREATE TRIGGER bi2x_atomic_v4_exit_mark_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_exit_receipts(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_atomic_v4_exit_intake,effect_id text NOT NULL UNIQUE,
 plan_digest bytea NOT NULL,receipt_bytes bytea NOT NULL CHECK(octet_length(receipt_bytes) BETWEEN 1 AND 8192),
 receipt_digest bytea NOT NULL CHECK(receipt_digest=sha256(receipt_bytes)),tx_id xid8 NOT NULL,
 kind text NOT NULL CHECK(kind IN('CANCEL','WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE')),qty_raw bigint NOT NULL CHECK(qty_raw>0),
 cancel_order_id text,cancel_version_before bigint,cancel_version_after bigint,cancel_held_released bigint,
 long_lot_id text,short_lot_id text,long_close_order_ref text UNIQUE,short_close_order_ref text UNIQUE,trade_id text UNIQUE,
 long_pnl_raw bigint,short_pnl_raw bigint,long_held_released bigint,short_held_released bigint,
 pool_principal_before bigint,pool_principal_after bigint,pool_surplus_before bigint,pool_surplus_after bigint,pool_version_after bigint,
 CHECK((kind='CANCEL' AND cancel_order_id IS NOT NULL AND cancel_version_before IS NOT NULL AND cancel_version_before>0 AND cancel_version_after IS NOT NULL AND cancel_version_after=cancel_version_before+1 AND cancel_held_released IS NOT NULL AND cancel_held_released>0
 AND long_lot_id IS NULL AND short_lot_id IS NULL AND long_close_order_ref IS NULL AND short_close_order_ref IS NULL AND trade_id IS NULL
 AND long_pnl_raw IS NULL AND short_pnl_raw IS NULL AND long_held_released IS NULL AND short_held_released IS NULL AND pool_principal_before IS NULL AND pool_principal_after IS NULL AND pool_surplus_before IS NULL AND pool_surplus_after IS NULL AND pool_version_after IS NULL)
 OR (kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE') AND cancel_order_id IS NULL AND cancel_version_before IS NULL AND cancel_version_after IS NULL AND cancel_held_released IS NULL
 AND long_lot_id IS NOT NULL AND short_lot_id IS NOT NULL AND long_lot_id<>short_lot_id AND long_close_order_ref IS NOT NULL AND short_close_order_ref IS NOT NULL
 AND long_close_order_ref<>short_close_order_ref AND trade_id IS NOT NULL AND long_pnl_raw IS NOT NULL AND short_pnl_raw IS NOT NULL
 AND long_held_released IS NOT NULL AND short_held_released IS NOT NULL AND long_held_released>0 AND short_held_released>0 AND pool_principal_before IS NOT NULL AND pool_principal_after IS NOT NULL AND pool_surplus_before IS NOT NULL AND pool_surplus_after IS NOT NULL AND pool_version_after IS NOT NULL AND pool_principal_before>=0 AND pool_principal_after>=0 AND pool_surplus_before>=0 AND pool_surplus_after>=0 AND pool_version_after>1
 AND long_pnl_raw::numeric+short_pnl_raw+pool_principal_after::numeric-pool_principal_before+pool_surplus_after::numeric-pool_surplus_before=0))
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_consumed_lots(
 lot_id text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_atomic_v4_lots,action_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_atomic_v4_exit_receipts DEFERRABLE INITIALLY DEFERRED,
 lot_version bigint NOT NULL CHECK(lot_version>0),tx_id xid8 NOT NULL
);
-- Original opening lot is immutable. A nonfinal slice records exact
-- current-before/current-after atoms; final consumes the exact residual
-- through the established whole-close path.
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_lot_slices(
 lot_id text NOT NULL REFERENCES bitdx_v2_authority.bi2x_atomic_v4_lots,
 action_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_atomic_v4_exit_receipts DEFERRABLE INITIALLY DEFERRED,
 version_before bigint NOT NULL CHECK(version_before>0),version_after bigint NOT NULL CHECK(version_after=version_before+1),
 qty_before bigint NOT NULL,qty_after bigint NOT NULL CHECK(qty_after>0 AND qty_after<qty_before),
 basis_before bigint NOT NULL,basis_after bigint NOT NULL CHECK(basis_after>0 AND basis_after<basis_before),
 risk_before bigint NOT NULL,risk_after bigint NOT NULL CHECK(risk_after>0 AND risk_after<risk_before),
 fee_before bigint NOT NULL,fee_after bigint NOT NULL CHECK(fee_after>=0 AND fee_after<=fee_before),
 tx_id xid8 NOT NULL,
 PRIMARY KEY(lot_id,version_after),UNIQUE(lot_id,action_ref),
 CHECK(basis_before-basis_after=div(basis_before::numeric*(qty_before-qty_after),qty_before)),
 CHECK(risk_before-risk_after=div(risk_before::numeric*(qty_before-qty_after),qty_before)),
 CHECK(fee_before-fee_after=div(fee_before::numeric*(qty_before-qty_after),qty_before))
);
CREATE TRIGGER bi2x_atomic_v4_lot_slices_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_lot_slices FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE VIEW bitdx_v2_authority.bi2x_atomic_v4_live_lots AS
 SELECT l.lot_id,l.origin_order_id,l.effect_id,l.release_ref,l.release_epoch,l.symbol,l.owner_id,l.side,
 coalesce(z.qty_after,l.qty_raw) qty_raw,l.entry_price_raw,coalesce(z.basis_after::numeric,l.entry_notional_raw) entry_notional_raw,
 coalesce(z.risk_after,l.risk_raw) risk_raw,coalesce(z.fee_after,l.fee_raw) fee_raw,coalesce(z.version_after,l.version) version
 FROM bitdx_v2_authority.bi2x_atomic_v4_lots l
 LEFT JOIN LATERAL (SELECT x.* FROM bitdx_v2_authority.bi2x_atomic_v4_lot_slices x WHERE x.lot_id=l.lot_id ORDER BY version_after DESC LIMIT 1) z ON true
 WHERE NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_consumed_lots x WHERE x.lot_id=l.lot_id);
REVOKE ALL ON TABLE bitdx_v2_authority.bi2x_atomic_v4_lot_slices,bitdx_v2_authority.bi2x_atomic_v4_live_lots FROM PUBLIC;

CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_exit_outbox(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_atomic_v4_exit_receipts,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 dispatch_no bigint NOT NULL CHECK(dispatch_no>0),destination text NOT NULL,grant_epoch bigint NOT NULL,
 plan_digest bytea NOT NULL,outcome_digest bytea NOT NULL,event_bytes bytea NOT NULL CHECK(octet_length(event_bytes) BETWEEN 1 AND 16384),
 event_digest bytea NOT NULL CHECK(event_digest=sha256(event_bytes)),tx_id xid8 NOT NULL,UNIQUE(release_ref,release_epoch,symbol,dispatch_no)
);
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_exit_witness(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.bi2x_atomic_v4_exit_receipts,plan_digest bytea NOT NULL,outcome_digest bytea NOT NULL,tx_id xid8 NOT NULL,
 pre_source_seq bigint NOT NULL,pre_book_seq bigint NOT NULL,pre_source_digest bytea NOT NULL,pre_book_digest bytea NOT NULL,
 post_source_seq bigint NOT NULL,post_book_seq bigint NOT NULL,post_source_bytes bytea NOT NULL,post_book_bytes bytea NOT NULL,
 post_source_digest bytea NOT NULL CHECK(post_source_digest=sha256(post_source_bytes)),post_book_digest bytea NOT NULL CHECK(post_book_digest=sha256(post_book_bytes)),
 CHECK(post_source_seq=pre_source_seq+1 AND post_book_seq BETWEEN pre_book_seq AND pre_book_seq+1)
);
CREATE TRIGGER bi2x_atomic_v4_exit_intake_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_exit_intake FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_exit_receipts_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_exit_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_consumed_lots_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_consumed_lots FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_exit_outbox_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_exit_outbox FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER bi2x_atomic_v4_exit_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_exit_witness FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE OR REPLACE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_source_image(s bitdx_v2_authority.bi2x_atomic_v4_scope,book_digest bytea)
RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE raw bytea; custody jsonb; positions jsonb; effects jsonb; outcomes jsonb; outbox jsonb;
BEGIN
 IF ((SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_custody c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch))+(SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_clearing c WHERE (c.release_ref,c.release_epoch)=(s.release_ref,s.release_epoch)))>4096
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol))>1024
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts e JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake q USING(action_ref) WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol))+(SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_receipts r JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts e JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake q USING(action_ref) WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol))+(SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes o JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_exit_outbox e WHERE (e.release_ref,e.release_epoch,e.symbol)=(s.release_ref,s.release_epoch,s.symbol))+(SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol))>2048
 THEN RAISE EXCEPTION 'dedicated source exceeds bounded recovery' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('ownerId',c.owner_id,'custodyRef',c.custody_ref,'version',c.revision,'custodySha256',encode(c.digest,'hex')) ORDER BY c.owner_id),'[]'::jsonb) INTO custody
 FROM (SELECT x.owner_id,x.custody_ref,x.revision,bitdx_v2_authority.bi2x_atomic_v4_custody_digest(x) digest FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch)=(s.release_ref,s.release_epoch)
 UNION ALL SELECT y.owner_id,y.custody_ref,y.version,bitdx_v2_authority.bi2x_atomic_v4_clearing_digest(y) FROM bitdx_v2_authority.bi2x_atomic_v4_clearing y WHERE (y.release_ref,y.release_epoch)=(s.release_ref,s.release_epoch)) c;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.lot_id,'account',l.owner_id,'side',l.side,'qtyRaw',l.qty_raw,'entryPriceRaw',l.entry_price_raw,
 'entryNotionalRaw',l.entry_notional_raw,'riskRaw',l.risk_raw,'feeRaw',l.fee_raw,'version',l.version,'originOrderId',l.origin_order_id) ORDER BY l.lot_id),'[]'::jsonb) INTO positions
 FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',r.effect_id,'planSha256',encode(r.plan_digest,'hex'),'receiptSha256',encode(r.receipt_digest,'hex')) ORDER BY r.effect_id),'[]'::jsonb) INTO effects
 FROM (SELECT r.effect_id,r.plan_digest,r.receipt_digest FROM bitdx_v2_authority.bi2x_atomic_v4_receipts r JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.effect_id,e.plan_digest,e.receipt_digest FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts e JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake q USING(action_ref)
 WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol)) r;
 SELECT coalesce(jsonb_agg(jsonb_build_object('planSha256',encode(o.plan_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex')) ORDER BY o.ref,o.plan_digest),'[]'::jsonb) INTO outcomes
 FROM (SELECT o.plan_ref ref,o.plan_digest,o.outcome_digest FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes o JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.action_ref,e.plan_digest,e.receipt_digest FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts e JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake q USING(action_ref)
 WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 SELECT coalesce(jsonb_agg(jsonb_build_object('planSha256',encode(o.plan_digest,'hex'),'eventSha256',encode(o.event_digest,'hex')) ORDER BY o.dispatch_no),'[]'::jsonb) INTO outbox
 FROM (SELECT o.dispatch_no,o.plan_digest,o.event_digest FROM bitdx_v2_authority.bi2x_atomic_v4_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.dispatch_no,e.plan_digest,e.event_digest FROM bitdx_v2_authority.bi2x_atomic_v4_exit_outbox e WHERE (e.release_ref,e.release_epoch,e.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 raw:=convert_to(jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',s.release_ref,'releaseEpoch',s.release_epoch,'symbol',s.symbol,
 'writerId',s.writer_id,'writerGeneration',s.generation,'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'bookSha256',encode(book_digest,'hex'),
 'custody',custody,'positions',positions,'effects',effects,'outcomes',outcomes,'outbox',outbox)::text,'UTF8');
 IF octet_length(raw)>1048576 THEN RAISE EXCEPTION 'dedicated source byte boundary' USING ERRCODE='P8701'; END IF;
 RETURN raw;
END $image$;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_check_custody(c bitdx_v2_authority.bi2x_atomic_v4_custody)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $custody$
DECLARE known numeric;
BEGIN
 SELECT coalesce(sum(o.risk_raw::numeric+o.fee_raw),0)+
 (SELECT coalesce(sum(l.risk_raw::numeric+l.fee_raw),0) FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots l
 WHERE (l.release_ref,l.release_epoch,l.owner_id)=(c.release_ref,c.release_epoch,c.owner_id))
 INTO known FROM bitdx_v2_authority.bi2x_atomic_v4_orders o
 WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(c.release_ref,c.release_epoch,c.owner_id,'OPEN');
 IF known<>c.held_raw OR c.total_raw<c.held_raw OR c.held_raw<0 THEN RAISE EXCEPTION 'dedicated held custody not reconciled' USING ERRCODE='P8701'; END IF;
END $custody$;
-- Current stored native order is consumed at exact quantity/price. No funds
-- leave dedicated custody on opening, no opposite lot is permitted.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_apply_leg(oid text,fill_id text,trade text,evidence text,q bigint,px bigint)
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
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol,l.owner_id)=(o.release_ref,o.release_epoch,o.symbol,o.owner_id) AND l.side<>o.side)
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
CREATE OR REPLACE FUNCTION bitdx_v2_authority.execute_bi2x_atomic_owner_mode_v4(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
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
 OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol,l.owner_id)=(rel,ep,book,p.account_id) AND l.side<>side_arg)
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
    OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots l WHERE (l.release_ref,l.release_epoch,l.symbol,l.owner_id)=(rel,ep,book,m.owner_id) AND l.side<>m.side)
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
CREATE OR REPLACE FUNCTION bitdx_v2_authority.read_bi2x_atomic_v4_publication_v1(rel text,ep bigint,book text,grant_gen bigint,grant_hash bytea,dispatch bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $publication$
DECLARE g bitdx_v2_authority.bi2x_atomic_v4_publication_grants%ROWTYPE; o record;
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' OR session_user<>'bitdx_futures_bi2x_atomic_publication_caller' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'on' OR grant_hash IS NULL OR octet_length(grant_hash)<>32 OR dispatch IS NULL OR dispatch<1
 THEN RAISE EXCEPTION 'dedicated publication reader required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO g FROM bitdx_v2_authority.bi2x_atomic_v4_publication_grants x WHERE (x.release_ref,x.release_epoch,x.symbol,x.grant_epoch,x.grant_digest)=(rel,ep,book,grant_gen,grant_hash)
 AND x.publisher_role=session_user AND x.active AND x.expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'current publication grant required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT o FROM (SELECT release_ref,release_epoch,symbol,dispatch_no,destination,grant_epoch,plan_digest,outcome_digest,event_bytes,event_digest FROM bitdx_v2_authority.bi2x_atomic_v4_outbox UNION ALL SELECT release_ref,release_epoch,symbol,dispatch_no,destination,grant_epoch,plan_digest,outcome_digest,event_bytes,event_digest FROM bitdx_v2_authority.bi2x_atomic_v4_exit_outbox) x WHERE (x.release_ref,x.release_epoch,x.symbol,x.dispatch_no,x.destination,x.grant_epoch)=(rel,ep,book,dispatch,g.destination,grant_gen)
 AND x.event_digest=sha256(x.event_bytes);
 IF NOT FOUND THEN RAISE EXCEPTION 'original publication event unavailable' USING ERRCODE='P8701'; END IF;
 RETURN jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'dispatchNo',dispatch,'destination',o.destination,
 'grantEpoch',grant_gen,'planSha256',encode(o.plan_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex'),
 'eventSha256',encode(o.event_digest,'hex'),'eventBytes',replace(encode(o.event_bytes,'base64'),E'\n',''));
END $publication$;
-- Existing global effect registry only, no stock custody/state reads.
CREATE FUNCTION bitdx_v2_authority.claim_bi2x_exit_effect_identity_v4()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $global_effect$
BEGIN
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(NEW.effect_id,'EXIT',pg_current_xact_id()); RETURN NEW;
END $global_effect$;
CREATE TRIGGER bi2x_atomic_v4_exit_global_effect BEFORE INSERT ON bitdx_v2_authority.bi2x_atomic_v4_exit_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.claim_bi2x_exit_effect_identity_v4();
REVOKE ALL ON FUNCTION bitdx_v2_authority.claim_bi2x_exit_effect_identity_v4() FROM PUBLIC;
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_exit_instruction_refs(instruction_ref text PRIMARY KEY,action_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_atomic_v4_exit_receipts DEFERRABLE INITIALLY DEFERRED);
CREATE TRIGGER bi2x_atomic_v4_exit_instruction_refs_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_exit_instruction_refs FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE TYPE bitdx_v2_authority.bi2x_atomic_v4_exit_leg AS (
 owner_id text,order_id text,lot_id text,side text,version bigint,qty_raw bigint,risk_raw bigint,fee_raw bigint,entry_notional_raw bigint,
 policy_ref text,policy_digest bytea,custody_ref text,custody_digest bytea,custody_version bigint,total_before numeric,held_before numeric
);
-- Exact current native order/lot, owner, custody and policy CAS. Whole lot
-- only; a cancellation releases only actual remaining order risk/fee.
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_exit_leg_v1(rel text,ep bigint,book text,raw jsonb,expected_side text,whole boolean)
RETURNS bitdx_v2_authority.bi2x_atomic_v4_exit_leg LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
DECLARE o bitdx_v2_authority.bi2x_atomic_v4_orders%ROWTYPE; l bitdx_v2_authority.bi2x_atomic_v4_lots%ROWTYPE;
 c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE; p bitdx_v2_authority.bi2x_atomic_v4_policy%ROWTYPE;
 result bitdx_v2_authority.bi2x_atomic_v4_exit_leg;
BEGIN
 IF jsonb_typeof(raw) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(raw))<>16 OR NOT(raw ?& ARRAY['ownerId','orderId','lotId','side','version','qtyRaw','riskRaw','feeRaw','entryNotionalRaw','custodyRef','custodyVersion','custodySha256','policyRef','policySha256','instructionRef','limitRaw'])
 THEN RAISE EXCEPTION 'exact dedicated exit leg required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO o FROM bitdx_v2_authority.bi2x_atomic_v4_orders x WHERE (x.order_id,x.release_ref,x.release_epoch,x.symbol,x.owner_id)=(raw->>'orderId',rel,ep,book,raw->>'ownerId') FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact native opening lineage unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO c FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(rel,ep,o.owner_id) FOR UPDATE;
 IF NOT FOUND OR c.revision=9223372036854775807 OR (c.custody_ref,c.revision::text,encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex'))
 IS DISTINCT FROM (raw->>'custodyRef',raw->>'custodyVersion',raw->>'custodySha256')
 THEN RAISE EXCEPTION 'exact current dedicated custody required' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(c);
 SELECT * INTO p FROM bitdx_v2_authority.bi2x_atomic_v4_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref)=(rel,ep,book,o.policy_ref)
 AND x.policy_digest=o.policy_digest AND x.active AND x.approved_until>clock_timestamp() AND x.maker_rate=0 AND x.taker_rate=0 FOR SHARE;
 IF NOT FOUND OR (p.policy_ref,encode(p.policy_digest,'hex')) IS DISTINCT FROM (raw->>'policyRef',raw->>'policySha256')
 THEN RAISE EXCEPTION 'current exact independent zero-fee exit policy required' USING ERRCODE='P8701'; END IF;
 IF whole THEN
  SELECT * INTO l FROM bitdx_v2_authority.bi2x_atomic_v4_lots x WHERE (x.lot_id,x.origin_order_id,x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.side)
  =(raw->>'lotId',o.order_id,rel,ep,book,o.owner_id,expected_side)
  AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_consumed_lots z WHERE z.lot_id=x.lot_id) FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'exact unconsumed opening lot required' USING ERRCODE='P8701'; END IF;
  SELECT * INTO l FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots x WHERE x.lot_id=raw->>'lotId';
  IF NOT FOUND OR (l.version::text,l.qty_raw::text,l.risk_raw::text,l.fee_raw::text,l.entry_notional_raw::text,l.side)
  IS DISTINCT FROM (raw->>'version',raw->>'qtyRaw',raw->>'riskRaw',raw->>'feeRaw',raw->>'entryNotionalRaw',raw->>'side')
  THEN RAISE EXCEPTION 'exact unconsumed full lot required' USING ERRCODE='P8701'; END IF;
  result:=ROW(o.owner_id,o.order_id,l.lot_id,l.side,l.version,l.qty_raw,l.risk_raw,l.fee_raw,l.entry_notional_raw::bigint,p.policy_ref,p.policy_digest,c.custody_ref,bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),c.revision,c.total_raw,c.held_raw);
 ELSE
  IF o.state<>'OPEN' OR o.time_in_force<>'GTC' OR o.version=9223372036854775807
  OR (o.side,o.version::text,o.remaining_raw::text,o.risk_raw::text,o.fee_raw::text)
  IS DISTINCT FROM (raw->>'side',raw->>'version',raw->>'qtyRaw',raw->>'riskRaw',raw->>'feeRaw')
  OR raw->>'lotId' IS DISTINCT FROM '' OR raw->>'entryNotionalRaw' IS DISTINCT FROM '0'
  THEN RAISE EXCEPTION 'exact current resting remainder required' USING ERRCODE='P8701'; END IF;
  result:=ROW(o.owner_id,o.order_id,'',o.side,o.version,o.remaining_raw,o.risk_raw,o.fee_raw,0,p.policy_ref,p.policy_digest,c.custody_ref,bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),c.revision,c.total_raw,c.held_raw);
 END IF;
 RETURN result;
END $leg$;

CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_check_clearing(c bitdx_v2_authority.bi2x_atomic_v4_clearing)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $clearing$
DECLARE principal numeric; surplus numeric; movement_count bigint;
BEGIN
 SELECT c.funded_raw+coalesce(sum(e.pool_principal_after::numeric-e.pool_principal_before),0),coalesce(sum(e.pool_surplus_after::numeric-e.pool_surplus_before),0),count(*)
 INTO principal,surplus,movement_count FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts e JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake q USING(action_ref)
 WHERE (q.release_ref,q.release_epoch,q.symbol)=(c.release_ref,c.release_epoch,c.symbol) AND q.kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE');
 IF (principal,surplus,movement_count+1) IS DISTINCT FROM (c.principal_raw::numeric,c.surplus_raw::numeric,c.version)
 THEN RAISE EXCEPTION 'dedicated clearing source not reconciled to original movements' USING ERRCODE='P8701'; END IF;
END $clearing$;
CREATE TABLE bitdx_v2_authority.bi2x_atomic_v4_exit_postings(
 action_ref text NOT NULL REFERENCES bitdx_v2_authority.bi2x_atomic_v4_exit_receipts DEFERRABLE INITIALLY DEFERRED,owner_id text NOT NULL,custody_ref text NOT NULL,
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,held_before numeric(38,0) NOT NULL,held_after numeric(38,0) NOT NULL,
 revision_before bigint NOT NULL CHECK(revision_before>0),revision_after bigint NOT NULL CHECK(revision_after=revision_before+1),tx_id xid8 NOT NULL,
 CHECK(total_before>=held_before AND held_before>=0 AND total_after>=held_after AND held_after>=0 AND held_after<held_before),
 PRIMARY KEY(action_ref,owner_id)
);
CREATE TRIGGER bi2x_atomic_v4_exit_postings_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_exit_postings FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_exit_posting(action text,rel text,ep bigint,leg bitdx_v2_authority.bi2x_atomic_v4_exit_leg,pnl bigint)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $posting$
DECLARE c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE; released numeric:=leg.risk_raw::numeric+leg.fee_raw;
BEGIN
 IF released<=0 OR leg.total_before+pnl<leg.held_before-released OR leg.held_before<released OR -pnl::numeric>leg.risk_raw
 THEN RAISE EXCEPTION 'dedicated exit not fully funded by authorized lot' USING ERRCODE='P8702'; END IF;
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody x SET total_raw=total_raw+pnl,held_raw=held_raw-released,revision=revision+1
 WHERE (x.release_ref,x.release_epoch,x.owner_id,x.custody_ref,x.revision,x.total_raw,x.held_raw)
 =(rel,ep,leg.owner_id,leg.custody_ref,leg.custody_version,leg.total_before,leg.held_before) RETURNING * INTO c;
 IF NOT FOUND THEN RAISE EXCEPTION 'dedicated exit custody CAS failed' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_exit_postings VALUES(action,c.owner_id,c.custody_ref,leg.total_before,c.total_raw,leg.held_before,c.held_raw,leg.custody_version,c.revision,pg_current_xact_id());
 PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(c);
END $posting$;
-- Protected fixed role and original canonical action plan. No generic
-- SQL or source callback, and no caller can create approval/custody rows.
-- Existing tagged f2CheckReduction rule: allocate floor of each current
-- remaining atom bucket times q/current quantity separately. No original
-- price recomputation or repeated initial-basis rounding. Final exact
-- residue is handled by the whole-close path.
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_partial_allocation_v1(leg bitdx_v2_authority.bi2x_atomic_v4_exit_leg,q bigint)
RETURNS bitdx_v2_authority.bi2x_atomic_v4_exit_leg LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $allocate$
DECLARE r bitdx_v2_authority.bi2x_atomic_v4_exit_leg:=leg;
BEGIN
 IF q<=0 OR q>=leg.qty_raw OR leg.version=9223372036854775807 THEN RAISE EXCEPTION 'nonfinal exact partial quantity required' USING ERRCODE='P8703'; END IF;
 r.qty_raw:=q;
 r.entry_notional_raw:=div(leg.entry_notional_raw::numeric*q,leg.qty_raw)::bigint;
 r.risk_raw:=div(leg.risk_raw::numeric*q,leg.qty_raw)::bigint;
 r.fee_raw:=div(leg.fee_raw::numeric*q,leg.qty_raw)::bigint;
 IF r.entry_notional_raw<=0 OR r.entry_notional_raw>=leg.entry_notional_raw OR r.risk_raw<=0 OR r.risk_raw>=leg.risk_raw
 OR r.fee_raw<0 OR r.fee_raw>leg.fee_raw THEN RAISE EXCEPTION 'partial basis or risk residual outside exact atom boundary' USING ERRCODE='P8702'; END IF;
 RETURN r;
END $allocate$;
CREATE FUNCTION bitdx_v2_authority.bi2x_atomic_v4_partial_slice_json(before_leg bitdx_v2_authority.bi2x_atomic_v4_exit_leg,released bitdx_v2_authority.bi2x_atomic_v4_exit_leg)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $slice$
 SELECT jsonb_build_object('lotVersionBefore',before_leg.version,'lotVersionAfter',before_leg.version+1,
 'quantityBefore',before_leg.qty_raw,'quantityClosed',released.qty_raw,'quantityAfter',before_leg.qty_raw-released.qty_raw,
 'basisBefore',before_leg.entry_notional_raw,'basisReleased',released.entry_notional_raw,'basisAfter',before_leg.entry_notional_raw-released.entry_notional_raw,
 'riskBefore',before_leg.risk_raw,'riskReleased',released.risk_raw,'riskAfter',before_leg.risk_raw-released.risk_raw,
 'feeBefore',before_leg.fee_raw,'feeReleased',released.fee_raw,'feeAfter',before_leg.fee_raw-released.fee_raw)
$slice$;

-- Mark validation is a separate conditional proof; never needed for genuine
-- safety cancellation. Go verifies original Ed25519 signatures; SQL binds
-- the exact immutable admitted mark, lease, current state and freshness.
CREATE FUNCTION bitdx_v2_authority.require_bi2x_atomic_v4_exit_mark(p bitdx_v2_authority.bi2x_atomic_v4_exit_intake,
 s bitdx_v2_authority.bi2x_atomic_v4_scope,fresh boolean)
RETURNS bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $mark$
DECLARE a bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof%ROWTYPE; r bitdx_v2_authority.bi2x_atomic_v4_reader_lease%ROWTYPE;
 d jsonb:=convert_from(p.plan_bytes,'UTF8')::jsonb; x jsonb:=d->'plan'; m jsonb;
 now_ms bigint:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;
 obs bigint; read_ms bigint; expires_ms bigint; expected_start_ms bigint; expected_end_ms bigint;
BEGIN
 IF fresh IS NULL OR p.kind NOT IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE') OR (s.release_ref,s.release_epoch,s.symbol,s.custody_lane) IS DISTINCT FROM (p.release_ref,p.release_epoch,p.symbol,'BI2X_ONLY')
 THEN RAISE EXCEPTION 'singleton BI2X mark scope required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof z WHERE z.action_ref=p.action_ref AND z.plan_digest=p.plan_digest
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
     x->>'sourceSequence',x->>'bookSequence',x->>'sourceSha256',x->>'bookSha256',encode(s.reader_policy_digest,'hex'),s.mark_signer_ref)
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
REVOKE ALL ON FUNCTION bitdx_v2_authority.require_bi2x_atomic_v4_exit_mark(bitdx_v2_authority.bi2x_atomic_v4_exit_intake,bitdx_v2_authority.bi2x_atomic_v4_scope,boolean) FROM PUBLIC;
CREATE FUNCTION bitdx_v2_authority.execute_bi2x_atomic_v4_exit_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 raw_proofs bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 mark_signer text,mark_key bytea,mark_message_hash bytea,mark_signature_hash bytea,reader_issuer_key bytea,reader_lease_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $exit$
DECLARE p bitdx_v2_authority.bi2x_atomic_v4_exit_intake%ROWTYPE; s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; ss bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;
 chk bitdx_v2_authority.bi2x_atomic_v4_checkpoint%ROWTYPE; g bitdx_v2_authority.bi2x_atomic_v4_publication_grants%ROWTYPE;
 pool bitdx_v2_authority.bi2x_atomic_v4_clearing%ROWTYPE; a bitdx_v2_authority.bi2x_atomic_v4_exit_leg; b bitdx_v2_authority.bi2x_atomic_v4_exit_leg; ar bitdx_v2_authority.bi2x_atomic_v4_exit_leg; br bitdx_v2_authority.bi2x_atomic_v4_exit_leg;
 outer_doc jsonb; d jsonb; result jsonb; proofs jsonb; cm jsonb; marked bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof%ROWTYPE;
 proof_count bigint; distinct_refs bigint; distinct_keys bigint;
 plan_hash bytea; pre_book bytea; pre_source bytea; post_book bytea; post_source bytea; result_bytes bytea; result_hash bytea; event_raw bytea;
 before_books jsonb:='{}'::jsonb; pre_s bigint; pre_b bigint; qty bigint; px bigint; exit_n numeric; lp numeric; sp numeric; net numeric;
 principal_after numeric; surplus_after numeric; pool_after numeric; decision_unix bigint; cancel_hold bigint:=0;
 close_kind boolean; partial_kind boolean; effect text; trade text:=''; cancel_id text:=''; cancel_version bigint:=0; ll text:=''; sl text:='';
 lref text:=''; sref text:=''; long_released bigint:=0; short_released bigint:=0;
BEGIN
 IF session_user<>'bitdx_futures_bi2x_atomic_exit_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR book IS DISTINCT FROM 'BI2X-BI2XUSD' OR raw_plan IS NULL OR octet_length(raw_plan) NOT BETWEEN 1 AND 32768
 OR raw_proofs IS NULL OR octet_length(raw_proofs) NOT BETWEEN 1 AND 8192 OR lease_hash IS NULL OR octet_length(lease_hash)<>32
 THEN RAISE EXCEPTION 'fixed dedicated exit executor required' USING ERRCODE='P8703'; END IF;
 outer_doc:=convert_from(raw_plan,'UTF8')::jsonb; d:=outer_doc->'plan'; proofs:=convert_from(raw_proofs,'UTF8')::jsonb; plan_hash:=sha256(raw_plan);
 IF jsonb_typeof(outer_doc) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(outer_doc))<>6
 OR NOT(outer_doc ?& ARRAY['version','custodyLane','plan','mark','markSha256','markSignature'])
 OR jsonb_typeof(d) IS DISTINCT FROM 'object' OR (outer_doc->>'version',outer_doc->>'custodyLane') IS DISTINCT FROM ('1','BI2X_ONLY')
 THEN RAISE EXCEPTION 'exact singleton BI2X exit envelope required' USING ERRCODE='P8703'; END IF;
 IF NOT(d ?& ARRAY['version','actionRef','effectId','kind','releaseRef','releaseEpoch','symbol','writerId','writerGeneration','approvalRef','approvalSha256','checkpointRef','sourceSequence','bookSequence','sourceSha256','bookSha256','observedUnix','expiresUnix','first','second','clearing','priceRaw','makerSide','tradeId','matchEvidenceRef','matchEvidenceSha256']) OR (SELECT count(*) FROM jsonb_object_keys(d))<>CASE WHEN d->>'kind'='PARTIAL_PAIRED_CLOSE' THEN 27 ELSE 26 END
 OR ((d->>'kind'='PARTIAL_PAIRED_CLOSE') IS DISTINCT FROM (d ? 'closeQtyRaw'))
 THEN RAISE EXCEPTION 'exact BI2X exit core roster required' USING ERRCODE='P8703'; END IF;
 -- Same actual serialization as held pathway and native opening before any scope lock.
 PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
 SELECT * INTO p FROM bitdx_v2_authority.bi2x_atomic_v4_exit_intake x WHERE x.action_ref=d->>'actionRef' AND x.plan_bytes=raw_plan AND x.plan_digest=plan_hash
 AND x.proof_bytes=raw_proofs AND x.proof_digest=sha256(raw_proofs)
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.kind,x.effect_id,x.approval_ref,encode(x.approval_digest,'hex'))
 =(rel,ep,book,d->>'writerId',(d->>'writerGeneration')::bigint,d->>'kind',d->>'effectId',d->>'approvalRef',d->>'approvalSha256');
 IF NOT FOUND OR (d->>'version',d->>'releaseRef',d->>'releaseEpoch',d->>'symbol',d->>'checkpointRef',d->>'observedUnix',d->>'expiresUnix')
 IS DISTINCT FROM ('4',rel,ep::text,book,p.checkpoint_ref,p.observed_unix::text,p.expires_unix::text)
 THEN RAISE EXCEPTION 'exact independently admitted exit plan/proofs required' USING ERRCODE='P8701'; END IF;
 close_kind:=p.kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE');partial_kind:=p.kind='PARTIAL_PAIRED_CLOSE'; effect:=p.effect_id;
 IF close_kind THEN
  IF jsonb_typeof(outer_doc->'mark') IS DISTINCT FROM 'object' OR p.mark_digest IS NULL
  OR outer_doc->>'markSha256' IS DISTINCT FROM encode(p.mark_digest,'hex')
  OR mark_signer IS NULL OR mark_key IS NULL OR octet_length(mark_key)<>32 OR mark_message_hash IS NULL OR octet_length(mark_message_hash)<>32
  OR mark_signature_hash IS NULL OR octet_length(mark_signature_hash)<>32 OR reader_issuer_key IS NULL OR octet_length(reader_issuer_key)<>32
  OR reader_lease_hash IS NULL OR octet_length(reader_lease_hash)<>32
  THEN RAISE EXCEPTION 'exact marked BI2X trade exit proof required' USING ERRCODE='P8701'; END IF;
 ELSE
  -- This is a release-only safety cancellation, never a price-sensitive trade.
  -- Explicit null mark/lease args, no mark row or reader dependency.
  IF outer_doc->'mark' IS DISTINCT FROM 'null'::jsonb OR outer_doc->>'markSha256' IS DISTINCT FROM '' OR outer_doc->'markSignature' IS DISTINCT FROM 'null'::jsonb
  OR p.mark_digest IS NOT NULL OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof z WHERE z.action_ref=p.action_ref)
  OR mark_signer IS NOT NULL OR mark_key IS NOT NULL OR mark_message_hash IS NOT NULL OR mark_signature_hash IS NOT NULL OR reader_issuer_key IS NOT NULL OR reader_lease_hash IS NOT NULL
  THEN RAISE EXCEPTION 'safety cancellation must not carry a mark or reader permission' USING ERRCODE='P8703'; END IF;
 END IF;
 IF jsonb_typeof(proofs) IS DISTINCT FROM 'array' OR jsonb_array_length(proofs)<>CASE WHEN close_kind THEN 5 ELSE 2 END
 THEN RAISE EXCEPTION 'exact independent exit proof roster required' USING ERRCODE='P8701'; END IF;
 SELECT count(*),count(DISTINCT x->>'signerRef'),count(DISTINCT x->>'keySha256') INTO proof_count,distinct_refs,distinct_keys FROM jsonb_array_elements(proofs) x
 WHERE jsonb_typeof(x)='object' AND (SELECT count(*) FROM jsonb_object_keys(x))=5 AND x ?& ARRAY['role','ownerId','signerRef','keySha256','signature']
 AND coalesce(x->>'signerRef','')<>'' AND coalesce(x->>'keySha256','') ~ '^[a-f0-9]{64}$' AND octet_length(decode(x->>'signature','base64'))=64
 AND x->>'signerRef'<>checkpoint_signer AND x->>'keySha256'<>encode(checkpoint_key,'hex');
 IF proof_count<>jsonb_array_length(proofs) OR distinct_refs<>proof_count OR distinct_keys<>proof_count
 OR (proofs->0->>'role',proofs->0->>'ownerId') IS DISTINCT FROM (CASE WHEN close_kind THEN 'LONG' ELSE 'OWNER' END,d->'first'->>'ownerId')
 OR (close_kind AND ((proofs->1->>'role',proofs->1->>'ownerId') IS DISTINCT FROM ('SHORT',d->'second'->>'ownerId')
 OR (proofs->2->>'role',proofs->2->>'ownerId') IS DISTINCT FROM ('POLICY','')
 OR (proofs->3->>'role',proofs->3->>'ownerId') IS DISTINCT FROM ('CLEARING',d->'clearing'->>'ownerId')
 OR (proofs->4->>'role',proofs->4->>'ownerId') IS DISTINCT FROM ('MATCH','')))
 OR (NOT close_kind AND (proofs->1->>'role',proofs->1->>'ownerId') IS DISTINCT FROM ('POLICY',''))
 THEN RAISE EXCEPTION 'independent fixed exit signer scope mismatch' USING ERRCODE='P8701'; END IF;
 SELECT * INTO chk FROM bitdx_v2_authority.bi2x_atomic_v4_checkpoint x WHERE x.checkpoint_ref=d->>'checkpointRef'
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation)=(rel,ep,book,p.writer_id,p.generation)
 AND (x.independent_signer_ref,x.signer_public_key_digest,x.signed_manifest_digest,sha256(x.signature_bytes))
 IS NOT DISTINCT FROM (checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash);
 IF NOT FOUND THEN RAISE EXCEPTION 'original independent exit checkpoint unavailable' USING ERRCODE='P8701'; END IF;
 cm:=convert_from(chk.signed_manifest_bytes,'UTF8')::jsonb;
 IF cm->>'custodyLane' IS DISTINCT FROM 'BI2X_ONLY'
 OR (cm->>'version',cm->>'checkpointRef',cm->>'releaseRef',cm->>'releaseEpoch',cm->>'symbol',cm->>'writerId',cm->>'writerGeneration',
 cm->>'sourceSequence',cm->>'bookSequence',cm->>'sourceSha256',cm->>'bookSha256')
 IS DISTINCT FROM ('4',chk.checkpoint_ref,rel,ep::text,book,p.writer_id,p.generation::text,chk.source_seq::text,chk.book_seq::text,encode(chk.source_digest,'hex'),encode(chk.book_digest,'hex'))
 OR (cm->>'sourceSequence',cm->>'bookSequence',cm->>'sourceSha256',cm->>'bookSha256') IS DISTINCT FROM (d->>'sourceSequence',d->>'bookSequence',d->>'sourceSha256',d->>'bookSha256')
 OR coalesce(cm->>'observedUnix','') !~ '^[1-9][0-9]{0,11}$' OR coalesce(cm->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR coalesce(d->>'observedUnix','') !~ '^[1-9][0-9]{0,11}$' OR coalesce(d->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR (cm->>'observedUnix')::bigint>(d->>'observedUnix')::bigint OR (cm->>'expiresUnix')::bigint<(d->>'expiresUnix')::bigint
 OR extract(epoch FROM chk.approved_until)<>(cm->>'expiresUnix')::bigint
 THEN RAISE EXCEPTION 'independent exit checkpoint exact binding failed' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol FOR UPDATE;
 SELECT * INTO s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exclusive current dedicated exit writer required' USING ERRCODE='P8701'; END IF;
 IF close_kind THEN
  marked:=bitdx_v2_authority.require_bi2x_atomic_v4_exit_mark(p,s,false);
  IF (marked.mark_signer_ref,marked.mark_key_digest,marked.mark_digest,sha256(marked.mark_signature)) IS DISTINCT FROM (mark_signer,mark_key,mark_message_hash,mark_signature_hash)
  OR (s.reader_issuer_key_digest,marked.reader_lease_digest) IS DISTINCT FROM (reader_issuer_key,reader_lease_hash)
  OR marked.mark_signer_ref=chk.independent_signer_ref OR marked.mark_key_digest=chk.signer_public_key_digest OR s.reader_issuer_key_digest=chk.signer_public_key_digest
  OR EXISTS(SELECT FROM jsonb_array_elements(proofs) x WHERE x->>'signerRef'=marked.mark_signer_ref
       OR x->>'keySha256' IN(encode(marked.mark_key_digest,'hex'),encode(s.reader_issuer_key_digest,'hex')))
  THEN RAISE EXCEPTION 'independent BI2X trade exit mark signature mismatch' USING ERRCODE='P8701'; END IF;
 END IF;
 SELECT e.receipt_bytes INTO result_bytes FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts e JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_witness w USING(action_ref)
 WHERE e.action_ref=p.action_ref AND e.effect_id=p.effect_id AND e.plan_digest=plan_hash AND e.receipt_digest=sha256(e.receipt_bytes)
 AND (w.plan_digest,w.outcome_digest,w.tx_id)=(e.plan_digest,e.receipt_digest,e.tx_id);
 IF FOUND THEN RETURN result_bytes; END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts WHERE action_ref=p.action_ref OR effect_id=p.effect_id)
 OR (p.writer_id,p.generation) IS DISTINCT FROM (writer,gen) OR p.approved_until<=clock_timestamp() OR chk.approved_until<=clock_timestamp()
 OR (d->>'observedUnix')::bigint>extract(epoch FROM clock_timestamp()) OR (d->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp())
 OR (d->>'expiresUnix')::bigint<=(d->>'observedUnix')::bigint OR extract(epoch FROM p.approved_until)<(d->>'expiresUnix')::bigint
 THEN RAISE EXCEPTION 'current exact exit plan unavailable or unresolved' USING ERRCODE='P8701'; END IF;
 IF close_kind THEN PERFORM bitdx_v2_authority.require_bi2x_atomic_v4_exit_mark(p,s,true); END IF;
 pre_s:=s.source_seq;pre_b:=s.book_seq;pre_book:=bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,book,pre_b);
 pre_source:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(pre_book));
 IF (chk.source_seq,chk.book_seq,chk.source_digest,chk.book_digest) IS DISTINCT FROM (pre_s,pre_b,sha256(pre_source),sha256(pre_book))
 THEN RAISE EXCEPTION 'current dedicated exit source/Book changed' USING ERRCODE='P8701'; END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex'));
 END LOOP;
 SELECT * INTO g FROM bitdx_v2_authority.bi2x_atomic_v4_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book)
 AND z.active AND z.expires_at>clock_timestamp() AND z.publisher_role='bitdx_futures_bi2x_atomic_publication_caller'
 AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_bi2x_atomic_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_bi2x_atomic_v4_publication_v1(text,bigint,text,bigint,bytea,bigint)','EXECUTE')) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'approved dedicated publication grant unavailable' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_custody c WHERE (c.release_ref,c.release_epoch)=(rel,ep)
 AND c.owner_id IN(d->'first'->>'ownerId',d->'second'->>'ownerId') ORDER BY c.owner_id FOR UPDATE;
 IF close_kind THEN
  IF jsonb_typeof(d->'clearing') IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(d->'clearing'))<>7
  OR NOT((d->'clearing') ?& ARRAY['ownerId','custodyRef','version','custodySha256','fundedRaw','principalRaw','surplusRaw'])
  THEN RAISE EXCEPTION 'exact BI2X clearing proof roster required' USING ERRCODE='P8703'; END IF;
  a:=bitdx_v2_authority.bi2x_atomic_v4_exit_leg_v1(rel,ep,book,d->'first','LONG',true);
  b:=bitdx_v2_authority.bi2x_atomic_v4_exit_leg_v1(rel,ep,book,d->'second','SHORT',true);
  qty:=a.qty_raw;px:=(d->>'priceRaw')::bigint;trade:=d->>'tradeId';ll:=a.lot_id;sl:=b.lot_id;
  IF partial_kind THEN
   IF coalesce(d->>'closeQtyRaw','') !~ '^[1-9][0-9]{0,18}$' THEN RAISE EXCEPTION 'explicit partial close quantity required' USING ERRCODE='P8703'; END IF;
   qty:=(d->>'closeQtyRaw')::bigint;
   ar:=bitdx_v2_authority.bi2x_atomic_v4_partial_allocation_v1(a,qty);br:=bitdx_v2_authority.bi2x_atomic_v4_partial_allocation_v1(b,qty);
  ELSE
   IF d ? 'closeQtyRaw' THEN RAISE EXCEPTION 'whole close takes exact current residual' USING ERRCODE='P8703'; END IF;
   ar:=a;br:=b;
  END IF;
  lref:=d->'first'->>'instructionRef';sref:=d->'second'->>'instructionRef';
  IF a.owner_id=b.owner_id OR a.lot_id=b.lot_id OR a.qty_raw<>b.qty_raw OR px IS NULL OR px<=0 OR trade IS NULL OR trade=''
  OR lref IS NULL OR lref='' OR sref IS NULL OR sref='' OR lref=sref
  OR coalesce(d->>'matchEvidenceRef','') !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$' OR coalesce(d->>'matchEvidenceSha256','') !~ '^[a-f0-9]{64}$'
  OR coalesce(d->'first'->>'limitRaw','') !~ '^[1-9][0-9]{0,18}$' OR coalesce(d->'second'->>'limitRaw','') !~ '^[1-9][0-9]{0,18}$'
  OR (d->'first'->>'limitRaw')::bigint>px OR (d->'second'->>'limitRaw')::bigint<px
  OR d->>'makerSide' IS NULL OR d->>'makerSide' NOT IN('LONG','SHORT')
  OR (CASE WHEN d->>'makerSide'='LONG' THEN (d->'first'->>'limitRaw')::bigint ELSE (d->'second'->>'limitRaw')::bigint END)<>px
  THEN RAISE EXCEPTION 'exact same-contract full opposing lots/close price required' USING ERRCODE='P8701'; END IF;
  SELECT * INTO pool FROM bitdx_v2_authority.bi2x_atomic_v4_clearing x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book)
  AND x.active AND x.approved_until>clock_timestamp() FOR UPDATE;
  IF NOT FOUND OR pool.version=9223372036854775807 OR pool.owner_id IN(a.owner_id,b.owner_id)
  OR (pool.owner_id,pool.custody_ref,pool.version::text,encode(bitdx_v2_authority.bi2x_atomic_v4_clearing_digest(pool),'hex'),pool.principal_raw::text,pool.surplus_raw::text,pool.funded_raw::text)
  IS DISTINCT FROM (d->'clearing'->>'ownerId',d->'clearing'->>'custodyRef',d->'clearing'->>'version',d->'clearing'->>'custodySha256',d->'clearing'->>'principalRaw',d->'clearing'->>'surplusRaw',d->'clearing'->>'fundedRaw')
  THEN RAISE EXCEPTION 'actual independently prefunded same-contract clearing unavailable' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_clearing(pool);
  exit_n:=div(qty::numeric*px,10000000000);lp:=exit_n-ar.entry_notional_raw;sp:=br.entry_notional_raw-exit_n;net:=lp+sp;
  IF exit_n<=0 OR lp>9223372036854775807 OR sp>9223372036854775807 OR -lp>ar.risk_raw OR -sp>br.risk_raw
  OR a.total_before+lp<a.held_before-ar.risk_raw-ar.fee_raw OR b.total_before+sp<b.held_before-br.risk_raw-br.fee_raw
  OR net>pool.principal_raw::numeric+pool.surplus_raw
  THEN RAISE EXCEPTION 'whole paired close cannot fully fund exact atom payout' USING ERRCODE='P8702'; END IF;
  IF net>=0 THEN surplus_after:=greatest(0,pool.surplus_raw-net);principal_after:=pool.principal_raw-greatest(0,net-pool.surplus_raw);
  ELSE principal_after:=least(pool.funded_raw,pool.principal_raw-net);surplus_after:=pool.surplus_raw+(-net-(principal_after-pool.principal_raw)); END IF;
  pool_after:=principal_after+surplus_after;
  IF principal_after<0 OR surplus_after<0 OR pool_after>9223372036854775807
  OR net+principal_after-pool.principal_raw+surplus_after-pool.surplus_raw<>0
  THEN RAISE EXCEPTION 'exact dedicated clearing conservation failed' USING ERRCODE='P8702'; END IF;
  long_released:=ar.risk_raw+ar.fee_raw;short_released:=br.risk_raw+br.fee_raw;
  INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_exit_instruction_refs VALUES(lref,p.action_ref),(sref,p.action_ref);
  IF partial_kind THEN
   INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_lot_slices VALUES
   (a.lot_id,p.action_ref,a.version,a.version+1,a.qty_raw,a.qty_raw-qty,a.entry_notional_raw,a.entry_notional_raw-ar.entry_notional_raw,a.risk_raw,a.risk_raw-ar.risk_raw,a.fee_raw,a.fee_raw-ar.fee_raw,pg_current_xact_id()),
   (b.lot_id,p.action_ref,b.version,b.version+1,b.qty_raw,b.qty_raw-qty,b.entry_notional_raw,b.entry_notional_raw-br.entry_notional_raw,b.risk_raw,b.risk_raw-br.risk_raw,b.fee_raw,b.fee_raw-br.fee_raw,pg_current_xact_id());
  ELSE
   INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_consumed_lots VALUES(a.lot_id,p.action_ref,a.version,pg_current_xact_id()),(b.lot_id,p.action_ref,b.version,pg_current_xact_id());
  END IF;
  PERFORM bitdx_v2_authority.bi2x_atomic_v4_exit_posting(p.action_ref,rel,ep,ar,lp::bigint);
  PERFORM bitdx_v2_authority.bi2x_atomic_v4_exit_posting(p.action_ref,rel,ep,br,sp::bigint);
  UPDATE bitdx_v2_authority.bi2x_atomic_v4_clearing x SET principal_raw=principal_after::bigint,surplus_raw=surplus_after::bigint,version=version+1
  WHERE (x.release_ref,x.release_epoch,x.symbol,x.version)=(rel,ep,book,pool.version);
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated clearing CAS failed' USING ERRCODE='P8701'; END IF;
 ELSE
  IF d->'second' IS DISTINCT FROM 'null'::jsonb OR d->'clearing' IS DISTINCT FROM 'null'::jsonb
  OR d->>'priceRaw' IS DISTINCT FROM '0' OR d->>'tradeId' IS DISTINCT FROM '' OR d->>'makerSide' IS DISTINCT FROM ''
  OR d->>'matchEvidenceRef' IS DISTINCT FROM '' OR d->>'matchEvidenceSha256' IS DISTINCT FROM '' OR d ? 'closeQtyRaw'
  THEN RAISE EXCEPTION 'only exact current resting remainder cancellation' USING ERRCODE='P8703'; END IF;
  a:=bitdx_v2_authority.bi2x_atomic_v4_exit_leg_v1(rel,ep,book,d->'first','',false);
  qty:=a.qty_raw;cancel_hold:=a.risk_raw+a.fee_raw;cancel_id:=a.order_id;cancel_version:=a.version+1;
  UPDATE bitdx_v2_authority.bi2x_atomic_v4_orders x SET state='CANCELED',remaining_raw=0,canceled_raw=qty,risk_raw=0,fee_raw=0,version=version+1
  WHERE x.order_id=a.order_id AND x.version=a.version AND x.state='OPEN' AND x.remaining_raw=qty;
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated remainder CAS failed' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.bi2x_atomic_v4_exit_posting(p.action_ref,rel,ep,a,0);
  lp:=0;sp:=0;principal_after:=0;surplus_after:=0;
 END IF;
 IF close_kind THEN PERFORM bitdx_v2_authority.require_bi2x_atomic_v4_exit_mark(p,s,true); END IF;
 decision_unix:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF decision_unix>=(d->>'expiresUnix')::bigint OR p.approved_until<=clock_timestamp() OR chk.approved_until<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated exit approval expired' USING ERRCODE='P8701'; END IF;
 -- Original result and same-Tx amount ledger evidence; not reconstructed
 -- from caller bytes. Zero execution fee is the explicitly narrow scope.
 result:=jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','kind',p.kind,'actionRef',p.action_ref,'effectId',effect,'planSha256',encode(plan_hash,'hex'),
 'status','COMMITTED','writerGeneration',gen,'decisionUnix',decision_unix,'qtyRaw',qty,'canceledOrderId',cancel_id,'canceledVersion',cancel_version,
 'cancelHeldReleased',cancel_hold,'longLotId',ll,'shortLotId',sl,'tradeId',trade,'longPnlRaw',lp,'shortPnlRaw',sp,
 'longHeldReleased',long_released,'shortHeldReleased',short_released,'poolPrincipalAfter',principal_after,'poolSurplusAfter',surplus_after,
 'poolVersionAfter',CASE WHEN close_kind THEN pool.version+1 ELSE 0 END,'executionFeeRaw',0);
 IF partial_kind THEN result:=result||jsonb_build_object('slice',jsonb_build_object('long',bitdx_v2_authority.bi2x_atomic_v4_partial_slice_json(a,ar),
 'short',bitdx_v2_authority.bi2x_atomic_v4_partial_slice_json(b,br))); END IF;
 result_bytes:=convert_to(result::text,'UTF8');
 result_hash:=sha256(result_bytes);
 INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_exit_receipts VALUES(p.action_ref,effect,plan_hash,result_bytes,result_hash,pg_current_xact_id(),p.kind,qty,
 CASE WHEN close_kind THEN NULL ELSE a.order_id END,CASE WHEN close_kind THEN NULL ELSE a.version END,CASE WHEN close_kind THEN NULL ELSE cancel_version END,CASE WHEN close_kind THEN NULL ELSE cancel_hold END,
 CASE WHEN close_kind THEN ll ELSE NULL END,CASE WHEN close_kind THEN sl ELSE NULL END,CASE WHEN close_kind THEN lref ELSE NULL END,CASE WHEN close_kind THEN sref ELSE NULL END,CASE WHEN close_kind THEN trade ELSE NULL END,
 CASE WHEN close_kind THEN lp::bigint ELSE NULL END,CASE WHEN close_kind THEN sp::bigint ELSE NULL END,CASE WHEN close_kind THEN long_released ELSE NULL END,CASE WHEN close_kind THEN short_released ELSE NULL END,
 CASE WHEN close_kind THEN pool.principal_raw ELSE NULL END,CASE WHEN close_kind THEN principal_after::bigint ELSE NULL END,CASE WHEN close_kind THEN pool.surplus_raw ELSE NULL END,CASE WHEN close_kind THEN surplus_after::bigint ELSE NULL END,CASE WHEN close_kind THEN pool.version+1 ELSE NULL END);
 IF s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated outbox exhausted' USING ERRCODE='P8701'; END IF;
 event_raw:=convert_to(jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','kind','owner-exit-outcome','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'destination',g.destination,
 'planSha256',encode(plan_hash,'hex'),'outcomeSha256',encode(result_hash,'hex'),'writerId',writer,'writerGeneration',gen)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_exit_outbox VALUES(p.action_ref,rel,ep,book,s.outbox_seq+1,g.destination,g.grant_epoch,plan_hash,result_hash,event_raw,sha256(event_raw),pg_current_xact_id());
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_scope x SET outbox_seq=outbox_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 FOR ss IN SELECT * FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  IF ss.source_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated source sequence exhausted' USING ERRCODE='P8701'; END IF;
  IF before_books->>ss.symbol IS DISTINCT FROM encode(sha256(bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex') THEN
   IF ss.book_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated Book sequence exhausted' USING ERRCODE='P8701'; END IF;
   UPDATE bitdx_v2_authority.bi2x_atomic_v4_scope x SET source_seq=source_seq+1,book_seq=book_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol);
  ELSE UPDATE bitdx_v2_authority.bi2x_atomic_v4_scope x SET source_seq=source_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol); END IF;
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 post_book:=bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,book,s.book_seq);post_source:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(post_book));
 INSERT INTO bitdx_v2_authority.bi2x_atomic_v4_exit_witness VALUES(p.action_ref,plan_hash,result_hash,pg_current_xact_id(),pre_s,pre_b,sha256(pre_source),sha256(pre_book),
 s.source_seq,s.book_seq,post_source,post_book,sha256(post_source),sha256(post_book));
 RETURN result_bytes;
END $exit$;
-- Deferred controlled executor revalidates exact current original approval,
-- per-party policy, posting/consumption, publication and native post-image.
CREATE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_exit_commit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.bi2x_atomic_v4_exit_intake%ROWTYPE; s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; w bitdx_v2_authority.bi2x_atomic_v4_exit_witness%ROWTYPE;
 e bitdx_v2_authority.bi2x_atomic_v4_exit_outbox%ROWTYPE; posting bitdx_v2_authority.bi2x_atomic_v4_exit_postings%ROWTYPE; c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;
 pool bitdx_v2_authority.bi2x_atomic_v4_clearing%ROWTYPE; slice bitdx_v2_authority.bi2x_atomic_v4_lot_slices%ROWTYPE; d jsonb; party jsonb; n bigint:=0; expected_release numeric;
BEGIN
 IF session_user<>'bitdx_futures_bi2x_atomic_exit_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'controlled dedicated exit deferred check required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.bi2x_atomic_v4_exit_intake WHERE action_ref=NEW.action_ref AND plan_digest=NEW.plan_digest AND effect_id=NEW.effect_id AND kind=NEW.kind AND approved_until>clock_timestamp();
 d:=(convert_from(p.plan_bytes,'UTF8')::jsonb)->'plan';
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation)=(p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 SELECT * INTO STRICT w FROM bitdx_v2_authority.bi2x_atomic_v4_exit_witness WHERE action_ref=NEW.action_ref AND (plan_digest,outcome_digest,tx_id)=(NEW.plan_digest,NEW.receipt_digest,NEW.tx_id);
 SELECT * INTO STRICT e FROM bitdx_v2_authority.bi2x_atomic_v4_exit_outbox WHERE action_ref=NEW.action_ref AND (plan_digest,outcome_digest,tx_id)=(NEW.plan_digest,NEW.receipt_digest,NEW.tx_id);
 IF NEW.tx_id<>pg_current_xact_id() OR (d->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp()) OR (s.source_seq,s.book_seq) IS DISTINCT FROM (w.post_source_seq,w.post_book_seq)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_checkpoint k WHERE k.checkpoint_ref=d->>'checkpointRef'
 AND (k.release_ref,k.release_epoch,k.symbol,k.writer_id,k.generation,k.source_seq,k.book_seq,k.source_digest,k.book_digest)
 =(s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,w.pre_source_seq,w.pre_book_seq,w.pre_source_digest,w.pre_book_digest) AND k.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=s.symbol AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_publication_grants a WHERE (a.release_ref,a.release_epoch,a.symbol,a.destination,a.grant_epoch)
 =(e.release_ref,e.release_epoch,e.symbol,e.destination,e.grant_epoch) AND a.active AND a.expires_at>clock_timestamp() AND a.publisher_role='bitdx_futures_bi2x_atomic_publication_caller'
 AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_bi2x_atomic_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_bi2x_atomic_v4_publication_v1(text,bigint,text,bigint,bytea,bigint)','EXECUTE')))
 THEN RAISE EXCEPTION 'dedicated exit approval/fence/witness expired or changed' USING ERRCODE='P8701'; END IF;
 IF NEW.kind<>'CANCEL' THEN PERFORM bitdx_v2_authority.require_bi2x_atomic_v4_exit_mark(p,s,true);
 ELSIF p.mark_digest IS NOT NULL OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof z WHERE z.action_ref=p.action_ref)
 THEN RAISE EXCEPTION 'cancellation cannot acquire a mark dependency' USING ERRCODE='P8701'; END IF;
 FOR party IN SELECT q FROM jsonb_array_elements(CASE WHEN NEW.kind='CANCEL' THEN jsonb_build_array(d->'first') ELSE jsonb_build_array(d->'first',d->'second') END) q LOOP
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_policy k WHERE (k.release_ref,k.release_epoch,k.symbol,k.policy_ref,encode(k.policy_digest,'hex'))=(s.release_ref,s.release_epoch,s.symbol,party->>'policyRef',party->>'policySha256')
  AND k.active AND k.approved_until>clock_timestamp() AND k.maker_rate=0 AND k.taker_rate=0)
  THEN RAISE EXCEPTION 'dedicated original exit policy expired' USING ERRCODE='P8701'; END IF;
  SELECT * INTO STRICT posting FROM bitdx_v2_authority.bi2x_atomic_v4_exit_postings z WHERE (z.action_ref,z.owner_id,z.custody_ref,z.revision_before,z.tx_id)
  =(NEW.action_ref,party->>'ownerId',party->>'custodyRef',(party->>'custodyVersion')::bigint,NEW.tx_id);
  SELECT * INTO STRICT c FROM bitdx_v2_authority.bi2x_atomic_v4_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id,z.custody_ref,z.revision,z.total_raw,z.held_raw)
  =(s.release_ref,s.release_epoch,posting.owner_id,posting.custody_ref,posting.revision_after,posting.total_after,posting.held_after);
  IF NEW.kind='PARTIAL_PAIRED_CLOSE' THEN
   SELECT * INTO STRICT slice FROM bitdx_v2_authority.bi2x_atomic_v4_lot_slices z WHERE (z.action_ref,z.lot_id,z.version_before,z.qty_before,z.basis_before,z.risk_before,z.fee_before,z.tx_id)
   =(NEW.action_ref,party->>'lotId',(party->>'version')::bigint,(party->>'qtyRaw')::bigint,(party->>'entryNotionalRaw')::bigint,
   (party->>'riskRaw')::bigint,(party->>'feeRaw')::bigint,NEW.tx_id);
   IF slice.qty_before-slice.qty_after<>NEW.qty_raw OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots z
    WHERE (z.lot_id,z.version,z.qty_raw,z.entry_notional_raw,z.risk_raw,z.fee_raw)
    =(slice.lot_id,slice.version_after,slice.qty_after,slice.basis_after,slice.risk_after,slice.fee_after))
   THEN RAISE EXCEPTION 'dedicated partial exact residual lineage mismatch' USING ERRCODE='P8701'; END IF;
   expected_release:=slice.risk_before::numeric-slice.risk_after+slice.fee_before-slice.fee_after;
  ELSE expected_release:=(party->>'riskRaw')::numeric+(party->>'feeRaw')::numeric; END IF;
  IF posting.total_after-posting.total_before<>CASE WHEN NEW.kind='CANCEL' THEN 0 WHEN party->>'side'='LONG' THEN NEW.long_pnl_raw ELSE NEW.short_pnl_raw END
  OR posting.held_before-posting.held_after<>expected_release
  THEN RAISE EXCEPTION 'dedicated actual exit monetary posting mismatch' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(c);
  n:=n+1;
 END LOOP;
 IF n<>(SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_exit_postings z WHERE z.action_ref=NEW.action_ref)
 THEN RAISE EXCEPTION 'unexpected actual dedicated exit postings' USING ERRCODE='P8701'; END IF;
 IF NEW.kind='CANCEL' THEN
  IF n<>1 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_orders o WHERE (o.order_id,o.state,o.version,o.remaining_raw,o.canceled_raw,o.risk_raw,o.fee_raw)
  =(NEW.cancel_order_id,'CANCELED',NEW.cancel_version_after,0,NEW.qty_raw,0,0))
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_consumed_lots z WHERE z.action_ref=NEW.action_ref)
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_lot_slices z WHERE z.action_ref=NEW.action_ref)
  THEN RAISE EXCEPTION 'dedicated cancellation lineage mismatch' USING ERRCODE='P8701'; END IF;
 ELSE
  SELECT * INTO STRICT pool FROM bitdx_v2_authority.bi2x_atomic_v4_clearing k WHERE (k.release_ref,k.release_epoch,k.symbol,k.version,k.principal_raw,k.surplus_raw)
  =(s.release_ref,s.release_epoch,s.symbol,NEW.pool_version_after,NEW.pool_principal_after,NEW.pool_surplus_after)
  AND k.active AND k.approved_until>clock_timestamp();
  IF NEW.kind='PARTIAL_PAIRED_CLOSE' THEN
   IF n<>2 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_lot_slices z WHERE z.action_ref=NEW.action_ref AND z.tx_id=NEW.tx_id)<>2
   OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_lot_slices z WHERE z.action_ref=NEW.action_ref)<>2
   OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_consumed_lots z WHERE z.action_ref=NEW.action_ref)
   THEN RAISE EXCEPTION 'dedicated partial lot exit lineage mismatch' USING ERRCODE='P8701'; END IF;
  ELSE
   IF n<>2 OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_consumed_lots l WHERE l.action_ref=NEW.action_ref AND l.tx_id=NEW.tx_id AND
    ((l.lot_id,l.lot_version)=(NEW.long_lot_id,(d->'first'->>'version')::bigint) OR (l.lot_id,l.lot_version)=(NEW.short_lot_id,(d->'second'->>'version')::bigint)))<>2
   OR (SELECT count(*) FROM bitdx_v2_authority.bi2x_atomic_v4_consumed_lots l WHERE l.action_ref=NEW.action_ref)<>2
   OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_lot_slices z WHERE z.action_ref=NEW.action_ref)
   THEN RAISE EXCEPTION 'dedicated full lot exit lineage mismatch' USING ERRCODE='P8701'; END IF;
  END IF;
  PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_clearing(pool);
 END IF;
 IF w.post_book_bytes IS DISTINCT FROM bitdx_v2_authority.bi2x_atomic_v4_book_image(s.release_ref,s.release_epoch,s.symbol,s.book_seq)
 OR w.post_source_bytes IS DISTINCT FROM bitdx_v2_authority.bi2x_atomic_v4_source_image(s,w.post_book_digest)
 THEN RAISE EXCEPTION 'dedicated exit post-image changed before deferred check' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER bi2x_atomic_v4_exit_commit AFTER INSERT ON bitdx_v2_authority.bi2x_atomic_v4_exit_receipts DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_exit_commit();

-- No ad-hoc clearing mutation: a same-Tx immutable close movement must
-- exactly account for each revision; pure terminal revocation is separate.
-- Neither a later naked slice nor a naked terminal marker may attach to
-- an old receipt. Exact original lot / preceding slice chain is rechecked
-- at the controlled deferred end-of-transaction boundary.
CREATE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_lot_exit_lineage()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lineage$
DECLARE original bitdx_v2_authority.bi2x_atomic_v4_lots%ROWTYPE; previous bitdx_v2_authority.bi2x_atomic_v4_lot_slices%ROWTYPE;
 receipt bitdx_v2_authority.bi2x_atomic_v4_exit_receipts%ROWTYPE; prior_version bigint; prior_qty bigint; prior_basis bigint; prior_risk bigint; prior_fee bigint;
BEGIN
 IF session_user<>'bitdx_futures_bi2x_atomic_exit_executor' OR NEW.tx_id<>pg_current_xact_id()
 THEN RAISE EXCEPTION 'controlled exact atomic lot exit lineage required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT receipt FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts x WHERE x.action_ref=NEW.action_ref AND x.tx_id=NEW.tx_id;
 IF NEW.lot_id NOT IN(receipt.long_lot_id,receipt.short_lot_id)
 THEN RAISE EXCEPTION 'atomic lot exit does not match receipt' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT original FROM bitdx_v2_authority.bi2x_atomic_v4_lots x WHERE x.lot_id=NEW.lot_id;
 IF TG_TABLE_NAME='bi2x_atomic_v4_lot_slices' THEN prior_version:=NEW.version_before; ELSE prior_version:=NEW.lot_version; END IF;
 IF prior_version=original.version THEN prior_qty:=original.qty_raw;prior_basis:=original.entry_notional_raw::bigint;prior_risk:=original.risk_raw;prior_fee:=original.fee_raw;
 ELSE
  SELECT * INTO STRICT previous FROM bitdx_v2_authority.bi2x_atomic_v4_lot_slices x WHERE x.lot_id=NEW.lot_id AND x.version_after=prior_version;
  prior_qty:=previous.qty_after;prior_basis:=previous.basis_after;prior_risk:=previous.risk_after;prior_fee:=previous.fee_after;
 END IF;
 IF TG_TABLE_NAME='bi2x_atomic_v4_lot_slices' THEN
  IF receipt.kind<>'PARTIAL_PAIRED_CLOSE' OR (NEW.qty_before,NEW.basis_before,NEW.risk_before,NEW.fee_before) IS DISTINCT FROM (prior_qty,prior_basis,prior_risk,prior_fee)
  OR NEW.qty_before-NEW.qty_after<>receipt.qty_raw OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_consumed_lots x WHERE x.lot_id=NEW.lot_id)
  THEN RAISE EXCEPTION 'atomic partial lot chain/basis mismatch' USING ERRCODE='P8701'; END IF;
 ELSE
  IF receipt.kind<>'WHOLE_PAIRED_CLOSE' OR receipt.qty_raw<>prior_qty
  OR EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_lot_slices x WHERE x.lot_id=NEW.lot_id AND x.version_after>prior_version)
  THEN RAISE EXCEPTION 'atomic final lot residual mismatch' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN NULL;
END $lineage$;
CREATE CONSTRAINT TRIGGER bi2x_atomic_v4_partial_lot_lineage AFTER INSERT ON bitdx_v2_authority.bi2x_atomic_v4_lot_slices DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_lot_exit_lineage();
CREATE CONSTRAINT TRIGGER bi2x_atomic_v4_final_lot_lineage AFTER INSERT ON bitdx_v2_authority.bi2x_atomic_v4_consumed_lots DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_lot_exit_lineage();

CREATE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_clearing_commit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $clearing$
BEGIN
 IF (NEW.version,NEW.principal_raw,NEW.surplus_raw) IS DISTINCT FROM (OLD.version,OLD.principal_raw,OLD.surplus_raw) THEN
  IF session_user<>'bitdx_futures_bi2x_atomic_exit_executor' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts e JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake p USING(action_ref)
  WHERE (p.release_ref,p.release_epoch,p.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.symbol) AND p.kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE') AND e.tx_id=pg_current_xact_id()
  AND (e.pool_version_after,e.pool_principal_before,e.pool_principal_after,e.pool_surplus_before,e.pool_surplus_after)
  =(NEW.version,OLD.principal_raw,NEW.principal_raw,OLD.surplus_raw,NEW.surplus_raw))
  THEN RAISE EXCEPTION 'dedicated clearing movement lacks exact same-Tx exit receipt' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN NULL;
END $clearing$;
CREATE CONSTRAINT TRIGGER bi2x_atomic_v4_clearing_commit AFTER UPDATE ON bitdx_v2_authority.bi2x_atomic_v4_clearing DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_bi2x_atomic_v4_clearing_commit();
CREATE FUNCTION bitdx_v2_authority.read_bi2x_atomic_v4_exit_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,plan_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; o bitdx_v2_authority.bi2x_atomic_v4_exit_receipts%ROWTYPE;
 w bitdx_v2_authority.bi2x_atomic_v4_exit_witness%ROWTYPE; b bytea; src bytea;
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' OR session_user<>'bitdx_futures_bi2x_atomic_exit_recovery_reader' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'on' OR lease_hash IS NULL OR octet_length(lease_hash)<>32
 OR plan_hash IS NULL OR octet_length(plan_hash)<>32 THEN RAISE EXCEPTION 'dedicated recovery role required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exclusive current dedicated recovery scope required' USING ERRCODE='P8701'; END IF;
 SELECT x.* INTO o FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts x JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake p USING(action_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(rel,ep,book) AND x.plan_digest=plan_hash AND x.receipt_digest=sha256(x.receipt_bytes);
 IF NOT FOUND THEN RAISE EXCEPTION 'original atomic outcome unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO w FROM bitdx_v2_authority.bi2x_atomic_v4_exit_witness x WHERE x.action_ref=o.action_ref
 AND (x.plan_digest,x.outcome_digest,x.tx_id)=(o.plan_digest,o.receipt_digest,o.tx_id)
 AND x.post_source_digest=sha256(x.post_source_bytes) AND x.post_book_digest=sha256(x.post_book_bytes);
 IF NOT FOUND THEN RAISE EXCEPTION 'original atomic witness unavailable' USING ERRCODE='P8701'; END IF;
 b:=bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,book,s.book_seq);
 src:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(b));
 RETURN jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,
 'planSha256',encode(o.plan_digest,'hex'),'outcomeSha256',encode(o.receipt_digest,'hex'),'outcomeBytes',replace(encode(o.receipt_bytes,'base64'),E'\n',''),
 'preSourceSequence',w.pre_source_seq,'preBookSequence',w.pre_book_seq,'preSourceSha256',encode(w.pre_source_digest,'hex'),'preBookSha256',encode(w.pre_book_digest,'hex'),
 'postSourceSequence',w.post_source_seq,'postBookSequence',w.post_book_seq,'postSourceSha256',encode(w.post_source_digest,'hex'),'postBookSha256',encode(w.post_book_digest,'hex'),
 'postSourceBytes',replace(encode(w.post_source_bytes,'base64'),E'\n',''),'postBookBytes',replace(encode(w.post_book_bytes,'base64'),E'\n',''),
 'currentSourceSequence',s.source_seq,'currentBookSequence',s.book_seq,'currentSourceSha256',encode(sha256(src),'hex'),'currentBookSha256',encode(sha256(b),'hex'));
END $read$;
REVOKE ALL ON TABLE bitdx_v2_authority.bi2x_atomic_v4_clearing,bitdx_v2_authority.bi2x_atomic_v4_exit_intake,bitdx_v2_authority.bi2x_atomic_v4_exit_receipts,
 bitdx_v2_authority.bi2x_atomic_v4_consumed_lots,bitdx_v2_authority.bi2x_atomic_v4_exit_outbox,bitdx_v2_authority.bi2x_atomic_v4_exit_witness,
 bitdx_v2_authority.bi2x_atomic_v4_exit_mark_proof,bitdx_v2_authority.bi2x_atomic_v4_exit_instruction_refs,bitdx_v2_authority.bi2x_atomic_v4_exit_postings FROM PUBLIC;
REVOKE ALL ON TYPE bitdx_v2_authority.bi2x_atomic_v4_exit_leg FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_bi2x_atomic_v4_clearing_owner(),bitdx_v2_authority.bi2x_atomic_v4_clearing_digest(bitdx_v2_authority.bi2x_atomic_v4_clearing),
 bitdx_v2_authority.bi2x_atomic_v4_exit_leg_v1(text,bigint,text,jsonb,text,boolean),
 bitdx_v2_authority.bi2x_atomic_v4_check_clearing(bitdx_v2_authority.bi2x_atomic_v4_clearing),
 bitdx_v2_authority.bi2x_atomic_v4_exit_posting(text,text,bigint,bitdx_v2_authority.bi2x_atomic_v4_exit_leg,bigint),
 bitdx_v2_authority.execute_bi2x_atomic_v4_exit_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea),
 bitdx_v2_authority.bi2x_atomic_v4_partial_allocation_v1(bitdx_v2_authority.bi2x_atomic_v4_exit_leg,bigint),
 bitdx_v2_authority.bi2x_atomic_v4_partial_slice_json(bitdx_v2_authority.bi2x_atomic_v4_exit_leg,bitdx_v2_authority.bi2x_atomic_v4_exit_leg),
 bitdx_v2_authority.check_bi2x_atomic_v4_exit_commit(),bitdx_v2_authority.check_bi2x_atomic_v4_lot_exit_lineage(),bitdx_v2_authority.check_bi2x_atomic_v4_clearing_commit(),
 bitdx_v2_authority.read_bi2x_atomic_v4_exit_v1(text,bigint,text,text,bigint,bytea,bytea) FROM PUBLIC;
COMMIT;
