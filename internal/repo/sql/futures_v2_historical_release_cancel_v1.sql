-- Historical release-only cancellation. Source-only hard STOP until complete
-- native, independent peer/source/recovery review. No role/grant/fund/lease
-- provisioning, old policy activation, or migration of existing obligations.
BEGIN;
DO $review_stop$ BEGIN RAISE EXCEPTION 'historical release-only source requires complete source/recovery review' USING ERRCODE='P8701';END $review_stop$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
DO $prior$
BEGIN
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_v3_source_image(bitdx_v2_authority.atomic_v3_scope,bytea)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='f2a8787beacc479404386f5b83dd63a670829ddf4b13c1a2b61a7d47cdc2583e') THEN RAISE EXCEPTION 'historical cancellation prerequisite exact atomic_v3_source_image not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.bi2x_atomic_v4_source_image(bitdx_v2_authority.bi2x_atomic_v4_scope,bytea)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='8f5af27a4b5292df9509e47e4ccc1c5bf766cc01a439c7c05afe69b53400c30e') THEN RAISE EXCEPTION 'historical cancellation prerequisite exact bi2x_atomic_v4_source_image not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_source_image(bitdx_v2_authority.atomic_v3_scope,bytea)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='71337e1ef32e050b12b9eb92ec6025d17c717374d07c61213270434768b436a0') THEN RAISE EXCEPTION 'historical cancellation prerequisite exact atomic_fee_v1_source_image not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.guard_atomic_fee_v1_scope_mode()') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='88f3e8c2fe6ebf9a3f9da0a8af1c51f8e2226a02371604f51d579bb9ee0e03f9') THEN RAISE EXCEPTION 'historical cancellation prerequisite exact guard_atomic_fee_v1_scope_mode not installed' USING ERRCODE='P8701';END IF;
END $prior$;

CREATE TABLE bitdx_v2_authority.historical_release_lease_v1(
 authority_ref text PRIMARY KEY,authority_digest bytea NOT NULL UNIQUE CHECK(octet_length(authority_digest)=32),
 lane text NOT NULL CHECK(lane IN('STOCK_ZERO_V3','STOCK_FEE_V1','BI2X_ONLY')),
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 release_signer_ref text NOT NULL,release_key_digest bytea NOT NULL CHECK(octet_length(release_key_digest)=32),
 checkpoint_signer_ref text NOT NULL,checkpoint_key_digest bytea NOT NULL CHECK(octet_length(checkpoint_key_digest)=32),
 independent_evidence_ref text NOT NULL CHECK(independent_evidence_ref<>''),
 publisher_destination text NOT NULL CHECK(publisher_destination<>''),publisher_grant_digest bytea NOT NULL CHECK(octet_length(publisher_grant_digest)=32),
 active boolean NOT NULL,expires_at timestamptz NOT NULL,
 UNIQUE(lane,release_ref,release_epoch,symbol,generation),
 CHECK(release_signer_ref<>checkpoint_signer_ref AND release_key_digest<>checkpoint_key_digest),
 CHECK((lane='BI2X_ONLY' AND symbol='BI2X-BI2XUSD') OR (lane IN('STOCK_ZERO_V3','STOCK_FEE_V1') AND symbol IN('ADA-BI2XUSD','AVAX-BI2XUSD','BTC-BI2XUSD','DOGE-BI2XUSD','ETH-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','TAO-BI2XUSD','XRP-BI2XUSD')))
);
CREATE FUNCTION bitdx_v2_authority.guard_historical_release_lease_v1() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR (to_jsonb(NEW)-'active') IS DISTINCT FROM (to_jsonb(OLD)-'active') OR (NEW.active AND NOT OLD.active)
 THEN RAISE EXCEPTION 'historical cancellation lease identity immutable except terminal revoke' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $guard$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_historical_release_lease_v1() FROM PUBLIC;
CREATE TRIGGER historical_release_lease_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.historical_release_lease_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_lease_v1();

CREATE TABLE bitdx_v2_authority.historical_release_intake_v1(
 action_ref text PRIMARY KEY,effect_id text NOT NULL UNIQUE,authority_ref text NOT NULL REFERENCES bitdx_v2_authority.historical_release_lease_v1,
 plan_bytes bytea NOT NULL CHECK(octet_length(plan_bytes) BETWEEN 1 AND 16384),
 plan_digest bytea NOT NULL UNIQUE CHECK(plan_digest=sha256(plan_bytes)),
 owner_signer_ref text NOT NULL,owner_key_digest bytea NOT NULL CHECK(octet_length(owner_key_digest)=32),
 owner_signature bytea NOT NULL CHECK(octet_length(owner_signature)=64),
 release_signature bytea NOT NULL CHECK(octet_length(release_signature)=64),
 checkpoint_signature bytea NOT NULL CHECK(octet_length(checkpoint_signature)=64),
 independent_admission_ref text NOT NULL CHECK(independent_admission_ref<>''),
 approved_until timestamptz NOT NULL
);
CREATE TRIGGER historical_release_intake_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.historical_release_intake_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Exact action is installed only by the fixed native function inside its
-- controlled same transaction; it is not a reusable mode switch.
CREATE TABLE bitdx_v2_authority.historical_release_inflight_v1(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.historical_release_intake_v1,
 tx_id xid8 NOT NULL UNIQUE
);
CREATE TRIGGER historical_release_inflight_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.historical_release_inflight_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.historical_release_receipts_v1(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.historical_release_intake_v1,effect_id text NOT NULL UNIQUE,
 lane text NOT NULL,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,order_id text NOT NULL,
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),receipt_bytes bytea NOT NULL CHECK(octet_length(receipt_bytes) BETWEEN 1 AND 8192),
 receipt_digest bytea NOT NULL CHECK(receipt_digest=sha256(receipt_bytes)),tx_id xid8 NOT NULL,
 UNIQUE(lane,order_id)
);
CREATE TRIGGER historical_release_receipts_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.historical_release_receipts_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.historical_release_outbox_v1(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.historical_release_receipts_v1,
 lane text NOT NULL,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 dispatch_no bigint NOT NULL CHECK(dispatch_no>0),destination text NOT NULL,authority_ref text NOT NULL REFERENCES bitdx_v2_authority.historical_release_lease_v1,
 plan_digest bytea NOT NULL,receipt_digest bytea NOT NULL,
 event_bytes bytea NOT NULL CHECK(octet_length(event_bytes) BETWEEN 1 AND 16384),event_digest bytea NOT NULL CHECK(event_digest=sha256(event_bytes)),tx_id xid8 NOT NULL,
 UNIQUE(lane,release_ref,release_epoch,symbol,dispatch_no)
);
CREATE TRIGGER historical_release_outbox_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.historical_release_outbox_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.historical_release_witness_v1(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.historical_release_receipts_v1,
 plan_digest bytea NOT NULL,receipt_digest bytea NOT NULL,tx_id xid8 NOT NULL,
 pre_source_seq bigint NOT NULL,pre_book_seq bigint NOT NULL,pre_source_digest bytea NOT NULL,pre_book_digest bytea NOT NULL,
 post_source_seq bigint NOT NULL,post_book_seq bigint NOT NULL,
 post_source_bytes bytea NOT NULL CHECK(octet_length(post_source_bytes) BETWEEN 1 AND 2097152),
 post_book_bytes bytea NOT NULL CHECK(octet_length(post_book_bytes) BETWEEN 1 AND 524288),
 post_source_digest bytea NOT NULL CHECK(post_source_digest=sha256(post_source_bytes)),
 post_book_digest bytea NOT NULL CHECK(post_book_digest=sha256(post_book_bytes)),
 CHECK(post_source_seq=pre_source_seq+1 AND post_book_seq=pre_book_seq+1)
);
CREATE TRIGGER historical_release_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.historical_release_witness_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

REVOKE ALL ON bitdx_v2_authority.historical_release_lease_v1,bitdx_v2_authority.historical_release_intake_v1,bitdx_v2_authority.historical_release_inflight_v1,bitdx_v2_authority.historical_release_receipts_v1,bitdx_v2_authority.historical_release_outbox_v1,bitdx_v2_authority.historical_release_witness_v1 FROM PUBLIC;

-- Native guard owns exact historical cancellation mutation family. Stock/BI2X
-- active trading roles and prior restrictions stay unchanged. No lot or
-- recipient/clearing mutation is authorized for this role.
CREATE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE p jsonb; h numeric; typ text; lane text;
BEGIN
 IF session_user<>'bitdx_futures_v2_historical_release_executor' THEN
  IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
 END IF;
 IF TG_OP<>'UPDATE' THEN RAISE EXCEPTION 'historical cancellation permits UPDATE of exact existing row only' USING ERRCODE='P8701';END IF;
 SELECT convert_from(i.plan_bytes,'UTF8')::jsonb INTO STRICT p FROM bitdx_v2_authority.historical_release_inflight_v1 f JOIN bitdx_v2_authority.historical_release_intake_v1 i USING(action_ref) WHERE f.tx_id=pg_current_xact_id();
 lane:=p->>'lane';typ:=TG_TABLE_NAME;
 IF lane='BI2X_ONLY' AND typ NOT IN('bi2x_atomic_v4_scope','bi2x_atomic_v4_orders','bi2x_atomic_v4_custody')
 OR lane IN('STOCK_ZERO_V3','STOCK_FEE_V1') AND typ NOT IN('atomic_v3_scope','atomic_v3_orders','atomic_v3_custody')
 OR (OLD.release_ref,OLD.release_epoch) IS DISTINCT FROM (p->>'releaseRef',(p->>'releaseEpoch')::bigint)
 THEN RAISE EXCEPTION 'historical cancellation partition mismatch' USING ERRCODE='P8701';END IF;
 h:=(p->>'riskRaw')::numeric+(p->>'positionFeeRaw')::numeric+(p->>'openingFeeRaw')::numeric;
 IF typ IN('atomic_v3_orders','bi2x_atomic_v4_orders') THEN
  IF (OLD.order_id,OLD.owner_id,OLD.symbol,OLD.version,OLD.remaining_raw,OLD.risk_raw,OLD.fee_raw,OLD.state)
   IS DISTINCT FROM (p->>'orderId',p->>'ownerId',p->>'symbol',(p->>'orderVersion')::bigint,(p->>'remainingQtyRaw')::bigint,(p->>'riskRaw')::bigint,(p->>'positionFeeRaw')::bigint,'OPEN')
  OR (NEW.version,NEW.remaining_raw,NEW.canceled_raw,NEW.risk_raw,NEW.fee_raw,NEW.state) IS DISTINCT FROM (OLD.version+1,0::bigint,OLD.remaining_raw,0::bigint,0::bigint,'CANCELED')
  OR (to_jsonb(NEW)-ARRAY['version','remaining_raw','canceled_raw','risk_raw','fee_raw','opening_fee_raw','state']) IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['version','remaining_raw','canceled_raw','risk_raw','fee_raw','opening_fee_raw','state'])
  OR coalesce((to_jsonb(OLD)->>'opening_fee_raw')::bigint,0)<>(p->>'openingFeeRaw')::bigint OR coalesce((to_jsonb(NEW)->>'opening_fee_raw')::bigint,0)<>0
  THEN RAISE EXCEPTION 'only exact existing owned resting remainder may terminate' USING ERRCODE='P8701';END IF;
 ELSIF typ IN('atomic_v3_custody','bi2x_atomic_v4_custody') THEN
  IF (OLD.owner_id,OLD.custody_ref,OLD.revision,OLD.asset,OLD.total_raw,OLD.held_raw) IS DISTINCT FROM
   (p->>'ownerId',p->>'custodyRef',(p->>'custodyVersion')::bigint,p->>'asset',(p->>'totalRaw')::numeric,(p->>'heldRaw')::numeric)
  OR (NEW.revision,NEW.total_raw,NEW.held_raw) IS DISTINCT FROM (OLD.revision+1,OLD.total_raw,OLD.held_raw-h)
  OR (to_jsonb(NEW)-ARRAY['revision','held_raw']) IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['revision','held_raw'])
  THEN RAISE EXCEPTION 'only exact historical held atoms may release' USING ERRCODE='P8701';END IF;
 ELSE
  IF NEW.source_seq<>OLD.source_seq+1 OR NEW.book_seq NOT IN(OLD.book_seq,OLD.book_seq+1) OR NEW.outbox_seq<>OLD.outbox_seq+CASE WHEN OLD.symbol=p->>'symbol' THEN 1 ELSE 0 END
  OR (to_jsonb(NEW)-ARRAY['source_seq','book_seq','outbox_seq']) IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['source_seq','book_seq','outbox_seq'])
  THEN RAISE EXCEPTION 'historical cancellation cannot mutate writer/lease/authority' USING ERRCODE='P8701';END IF;
 END IF;
 RETURN NEW;
END $guard$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1() FROM PUBLIC;
CREATE TRIGGER historical_release_atomic_v3_scope_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1();
CREATE TRIGGER historical_release_atomic_v3_orders_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_orders FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1();
CREATE TRIGGER historical_release_atomic_v3_custody_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1();
CREATE TRIGGER historical_release_atomic_v3_lots_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_lots FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1();
CREATE TRIGGER historical_release_bi2x_atomic_v4_scope_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_scope FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1();
CREATE TRIGGER historical_release_bi2x_atomic_v4_orders_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_orders FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1();
CREATE TRIGGER historical_release_bi2x_atomic_v4_custody_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1();
CREATE TRIGGER historical_release_bi2x_atomic_v4_lots_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.bi2x_atomic_v4_lots FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_historical_release_mutation_v1();

CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_v3_source_image(s bitdx_v2_authority.atomic_v3_scope,book_digest bytea)
RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE raw bytea; custody jsonb; positions jsonb; effects jsonb; outcomes jsonb; outbox jsonb;
BEGIN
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
 WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.effect_id,h.plan_digest,h.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 h WHERE h.lane='BI2X_ONLY' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) r;
 SELECT coalesce(jsonb_agg(jsonb_build_object('planSha256',encode(o.plan_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex')) ORDER BY o.ref,o.plan_digest),'[]'::jsonb) INTO outcomes
 FROM (SELECT o.plan_ref ref,o.plan_digest,o.outcome_digest FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes o JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref)
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.action_ref,e.plan_digest,e.receipt_digest FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts e JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake q USING(action_ref)
 WHERE (q.release_ref,q.release_epoch,q.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.action_ref,h.plan_digest,h.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 h WHERE h.lane='BI2X_ONLY' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 SELECT coalesce(jsonb_agg(jsonb_build_object('planSha256',encode(o.plan_digest,'hex'),'eventSha256',encode(o.event_digest,'hex')) ORDER BY o.dispatch_no),'[]'::jsonb) INTO outbox
 FROM (SELECT o.dispatch_no,o.plan_digest,o.event_digest FROM bitdx_v2_authority.bi2x_atomic_v4_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT e.dispatch_no,e.plan_digest,e.event_digest FROM bitdx_v2_authority.bi2x_atomic_v4_exit_outbox e WHERE (e.release_ref,e.release_epoch,e.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.dispatch_no,h.plan_digest,h.event_digest FROM bitdx_v2_authority.historical_release_outbox_v1 h WHERE h.lane='BI2X_ONLY' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 raw:=convert_to(jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',s.release_ref,'releaseEpoch',s.release_epoch,'symbol',s.symbol,
 'writerId',s.writer_id,'writerGeneration',s.generation,'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'bookSha256',encode(book_digest,'hex'),
 'custody',custody,'positions',positions,'effects',effects,'outcomes',outcomes,'outbox',outbox)::text,'UTF8');
 IF jsonb_array_length(effects)>2048 OR jsonb_array_length(outcomes)>2048 OR jsonb_array_length(outbox)>2048 OR octet_length(raw)>1048576 THEN RAISE EXCEPTION 'dedicated source byte boundary' USING ERRCODE='P8701'; END IF;
 RETURN raw;
END $image$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_source_image(s bitdx_v2_authority.atomic_v3_scope,book_digest bytea)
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
 UNION ALL SELECT l.effect_id,'execute'::text,l.role,p.outer_digest,l.original_digest FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts l JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.effect_id,'cancel'::text,''::text,h.plan_digest,h.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 h WHERE h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) q;
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',z.effect_id,'role',z.role,'kind',z.kind,'recipientId',z.recipient_id,'custodyRef',z.custody_ref,
 'creditRaw',z.amount_raw,'versionAfter',z.revision_after,'outerPlanSha256',encode(p.outer_digest,'hex'),'postingSha256',encode(z.original_digest,'hex')) ORDER BY z.effect_id,z.role,z.kind),'[]'::jsonb) INTO postings
 FROM bitdx_v2_authority.atomic_fee_v1_postings z JOIN bitdx_v2_authority.atomic_fee_v1_leg_receipts l USING(effect_id,role)
 JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (z.release_ref,z.release_epoch,z.symbol)=(s.release_ref,s.release_epoch,s.symbol);
 SELECT coalesce(jsonb_agg(jsonb_build_object('outerPlanSha256',encode(o.outer_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex')) ORDER BY o.plan_ref),'[]'::jsonb) INTO outcomes
 FROM (SELECT o.plan_ref,o.outer_digest,o.outcome_digest FROM bitdx_v2_authority.atomic_fee_v1_outcomes o JOIN bitdx_v2_authority.atomic_fee_v1_plan p USING(plan_ref) WHERE (p.release_ref,p.release_epoch,p.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.action_ref,h.plan_digest,h.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 h WHERE h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 SELECT coalesce(jsonb_agg(jsonb_build_object('outerPlanSha256',encode(o.outer_digest,'hex'),'eventSha256',encode(o.event_digest,'hex')) ORDER BY o.dispatch_no),'[]'::jsonb) INTO outbox
 FROM (SELECT o.dispatch_no,o.outer_digest,o.event_digest FROM bitdx_v2_authority.atomic_fee_v1_outbox o WHERE (o.release_ref,o.release_epoch,o.symbol)=(s.release_ref,s.release_epoch,s.symbol)
 UNION ALL SELECT h.dispatch_no,h.plan_digest,h.event_digest FROM bitdx_v2_authority.historical_release_outbox_v1 h WHERE h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch,h.symbol)=(s.release_ref,s.release_epoch,s.symbol)) o;
 raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',s.release_ref,'releaseEpoch',s.release_epoch,'symbol',s.symbol,
 'writerId',s.writer_id,'writerGeneration',s.generation,'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'bookSha256',encode(book_digest,'hex'),
 'custody',custody,'positions',positions,'feeRecipients',recipients,'effects',effects,'feePostings',postings,'outcomes',outcomes,'outbox',outbox)::text,'UTF8');
 IF jsonb_array_length(effects)>4096 OR jsonb_array_length(outcomes)>2048 OR jsonb_array_length(outbox)>2048 OR octet_length(raw)>2097152 THEN RAISE EXCEPTION 'fee-aware source byte boundary' USING ERRCODE='P8701';END IF;RETURN raw;
END $image$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_scope_mode() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE rel text;ep bigint;belongs boolean;
BEGIN
 IF TG_OP='DELETE' THEN rel:=OLD.release_ref;ep:=OLD.release_epoch;ELSE rel:=NEW.release_ref;ep:=NEW.release_epoch;END IF;
 belongs:=EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(rel,ep));
 IF TG_OP='UPDATE' THEN belongs:=belongs OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(OLD.release_ref,OLD.release_epoch)); END IF;
 IF belongs AND session_user='bitdx_futures_v2_historical_release_executor' THEN
 IF TG_OP<>'UPDATE' OR TG_TABLE_NAME NOT IN('atomic_v3_scope','atomic_v3_custody','atomic_v3_orders') OR NOT EXISTS(SELECT FROM bitdx_v2_authority.historical_release_inflight_v1 f JOIN bitdx_v2_authority.historical_release_intake_v1 i USING(action_ref) JOIN bitdx_v2_authority.historical_release_lease_v1 h USING(authority_ref) WHERE f.tx_id=pg_current_xact_id() AND h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch)=(rel,ep)) THEN RAISE EXCEPTION 'no exact historical fee cancellation mutation authority' USING ERRCODE='P8701'; END IF;
 ELSIF belongs AND session_user<>'bitdx_futures_v3_fee_atomic_executor' THEN
  IF TG_TABLE_NAME='atomic_v3_scope' AND TG_OP='UPDATE' THEN
   IF (NEW.source_seq,NEW.book_seq,NEW.outbox_seq) IS DISTINCT FROM (OLD.source_seq,OLD.book_seq,OLD.outbox_seq) THEN RAISE EXCEPTION 'fee scope cannot fall back to zero-mode source mutation' USING ERRCODE='P8701';END IF;
  ELSIF NOT (TG_TABLE_NAME IN('atomic_v3_scope','atomic_v3_custody') AND TG_OP='INSERT') THEN
   RAISE EXCEPTION 'fee scope excludes old economic mutation' USING ERRCODE='P8701';
  END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $guard$;

CREATE FUNCTION bitdx_v2_authority.historical_release_stock_zero_native_v1(i bitdx_v2_authority.historical_release_intake_v1,h bitdx_v2_authority.historical_release_lease_v1)
RETURNS bytea LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $native$
DECLARE d jsonb:=convert_from(i.plan_bytes,'UTF8')::jsonb;
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; ss bitdx_v2_authority.atomic_v3_scope%ROWTYPE; o bitdx_v2_authority.atomic_v3_orders%ROWTYPE; after_o bitdx_v2_authority.atomic_v3_orders%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; after_c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;
 original_plan bytea;original_reserve bytea;term_digest bytea;pre_book bytea;pre_source bytea;post_book bytea;post_source bytea;
 pre_b bigint;pre_s bigint;before_books jsonb:='{}';book_changed boolean;original_policy_current boolean;original_terms_current boolean:=true;fee_scope_current boolean:=true;held_release numeric;result_raw bytea;event_raw bytea;
BEGIN
 IF session_user<>'bitdx_futures_v2_historical_release_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR h.lane<>'STOCK_ZERO_V3' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.historical_release_inflight_v1 z WHERE z.action_ref=i.action_ref AND z.tx_id=pg_current_xact_id())
 THEN RAISE EXCEPTION 'fixed historical release-only native family required' USING ERRCODE='P8701';END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch)) THEN RAISE EXCEPTION 'historical cancellation exact stock family required' USING ERRCODE='P8701';END IF;
 LOCK TABLE bitdx_v2_authority.ordinary_hold_leases_v1 IN SHARE MODE;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=h.symbol AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'old ordinary writer must not overlap historical native release' USING ERRCODE='P8701';END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol FOR UPDATE;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
 IF (s.writer_id,s.generation,s.source_seq,s.book_seq) IS DISTINCT FROM (d->>'originalWriterId',(d->>'originalWriterGeneration')::bigint,(d->>'sourceSequence')::bigint,(d->>'bookSequence')::bigint)
 OR s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'historical physical source writer/head changed' USING ERRCODE='P8701';END IF;
 pre_s:=s.source_seq;pre_b:=s.book_seq;pre_book:=bitdx_v2_authority.atomic_v3_book_image(h.release_ref,h.release_epoch,h.symbol,pre_b);
 pre_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(pre_book));
 IF (encode(sha256(pre_book),'hex'),encode(sha256(pre_source),'hex')) IS DISTINCT FROM (d->>'bookSha256',d->>'sourceSha256')
 THEN RAISE EXCEPTION 'exact current historical source checkpoint required' USING ERRCODE='P8701';END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.atomic_v3_book_image(h.release_ref,h.release_epoch,ss.symbol,ss.book_seq)),'hex'));
 END LOOP;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(h.release_ref,h.release_epoch,d->>'ownerId') FOR UPDATE;
 SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_v3_orders z WHERE (z.order_id,z.release_ref,z.release_epoch,z.symbol,z.owner_id,z.client_id)=(d->>'orderId',h.release_ref,h.release_epoch,h.symbol,d->>'ownerId',d->>'clientId') FOR UPDATE;
 IF (c.custody_ref,c.revision,c.asset,encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),c.total_raw,c.held_raw) IS DISTINCT FROM
 (d->>'custodyRef',(d->>'custodyVersion')::bigint,d->>'asset',d->>'custodySha256',(d->>'totalRaw')::numeric,(d->>'heldRaw')::numeric)
 OR (o.policy_ref,encode(o.policy_digest,'hex'),o.version,o.remaining_raw,o.risk_raw,o.fee_raw,o.state,o.time_in_force) IS DISTINCT FROM
 (d->>'originalPolicyRef',d->>'originalPolicySha256',(d->>'orderVersion')::bigint,(d->>'remainingQtyRaw')::bigint,(d->>'riskRaw')::bigint,(d->>'positionFeeRaw')::bigint,'OPEN','GTC')
 OR c.revision=9223372036854775807 OR o.version=9223372036854775807 OR o.remaining_raw<=0 OR o.risk_raw<=0
 THEN RAISE EXCEPTION 'exact actual current owned order/hold/custody required' USING ERRCODE='P8701';END IF;
 -- Original trading policy may be expired/inactive. Only the exact immutable
 -- identity is required here; its permissions/rates are never used.
 SELECT z.active AND z.approved_until>clock_timestamp() INTO STRICT original_policy_current FROM bitdx_v2_authority.atomic_v3_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref,z.policy_digest)=(o.release_ref,o.release_epoch,o.symbol,o.policy_ref,o.policy_digest) FOR SHARE;
 SELECT r.plan_digest,r.receipt_digest INTO STRICT original_plan,original_reserve
 FROM bitdx_v2_authority.atomic_v3_receipts r JOIN bitdx_v2_authority.atomic_v3_effect_approvals a USING(effect_id) JOIN bitdx_v2_authority.atomic_v3_outcomes u ON u.plan_ref=r.plan_ref JOIN bitdx_v2_authority.atomic_v3_witness w ON w.plan_ref=u.plan_ref
 WHERE r.plan_ref=o.plan_ref AND a.plan_ref=r.plan_ref AND a.kind='reserve' AND u.order_id=o.order_id AND r.receipt_digest=sha256(r.receipt_bytes)
 AND (u.plan_digest,u.tx_id)=(r.plan_digest,r.tx_id) AND (w.plan_digest,w.outcome_digest,w.tx_id)=(u.plan_digest,u.outcome_digest,u.tx_id);
 IF (encode(original_plan,'hex'),encode(original_reserve,'hex')) IS DISTINCT FROM (d->>'originalPlanSha256',d->>'originalReserveReceiptSha256')
 THEN RAISE EXCEPTION 'original reservation lineage mismatch' USING ERRCODE='P8701';END IF;
 IF d->>'originalFeeTermsSha256' IS DISTINCT FROM '' OR (d->>'openingFeeRaw')::bigint IS DISTINCT FROM 0::bigint OR o.opening_fee_raw<>0 THEN RAISE EXCEPTION 'unexpected fee escrow for zero-fee lane' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.atomic_v3_check_custody(c);
 held_release:=o.risk_raw::numeric+o.fee_raw+0;
 IF held_release<=0 OR held_release>c.held_raw THEN RAISE EXCEPTION 'exact historical hold unavailable' USING ERRCODE='P8702';END IF;
 IF original_policy_current AND original_terms_current AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp()
 THEN RAISE EXCEPTION 'active original trading cancellation must use its existing current mode, not historical release-only' USING ERRCODE='P8701';END IF;
 -- Immutable global effect collision is a hard refusal, not an idempotency
 -- success. Exact original replay was separately resolved before this path.
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(i.effect_id,'EXIT',pg_current_xact_id());
 UPDATE bitdx_v2_authority.atomic_v3_orders SET remaining_raw=0,canceled_raw=o.remaining_raw,risk_raw=0,fee_raw=0,opening_fee_raw=0,state='CANCELED',version=o.version+1 WHERE order_id=o.order_id RETURNING * INTO STRICT after_o;
 UPDATE bitdx_v2_authority.atomic_v3_custody SET held_raw=c.held_raw-held_release,revision=c.revision+1 WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO STRICT after_c;
 PERFORM bitdx_v2_authority.atomic_v3_check_custody(after_c);
 IF after_o.filled_raw<>o.filled_raw OR after_c.total_raw<>c.total_raw OR after_c.held_raw<>c.held_raw-held_release
 THEN RAISE EXCEPTION 'historical cancellation changed non-release state' USING ERRCODE='P8701';END IF;
 result_raw:=convert_to(jsonb_build_object('version',1,'lane',h.lane,'planSha256',encode(i.plan_digest,'hex'),'actionRef',i.action_ref,'effectId',i.effect_id,
 'orderId',o.order_id,'ownerId',o.owner_id,'orderVersionBefore',o.version,'orderVersionAfter',after_o.version,
 'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,'custodySha256Before',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),'custodySha256After',encode(bitdx_v2_authority.atomic_v3_custody_digest(after_c),'hex'),
 'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,
 'canceledQtyRaw',o.remaining_raw,'riskReleasedRaw',o.risk_raw,'positionFeeReleasedRaw',o.fee_raw,'openingFeeReleasedRaw',0,
 'revenueRaw',0,'feeRaw',0,'treasuryRaw',0,'status','CANCELED')::text,'UTF8');
 INSERT INTO bitdx_v2_authority.historical_release_receipts_v1 VALUES(i.action_ref,i.effect_id,h.lane,h.release_ref,h.release_epoch,h.symbol,o.order_id,i.plan_digest,result_raw,sha256(result_raw),pg_current_xact_id());
 event_raw:=convert_to(jsonb_build_object('version',1,'kind','HISTORICAL_RELEASE_ONLY_CANCEL','lane',h.lane,'releaseRef',h.release_ref,'releaseEpoch',h.release_epoch,'symbol',h.symbol,'actionRef',i.action_ref,'effectId',i.effect_id,'planSha256',encode(i.plan_digest,'hex'),'receiptSha256',encode(sha256(result_raw),'hex'),'dispatchNo',s.outbox_seq+1,'destination',h.publisher_destination)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.historical_release_outbox_v1 VALUES(i.action_ref,h.lane,h.release_ref,h.release_epoch,h.symbol,s.outbox_seq+1,h.publisher_destination,h.authority_ref,i.plan_digest,sha256(result_raw),event_raw,sha256(event_raw),pg_current_xact_id());
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol LOOP
  book_changed:=encode(sha256(bitdx_v2_authority.atomic_v3_book_image(h.release_ref,h.release_epoch,ss.symbol,ss.book_seq)),'hex') IS DISTINCT FROM before_books->>ss.symbol;
  IF ss.source_seq=9223372036854775807 OR (book_changed AND ss.book_seq=9223372036854775807) OR (ss.symbol=h.symbol AND NOT book_changed) THEN RAISE EXCEPTION 'historical source sequence exhausted or Book did not change' USING ERRCODE='P8701';END IF;
  UPDATE bitdx_v2_authority.atomic_v3_scope SET source_seq=ss.source_seq+1,book_seq=ss.book_seq+CASE WHEN book_changed THEN 1 ELSE 0 END,outbox_seq=ss.outbox_seq+CASE WHEN ss.symbol=h.symbol THEN 1 ELSE 0 END
   WHERE (release_ref,release_epoch,symbol)=(ss.release_ref,ss.release_epoch,ss.symbol);
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
 post_book:=bitdx_v2_authority.atomic_v3_book_image(h.release_ref,h.release_epoch,h.symbol,s.book_seq);post_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(post_book));
 INSERT INTO bitdx_v2_authority.historical_release_witness_v1 VALUES(i.action_ref,i.plan_digest,sha256(result_raw),pg_current_xact_id(),pre_s,pre_b,sha256(pre_source),sha256(pre_book),s.source_seq,s.book_seq,post_source,post_book,sha256(post_source),sha256(post_book));
 RETURN result_raw;
END $native$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.historical_release_stock_zero_native_v1(bitdx_v2_authority.historical_release_intake_v1,bitdx_v2_authority.historical_release_lease_v1) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.historical_release_stock_fee_native_v1(i bitdx_v2_authority.historical_release_intake_v1,h bitdx_v2_authority.historical_release_lease_v1)
RETURNS bytea LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $native$
DECLARE d jsonb:=convert_from(i.plan_bytes,'UTF8')::jsonb;
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; ss bitdx_v2_authority.atomic_v3_scope%ROWTYPE; o bitdx_v2_authority.atomic_v3_orders%ROWTYPE; after_o bitdx_v2_authority.atomic_v3_orders%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; after_c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;
 original_plan bytea;original_reserve bytea;term_digest bytea;pre_book bytea;pre_source bytea;post_book bytea;post_source bytea;
 pre_b bigint;pre_s bigint;before_books jsonb:='{}';book_changed boolean;original_policy_current boolean;original_terms_current boolean:=true;fee_scope_current boolean:=true;held_release numeric;result_raw bytea;event_raw bytea;
BEGIN
 IF session_user<>'bitdx_futures_v2_historical_release_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR h.lane<>'STOCK_FEE_V1' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.historical_release_inflight_v1 z WHERE z.action_ref=i.action_ref AND z.tx_id=pg_current_xact_id())
 THEN RAISE EXCEPTION 'fixed historical release-only native family required' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(h.release_ref,h.release_epoch)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(x.release_ref,x.release_epoch,x.symbol)))
 THEN RAISE EXCEPTION 'historical cancellation exact complete original stock fee family required' USING ERRCODE='P8701';END IF;
 LOCK TABLE bitdx_v2_authority.ordinary_hold_leases_v1 IN SHARE MODE;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=h.symbol AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'old ordinary writer must not overlap historical native release' USING ERRCODE='P8701';END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol FOR UPDATE;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
 IF (s.writer_id,s.generation,s.source_seq,s.book_seq) IS DISTINCT FROM (d->>'originalWriterId',(d->>'originalWriterGeneration')::bigint,(d->>'sourceSequence')::bigint,(d->>'bookSequence')::bigint)
 OR s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'historical physical source writer/head changed' USING ERRCODE='P8701';END IF;
 pre_s:=s.source_seq;pre_b:=s.book_seq;pre_book:=bitdx_v2_authority.atomic_fee_v1_book_image(h.release_ref,h.release_epoch,h.symbol,pre_b);
 pre_source:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(pre_book));
 IF (encode(sha256(pre_book),'hex'),encode(sha256(pre_source),'hex')) IS DISTINCT FROM (d->>'bookSha256',d->>'sourceSha256')
 THEN RAISE EXCEPTION 'exact current historical source checkpoint required' USING ERRCODE='P8701';END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.atomic_fee_v1_book_image(h.release_ref,h.release_epoch,ss.symbol,ss.book_seq)),'hex'));
 END LOOP;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(h.release_ref,h.release_epoch,d->>'ownerId') FOR UPDATE;
 SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_v3_orders z WHERE (z.order_id,z.release_ref,z.release_epoch,z.symbol,z.owner_id,z.client_id)=(d->>'orderId',h.release_ref,h.release_epoch,h.symbol,d->>'ownerId',d->>'clientId') FOR UPDATE;
 IF (c.custody_ref,c.revision,c.asset,encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),c.total_raw,c.held_raw) IS DISTINCT FROM
 (d->>'custodyRef',(d->>'custodyVersion')::bigint,d->>'asset',d->>'custodySha256',(d->>'totalRaw')::numeric,(d->>'heldRaw')::numeric)
 OR (o.policy_ref,encode(o.policy_digest,'hex'),o.version,o.remaining_raw,o.risk_raw,o.fee_raw,o.state,o.time_in_force) IS DISTINCT FROM
 (d->>'originalPolicyRef',d->>'originalPolicySha256',(d->>'orderVersion')::bigint,(d->>'remainingQtyRaw')::bigint,(d->>'riskRaw')::bigint,(d->>'positionFeeRaw')::bigint,'OPEN','GTC')
 OR c.revision=9223372036854775807 OR o.version=9223372036854775807 OR o.remaining_raw<=0 OR o.risk_raw<=0
 THEN RAISE EXCEPTION 'exact actual current owner's order/hold/custody required' USING ERRCODE='P8701';END IF;
 -- Original trading policy may be expired/inactive. Only the exact immutable
 -- identity is required here; its permissions/rates are never used.
 SELECT z.active AND z.approved_until>clock_timestamp() INTO STRICT original_policy_current FROM bitdx_v2_authority.atomic_v3_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref,z.policy_digest)=(o.release_ref,o.release_epoch,o.symbol,o.policy_ref,o.policy_digest) FOR SHARE;
 SELECT p.outer_digest,r.original_digest INTO STRICT original_plan,original_reserve
 FROM bitdx_v2_authority.atomic_fee_v1_plan p JOIN bitdx_v2_authority.atomic_fee_v1_order_receipts r USING(plan_ref)
 JOIN bitdx_v2_authority.atomic_fee_v1_outcomes u USING(plan_ref) JOIN bitdx_v2_authority.atomic_fee_v1_witness w USING(plan_ref)
 WHERE p.plan_ref=o.plan_ref AND p.order_id=o.order_id AND r.kind='reserve' AND r.original_digest=sha256(r.original_bytes)
 AND (u.outer_digest,u.tx_id)=(p.outer_digest,r.tx_id) AND (w.outer_digest,w.outcome_digest,w.tx_id)=(u.outer_digest,u.outcome_digest,u.tx_id);
 IF (encode(original_plan,'hex'),encode(original_reserve,'hex')) IS DISTINCT FROM (d->>'originalPlanSha256',d->>'originalReserveReceiptSha256')
 THEN RAISE EXCEPTION 'original reservation lineage mismatch' USING ERRCODE='P8701';END IF;
 SELECT t.terms_digest,t.approved_until>clock_timestamp() INTO STRICT term_digest,original_terms_current FROM bitdx_v2_authority.atomic_fee_v1_order_terms z JOIN bitdx_v2_authority.atomic_fee_v1_terms t USING(terms_digest)
 WHERE z.order_id=o.order_id AND (t.release_ref,t.release_epoch,t.symbol,t.owner_id,t.policy_ref,t.policy_digest)=(o.release_ref,o.release_epoch,o.symbol,o.owner_id,o.policy_ref,o.policy_digest);
 IF encode(term_digest,'hex') IS DISTINCT FROM d->>'originalFeeTermsSha256' OR o.opening_fee_raw IS DISTINCT FROM (d->>'openingFeeRaw')::bigint THEN RAISE EXCEPTION 'exact original immutable fee escrow identity required' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);
 held_release:=o.risk_raw::numeric+o.fee_raw+o.opening_fee_raw;
 IF held_release<=0 OR held_release>c.held_raw THEN RAISE EXCEPTION 'exact historical hold unavailable' USING ERRCODE='P8702';END IF;
 SELECT NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(h.release_ref,h.release_epoch)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(x.release_ref,x.release_epoch,x.symbol) AND z.active AND z.approved_until>clock_timestamp())) INTO fee_scope_current;
 IF original_policy_current AND original_terms_current AND fee_scope_current AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp()
 THEN RAISE EXCEPTION 'active original trading cancellation must use its existing current mode, not historical release-only' USING ERRCODE='P8701';END IF;
 -- Immutable global effect collision is a hard refusal, not an idempotency
 -- success. Exact original replay was separately resolved before this path.
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(i.effect_id,'EXIT',pg_current_xact_id());
 UPDATE bitdx_v2_authority.atomic_v3_orders SET remaining_raw=0,canceled_raw=o.remaining_raw,risk_raw=0,fee_raw=0,opening_fee_raw=0,state='CANCELED',version=o.version+1 WHERE order_id=o.order_id RETURNING * INTO STRICT after_o;
 UPDATE bitdx_v2_authority.atomic_v3_custody SET held_raw=c.held_raw-held_release,revision=c.revision+1 WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO STRICT after_c;
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(after_c);
 IF after_o.filled_raw<>o.filled_raw OR after_c.total_raw<>c.total_raw OR after_c.held_raw<>c.held_raw-held_release
 THEN RAISE EXCEPTION 'historical cancellation changed non-release state' USING ERRCODE='P8701';END IF;
 result_raw:=convert_to(jsonb_build_object('version',1,'lane',h.lane,'planSha256',encode(i.plan_digest,'hex'),'actionRef',i.action_ref,'effectId',i.effect_id,
 'orderId',o.order_id,'ownerId',o.owner_id,'orderVersionBefore',o.version,'orderVersionAfter',after_o.version,
 'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,'custodySha256Before',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),'custodySha256After',encode(bitdx_v2_authority.atomic_v3_custody_digest(after_c),'hex'),
 'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,
 'canceledQtyRaw',o.remaining_raw,'riskReleasedRaw',o.risk_raw,'positionFeeReleasedRaw',o.fee_raw,'openingFeeReleasedRaw',o.opening_fee_raw,
 'revenueRaw',0,'feeRaw',0,'treasuryRaw',0,'status','CANCELED')::text,'UTF8');
 INSERT INTO bitdx_v2_authority.historical_release_receipts_v1 VALUES(i.action_ref,i.effect_id,h.lane,h.release_ref,h.release_epoch,h.symbol,o.order_id,i.plan_digest,result_raw,sha256(result_raw),pg_current_xact_id());
 event_raw:=convert_to(jsonb_build_object('version',1,'kind','HISTORICAL_RELEASE_ONLY_CANCEL','lane',h.lane,'releaseRef',h.release_ref,'releaseEpoch',h.release_epoch,'symbol',h.symbol,'actionRef',i.action_ref,'effectId',i.effect_id,'planSha256',encode(i.plan_digest,'hex'),'receiptSha256',encode(sha256(result_raw),'hex'),'dispatchNo',s.outbox_seq+1,'destination',h.publisher_destination)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.historical_release_outbox_v1 VALUES(i.action_ref,h.lane,h.release_ref,h.release_epoch,h.symbol,s.outbox_seq+1,h.publisher_destination,h.authority_ref,i.plan_digest,sha256(result_raw),event_raw,sha256(event_raw),pg_current_xact_id());
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol LOOP
  book_changed:=encode(sha256(bitdx_v2_authority.atomic_fee_v1_book_image(h.release_ref,h.release_epoch,ss.symbol,ss.book_seq)),'hex') IS DISTINCT FROM before_books->>ss.symbol;
  IF ss.source_seq=9223372036854775807 OR (book_changed AND ss.book_seq=9223372036854775807) OR (ss.symbol=h.symbol AND NOT book_changed) THEN RAISE EXCEPTION 'historical source sequence exhausted or Book did not change' USING ERRCODE='P8701';END IF;
  UPDATE bitdx_v2_authority.atomic_v3_scope SET source_seq=ss.source_seq+1,book_seq=ss.book_seq+CASE WHEN book_changed THEN 1 ELSE 0 END,outbox_seq=ss.outbox_seq+CASE WHEN ss.symbol=h.symbol THEN 1 ELSE 0 END
   WHERE (release_ref,release_epoch,symbol)=(ss.release_ref,ss.release_epoch,ss.symbol);
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
 post_book:=bitdx_v2_authority.atomic_fee_v1_book_image(h.release_ref,h.release_epoch,h.symbol,s.book_seq);post_source:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(post_book));
 INSERT INTO bitdx_v2_authority.historical_release_witness_v1 VALUES(i.action_ref,i.plan_digest,sha256(result_raw),pg_current_xact_id(),pre_s,pre_b,sha256(pre_source),sha256(pre_book),s.source_seq,s.book_seq,post_source,post_book,sha256(post_source),sha256(post_book));
 RETURN result_raw;
END $native$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.historical_release_stock_fee_native_v1(bitdx_v2_authority.historical_release_intake_v1,bitdx_v2_authority.historical_release_lease_v1) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.historical_release_bi2x_native_v1(i bitdx_v2_authority.historical_release_intake_v1,h bitdx_v2_authority.historical_release_lease_v1)
RETURNS bytea LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $native$
DECLARE d jsonb:=convert_from(i.plan_bytes,'UTF8')::jsonb;
 s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; ss bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; o bitdx_v2_authority.bi2x_atomic_v4_orders%ROWTYPE; after_o bitdx_v2_authority.bi2x_atomic_v4_orders%ROWTYPE;
 c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE; after_c bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;
 original_plan bytea;original_reserve bytea;term_digest bytea;pre_book bytea;pre_source bytea;post_book bytea;post_source bytea;
 pre_b bigint;pre_s bigint;before_books jsonb:='{}';book_changed boolean;original_policy_current boolean;original_terms_current boolean:=true;fee_scope_current boolean:=true;held_release numeric;result_raw bytea;event_raw bytea;
BEGIN
 IF session_user<>'bitdx_futures_v2_historical_release_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR h.lane<>'BI2X_ONLY' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.historical_release_inflight_v1 z WHERE z.action_ref=i.action_ref AND z.tx_id=pg_current_xact_id())
 THEN RAISE EXCEPTION 'fixed historical release-only native family required' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();
 LOCK TABLE bitdx_v2_authority.ordinary_hold_leases_v1 IN SHARE MODE;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=h.symbol AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'old ordinary writer must not overlap historical native release' USING ERRCODE='P8701';END IF;
 PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol FOR UPDATE;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
 IF (s.writer_id,s.generation,s.source_seq,s.book_seq) IS DISTINCT FROM (d->>'originalWriterId',(d->>'originalWriterGeneration')::bigint,(d->>'sourceSequence')::bigint,(d->>'bookSequence')::bigint)
 OR s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'historical physical source writer/head changed' USING ERRCODE='P8701';END IF;
 pre_s:=s.source_seq;pre_b:=s.book_seq;pre_book:=bitdx_v2_authority.bi2x_atomic_v4_book_image(h.release_ref,h.release_epoch,h.symbol,pre_b);
 pre_source:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(pre_book));
 IF (encode(sha256(pre_book),'hex'),encode(sha256(pre_source),'hex')) IS DISTINCT FROM (d->>'bookSha256',d->>'sourceSha256')
 THEN RAISE EXCEPTION 'exact current historical source checkpoint required' USING ERRCODE='P8701';END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.bi2x_atomic_v4_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.bi2x_atomic_v4_book_image(h.release_ref,h.release_epoch,ss.symbol,ss.book_seq)),'hex'));
 END LOOP;
 SELECT * INTO STRICT c FROM bitdx_v2_authority.bi2x_atomic_v4_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(h.release_ref,h.release_epoch,d->>'ownerId') FOR UPDATE;
 SELECT * INTO STRICT o FROM bitdx_v2_authority.bi2x_atomic_v4_orders z WHERE (z.order_id,z.release_ref,z.release_epoch,z.symbol,z.owner_id,z.client_id)=(d->>'orderId',h.release_ref,h.release_epoch,h.symbol,d->>'ownerId',d->>'clientId') FOR UPDATE;
 IF (c.custody_ref,c.revision,c.asset,encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex'),c.total_raw,c.held_raw) IS DISTINCT FROM
 (d->>'custodyRef',(d->>'custodyVersion')::bigint,d->>'asset',d->>'custodySha256',(d->>'totalRaw')::numeric,(d->>'heldRaw')::numeric)
 OR (o.policy_ref,encode(o.policy_digest,'hex'),o.version,o.remaining_raw,o.risk_raw,o.fee_raw,o.state,o.time_in_force) IS DISTINCT FROM
 (d->>'originalPolicyRef',d->>'originalPolicySha256',(d->>'orderVersion')::bigint,(d->>'remainingQtyRaw')::bigint,(d->>'riskRaw')::bigint,(d->>'positionFeeRaw')::bigint,'OPEN','GTC')
 OR c.revision=9223372036854775807 OR o.version=9223372036854775807 OR o.remaining_raw<=0 OR o.risk_raw<=0
 THEN RAISE EXCEPTION 'exact actual current owner's order/hold/custody required' USING ERRCODE='P8701';END IF;
 -- Original trading policy may be expired/inactive. Only the exact immutable
 -- identity is required here; its permissions/rates are never used.
 SELECT z.active AND z.approved_until>clock_timestamp() INTO STRICT original_policy_current FROM bitdx_v2_authority.bi2x_atomic_v4_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref,z.policy_digest)=(o.release_ref,o.release_epoch,o.symbol,o.policy_ref,o.policy_digest) FOR SHARE;
 SELECT r.plan_digest,r.receipt_digest INTO STRICT original_plan,original_reserve
 FROM bitdx_v2_authority.bi2x_atomic_v4_receipts r JOIN bitdx_v2_authority.bi2x_atomic_v4_effect_approvals a USING(effect_id) JOIN bitdx_v2_authority.bi2x_atomic_v4_outcomes u ON u.plan_ref=r.plan_ref JOIN bitdx_v2_authority.bi2x_atomic_v4_witness w ON w.plan_ref=u.plan_ref
 WHERE r.plan_ref=o.plan_ref AND a.plan_ref=r.plan_ref AND a.kind='reserve' AND u.order_id=o.order_id AND r.receipt_digest=sha256(r.receipt_bytes)
 AND (u.plan_digest,u.tx_id)=(r.plan_digest,r.tx_id) AND (w.plan_digest,w.outcome_digest,w.tx_id)=(u.plan_digest,u.outcome_digest,u.tx_id);
 IF (encode(original_plan,'hex'),encode(original_reserve,'hex')) IS DISTINCT FROM (d->>'originalPlanSha256',d->>'originalReserveReceiptSha256')
 THEN RAISE EXCEPTION 'original reservation lineage mismatch' USING ERRCODE='P8701';END IF;
 IF d->>'originalFeeTermsSha256' IS DISTINCT FROM '' OR (d->>'openingFeeRaw')::bigint IS DISTINCT FROM 0::bigint THEN RAISE EXCEPTION 'unexpected fee escrow for zero-fee lane' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(c);
 held_release:=o.risk_raw::numeric+o.fee_raw+0;
 IF held_release<=0 OR held_release>c.held_raw THEN RAISE EXCEPTION 'exact historical hold unavailable' USING ERRCODE='P8702';END IF;
 IF original_policy_current AND original_terms_current AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp()
 THEN RAISE EXCEPTION 'active original trading cancellation must use its existing current mode, not historical release-only' USING ERRCODE='P8701';END IF;
 -- Immutable global effect collision is a hard refusal, not an idempotency
 -- success. Exact original replay was separately resolved before this path.
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(i.effect_id,'EXIT',pg_current_xact_id());
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_orders SET remaining_raw=0,canceled_raw=o.remaining_raw,risk_raw=0,fee_raw=0,state='CANCELED',version=o.version+1 WHERE order_id=o.order_id RETURNING * INTO STRICT after_o;
 UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody SET held_raw=c.held_raw-held_release,revision=c.revision+1 WHERE (release_ref,release_epoch,owner_id)=(c.release_ref,c.release_epoch,c.owner_id) RETURNING * INTO STRICT after_c;
 PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(after_c);
 IF after_o.filled_raw<>o.filled_raw OR after_c.total_raw<>c.total_raw OR after_c.held_raw<>c.held_raw-held_release
 THEN RAISE EXCEPTION 'historical cancellation changed non-release state' USING ERRCODE='P8701';END IF;
 result_raw:=convert_to(jsonb_build_object('version',1,'lane',h.lane,'planSha256',encode(i.plan_digest,'hex'),'actionRef',i.action_ref,'effectId',i.effect_id,
 'orderId',o.order_id,'ownerId',o.owner_id,'orderVersionBefore',o.version,'orderVersionAfter',after_o.version,
 'custodyVersionBefore',c.revision,'custodyVersionAfter',after_c.revision,'custodySha256Before',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(c),'hex'),'custodySha256After',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(after_c),'hex'),
 'totalBeforeRaw',c.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',c.held_raw::text,'heldAfterRaw',after_c.held_raw::text,
 'canceledQtyRaw',o.remaining_raw,'riskReleasedRaw',o.risk_raw,'positionFeeReleasedRaw',o.fee_raw,'openingFeeReleasedRaw',0,
 'revenueRaw',0,'feeRaw',0,'treasuryRaw',0,'status','CANCELED')::text,'UTF8');
 INSERT INTO bitdx_v2_authority.historical_release_receipts_v1 VALUES(i.action_ref,i.effect_id,h.lane,h.release_ref,h.release_epoch,h.symbol,o.order_id,i.plan_digest,result_raw,sha256(result_raw),pg_current_xact_id());
 event_raw:=convert_to(jsonb_build_object('version',1,'kind','HISTORICAL_RELEASE_ONLY_CANCEL','lane',h.lane,'releaseRef',h.release_ref,'releaseEpoch',h.release_epoch,'symbol',h.symbol,'actionRef',i.action_ref,'effectId',i.effect_id,'planSha256',encode(i.plan_digest,'hex'),'receiptSha256',encode(sha256(result_raw),'hex'),'dispatchNo',s.outbox_seq+1,'destination',h.publisher_destination)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.historical_release_outbox_v1 VALUES(i.action_ref,h.lane,h.release_ref,h.release_epoch,h.symbol,s.outbox_seq+1,h.publisher_destination,h.authority_ref,i.plan_digest,sha256(result_raw),event_raw,sha256(event_raw),pg_current_xact_id());
 FOR ss IN SELECT * FROM bitdx_v2_authority.bi2x_atomic_v4_scope z WHERE (z.release_ref,z.release_epoch)=(h.release_ref,h.release_epoch) ORDER BY z.symbol LOOP
  book_changed:=encode(sha256(bitdx_v2_authority.bi2x_atomic_v4_book_image(h.release_ref,h.release_epoch,ss.symbol,ss.book_seq)),'hex') IS DISTINCT FROM before_books->>ss.symbol;
  IF ss.source_seq=9223372036854775807 OR (book_changed AND ss.book_seq=9223372036854775807) OR (ss.symbol=h.symbol AND NOT book_changed) THEN RAISE EXCEPTION 'historical source sequence exhausted or Book did not change' USING ERRCODE='P8701';END IF;
  UPDATE bitdx_v2_authority.bi2x_atomic_v4_scope SET source_seq=ss.source_seq+1,book_seq=ss.book_seq+CASE WHEN book_changed THEN 1 ELSE 0 END,outbox_seq=ss.outbox_seq+CASE WHEN ss.symbol=h.symbol THEN 1 ELSE 0 END
   WHERE (release_ref,release_epoch,symbol)=(ss.release_ref,ss.release_epoch,ss.symbol);
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
 post_book:=bitdx_v2_authority.bi2x_atomic_v4_book_image(h.release_ref,h.release_epoch,h.symbol,s.book_seq);post_source:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(post_book));
 INSERT INTO bitdx_v2_authority.historical_release_witness_v1 VALUES(i.action_ref,i.plan_digest,sha256(result_raw),pg_current_xact_id(),pre_s,pre_b,sha256(pre_source),sha256(pre_book),s.source_seq,s.book_seq,post_source,post_book,sha256(post_source),sha256(post_book));
 RETURN result_raw;
END $native$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.historical_release_bi2x_native_v1(bitdx_v2_authority.historical_release_intake_v1,bitdx_v2_authority.historical_release_lease_v1) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.require_historical_release_lease_v1(authority_arg text,writer_arg text,generation_arg bigint,lease_hash bytea)
RETURNS bitdx_v2_authority.historical_release_lease_v1 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lease$
DECLARE h bitdx_v2_authority.historical_release_lease_v1%ROWTYPE;
BEGIN
 SELECT * INTO STRICT h FROM bitdx_v2_authority.historical_release_lease_v1 z
 WHERE (z.authority_ref,z.writer_id,z.generation,z.lease_digest)=(authority_arg,writer_arg,generation_arg,lease_hash)
 AND z.active AND z.expires_at>clock_timestamp();
 IF EXISTS(SELECT FROM bitdx_v2_authority.historical_release_lease_v1 z WHERE
 (z.lane,z.release_ref,z.release_epoch,z.symbol)=(h.lane,h.release_ref,h.release_epoch,h.symbol) AND z.authority_ref<>h.authority_ref
 AND (z.generation>h.generation OR (z.active AND z.expires_at>clock_timestamp())))
 THEN RAISE EXCEPTION 'stale or competing independent release-only lease' USING ERRCODE='P8701';END IF;
 RETURN h;
END $lease$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.require_historical_release_lease_v1(text,text,bigint,bytea) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.execute_historical_release_cancel_v1(raw_plan bytea,owner_ref text,owner_key bytea,owner_sig bytea,release_ref_arg text,release_key bytea,release_sig bytea,checkpoint_ref_arg text,checkpoint_key bytea,checkpoint_sig bytea,lease_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE d jsonb;i bitdx_v2_authority.historical_release_intake_v1%ROWTYPE;h bitdx_v2_authority.historical_release_lease_v1%ROWTYPE; result bytea;
BEGIN
 IF session_user<>'bitdx_futures_v2_historical_release_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR NOT EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname=session_user AND r.rolcanlogin AND NOT(r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls))
 OR coalesce(octet_length(raw_plan),0) NOT BETWEEN 1 AND 16384 OR octet_length(lease_hash) IS DISTINCT FROM 32
 OR octet_length(owner_key) IS DISTINCT FROM 32 OR octet_length(release_key) IS DISTINCT FROM 32 OR octet_length(checkpoint_key) IS DISTINCT FROM 32
 OR octet_length(owner_sig) IS DISTINCT FROM 64 OR octet_length(release_sig) IS DISTINCT FROM 64 OR octet_length(checkpoint_sig) IS DISTINCT FROM 64
 OR owner_ref IS NULL OR release_ref_arg IS NULL OR checkpoint_ref_arg IS NULL OR owner_ref IN(release_ref_arg,checkpoint_ref_arg) OR release_ref_arg=checkpoint_ref_arg
 OR owner_key IN(release_key,checkpoint_key) OR release_key=checkpoint_key
 THEN RAISE EXCEPTION 'fixed historical release-only role and proof roster required' USING ERRCODE='P8701'; END IF;
 d:=convert_from(raw_plan,'UTF8')::jsonb;
 IF jsonb_typeof(d) IS DISTINCT FROM 'object' OR (d->>'version') IS DISTINCT FROM '1' OR d->>'asset' IS DISTINCT FROM 'BI2XUSD'
 OR d->>'cancelLeaseSha256' IS DISTINCT FROM encode(lease_hash,'hex')
 THEN RAISE EXCEPTION 'historical cancellation plan scope mismatch' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.historical_release_intake_v1 z WHERE z.action_ref=d->>'actionRef' AND z.effect_id=d->>'effectId'
 AND z.authority_ref=d->>'releaseAuthorityRef' AND z.plan_bytes=raw_plan AND z.plan_digest=sha256(raw_plan)
 AND (z.owner_signer_ref,z.owner_key_digest,z.owner_signature,z.release_signature,z.checkpoint_signature)=(owner_ref,owner_key,owner_sig,release_sig,checkpoint_sig) FOR SHARE;
 -- The independently provisioned original lease row is immutable except
 -- revocation; hold it while verifying and applying exact native state.
 LOCK TABLE bitdx_v2_authority.historical_release_lease_v1 IN SHARE MODE;
 SELECT * INTO STRICT h FROM bitdx_v2_authority.historical_release_lease_v1 z WHERE z.authority_ref=i.authority_ref FOR SHARE;
 h:=bitdx_v2_authority.require_historical_release_lease_v1(i.authority_ref,d->>'cancelWriterId',(d->>'cancelWriterGeneration')::bigint,lease_hash);
 IF (h.lane,h.release_ref,h.release_epoch,h.symbol,encode(h.authority_digest,'hex'),h.release_signer_ref,h.release_key_digest,h.checkpoint_signer_ref,h.checkpoint_key_digest)
 IS DISTINCT FROM (d->>'lane',d->>'releaseRef',(d->>'releaseEpoch')::bigint,d->>'symbol',d->>'releaseAuthoritySha256',release_ref_arg,release_key,checkpoint_ref_arg,checkpoint_key)
 OR i.approved_until<=clock_timestamp() OR (d->>'observedUnix')::bigint>extract(epoch FROM clock_timestamp())
 OR (d->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp()) OR (d->>'expiresUnix')::bigint<=(d->>'observedUnix')::bigint
 OR (d->>'expiresUnix')::bigint>least(extract(epoch FROM h.expires_at),extract(epoch FROM i.approved_until))
 THEN RAISE EXCEPTION 'current independent cancellation consent unavailable' USING ERRCODE='P8701';END IF;
 SELECT e.receipt_bytes INTO result FROM bitdx_v2_authority.historical_release_receipts_v1 e
 JOIN bitdx_v2_authority.historical_release_outbox_v1 o USING(action_ref) JOIN bitdx_v2_authority.historical_release_witness_v1 w USING(action_ref)
 JOIN bitdx_v2_authority.atomic_v3_effect_identity g ON (g.effect_id,g.kind,g.tx_id)=(e.effect_id,'EXIT',e.tx_id)
 WHERE (e.lane,e.release_ref,e.release_epoch,e.symbol)=(h.lane,h.release_ref,h.release_epoch,h.symbol)
 AND (o.lane,o.release_ref,o.release_epoch,o.symbol)=(e.lane,e.release_ref,e.release_epoch,e.symbol) AND o.event_digest=sha256(o.event_bytes)
 AND e.action_ref=i.action_ref AND e.effect_id=i.effect_id AND e.plan_digest=i.plan_digest AND e.receipt_digest=sha256(e.receipt_bytes)
 AND (o.plan_digest,o.receipt_digest,o.tx_id)=(e.plan_digest,e.receipt_digest,e.tx_id)
 AND (w.plan_digest,w.receipt_digest,w.tx_id)=(e.plan_digest,e.receipt_digest,e.tx_id);
 IF FOUND THEN RETURN result;END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.historical_release_receipts_v1 z WHERE z.action_ref=i.action_ref OR z.effect_id=i.effect_id)
 OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_inflight_v1 z WHERE z.action_ref=i.action_ref OR z.tx_id=pg_current_xact_id())
 THEN RAISE EXCEPTION 'historical cancellation unresolved/collision; reconcile only' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_v2_historical_release_publication_reader' AND r.rolcanlogin
 AND NOT(r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_historical_release_publication_v1(text,text,bigint,bytea,bigint)','EXECUTE'))
 THEN RAISE EXCEPTION 'independent historical release publication role unavailable' USING ERRCODE='P8701';END IF;
 INSERT INTO bitdx_v2_authority.historical_release_inflight_v1 VALUES(i.action_ref,pg_current_xact_id());
 CASE h.lane
 WHEN 'STOCK_ZERO_V3' THEN result:=bitdx_v2_authority.historical_release_stock_zero_native_v1(i,h);
 WHEN 'STOCK_FEE_V1' THEN result:=bitdx_v2_authority.historical_release_stock_fee_native_v1(i,h);
 WHEN 'BI2X_ONLY' THEN result:=bitdx_v2_authority.historical_release_bi2x_native_v1(i,h);
 ELSE RAISE EXCEPTION 'unsupported historical release-only family' USING ERRCODE='P8701';END CASE;
 RETURN result;
END $execute$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.execute_historical_release_cancel_v1(bytea,text,bytea,bytea,text,bytea,bytea,text,bytea,bytea,bytea) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.check_historical_release_commit_v1() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE i bitdx_v2_authority.historical_release_intake_v1%ROWTYPE;h bitdx_v2_authority.historical_release_lease_v1%ROWTYPE;
 d jsonb;rec jsonb;e bitdx_v2_authority.historical_release_receipts_v1%ROWTYPE;w bitdx_v2_authority.historical_release_witness_v1%ROWTYPE;
 o bitdx_v2_authority.historical_release_outbox_v1%ROWTYPE;ss bitdx_v2_authority.atomic_v3_scope%ROWTYPE;bs bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;bc bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;
 ord bitdx_v2_authority.atomic_v3_orders%ROWTYPE;bord bitdx_v2_authority.bi2x_atomic_v4_orders%ROWTYPE;actual_book bytea;actual_source bytea;
BEGIN
 IF session_user<>'bitdx_futures_v2_historical_release_executor' OR NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'historical deferred Tx lineage mismatch' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.historical_release_intake_v1 WHERE action_ref=NEW.action_ref;
 d:=convert_from(i.plan_bytes,'UTF8')::jsonb;
 h:=bitdx_v2_authority.require_historical_release_lease_v1(i.authority_ref,d->>'cancelWriterId',(d->>'cancelWriterGeneration')::bigint,decode(d->>'cancelLeaseSha256','hex'));
 IF i.approved_until<=clock_timestamp() OR (d->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=h.symbol AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 OR NOT EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_v2_historical_release_publication_reader' AND r.rolcanlogin
 AND NOT(r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_historical_release_publication_v1(text,text,bigint,bytea,bigint)','EXECUTE'))
 THEN RAISE EXCEPTION 'historical deferred current independent approval unavailable' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.historical_release_receipts_v1 WHERE action_ref=i.action_ref AND tx_id=NEW.tx_id;
 SELECT * INTO STRICT o FROM bitdx_v2_authority.historical_release_outbox_v1 WHERE action_ref=i.action_ref AND tx_id=NEW.tx_id;
 SELECT * INTO STRICT w FROM bitdx_v2_authority.historical_release_witness_v1 WHERE action_ref=i.action_ref AND tx_id=NEW.tx_id;
 IF (e.lane,e.release_ref,e.release_epoch,e.symbol,e.order_id,e.plan_digest,e.effect_id) IS DISTINCT FROM (h.lane,h.release_ref,h.release_epoch,h.symbol,d->>'orderId',i.plan_digest,i.effect_id)
 OR (o.lane,o.release_ref,o.release_epoch,o.symbol,o.authority_ref,o.destination,o.plan_digest,o.receipt_digest) IS DISTINCT FROM (h.lane,h.release_ref,h.release_epoch,h.symbol,h.authority_ref,h.publisher_destination,e.plan_digest,e.receipt_digest)
 OR (w.plan_digest,w.receipt_digest,w.pre_source_seq,w.pre_book_seq,encode(w.pre_source_digest,'hex'),encode(w.pre_book_digest,'hex')) IS DISTINCT FROM
 (e.plan_digest,e.receipt_digest,(d->>'sourceSequence')::bigint,(d->>'bookSequence')::bigint,d->>'sourceSha256',d->>'bookSha256')
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity z WHERE z.effect_id=i.effect_id AND z.kind='EXIT' AND z.tx_id=NEW.tx_id)
 THEN RAISE EXCEPTION 'historical deferred immutable effect/receipt/outbox/witness lineage mismatch' USING ERRCODE='P8701';END IF;
 rec:=convert_from(e.receipt_bytes,'UTF8')::jsonb;
 IF h.lane='BI2X_ONLY' THEN
  SELECT * INTO STRICT bs FROM bitdx_v2_authority.bi2x_atomic_v4_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
  SELECT * INTO STRICT bord FROM bitdx_v2_authority.bi2x_atomic_v4_orders z WHERE order_id=e.order_id;
  SELECT * INTO STRICT bc FROM bitdx_v2_authority.bi2x_atomic_v4_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(h.release_ref,h.release_epoch,d->>'ownerId');
  PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_custody(bc);
  IF (bs.source_seq,bs.book_seq,bs.outbox_seq,bs.writer_id,bs.generation,bord.version,bord.state,bord.remaining_raw,bord.canceled_raw,bord.risk_raw,bord.fee_raw,
   bc.revision,bc.total_raw,bc.held_raw,encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(bc),'hex')) IS DISTINCT FROM
  (w.post_source_seq,w.post_book_seq,o.dispatch_no,d->>'originalWriterId',(d->>'originalWriterGeneration')::bigint,
   (rec->>'orderVersionAfter')::bigint,'CANCELED',0::bigint,(d->>'remainingQtyRaw')::bigint,0::bigint,0::bigint,
   (rec->>'custodyVersionAfter')::bigint,(d->>'totalRaw')::numeric,(rec->>'heldAfterRaw')::numeric,rec->>'custodySha256After')
  THEN RAISE EXCEPTION 'historical BI2X final custody/order mismatch' USING ERRCODE='P8701';END IF;
  actual_book:=bitdx_v2_authority.bi2x_atomic_v4_book_image(h.release_ref,h.release_epoch,h.symbol,bs.book_seq);
  actual_source:=bitdx_v2_authority.bi2x_atomic_v4_source_image(bs,sha256(actual_book));
 ELSE
  SELECT * INTO STRICT ss FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
  SELECT * INTO STRICT ord FROM bitdx_v2_authority.atomic_v3_orders z WHERE order_id=e.order_id;
  SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(h.release_ref,h.release_epoch,d->>'ownerId');
  IF (ss.source_seq,ss.book_seq,ss.outbox_seq,ss.writer_id,ss.generation,ord.version,ord.state,ord.remaining_raw,ord.canceled_raw,ord.risk_raw,ord.fee_raw,ord.opening_fee_raw,
   c.revision,c.total_raw,c.held_raw,encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex')) IS DISTINCT FROM
  (w.post_source_seq,w.post_book_seq,o.dispatch_no,d->>'originalWriterId',(d->>'originalWriterGeneration')::bigint,
   (rec->>'orderVersionAfter')::bigint,'CANCELED',0::bigint,(d->>'remainingQtyRaw')::bigint,0::bigint,0::bigint,0::bigint,
   (rec->>'custodyVersionAfter')::bigint,(d->>'totalRaw')::numeric,(rec->>'heldAfterRaw')::numeric,rec->>'custodySha256After')
  THEN RAISE EXCEPTION 'historical stock final custody/order mismatch' USING ERRCODE='P8701';END IF;
  IF h.lane='STOCK_FEE_V1' THEN
   PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);
   actual_book:=bitdx_v2_authority.atomic_fee_v1_book_image(h.release_ref,h.release_epoch,h.symbol,ss.book_seq);
   actual_source:=bitdx_v2_authority.atomic_fee_v1_source_image(ss,sha256(actual_book));
  ELSE
   PERFORM bitdx_v2_authority.atomic_v3_check_custody(c);
   actual_book:=bitdx_v2_authority.atomic_v3_book_image(h.release_ref,h.release_epoch,h.symbol,ss.book_seq);
   actual_source:=bitdx_v2_authority.atomic_v3_source_image(ss,sha256(actual_book));
  END IF;
 END IF;
 IF (actual_source,actual_book) IS DISTINCT FROM (w.post_source_bytes,w.post_book_bytes)
 OR (rec->>'heldAfterRaw')::numeric<>(d->>'heldRaw')::numeric-(d->>'riskRaw')::numeric-(d->>'positionFeeRaw')::numeric-(d->>'openingFeeRaw')::numeric
 OR (rec->>'totalAfterRaw',rec->>'revenueRaw',rec->>'feeRaw',rec->>'treasuryRaw') IS DISTINCT FROM (d->>'totalRaw','0','0','0')
 THEN RAISE EXCEPTION 'historical deferred exact release-only conservation/current image mismatch' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $commit$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_historical_release_commit_v1() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER historical_release_commit AFTER INSERT ON bitdx_v2_authority.historical_release_inflight_v1 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_historical_release_commit_v1();

CREATE FUNCTION bitdx_v2_authority.read_historical_release_publication_v1(authority_arg text,writer_arg text,generation_arg bigint,grant_hash bytea,dispatch_arg bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pub$
DECLARE h bitdx_v2_authority.historical_release_lease_v1%ROWTYPE;o bitdx_v2_authority.historical_release_outbox_v1%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v2_historical_release_publication_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR octet_length(grant_hash) IS DISTINCT FROM 32 OR dispatch_arg<1 THEN RAISE EXCEPTION 'fixed historical release publication scope required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT h FROM bitdx_v2_authority.historical_release_lease_v1 z WHERE (z.authority_ref,z.writer_id,z.generation,z.publisher_grant_digest)=(authority_arg,writer_arg,generation_arg,grant_hash) AND z.active AND z.expires_at>clock_timestamp();
 h:=bitdx_v2_authority.require_historical_release_lease_v1(h.authority_ref,h.writer_id,h.generation,h.lease_digest);
 SELECT * INTO STRICT o FROM bitdx_v2_authority.historical_release_outbox_v1 z WHERE (z.lane,z.release_ref,z.release_epoch,z.symbol,z.dispatch_no,z.destination)=(h.lane,h.release_ref,h.release_epoch,h.symbol,dispatch_arg,h.publisher_destination);
 RETURN jsonb_build_object('version',1,'lane',o.lane,'releaseRef',o.release_ref,'releaseEpoch',o.release_epoch,'symbol',o.symbol,'dispatchNo',o.dispatch_no,'destination',o.destination,'planSha256',encode(o.plan_digest,'hex'),'receiptSha256',encode(o.receipt_digest,'hex'),'eventSha256',encode(o.event_digest,'hex'),'eventBytes',replace(encode(o.event_bytes,'base64'),chr(10),''));
END $pub$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_historical_release_publication_v1(text,text,bigint,bytea,bigint) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.read_historical_release_original_v1(authority_arg text,writer_arg text,generation_arg bigint,lease_hash bytea,plan_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE h bitdx_v2_authority.historical_release_lease_v1%ROWTYPE;e bitdx_v2_authority.historical_release_receipts_v1%ROWTYPE;w bitdx_v2_authority.historical_release_witness_v1%ROWTYPE;
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;bs bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE;b bytea;src bytea;cs bigint;cb bigint;
BEGIN
 IF session_user<>'bitdx_futures_v2_historical_release_recovery_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR octet_length(lease_hash) IS DISTINCT FROM 32 OR octet_length(plan_hash) IS DISTINCT FROM 32 THEN RAISE EXCEPTION 'fixed historical release recovery scope required' USING ERRCODE='P8701';END IF;
 h:=bitdx_v2_authority.require_historical_release_lease_v1(authority_arg,writer_arg,generation_arg,lease_hash);
 SELECT z.* INTO STRICT e FROM bitdx_v2_authority.historical_release_receipts_v1 z
 JOIN bitdx_v2_authority.historical_release_intake_v1 i USING(action_ref)
 JOIN bitdx_v2_authority.historical_release_outbox_v1 o USING(action_ref)
 JOIN bitdx_v2_authority.atomic_v3_effect_identity g ON (g.effect_id,g.kind,g.tx_id)=(z.effect_id,'EXIT',z.tx_id)
 WHERE z.plan_digest=plan_hash AND (z.lane,z.release_ref,z.release_epoch,z.symbol)=(h.lane,h.release_ref,h.release_epoch,h.symbol)
 AND (i.effect_id,i.plan_digest)=(z.effect_id,z.plan_digest) AND i.plan_digest=sha256(i.plan_bytes)
 AND (o.lane,o.release_ref,o.release_epoch,o.symbol,o.plan_digest,o.receipt_digest,o.tx_id)=(z.lane,z.release_ref,z.release_epoch,z.symbol,z.plan_digest,z.receipt_digest,z.tx_id)
 AND o.event_digest=sha256(o.event_bytes) AND z.receipt_digest=sha256(z.receipt_bytes);
 SELECT * INTO STRICT w FROM bitdx_v2_authority.historical_release_witness_v1 z WHERE z.action_ref=e.action_ref AND (z.plan_digest,z.receipt_digest,z.tx_id)=(e.plan_digest,e.receipt_digest,e.tx_id);
 IF h.lane='BI2X_ONLY' THEN
  SELECT * INTO STRICT bs FROM bitdx_v2_authority.bi2x_atomic_v4_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
  b:=bitdx_v2_authority.bi2x_atomic_v4_book_image(h.release_ref,h.release_epoch,h.symbol,bs.book_seq);src:=bitdx_v2_authority.bi2x_atomic_v4_source_image(bs,sha256(b));cs:=bs.source_seq;cb:=bs.book_seq;
 ELSE
  SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(h.release_ref,h.release_epoch,h.symbol);
  IF h.lane='STOCK_FEE_V1' THEN b:=bitdx_v2_authority.atomic_fee_v1_book_image(h.release_ref,h.release_epoch,h.symbol,s.book_seq);src:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(b));
  ELSE b:=bitdx_v2_authority.atomic_v3_book_image(h.release_ref,h.release_epoch,h.symbol,s.book_seq);src:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(b));END IF;
  cs:=s.source_seq;cb:=s.book_seq;
 END IF;
 -- Original immutable historical receipt is distinct from current heads;
 -- only separately signed/admitted current observation may adopt a Book.
 -- Current lease validity is repeated immediately before returning.
 PERFORM bitdx_v2_authority.require_historical_release_lease_v1(authority_arg,writer_arg,generation_arg,lease_hash);
 RETURN jsonb_build_object('version',1,'lane',h.lane,'releaseRef',h.release_ref,'releaseEpoch',h.release_epoch,'symbol',h.symbol,
 'authorityRef',h.authority_ref,'cancelWriterId',h.writer_id,'cancelWriterGeneration',h.generation,'actionRef',e.action_ref,'effectId',e.effect_id,'planSha256',encode(e.plan_digest,'hex'),'receiptSha256',encode(e.receipt_digest,'hex'),
 'receiptBytes',replace(encode(e.receipt_bytes,'base64'),chr(10),''),
 'preSourceSequence',w.pre_source_seq,'preBookSequence',w.pre_book_seq,'preSourceSha256',encode(w.pre_source_digest,'hex'),'preBookSha256',encode(w.pre_book_digest,'hex'),
 'postSourceSequence',w.post_source_seq,'postBookSequence',w.post_book_seq,'postSourceSha256',encode(w.post_source_digest,'hex'),'postBookSha256',encode(w.post_book_digest,'hex'),
 'postSourceBytes',replace(encode(w.post_source_bytes,'base64'),chr(10),''),'postBookBytes',replace(encode(w.post_book_bytes,'base64'),chr(10),''),
 'currentSourceSequence',cs,'currentBookSequence',cb,'currentSourceSha256',encode(sha256(src),'hex'),'currentBookSha256',encode(sha256(b),'hex'));
END $read$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_historical_release_original_v1(text,text,bigint,bytea,bytea) FROM PUBLIC;
COMMIT;
