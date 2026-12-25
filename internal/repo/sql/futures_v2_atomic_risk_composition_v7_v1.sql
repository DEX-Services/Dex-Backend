-- REVIEW ONLY. V7 balanced ADL native same-XID composition candidate.
-- Exact physical primitive/receipt predecessors: incident v4/v5 native concat
-- ed9c042fed479dbd8a91fc2dbcde6f69433e840246e0e79e163b0e8d10032fa4,
-- paired SQL v3 e5ea5888674c339575865eb3689152e29145f80288876d72ea05cc58533e508a.
-- Actual tracked stock/BI2X native and 31ac818 fee-exit sources.
-- Independent initial V7 source namespace/authority and common old
-- writer/readback integration are NOT present. Never install this file.
BEGIN;
DO $stop$ BEGIN RAISE EXCEPTION 'UNMOUNTED V7 common source/checkpoint/outbox/coverage composition' USING ERRCODE='P8701';END $stop$;

-- An explicit independently authorized V7 checkpoint signer and original
-- complete lane namespace admission. Not seeded, no default authority.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_source_namespace(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,lane text NOT NULL CHECK(lane IN('STOCK_NINE','BI2X_ONLY')),
 initial_transition_ref text NOT NULL UNIQUE,initial_transition_bytes bytea NOT NULL CHECK(octet_length(initial_transition_bytes) BETWEEN 1 AND 65536),
 initial_transition_digest bytea NOT NULL CHECK(initial_transition_digest=sha256(initial_transition_bytes)),
 authority_ref text NOT NULL,authority_digest bytea NOT NULL CHECK(octet_length(authority_digest)=32),
 independent_admission_signer_ref text NOT NULL,independent_admission_key_digest bytea NOT NULL CHECK(octet_length(independent_admission_key_digest)=32),independent_admission_signature bytea NOT NULL CHECK(octet_length(independent_admission_signature)=64),
 checkpoint_signer_ref text NOT NULL CHECK(checkpoint_signer_ref<>independent_admission_signer_ref),checkpoint_key_digest bytea NOT NULL CHECK(octet_length(checkpoint_key_digest)=32 AND checkpoint_key_digest<>independent_admission_key_digest),
 approved_until timestamptz NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,lane),FOREIGN KEY(release_ref,release_epoch,lane) REFERENCES bitdx_v2_authority.atomic_risk_v1_lane_gate
);
CREATE TRIGGER atomic_risk_v1_source_namespace_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_source_namespace FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_lane_checkpoint(
 checkpoint_ref text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,lane text NOT NULL,symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 source_seq bigint NOT NULL CHECK(source_seq>0),book_seq bigint NOT NULL CHECK(book_seq>0),
 source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),book_digest bytea NOT NULL CHECK(octet_length(book_digest)=32),
 manifest_bytes bytea NOT NULL CHECK(octet_length(manifest_bytes) BETWEEN 1 AND 8192),manifest_digest bytea NOT NULL UNIQUE CHECK(manifest_digest=sha256(manifest_bytes)),
 signer_ref text NOT NULL,signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),
 issued_at timestamptz NOT NULL,approved_until timestamptz NOT NULL CHECK(approved_until>issued_at),
 prior_checkpoint_ref text REFERENCES bitdx_v2_authority.atomic_risk_v1_lane_checkpoint,
 FOREIGN KEY(release_ref,release_epoch,lane) REFERENCES bitdx_v2_authority.atomic_risk_v1_source_namespace
);
CREATE TRIGGER atomic_risk_v1_lane_checkpoint_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_lane_checkpoint FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Fixed protected publication approval for exact V7 lane/symbol and a
-- genuinely configured independent publisher. No actual destination,
-- broker, grant, role or credentials provisioned.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_publication_grant(
 grant_ref text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,lane text NOT NULL,symbol text NOT NULL,destination text NOT NULL CHECK(destination<>''),
 generation bigint NOT NULL CHECK(generation>0),publisher_role text NOT NULL CHECK(publisher_role='bitdx_futures_v7_risk_publication_reader'),token_digest bytea NOT NULL UNIQUE CHECK(octet_length(token_digest)=32),
 approval_bytes bytea NOT NULL CHECK(octet_length(approval_bytes) BETWEEN 1 AND 8192),approval_digest bytea NOT NULL UNIQUE CHECK(approval_digest=sha256(approval_bytes)),
 independent_signer_ref text NOT NULL,independent_key_digest bytea NOT NULL CHECK(octet_length(independent_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),
 approved_until timestamptz NOT NULL,
 UNIQUE(release_ref,release_epoch,lane,symbol,generation),FOREIGN KEY(release_ref,release_epoch,lane) REFERENCES bitdx_v2_authority.atomic_risk_v1_source_namespace
);
CREATE TRIGGER atomic_risk_v1_publication_grant_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_publication_grant FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_publication_revocation(
 grant_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_publication_grant,
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),
 signer_ref text NOT NULL,signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),recorded_at timestamptz NOT NULL
);
CREATE TRIGGER atomic_risk_v1_publication_revocation_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_publication_revocation FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Exact all-symbol current checkpoint roster and actual publication grant
-- independently admitted for ONE paired native effect. Original signatures
-- must be authenticated by a real fixed external adapter before admission.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_composition_plan(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_paired_plan,
 checkpoint_roster_bytes bytea NOT NULL CHECK(octet_length(checkpoint_roster_bytes) BETWEEN 1 AND 65536),
 checkpoint_roster_digest bytea NOT NULL CHECK(checkpoint_roster_digest=sha256(checkpoint_roster_bytes)),
 checkpoint_roster_proof_digest bytea NOT NULL CHECK(octet_length(checkpoint_roster_proof_digest)=32),
 original_approval_bytes bytea NOT NULL CHECK(octet_length(original_approval_bytes) BETWEEN 1 AND 32768),
 original_approval_digest bytea NOT NULL UNIQUE CHECK(original_approval_digest=sha256(original_approval_bytes)),
 independent_signer_ref text NOT NULL,independent_key_digest bytea NOT NULL CHECK(octet_length(independent_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),
 publication_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_publication_grant,
 publication_digest bytea NOT NULL CHECK(octet_length(publication_digest)=32),
 paired_plan_digest bytea NOT NULL CHECK(octet_length(paired_plan_digest)=32),approved_until timestamptz NOT NULL
);
CREATE TRIGGER atomic_risk_v1_composition_plan_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_composition_plan FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Canonical native source *version 7*, not a reconstruction of V3/V4/V5.
-- Logical Book contains actual resting orders only, account custody in
-- complete source. All-nine shared account changes refresh all sources.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_scope_rows(lane_arg text,rel text,ep bigint)
 RETURNS TABLE(symbol text,writer_id text,generation bigint,lease_digest bytea,source_seq bigint,book_seq bigint,outbox_seq bigint,approval_ref text,approved_until timestamptz)
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $scope$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_lane_gate x WHERE(x.release_ref,x.release_epoch,x.lane)=(rel,ep,lane_arg) AND x.active AND x.approved_until>clock_timestamp())
 THEN RAISE EXCEPTION 'actual current independent V7 lane gate unavailable' USING ERRCODE='P8701';END IF;
 IF lane_arg='STOCK_NINE' THEN
  IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope x WHERE(x.release_ref,x.release_epoch)=(rel,ep)) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_cross_v1_release x WHERE(x.release_ref,x.release_epoch)=(rel,ep))
  THEN RAISE EXCEPTION 'actual V7 stock source excludes persistent fee/Cross lane' USING ERRCODE='P8701';END IF;
  RETURN QUERY SELECT x.symbol,x.writer_id,x.generation,x.token_digest,x.source_seq,x.book_seq,x.outbox_seq,x.independent_release_approval_ref,least(x.approved_until,x.lease_expires_at)
  FROM bitdx_v2_authority.atomic_v3_scope x WHERE(x.release_ref,x.release_epoch)=(rel,ep) AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp() ORDER BY x.symbol COLLATE "C";
 ELSIF lane_arg='BI2X_ONLY' THEN
  RETURN QUERY SELECT x.symbol,x.writer_id,x.generation,x.token_digest,x.source_seq,x.book_seq,x.outbox_seq,x.independent_release_approval_ref,least(x.approved_until,x.lease_expires_at)
  FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE(x.release_ref,x.release_epoch,x.symbol)=(rel,ep,'BI2X-BI2XUSD') AND x.custody_lane='BI2X_ONLY' AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 ELSE RAISE EXCEPTION 'actual isolated V7 lane required' USING ERRCODE='P8701';END IF;
END $scope$;
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_rows(lane_arg text,rel text,ep bigint)
 RETURNS TABLE(row_kind text,symbol text,owner_id text,row_id text,hold_raw numeric,doc jsonb)
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $physical$
BEGIN
 IF lane_arg='STOCK_NINE' THEN
  IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope x WHERE(x.release_ref,x.release_epoch)=(rel,ep))
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders x WHERE(x.release_ref,x.release_epoch)=(rel,ep) AND x.opening_fee_raw<>0)
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots x WHERE(x.release_ref,x.release_epoch)=(rel,ep) AND x.fee_v1_effect_id IS NOT NULL)
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_lot_slice z WHERE(z.release_ref,z.release_epoch,z.lane)=(rel,ep,lane_arg) AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_live_lots l WHERE(l.release_ref,l.release_epoch,l.symbol,l.owner_id,l.lot_id)=(rel,ep,z.symbol,z.owner_id,z.lot_id)))
  THEN RAISE EXCEPTION 'actual fee-aware stock physical rows unadmitted' USING ERRCODE='P8701';END IF;
  RETURN QUERY SELECT 'ORDER'::text,x.symbol,x.owner_id,x.order_id,x.risk_raw::numeric+x.fee_raw,to_jsonb(x) FROM bitdx_v2_authority.atomic_v3_orders x WHERE(x.release_ref,x.release_epoch,x.state)=(rel,ep,'OPEN');
  RETURN QUERY SELECT 'LOT'::text,x.symbol,x.owner_id,x.lot_id,(r.doc->>'RiskRaw')::numeric+(r.doc->>'FeeRaw')::numeric,r.doc
  FROM bitdx_v2_authority.atomic_v3_live_lots x CROSS JOIN LATERAL (SELECT bitdx_v2_authority.atomic_risk_v1_current_lot(lane_arg,rel,ep,x.symbol,x.owner_id,x.lot_id) doc) r WHERE(x.release_ref,x.release_epoch)=(rel,ep);
 ELSIF lane_arg='BI2X_ONLY' THEN
  IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_lot_slice z WHERE(z.release_ref,z.release_epoch,z.lane)=(rel,ep,lane_arg) AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots l WHERE(l.release_ref,l.release_epoch,l.symbol,l.owner_id,l.lot_id)=(rel,ep,z.symbol,z.owner_id,z.lot_id))) THEN RAISE EXCEPTION 'actual singleton V7 residual source was bypassed' USING ERRCODE='P8701';END IF;
  RETURN QUERY SELECT 'ORDER'::text,x.symbol,x.owner_id,x.order_id,x.risk_raw::numeric+x.fee_raw,to_jsonb(x) FROM bitdx_v2_authority.bi2x_atomic_v4_orders x WHERE(x.release_ref,x.release_epoch,x.state)=(rel,ep,'OPEN');
  RETURN QUERY SELECT 'LOT'::text,x.symbol,x.owner_id,x.lot_id,(r.doc->>'RiskRaw')::numeric+(r.doc->>'FeeRaw')::numeric,r.doc
  FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots x CROSS JOIN LATERAL (SELECT bitdx_v2_authority.atomic_risk_v1_current_lot(lane_arg,rel,ep,x.symbol,x.owner_id,x.lot_id) doc) r WHERE(x.release_ref,x.release_epoch)=(rel,ep);
 ELSE RAISE EXCEPTION 'actual V7 physical source lane required' USING ERRCODE='P8701';END IF;
END $physical$;

CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_book_image_v7(lane_arg text,rel text,ep bigint,sym text,seq bigint)
 RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $book$
DECLARE orders jsonb;raw bytea;
BEGIN
 SELECT coalesce(jsonb_agg(r.doc ORDER BY (r.doc->>'created_ns')::bigint,r.row_id COLLATE "C"),'[]'::jsonb) INTO orders
 FROM bitdx_v2_authority.atomic_risk_v1_physical_rows(lane_arg,rel,ep) r WHERE r.row_kind='ORDER' AND r.symbol=sym;
 IF jsonb_array_length(orders)>512 OR seq<=0 THEN RAISE EXCEPTION 'actual V7 logical Book bounds' USING ERRCODE='P8701';END IF;
 raw:=convert_to(jsonb_build_object('version',7,'lane',lane_arg,'releaseRef',rel,'releaseEpoch',ep,'symbol',sym,'bookSequence',seq,'orders',orders)::text,'UTF8');
 IF octet_length(raw)>524288 THEN RAISE EXCEPTION 'actual V7 logical Book bytes bounded' USING ERRCODE='P8701';END IF;RETURN raw;
END $book$;
-- Exact old committed native original roster for source ancestry only.
-- Do not invoke an old current source image or present it as a V7 image.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_old_original_roster(lane_arg text,rel text,ep bigint,sym text)
 RETURNS TABLE(kind text,id text,digest bytea) LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $old$
BEGIN
 IF lane_arg='STOCK_NINE' THEN RETURN QUERY SELECT 'OPEN_RECEIPT'::text k,r.effect_id id,r.receipt_digest digest FROM bitdx_v2_authority.atomic_v3_receipts r JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 p USING(plan_ref) WHERE(p.release_ref,p.release_epoch,p.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'OPEN_OUTCOME',r.plan_ref,r.outcome_digest FROM bitdx_v2_authority.atomic_v3_outcomes r JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 p USING(plan_ref) WHERE(p.release_ref,p.release_epoch,p.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'OPEN_OUTBOX',r.plan_ref,r.event_digest FROM bitdx_v2_authority.atomic_v3_outbox r WHERE(r.release_ref,r.release_epoch,r.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'EXIT_RECEIPT',r.action_ref,r.receipt_digest FROM bitdx_v2_authority.atomic_v3_exit_receipts r JOIN bitdx_v2_authority.atomic_v3_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch,p.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'EXIT_OUTBOX',r.action_ref,r.event_digest FROM bitdx_v2_authority.atomic_v3_exit_outbox r WHERE(r.release_ref,r.release_epoch,r.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'HISTORICAL_CANCEL',r.action_ref,r.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 r WHERE(r.release_ref,r.release_epoch,r.symbol,r.lane)=(rel,ep,sym,'STOCK_ZERO_V3')
 UNION ALL SELECT 'HISTORICAL_OUTBOX',r.action_ref,r.event_digest FROM bitdx_v2_authority.historical_release_outbox_v1 r WHERE(r.release_ref,r.release_epoch,r.symbol,r.lane)=(rel,ep,sym,'STOCK_ZERO_V3');
 ELSIF lane_arg='BI2X_ONLY' THEN RETURN QUERY SELECT 'OPEN_RECEIPT'::text k,r.effect_id id,r.receipt_digest digest FROM bitdx_v2_authority.bi2x_atomic_v4_receipts r JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref) WHERE(p.release_ref,p.release_epoch,p.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'OPEN_OUTCOME',r.plan_ref,r.outcome_digest FROM bitdx_v2_authority.bi2x_atomic_v4_outcomes r JOIN bitdx_v2_authority.bi2x_mode_plan_intake_v4 p USING(plan_ref) WHERE(p.release_ref,p.release_epoch,p.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'OPEN_OUTBOX',r.plan_ref,r.event_digest FROM bitdx_v2_authority.bi2x_atomic_v4_outbox r WHERE(r.release_ref,r.release_epoch,r.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'EXIT_RECEIPT',r.action_ref,r.receipt_digest FROM bitdx_v2_authority.bi2x_atomic_v4_exit_receipts r JOIN bitdx_v2_authority.bi2x_atomic_v4_exit_intake p USING(action_ref) WHERE(p.release_ref,p.release_epoch,p.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'EXIT_OUTBOX',r.action_ref,r.event_digest FROM bitdx_v2_authority.bi2x_atomic_v4_exit_outbox r WHERE(r.release_ref,r.release_epoch,r.symbol)=(rel,ep,sym)
 UNION ALL SELECT 'HISTORICAL_CANCEL',r.action_ref,r.receipt_digest FROM bitdx_v2_authority.historical_release_receipts_v1 r WHERE(r.release_ref,r.release_epoch,r.symbol,r.lane)=(rel,ep,sym,'BI2X_ONLY')
 UNION ALL SELECT 'HISTORICAL_OUTBOX',r.action_ref,r.event_digest FROM bitdx_v2_authority.historical_release_outbox_v1 r WHERE(r.release_ref,r.release_epoch,r.symbol,r.lane)=(rel,ep,sym,'BI2X_ONLY');
 ELSE RAISE EXCEPTION 'actual V7 original ancestry lane required' USING ERRCODE='P8701';END IF;
END $old$;
-- Current dedicated account-wide custody roster, each actual held total
-- reconciled from all open orders and all actual live/terminal V7 residuals.
-- No old balance, no inferred zero, no collateral from another lane.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_account_roster(lane_arg text,rel text,ep bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $account$
DECLARE acct record;doc jsonb;result jsonb:='[]'::jsonb;held numeric;physical jsonb;
BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_physical_rows(lane_arg,rel,ep))>8192 THEN RAISE EXCEPTION 'actual V7 lane physical roster exceeds bound' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('kind',r.row_kind,'symbol',r.symbol,'owner',r.owner_id,'id',r.row_id,'held',r.hold_raw::text,'doc',r.doc)
 ORDER BY r.row_kind COLLATE "C",r.symbol COLLATE "C",r.owner_id COLLATE "C",r.row_id COLLATE "C"),'[]'::jsonb)
 INTO physical FROM bitdx_v2_authority.atomic_risk_v1_physical_rows(lane_arg,rel,ep) r;
 FOR acct IN SELECT q.owner_id FROM (SELECT x.owner_id FROM bitdx_v2_authority.atomic_v3_custody x WHERE lane_arg='STOCK_NINE' AND(x.release_ref,x.release_epoch)=(rel,ep)
 UNION ALL SELECT x.owner_id FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE lane_arg='BI2X_ONLY' AND(x.release_ref,x.release_epoch)=(rel,ep)) q ORDER BY q.owner_id COLLATE "C"
 LOOP
  doc:=bitdx_v2_authority.atomic_risk_v1_current_custody(lane_arg,rel,ep,acct.owner_id);
  SELECT coalesce(sum((r->>'held')::numeric),0) INTO held FROM jsonb_array_elements(physical) r WHERE r->>'owner'=acct.owner_id;
  IF held<>(doc->>'HeldRaw')::numeric OR held<0 OR held>(doc->>'TotalRaw')::numeric
  THEN RAISE EXCEPTION 'actual V7 complete account held conservation mismatch' USING ERRCODE='P8702';END IF;
  result:=result||jsonb_build_array(doc);
  IF jsonb_array_length(result)>4096 THEN RAISE EXCEPTION 'actual V7 custody roster exceeds bound' USING ERRCODE='P8701';END IF;
 END LOOP;
 IF EXISTS(SELECT FROM jsonb_array_elements(physical) r WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(result) a WHERE a->>'OwnerID'=r->>'owner'))
 THEN RAISE EXCEPTION 'actual V7 physical row has no independently funded custody' USING ERRCODE='P8701';END IF;
 RETURN result;
END $account$;

-- Actual source image excludes the *current* original receipt/event hash:
-- these are derived from this source and are bound separately by actual
-- same-XID witness. Current noncircular component includes exact plan
-- and actual physical lot/cash posting hashes. No receipt reconstruction.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_source_image_v7(lane_arg text,rel text,ep bigint,sym text,seq bigint,bseq bigint,book_hash bytea,dispatch bigint)
 RETURNS bytea LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $source$
DECLARE roster jsonb;positions jsonb;old_orig jsonb;components jsonb;physical_facts jsonb;clearing jsonb;reserves jsonb;sinks jsonb;raw bytea;v bitdx_v2_authority.atomic_v3_clearing%ROWTYPE;b bitdx_v2_authority.bi2x_atomic_v4_clearing%ROWTYPE;
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(rel,ep,lane_arg) AND x.approved_until>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_scope_rows(lane_arg,rel,ep) x WHERE(x.symbol,x.source_seq,x.book_seq,x.outbox_seq)=(sym,seq,bseq,dispatch))
 OR book_hash IS DISTINCT FROM sha256(bitdx_v2_authority.atomic_risk_v1_book_image_v7(lane_arg,rel,ep,sym,bseq))
 THEN RAISE EXCEPTION 'actual current V7 source namespace/scope/Book required' USING ERRCODE='P8701';END IF;
 roster:=bitdx_v2_authority.atomic_risk_v1_account_roster(lane_arg,rel,ep);
 SELECT coalesce(jsonb_agg(x.doc ORDER BY x.row_id COLLATE "C"),'[]'::jsonb) INTO positions FROM bitdx_v2_authority.atomic_risk_v1_physical_rows(lane_arg,rel,ep) x WHERE x.row_kind='LOT' AND x.symbol=sym;
 IF jsonb_array_length(positions)>1024 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_old_original_roster(lane_arg,rel,ep,sym))>8192 OR
 (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_paired_component c JOIN bitdx_v2_authority.atomic_risk_v1_effect_admission e USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_incident i USING(incident_id) WHERE(i.release_ref,i.release_epoch,i.lane,i.symbol)=(rel,ep,lane_arg,sym))>8192
 THEN RAISE EXCEPTION 'actual V7 source row bounds exceeded' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('kind',x.kind,'id',x.id,'digest',encode(x.digest,'hex')) ORDER BY x.kind COLLATE "C",x.id COLLATE "C"),'[]'::jsonb) INTO old_orig FROM bitdx_v2_authority.atomic_risk_v1_old_original_roster(lane_arg,rel,ep,sym) x;
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',c.effect_id,'incidentId',i.incident_id,'planSha256',encode(c.original_plan_digest,'hex'),'physicalComponentSha256',encode(c.component_digest,'hex')) ORDER BY c.effect_id COLLATE "C"),'[]'::jsonb)
 INTO components FROM bitdx_v2_authority.atomic_risk_v1_paired_component c JOIN bitdx_v2_authority.atomic_risk_v1_effect_admission e USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_incident i USING(incident_id)
 WHERE(i.release_ref,i.release_epoch,i.lane,i.symbol)=(rel,ep,lane_arg,sym);
 -- Physical originals do not bind the new receipt/source recursively.
 -- Only actual posted facts are included, never a pre-capture alone.
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_cash_fact c JOIN bitdx_v2_authority.atomic_risk_v1_effect_admission e USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_incident i USING(incident_id) WHERE(i.release_ref,i.release_epoch,i.lane,i.symbol)=(rel,ep,lane_arg,sym))>16384
 THEN RAISE EXCEPTION 'actual V7 cash fact roster bound' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',q.effect_id,'incidentId',q.incident_id,'kind',q.kind,'factKind',q.fact_kind,'leg',q.leg,'sha256',encode(q.digest,'hex')) ORDER BY q.effect_id COLLATE "C",q.fact_kind COLLATE "C",q.leg COLLATE "C"),'[]'::jsonb)
 INTO physical_facts FROM (
 SELECT c.effect_id,i.incident_id,e.kind,'CASH'::text fact_kind,c.leg,c.actual_native_posting_digest digest FROM bitdx_v2_authority.atomic_risk_v1_cash_fact c JOIN bitdx_v2_authority.atomic_risk_v1_effect_admission e USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_incident i USING(incident_id) WHERE(i.release_ref,i.release_epoch,i.lane,i.symbol)=(rel,ep,lane_arg,sym)
 UNION ALL SELECT c.effect_id,i.incident_id,e.kind,'LOT',c.leg,sha256(convert_to(to_jsonb(c)::text,'UTF8')) FROM bitdx_v2_authority.atomic_risk_v1_lot_slice c JOIN bitdx_v2_authority.atomic_risk_v1_effect_admission e USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_incident i USING(incident_id) WHERE(i.release_ref,i.release_epoch,i.lane,i.symbol)=(rel,ep,lane_arg,sym)
 UNION ALL SELECT c.effect_id,i.incident_id,e.kind,'COVERAGE',c.leg,c.original_posting_digest FROM bitdx_v2_authority.atomic_risk_v1_coverage_fact c JOIN bitdx_v2_authority.atomic_risk_v1_effect_admission e USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_incident i USING(incident_id) WHERE(i.release_ref,i.release_epoch,i.lane,i.symbol)=(rel,ep,lane_arg,sym)) q;
 IF jsonb_array_length(physical_facts)>32768 THEN RAISE EXCEPTION 'actual V7 physical fact bound' USING ERRCODE='P8701';END IF;
 IF lane_arg='STOCK_NINE' THEN
  FOR v IN SELECT x.* FROM bitdx_v2_authority.atomic_v3_clearing x WHERE(x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol COLLATE "C" LOOP
   PERFORM bitdx_v2_authority.atomic_v3_check_clearing(v);
  END LOOP;
  SELECT coalesce(jsonb_agg(jsonb_build_object('symbol',x.symbol,'ownerId',x.owner_id,'custodyRef',x.custody_ref,'version',x.version,'custodySha256',encode(bitdx_v2_authority.atomic_v3_clearing_digest(x),'hex')) ORDER BY x.symbol COLLATE "C"),'[]'::jsonb)
  INTO clearing FROM bitdx_v2_authority.atomic_v3_clearing x WHERE(x.release_ref,x.release_epoch)=(rel,ep);
 ELSIF lane_arg='BI2X_ONLY' THEN
  FOR b IN SELECT x.* FROM bitdx_v2_authority.bi2x_atomic_v4_clearing x WHERE(x.release_ref,x.release_epoch)=(rel,ep) LOOP
   PERFORM bitdx_v2_authority.bi2x_atomic_v4_check_clearing(b);
  END LOOP;
  SELECT coalesce(jsonb_agg(jsonb_build_object('symbol',x.symbol,'ownerId',x.owner_id,'custodyRef',x.custody_ref,'version',x.version,'custodySha256',encode(bitdx_v2_authority.bi2x_atomic_v4_clearing_digest(x),'hex')) ORDER BY x.symbol COLLATE "C"),'[]'::jsonb)
  INTO clearing FROM bitdx_v2_authority.bi2x_atomic_v4_clearing x WHERE(x.release_ref,x.release_epoch)=(rel,ep);
 ELSE RAISE EXCEPTION 'actual V7 exact lane required' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('reserveRef',x.reserve_ref,'fundingSha256',encode(x.funding_digest,'hex'),'version',x.revision,'custodySha256',encode(bitdx_v2_authority.atomic_risk_v1_reserve_digest(x),'hex')) ORDER BY x.reserve_ref COLLATE "C"),'[]'::jsonb) INTO reserves
 FROM bitdx_v2_authority.atomic_risk_v1_reserve_custody x WHERE(x.release_ref,x.release_epoch,x.symbol,x.lane)=(rel,ep,sym,CASE WHEN lane_arg='STOCK_NINE' THEN 'STOCK_RISK_RESERVE' ELSE 'BI2X_RISK_RESERVE' END);
 SELECT coalesce(jsonb_agg(jsonb_build_object('incidentId',x.incident_id,'deficitLedgerRef',x.deficit_ledger_ref,'version',x.revision,'custodySha256',encode(bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(x),'hex')) ORDER BY x.incident_id COLLATE "C"),'[]'::jsonb) INTO sinks
 FROM bitdx_v2_authority.atomic_risk_v1_deficit_sink x WHERE(x.release_ref,x.release_epoch,x.lane,x.symbol)=(rel,ep,lane_arg,sym);
 IF jsonb_array_length(reserves)>4096 OR jsonb_array_length(sinks)>8192 THEN RAISE EXCEPTION 'actual segregated reserve/deficit source roster bound' USING ERRCODE='P8701';END IF;
 raw:=convert_to(jsonb_build_object('version',7,'lane',lane_arg,'releaseRef',rel,'releaseEpoch',ep,'symbol',sym,'sourceSequence',seq,'bookSequence',bseq,'bookSha256',encode(book_hash,'hex'),
 'dispatchSequence',dispatch,'custody',roster,'positions',positions,'oldOriginals',old_orig,'pairedPhysicalComponents',components,'actualRiskPhysicalFacts',physical_facts,'separateClearing',clearing,'separateRiskReserves',reserves,'separateDeficitCreditSinks',sinks)::text,'UTF8');
 IF octet_length(raw)>2097152 THEN RAISE EXCEPTION 'actual V7 source bytes exceed bound' USING ERRCODE='P8701';END IF;RETURN raw;
END $source$;
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_lane_preimage(
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_capture,symbol text NOT NULL,checkpoint_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_lane_checkpoint,
 writer_id text NOT NULL,generation bigint NOT NULL,lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),source_seq bigint NOT NULL,book_seq bigint NOT NULL,outbox_seq bigint NOT NULL,
 source_bytes bytea NOT NULL CHECK(octet_length(source_bytes) BETWEEN 1 AND 2097152),source_digest bytea NOT NULL CHECK(source_digest=sha256(source_bytes)),
 book_bytes bytea NOT NULL CHECK(octet_length(book_bytes) BETWEEN 1 AND 524288),book_digest bytea NOT NULL CHECK(book_digest=sha256(book_bytes)),
 tx_id xid8 NOT NULL,PRIMARY KEY(effect_id,symbol)
);
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_lane_postimage(
 effect_id text NOT NULL,symbol text NOT NULL,source_seq bigint NOT NULL,book_seq bigint NOT NULL,outbox_seq bigint NOT NULL,
 source_bytes bytea NOT NULL CHECK(octet_length(source_bytes) BETWEEN 1 AND 2097152),source_digest bytea NOT NULL CHECK(source_digest=sha256(source_bytes)),
 book_bytes bytea NOT NULL CHECK(octet_length(book_bytes) BETWEEN 1 AND 524288),book_digest bytea NOT NULL CHECK(book_digest=sha256(book_bytes)),
 tx_id xid8 NOT NULL,PRIMARY KEY(effect_id,symbol),FOREIGN KEY(effect_id,symbol) REFERENCES bitdx_v2_authority.atomic_risk_v1_lane_preimage
);
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_original_outbox(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_original_receipt,release_ref text NOT NULL,release_epoch bigint NOT NULL,lane text NOT NULL,symbol text NOT NULL,
 dispatch_no bigint NOT NULL CHECK(dispatch_no>0),grant_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_publication_grant,grant_generation bigint NOT NULL CHECK(grant_generation>0),
 destination text NOT NULL,original_receipt_digest bytea NOT NULL CHECK(octet_length(original_receipt_digest)=32),source_witness_digest bytea NOT NULL CHECK(octet_length(source_witness_digest)=32),
 event_bytes bytea NOT NULL CHECK(octet_length(event_bytes) BETWEEN 1 AND 16384),event_digest bytea NOT NULL UNIQUE CHECK(event_digest=sha256(event_bytes)),
 tx_id xid8 NOT NULL UNIQUE,UNIQUE(release_ref,release_epoch,lane,symbol,dispatch_no)
);
CREATE TRIGGER atomic_risk_v1_preimage_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_lane_preimage FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_postimage_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_lane_postimage FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_outbox_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_original_outbox FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_preimage_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_lane_preimage FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();
CREATE TRIGGER atomic_risk_v1_postimage_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_lane_postimage FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();
CREATE TRIGGER atomic_risk_v1_outbox_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_original_outbox FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();

CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_dispatch_current(lane_arg text,rel text,ep bigint,sym text,expected bigint)
 RETURNS boolean LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
DECLARE ct bigint;distinct_ct bigint;mx bigint;
BEGIN
 SELECT count(*),count(DISTINCT q.n),coalesce(max(q.n),0) INTO ct,distinct_ct,mx FROM(
 SELECT x.dispatch_no n FROM bitdx_v2_authority.atomic_v3_outbox x WHERE lane_arg='STOCK_NINE' AND(x.release_ref,x.release_epoch,x.symbol)=(rel,ep,sym)
 UNION ALL SELECT x.dispatch_no FROM bitdx_v2_authority.atomic_v3_exit_outbox x WHERE lane_arg='STOCK_NINE' AND(x.release_ref,x.release_epoch,x.symbol)=(rel,ep,sym)
 UNION ALL SELECT x.dispatch_no FROM bitdx_v2_authority.bi2x_atomic_v4_outbox x WHERE lane_arg='BI2X_ONLY' AND(x.release_ref,x.release_epoch,x.symbol)=(rel,ep,sym)
 UNION ALL SELECT x.dispatch_no FROM bitdx_v2_authority.bi2x_atomic_v4_exit_outbox x WHERE lane_arg='BI2X_ONLY' AND(x.release_ref,x.release_epoch,x.symbol)=(rel,ep,sym)
 UNION ALL SELECT x.dispatch_no FROM bitdx_v2_authority.historical_release_outbox_v1 x WHERE(x.release_ref,x.release_epoch,x.symbol,x.lane)=(rel,ep,sym,CASE WHEN lane_arg='STOCK_NINE' THEN 'STOCK_ZERO_V3' ELSE 'BI2X_ONLY' END)
 UNION ALL SELECT x.dispatch_no FROM bitdx_v2_authority.atomic_risk_v1_original_outbox x WHERE(x.release_ref,x.release_epoch,x.lane,x.symbol)=(rel,ep,lane_arg,sym)) q;
 RETURN ct=distinct_ct AND ct=mx AND mx=expected;
END $dispatch$;

-- Capture exact all-current independent signed checkpoint manifests.
-- Their actual signatures are validated by the independent protected Go
-- admission path; SQL checks current signed bytes/hash/key/scope against
-- actual complete native source/Book, not a hash-shaped caller token.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_capture_composition_pre(effect_arg text)
 RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pre$
DECLARE cp bitdx_v2_authority.atomic_risk_v1_composition_plan%ROWTYPE;e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;
 n bitdx_v2_authority.atomic_risk_v1_source_namespace%ROWTYPE;c bitdx_v2_authority.atomic_risk_v1_lane_checkpoint%ROWTYPE;prior bitdx_v2_authority.atomic_risk_v1_lane_checkpoint%ROWTYPE;
 s record;roster jsonb;r jsonb;m jsonb;books bytea;sources bytea;symbols text[];
BEGIN
 SELECT * INTO STRICT cp FROM bitdx_v2_authority.atomic_risk_v1_composition_plan q WHERE q.effect_id=effect_arg AND q.approved_until>clock_timestamp();
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission q WHERE q.effect_id=effect_arg;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident q WHERE q.incident_id=e.incident_id;
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_source_namespace q WHERE(q.release_ref,q.release_epoch,q.lane)=(i.release_ref,i.release_epoch,i.lane) AND q.approved_until>clock_timestamp();
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR NOT bitdx_v2_authority.atomic_risk_v1_scope_current(i,e,false,e.source_seq,e.book_seq)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_capture q WHERE(q.effect_id,q.tx_id)=(effect_arg,pg_current_xact_id()))
 THEN RAISE EXCEPTION 'actual captured V7 native scope required' USING ERRCODE='P8701';END IF;
 roster:=convert_from(cp.checkpoint_roster_bytes,'UTF8')::jsonb;
 SELECT array_agg(q.symbol ORDER BY q.symbol COLLATE "C") INTO symbols FROM bitdx_v2_authority.atomic_risk_v1_scope_rows(i.lane,i.release_ref,i.release_epoch) q;
 IF symbols IS DISTINCT FROM CASE WHEN i.lane='STOCK_NINE' THEN ARRAY['ADA-BI2XUSD','AVAX-BI2XUSD','BTC-BI2XUSD','DOGE-BI2XUSD','ETH-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','TAO-BI2XUSD','XRP-BI2XUSD']::text[] ELSE ARRAY['BI2X-BI2XUSD']::text[] END
 OR jsonb_typeof(roster) IS DISTINCT FROM 'array' OR jsonb_array_length(roster)<>cardinality(symbols) THEN RAISE EXCEPTION 'actual complete V7 signed lane roster required' USING ERRCODE='P8701';END IF;
 FOR s IN SELECT * FROM bitdx_v2_authority.atomic_risk_v1_scope_rows(i.lane,i.release_ref,i.release_epoch) LOOP
  SELECT x INTO STRICT r FROM jsonb_array_elements(roster) x WHERE x->>'Symbol'=s.symbol;
  IF (SELECT count(*) FROM jsonb_object_keys(r))<>3 OR NOT r ?& ARRAY['Symbol','CheckpointRef','ManifestSHA256'] THEN RAISE EXCEPTION 'actual closed V7 checkpoint roster required' USING ERRCODE='P8701';END IF;
  SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_risk_v1_lane_checkpoint x WHERE(x.checkpoint_ref,x.release_ref,x.release_epoch,x.lane,x.symbol,x.writer_id,x.generation,x.lease_digest,x.source_seq,x.book_seq)
  =(r->>'CheckpointRef',i.release_ref,i.release_epoch,i.lane,s.symbol,s.writer_id,s.generation,s.lease_digest,s.source_seq,s.book_seq)
  AND x.signer_ref=n.checkpoint_signer_ref AND x.signer_key_digest=n.checkpoint_key_digest AND x.issued_at<=clock_timestamp() AND x.approved_until>clock_timestamp() AND x.approved_until<=least(s.approved_until,n.approved_until) AND cp.approved_until<=x.approved_until;
  m:=convert_from(c.manifest_bytes,'UTF8')::jsonb;
  IF jsonb_typeof(m) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(m))<>17
  OR (m->>'Version',m->>'NamespaceRef',m->>'Lane',m->>'ReleaseRef',m->>'ReleaseEpoch',m->>'Symbol',m->>'CheckpointRef',m->>'WriterID',m->>'Generation',m->>'LeaseSHA256',m->>'SourceSequence',m->>'SourceSHA256',m->>'BookSequence',m->>'BookSHA256',m->>'IssuedMS',m->>'ExpiresMS',m->>'PriorCheckpointRef')
  IS DISTINCT FROM('7',n.initial_transition_ref,i.lane,i.release_ref,i.release_epoch::text,s.symbol,c.checkpoint_ref,c.writer_id,c.generation::text,encode(c.lease_digest,'hex'),c.source_seq::text,encode(c.source_digest,'hex'),c.book_seq::text,encode(c.book_digest,'hex'),floor(extract(epoch FROM c.issued_at)*1000)::bigint::text,floor(extract(epoch FROM c.approved_until)*1000)::bigint::text,coalesce(c.prior_checkpoint_ref,''))
  THEN RAISE EXCEPTION 'actual exact V7 original checkpoint manifest differs' USING ERRCODE='P8701';END IF;
  IF c.prior_checkpoint_ref IS NOT NULL THEN
   SELECT * INTO STRICT prior FROM bitdx_v2_authority.atomic_risk_v1_lane_checkpoint x WHERE x.checkpoint_ref=c.prior_checkpoint_ref;
   IF (prior.release_ref,prior.release_epoch,prior.lane,prior.symbol,prior.writer_id,prior.generation,prior.lease_digest) IS DISTINCT FROM(c.release_ref,c.release_epoch,c.lane,c.symbol,c.writer_id,c.generation,c.lease_digest)
   OR prior.source_seq>c.source_seq OR (prior.source_seq=c.source_seq) IS DISTINCT FROM(prior.source_digest=c.source_digest)
   OR prior.book_seq>c.book_seq OR (prior.book_seq=c.book_seq) IS DISTINCT FROM(prior.book_digest=c.book_digest)
   OR prior.issued_at>=c.issued_at OR (prior.source_seq=c.source_seq AND c.approved_until<=prior.approved_until)
   THEN RAISE EXCEPTION 'actual V7 immutable checkpoint lineage/fork refused' USING ERRCODE='P8701';END IF;
  END IF;
  books:=bitdx_v2_authority.atomic_risk_v1_book_image_v7(i.lane,i.release_ref,i.release_epoch,s.symbol,s.book_seq);
  sources:=bitdx_v2_authority.atomic_risk_v1_source_image_v7(i.lane,i.release_ref,i.release_epoch,s.symbol,s.source_seq,s.book_seq,sha256(books),s.outbox_seq);
  IF encode(c.manifest_digest,'hex') IS DISTINCT FROM r->>'ManifestSHA256' OR (c.source_digest,c.book_digest) IS DISTINCT FROM (sha256(sources),sha256(books))
  OR (s.symbol=i.symbol AND(c.checkpoint_ref,c.source_digest,c.book_digest) IS DISTINCT FROM(e.checkpoint_ref,e.source_digest,e.book_digest))
  OR NOT bitdx_v2_authority.atomic_risk_v1_dispatch_current(i.lane,i.release_ref,i.release_epoch,s.symbol,s.outbox_seq)
  OR s.source_seq>=9223372036854775807 OR s.outbox_seq>=9223372036854775807
  THEN RAISE EXCEPTION 'actual current all-lane source/checkpoint/dispatch changed' USING ERRCODE='P8701';END IF;
  INSERT INTO bitdx_v2_authority.atomic_risk_v1_lane_preimage VALUES(effect_arg,s.symbol,c.checkpoint_ref,s.writer_id,s.generation,s.lease_digest,s.source_seq,s.book_seq,s.outbox_seq,sources,sha256(sources),books,sha256(books),pg_current_xact_id());
 END LOOP;
END $pre$;

-- Actual account change refreshes every shared stock source, but
-- logical V7 resting book bytes are unchanged by this paired leg-only
-- reduction. No false V3/V4 current Book digest claim.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_capture_composition_post(effect_arg text) RETURNS bytea
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $post$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;
 b bitdx_v2_authority.atomic_risk_v1_lane_preimage%ROWTYPE;books bytea;sources bytea;heads jsonb:='[]'::jsonb;next_out bigint;
BEGIN
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=effect_arg;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id;
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_paired_component x WHERE(x.effect_id,x.tx_id)=(effect_arg,pg_current_xact_id()))
 THEN RAISE EXCEPTION 'actual physical V7 paired source component required' USING ERRCODE='P8701';END IF;
 FOR b IN SELECT * FROM bitdx_v2_authority.atomic_risk_v1_lane_preimage x WHERE(x.effect_id,x.tx_id)=(effect_arg,pg_current_xact_id()) ORDER BY x.symbol COLLATE "C" LOOP
  next_out:=b.outbox_seq+CASE WHEN b.symbol=i.symbol THEN 1 ELSE 0 END;
  IF i.lane='STOCK_NINE' THEN
   UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1,outbox_seq=next_out WHERE(x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest,x.source_seq,x.book_seq,x.outbox_seq)
   =(i.release_ref,i.release_epoch,b.symbol,b.writer_id,b.generation,b.lease_digest,b.source_seq,b.book_seq,b.outbox_seq)
   AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
  ELSE
   UPDATE bitdx_v2_authority.bi2x_atomic_v4_scope x SET source_seq=source_seq+1,outbox_seq=next_out WHERE(x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest,x.source_seq,x.book_seq,x.outbox_seq)
   =(i.release_ref,i.release_epoch,b.symbol,b.writer_id,b.generation,b.lease_digest,b.source_seq,b.book_seq,b.outbox_seq)
   AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'actual shared scope post source CAS failed' USING ERRCODE='P8701';END IF;
  books:=bitdx_v2_authority.atomic_risk_v1_book_image_v7(i.lane,i.release_ref,i.release_epoch,b.symbol,b.book_seq);
  sources:=bitdx_v2_authority.atomic_risk_v1_source_image_v7(i.lane,i.release_ref,i.release_epoch,b.symbol,b.source_seq+1,b.book_seq,sha256(books),next_out);
  IF books IS DISTINCT FROM b.book_bytes OR sha256(sources)=b.source_digest
  THEN RAISE EXCEPTION 'actual paired effect changed logical resting Book or failed shared source advance' USING ERRCODE='P8701';END IF;
  INSERT INTO bitdx_v2_authority.atomic_risk_v1_lane_postimage VALUES(effect_arg,b.symbol,b.source_seq+1,b.book_seq,next_out,sources,sha256(sources),books,sha256(books),pg_current_xact_id());
  heads:=heads||jsonb_build_array(jsonb_build_object('symbol',b.symbol,'writerId',b.writer_id,'generation',b.generation,'leaseSha256',encode(b.lease_digest,'hex'),'preCheckpointRef',b.checkpoint_ref,
   'preSourceSequence',b.source_seq,'preSourceSha256',encode(b.source_digest,'hex'),'preBookSequence',b.book_seq,'preBookSha256',encode(b.book_digest,'hex'),
   'postSourceSequence',b.source_seq+1,'postSourceSha256',encode(sha256(sources),'hex'),'postBookSequence',b.book_seq,'postBookSha256',encode(sha256(books),'hex'),
   'preDispatch',b.outbox_seq,'postDispatch',next_out));
 END LOOP;
 IF jsonb_array_length(heads)<>CASE WHEN i.lane='STOCK_NINE' THEN 9 ELSE 1 END THEN RAISE EXCEPTION 'exact all-current post V7 source roster required' USING ERRCODE='P8701';END IF;
 RETURN convert_to(jsonb_build_object('version',7,'effectId',effect_arg,'incidentId',i.incident_id,'lane',i.lane,'releaseRef',i.release_ref,'releaseEpoch',i.release_epoch,'nativeTxID',pg_current_xact_id()::text,'heads',heads)::text,'UTF8');
END $post$;

CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_all_head_witness(effect_arg text) RETURNS bytea
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $witness$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;heads jsonb;
BEGIN
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=effect_arg;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id;
 SELECT coalesce(jsonb_agg(jsonb_build_object('symbol',b.symbol,'writerId',b.writer_id,'generation',b.generation,'leaseSha256',encode(b.lease_digest,'hex'),'preCheckpointRef',b.checkpoint_ref,
 'preSourceSequence',b.source_seq,'preSourceSha256',encode(b.source_digest,'hex'),'preBookSequence',b.book_seq,'preBookSha256',encode(b.book_digest,'hex'),
 'postSourceSequence',a.source_seq,'postSourceSha256',encode(a.source_digest,'hex'),'postBookSequence',a.book_seq,'postBookSha256',encode(a.book_digest,'hex'),'preDispatch',b.outbox_seq,'postDispatch',a.outbox_seq)
 ORDER BY b.symbol COLLATE "C"),'[]'::jsonb)
 INTO heads FROM bitdx_v2_authority.atomic_risk_v1_lane_preimage b JOIN bitdx_v2_authority.atomic_risk_v1_lane_postimage a USING(effect_id,symbol) WHERE(b.effect_id,b.tx_id,a.tx_id)=(effect_arg,pg_current_xact_id(),pg_current_xact_id());
 IF jsonb_array_length(heads)<>CASE WHEN i.lane='STOCK_NINE' THEN 9 ELSE 1 END THEN RAISE EXCEPTION 'actual V7 complete same-XID witness required' USING ERRCODE='P8701';END IF;
 RETURN convert_to(jsonb_build_object('version',7,'effectId',effect_arg,'incidentId',i.incident_id,'lane',i.lane,'releaseRef',i.release_ref,'releaseEpoch',i.release_epoch,'nativeTxID',pg_current_xact_id()::text,'heads',heads)::text,'UTF8');
END $witness$;
-- No direct grant: actual independent protected adapter and role must be
-- implemented/verified, including complete original plan/price/fee/rank/
-- namespace/checkpoint/publication proof, before removing either stop.
CREATE FUNCTION bitdx_v2_authority.execute_atomic_risk_v1_balanced_adl(effect_arg text,
 verified_effect_hash bytea,verified_effect_key bytea,verified_effect_sig bytea,verified_rank bytea,
 verified_pair_hash bytea,verified_pair_proof bytea,verified_pair_key bytea,verified_pair_sig bytea,
 verified_composition_hash bytea,verified_composition_key bytea,verified_composition_sig bytea,verified_checkpoint_roster_proof bytea)
 RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;p bitdx_v2_authority.atomic_risk_v1_paired_plan%ROWTYPE;
 cp bitdx_v2_authority.atomic_risk_v1_composition_plan%ROWTYPE;g bitdx_v2_authority.atomic_risk_v1_publication_grant%ROWTYPE;
 ns bitdx_v2_authority.atomic_risk_v1_source_namespace%ROWTYPE;pre bitdx_v2_authority.atomic_risk_v1_lane_preimage%ROWTYPE;post bitdx_v2_authority.atomic_risk_v1_lane_postimage%ROWTYPE;
 comp jsonb;doc jsonb;binding jsonb;before_head jsonb;after_head jsonb;facts jsonb;actual_facts bytea;witness bytea;outcome bytea;event bytea;now_ms bigint;
BEGIN
 RAISE EXCEPTION 'UNSEALED V7 current namespace/common writer/full independent admission and native QA' USING ERRCODE='P8701';
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'fixed actual V7 native role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=effect_arg AND x.kind='ADL' AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id AND x.margin_mode='ISOLATED';
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_risk_v1_paired_plan x WHERE x.effect_id=effect_arg AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT cp FROM bitdx_v2_authority.atomic_risk_v1_composition_plan x WHERE x.effect_id=effect_arg AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT ns FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(i.release_ref,i.release_epoch,i.lane) AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_risk_v1_publication_grant x WHERE(x.grant_ref,x.release_ref,x.release_epoch,x.lane,x.symbol,x.approval_digest)
 =(cp.publication_ref,i.release_ref,i.release_epoch,i.lane,i.symbol,cp.publication_digest) AND x.approved_until>clock_timestamp() AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_publication_revocation z WHERE z.grant_ref=x.grant_ref) FOR SHARE;
 IF (cp.original_approval_digest,cp.independent_key_digest,sha256(cp.signature),cp.checkpoint_roster_proof_digest,cp.paired_plan_digest)
 IS DISTINCT FROM(verified_composition_hash,verified_composition_key,verified_composition_sig,verified_checkpoint_roster_proof,verified_pair_hash)
 OR cp.paired_plan_digest<>p.original_plan_digest OR cp.approved_until>least(e.approved_until,p.approved_until,ns.approved_until,g.approved_until)
 OR ns.authority_ref<>e.authority_ref OR ns.authority_digest<>e.authority_digest
 OR (cp.independent_key_digest,cp.independent_signer_ref) IS DISTINCT FROM(ns.independent_admission_key_digest,ns.independent_admission_signer_ref)
 OR NOT EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname=g.publisher_role AND r.rolcanlogin AND NOT(r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_risk_v1_publication(text,bigint,text,text,bigint,text,bytea,bigint)','EXECUTE'))
 THEN RAISE EXCEPTION 'actual exact independent V7 composition/publication proof required' USING ERRCODE='P8701';END IF;
 binding:=convert_from(cp.original_approval_bytes,'UTF8')::jsonb;
 IF jsonb_typeof(binding) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(binding))<>10
 OR (binding->>'Version',binding->>'EffectID',binding->>'PairedPlanSHA256',binding->>'CheckpointRosterSHA256',binding->>'CheckpointRosterProofSHA256',binding->>'PublicationRef',binding->>'PublicationSHA256',binding->>'NamespaceRef',binding->>'NamespaceSHA256',binding->>'ExpiresMS')
 IS DISTINCT FROM('7',effect_arg,encode(cp.paired_plan_digest,'hex'),encode(cp.checkpoint_roster_digest,'hex'),encode(cp.checkpoint_roster_proof_digest,'hex'),g.grant_ref,encode(g.approval_digest,'hex'),ns.initial_transition_ref,encode(ns.initial_transition_digest,'hex'),floor(extract(epoch FROM cp.approved_until)*1000)::bigint::text)
 THEN RAISE EXCEPTION 'actual original V7 composition approval does not bind exact plan/roster/grant/namespace' USING ERRCODE='P8701';END IF;
 -- Original output recovery has a dedicated independently current reader,
 -- never rerun a prior economic effect or regenerate original bytes.
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity x WHERE x.effect_id=effect_arg)
 THEN RAISE EXCEPTION 'existing or unresolved original V7 effect: use exact independent original recovery' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.atomic_risk_v1_capture_before(effect_arg,verified_effect_hash,verified_effect_key,verified_effect_sig,verified_rank);
 PERFORM bitdx_v2_authority.atomic_risk_v1_capture_composition_pre(effect_arg);
 comp:=bitdx_v2_authority.atomic_risk_v1_apply_balanced_adl(effect_arg,verified_pair_hash,verified_pair_proof,verified_pair_key,verified_pair_sig);
 witness:=bitdx_v2_authority.atomic_risk_v1_capture_composition_post(effect_arg);
 IF witness IS DISTINCT FROM bitdx_v2_authority.atomic_risk_v1_all_head_witness(effect_arg) THEN RAISE EXCEPTION 'actual V7 all-head native witness differs' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT pre FROM bitdx_v2_authority.atomic_risk_v1_lane_preimage x WHERE(x.effect_id,x.symbol,x.tx_id)=(effect_arg,i.symbol,pg_current_xact_id());
 SELECT * INTO STRICT post FROM bitdx_v2_authority.atomic_risk_v1_lane_postimage x WHERE(x.effect_id,x.symbol,x.tx_id)=(effect_arg,i.symbol,pg_current_xact_id());
 doc:=convert_from(p.original_plan_bytes,'UTF8')::jsonb;before_head:=doc->'Head';
 after_head:=(before_head-ARRAY['SourceSequence','SourceSHA256','BookSequence','BookSHA256'])||jsonb_build_object('SourceSequence',post.source_seq,'SourceSHA256',encode(post.source_digest,'hex'),'BookSequence',post.book_seq,'BookSHA256',encode(post.book_digest,'hex'));
 -- Actual physical post source facts retain original pre-checkpoint
 -- mark authority, not a fabricated current signed post checkpoint.
 facts:=jsonb_build_object('Version',1,'Scope',doc->'Scope','Kind','ADL','EffectID',effect_arg,'NativeTxID',pg_current_xact_id()::text,
 'BeforeHead',before_head,'AfterHead',after_head,'NativeSourceWitnessSHA256',encode(sha256(witness),'hex'),'IndependentSettlementApprovalSHA256',encode(e.approval_digest,'hex'),
 'LiquidationCompletionProofSHA256','','BankruptcyFeePolicySHA256',encode(e.bankruptcy_fee_policy_digest,'hex'),'EffectiveBankruptcyRateRaw8',e.effective_bankruptcy_rate,
 'ExecutionPriceMode',e.execution_price_mode,'ExecutionPricePolicySHA256',encode(e.execution_price_policy_digest,'hex'),'ExecutionPriceProofSHA256',encode(e.execution_price_proof_digest,'hex'),'ExecutionPriceBoundsSHA256',encode(e.execution_price_bounds_digest,'hex'),'ExecutionPriceTickRaw',e.execution_tick_raw,'ExecutionPriceMinRaw',e.execution_min_raw,'ExecutionPriceMaxRaw',e.execution_max_raw,
 'Debtor',comp->'Debtor','Eligible',comp->'Eligible','Coverage',comp->'Coverage');
 actual_facts:=convert_to(facts::text,'UTF8');
 -- Same global native effect namespace as actual current opening/exit.
 -- No ON CONFLICT, no second receipt, no old voluntary executor.
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(effect_arg,'EXIT',pg_current_xact_id());
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_source_fact VALUES(effect_arg,pre.source_bytes,pre.source_digest,pre.book_bytes,pre.book_digest,post.source_bytes,post.source_digest,post.book_bytes,post.book_digest,witness,sha256(witness),pg_current_xact_id());
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_native_effect(effect_id,tx_id,actual_qty,actual_execution_price,actual_trading_loss_raw,actual_debtor_paid_raw,actual_trading_deficit_added,actual_trading_covered,actual_unpaid_fee_added,actual_completion_proof,
 actual_source_post_seq,actual_source_post_digest,actual_book_post_seq,actual_book_post_digest,actual_native_facts_bytes,actual_native_facts_digest,actual_native_source_witness_digest)
 VALUES(effect_arg,pg_current_xact_id(),(comp->>'QuantityRaw')::bigint,(comp->>'ExecutionPriceRaw')::bigint,(comp->>'ActualTradingLossRaw')::numeric,(comp->>'DebtorTradingPaidRaw')::numeric,0,0,(comp->>'UnpaidFeeAddedRaw')::numeric,NULL,
 post.source_seq,post.source_digest,post.book_seq,post.book_digest,actual_facts,sha256(actual_facts),sha256(witness));
 outcome:=bitdx_v2_authority.append_atomic_risk_v1_original(effect_arg);
 now_ms:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;
 IF now_ms>=e.mark_expires_ms OR least(e.approved_until,p.approved_until,cp.approved_until,ns.approved_until,g.approved_until)<=clock_timestamp() OR outcome IS NULL
 THEN RAISE EXCEPTION 'actual native V7 plan/mark/role approval expired' USING ERRCODE='P8701';END IF;
 -- Noncircular original event: exact actual original receipt and actual
 -- all-lane source witness digests after they exist in this transaction.
 event:=convert_to(jsonb_build_object('version',7,'lane',i.lane,'releaseRef',i.release_ref,'releaseEpoch',i.release_epoch,'symbol',i.symbol,
 'incidentId',i.incident_id,'kind','ADL','effectId',effect_arg,'dispatchNo',post.outbox_seq,'grantRef',g.grant_ref,'grantGeneration',g.generation,
 'originalReceiptSha256',encode(sha256(outcome),'hex'),'actualSourceWitnessSha256',encode(sha256(witness),'hex'),'actualPostSourceSha256',encode(post.source_digest,'hex'),'actualPostBookSha256',encode(post.book_digest,'hex'),
 'originalPlanSha256',encode(p.original_plan_digest,'hex'),'originalCompositionSha256',encode(cp.original_approval_digest,'hex'),'nativeTxID',pg_current_xact_id()::text)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_original_outbox VALUES(effect_arg,i.release_ref,i.release_epoch,i.lane,i.symbol,post.outbox_seq,g.grant_ref,g.generation,g.destination,sha256(outcome),sha256(witness),event,sha256(event),pg_current_xact_id());
 RETURN outcome;
END $execute$;

-- Same transaction must leave all actual refreshed heads/dispatches,
-- exact original receipt/source fact and original outbox. No component
-- can commit independently. Next effect requires a fresh independently
-- signed complete current roster over these exact actual post heads.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_composition_commit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;cp bitdx_v2_authority.atomic_risk_v1_composition_plan%ROWTYPE;
 r bitdx_v2_authority.atomic_risk_v1_original_receipt%ROWTYPE;f bitdx_v2_authority.atomic_risk_v1_source_fact%ROWTYPE;o bitdx_v2_authority.atomic_risk_v1_original_outbox%ROWTYPE;
 g bitdx_v2_authority.atomic_risk_v1_publication_grant%ROWTYPE;pre bitdx_v2_authority.atomic_risk_v1_lane_preimage%ROWTYPE;post bitdx_v2_authority.atomic_risk_v1_lane_postimage%ROWTYPE; ck bitdx_v2_authority.atomic_risk_v1_lane_checkpoint%ROWTYPE;ns bitdx_v2_authority.atomic_risk_v1_source_namespace%ROWTYPE;
 h jsonb;ev jsonb;books bytea;sources bytea;num bigint:=0;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'actual V7 composition same-XID commit required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=NEW.effect_id AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id;
 SELECT * INTO STRICT cp FROM bitdx_v2_authority.atomic_risk_v1_composition_plan x WHERE x.effect_id=NEW.effect_id AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT ns FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(i.release_ref,i.release_epoch,i.lane) AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_risk_v1_original_receipt x WHERE(x.effect_id,x.tx_id)=(NEW.effect_id,NEW.tx_id);
 SELECT * INTO STRICT f FROM bitdx_v2_authority.atomic_risk_v1_source_fact x WHERE(x.effect_id,x.tx_id)=(NEW.effect_id,NEW.tx_id);
 SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_risk_v1_original_outbox x WHERE(x.effect_id,x.tx_id,x.original_receipt_digest,x.source_witness_digest)=(NEW.effect_id,NEW.tx_id,r.original_digest,f.witness_digest);
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_risk_v1_publication_grant x WHERE(x.grant_ref,x.generation,x.destination,x.approval_digest)=(o.grant_ref,o.grant_generation,o.destination,cp.publication_digest) AND x.approved_until>clock_timestamp() AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_publication_revocation z WHERE z.grant_ref=x.grant_ref) FOR SHARE;
 IF floor(extract(epoch FROM clock_timestamp())*1000)::bigint>=e.mark_expires_ms
 OR (o.release_ref,o.release_epoch,o.lane,o.symbol,o.grant_ref) IS DISTINCT FROM(i.release_ref,i.release_epoch,i.lane,i.symbol,cp.publication_ref)
 THEN RAISE EXCEPTION 'actual V7 original publication scope/mark expired' USING ERRCODE='P8701';END IF;
 FOR pre IN SELECT * FROM bitdx_v2_authority.atomic_risk_v1_lane_preimage x WHERE(x.effect_id,x.tx_id)=(NEW.effect_id,NEW.tx_id) ORDER BY x.symbol COLLATE "C" LOOP
  SELECT * INTO STRICT post FROM bitdx_v2_authority.atomic_risk_v1_lane_postimage x WHERE(x.effect_id,x.symbol,x.tx_id)=(pre.effect_id,pre.symbol,pre.tx_id);
  SELECT * INTO STRICT ck FROM bitdx_v2_authority.atomic_risk_v1_lane_checkpoint x WHERE(x.checkpoint_ref,x.release_ref,x.release_epoch,x.lane,x.symbol,x.writer_id,x.generation,x.lease_digest,x.source_seq,x.book_seq,x.source_digest,x.book_digest,x.signer_ref,x.signer_key_digest)
  =(pre.checkpoint_ref,i.release_ref,i.release_epoch,i.lane,pre.symbol,pre.writer_id,pre.generation,pre.lease_digest,pre.source_seq,pre.book_seq,pre.source_digest,pre.book_digest,ns.checkpoint_signer_ref,ns.checkpoint_key_digest)
  AND x.manifest_digest=sha256(x.manifest_bytes) AND x.issued_at<=clock_timestamp() AND x.approved_until>clock_timestamp() AND cp.approved_until<=x.approved_until;
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_scope_rows(i.lane,i.release_ref,i.release_epoch) x WHERE(x.symbol,x.writer_id,x.generation,x.lease_digest,x.source_seq,x.book_seq,x.outbox_seq)=(pre.symbol,pre.writer_id,pre.generation,pre.lease_digest,post.source_seq,post.book_seq,post.outbox_seq))
  OR (post.source_seq,post.book_seq,post.outbox_seq) IS DISTINCT FROM(pre.source_seq+1,pre.book_seq,pre.outbox_seq+CASE WHEN pre.symbol=i.symbol THEN 1 ELSE 0 END)
  OR post.book_bytes IS DISTINCT FROM pre.book_bytes OR post.source_digest=pre.source_digest
  OR NOT bitdx_v2_authority.atomic_risk_v1_dispatch_current(i.lane,i.release_ref,i.release_epoch,pre.symbol,post.outbox_seq)
  THEN RAISE EXCEPTION 'actual V7 complete current all-lane heads/dispatches not preserved' USING ERRCODE='P8701';END IF;
  books:=bitdx_v2_authority.atomic_risk_v1_book_image_v7(i.lane,i.release_ref,i.release_epoch,pre.symbol,post.book_seq);
  sources:=bitdx_v2_authority.atomic_risk_v1_source_image_v7(i.lane,i.release_ref,i.release_epoch,pre.symbol,post.source_seq,post.book_seq,sha256(books),post.outbox_seq);
  IF (books,sources) IS DISTINCT FROM(post.book_bytes,post.source_bytes) THEN RAISE EXCEPTION 'actual V7 final native source/Book changed' USING ERRCODE='P8701';END IF;
  IF pre.symbol=i.symbol AND (f.pre_source_digest,f.pre_book_digest,f.post_source_digest,f.post_book_digest,o.dispatch_no) IS DISTINCT FROM(pre.source_digest,pre.book_digest,post.source_digest,post.book_digest,post.outbox_seq)
  THEN RAISE EXCEPTION 'actual V7 original target source/outbox differs from all-lane witness' USING ERRCODE='P8701';END IF;
  num:=num+1;
 END LOOP;
 IF num<>CASE WHEN i.lane='STOCK_NINE' THEN 9 ELSE 1 END OR (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_lane_postimage x WHERE(x.effect_id,x.tx_id)=(NEW.effect_id,NEW.tx_id))<>num THEN RAISE EXCEPTION 'actual V7 full postimage roster missing' USING ERRCODE='P8701';END IF;
 IF f.witness_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_risk_v1_all_head_witness(NEW.effect_id) THEN RAISE EXCEPTION 'actual V7 final all-head witness mismatch' USING ERRCODE='P8701';END IF;
 ev:=convert_from(o.event_bytes,'UTF8')::jsonb;
 IF jsonb_typeof(ev) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(ev))<>18 OR (ev->>'version',ev->>'effectId',ev->>'incidentId',ev->>'lane',ev->>'releaseRef',ev->>'releaseEpoch',ev->>'symbol',ev->>'kind',ev->>'dispatchNo',ev->>'grantRef',ev->>'grantGeneration',ev->>'originalReceiptSha256',ev->>'actualSourceWitnessSha256',ev->>'actualPostSourceSha256',ev->>'actualPostBookSha256',ev->>'originalPlanSha256',ev->>'originalCompositionSha256',ev->>'nativeTxID')
 IS DISTINCT FROM('7',o.effect_id,i.incident_id,i.lane,i.release_ref,i.release_epoch::text,i.symbol,e.kind,o.dispatch_no::text,o.grant_ref,o.grant_generation::text,encode(r.original_digest,'hex'),encode(f.witness_digest,'hex'),encode(f.post_source_digest,'hex'),encode(f.post_book_digest,'hex'),encode(cp.paired_plan_digest,'hex'),encode(cp.original_approval_digest,'hex'),o.tx_id::text)
 THEN RAISE EXCEPTION 'actual V7 original event bytes/witness mismatched' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER atomic_risk_v1_composition_pre_commit AFTER INSERT ON bitdx_v2_authority.atomic_risk_v1_lane_preimage DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_composition_commit();
CREATE CONSTRAINT TRIGGER atomic_risk_v1_composition_outbox_commit AFTER INSERT ON bitdx_v2_authority.atomic_risk_v1_original_outbox DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_composition_commit();
CREATE CONSTRAINT TRIGGER atomic_risk_v1_component_requires_composition AFTER INSERT ON bitdx_v2_authority.atomic_risk_v1_paired_component DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_composition_commit();

-- Independently scoped reader only; actual publisher runtime/access and
-- destination authorization are not configured here.
CREATE FUNCTION bitdx_v2_authority.read_atomic_risk_v1_publication(rel text,ep bigint,lane_arg text,sym text,grant_gen bigint,grant_ref_arg text,grant_token_hash bytea,dispatch bigint)
 RETURNS TABLE(event_bytes bytea,event_digest bytea,original_receipt_digest bytea,source_witness_digest bytea,tx_id xid8)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_publication_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_publication_grant x WHERE(x.release_ref,x.release_epoch,x.lane,x.symbol,x.generation,x.grant_ref,x.publisher_role)=(rel,ep,lane_arg,sym,grant_gen,grant_ref_arg,session_user::text) AND x.approved_until>clock_timestamp() AND x.token_digest=grant_token_hash AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_publication_revocation z WHERE z.grant_ref=x.grant_ref))
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(rel,ep,lane_arg) AND x.approved_until>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_scope_rows(lane_arg,rel,ep) x WHERE x.symbol=sym AND x.outbox_seq>=dispatch)
 THEN RAISE EXCEPTION 'actual current V7 original publication scope required' USING ERRCODE='P8701';END IF;
 RETURN QUERY SELECT o.event_bytes,o.event_digest,o.original_receipt_digest,o.source_witness_digest,o.tx_id FROM bitdx_v2_authority.atomic_risk_v1_original_outbox o
 JOIN bitdx_v2_authority.atomic_risk_v1_original_receipt r USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_source_fact f USING(effect_id)
 WHERE(o.release_ref,o.release_epoch,o.lane,o.symbol,o.dispatch_no,o.grant_ref,o.grant_generation)=(rel,ep,lane_arg,sym,dispatch,grant_ref_arg,grant_gen)
 AND(o.tx_id,o.original_receipt_digest,o.source_witness_digest)=(r.tx_id,r.original_digest,f.witness_digest) AND f.tx_id=r.tx_id AND o.event_digest=sha256(o.event_bytes);
END $read$;
-- Separate actual nonspendable deficit-credit destination, not trader
-- custody, ordinary timing clearing or fee revenue. Actual owner/custody
-- authority must authorize this native ledger identity, never inferred
-- from an incident, arbitrary name, treasury or rank. Initial zero
-- credited means no seeded funds, not an approval to move real funds.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_deficit_sink(
 incident_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_incident,
 deficit_ledger_ref text NOT NULL UNIQUE,release_ref text NOT NULL,release_epoch bigint NOT NULL,lane text NOT NULL CHECK(lane IN('STOCK_NINE','BI2X_ONLY')),symbol text NOT NULL,asset text NOT NULL CHECK(asset='BI2XUSD'),
 destination_owner text NOT NULL,custody_ref text NOT NULL UNIQUE,custody_source_digest bytea NOT NULL UNIQUE CHECK(octet_length(custody_source_digest)=32),
 approval_bytes bytea NOT NULL CHECK(octet_length(approval_bytes) BETWEEN 1 AND 16384),approval_digest bytea NOT NULL UNIQUE CHECK(approval_digest=sha256(approval_bytes)),
 independent_signer_ref text NOT NULL,independent_key_digest bytea NOT NULL CHECK(octet_length(independent_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),
 approved_until timestamptz NOT NULL,credited_raw numeric(38,0) NOT NULL CHECK(credited_raw>=0),revision bigint NOT NULL CHECK(revision>0),
 FOREIGN KEY(release_ref,release_epoch,lane) REFERENCES bitdx_v2_authority.atomic_risk_v1_source_namespace
);
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(c bitdx_v2_authority.atomic_risk_v1_deficit_sink) RETURNS bytea
 LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $digest$
 SELECT sha256(convert_to(jsonb_build_object('incidentId',c.incident_id,'deficitLedgerRef',c.deficit_ledger_ref,'releaseRef',c.release_ref,'releaseEpoch',c.release_epoch,'lane',c.lane,'symbol',c.symbol,'asset',c.asset,
 'owner',c.destination_owner,'custodyRef',c.custody_ref,'custodySourceSha256',encode(c.custody_source_digest,'hex'),'approvalSha256',encode(c.approval_digest,'hex'),'creditedRaw',c.credited_raw::text,'revision',c.revision)::text,'UTF8'))
$digest$;
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_coverage_plan(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_effect_admission,
 incident_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_deficit_sink,
 leg text NOT NULL CHECK(leg IN('ELIGIBLE','RESERVE')),amount_raw numeric(38,0) NOT NULL CHECK(amount_raw>0),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 16384),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),
 independent_signer_ref text NOT NULL,independent_key_digest bytea NOT NULL CHECK(octet_length(independent_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),
 sink_approval_digest bytea NOT NULL CHECK(octet_length(sink_approval_digest)=32),sink_before_digest bytea NOT NULL CHECK(octet_length(sink_before_digest)=32),sink_before_revision bigint NOT NULL CHECK(sink_before_revision>0),
 funding_ref text NOT NULL,funding_digest bytea NOT NULL CHECK(octet_length(funding_digest)=32),source_before_digest bytea NOT NULL CHECK(octet_length(source_before_digest)=32),
 approved_until timestamptz NOT NULL
);
CREATE TRIGGER atomic_risk_v1_coverage_plan_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_coverage_plan FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_coverage_original(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_coverage_plan,incident_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_deficit_sink,
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),source_posting_digest bytea NOT NULL CHECK(octet_length(source_posting_digest)=32),
 sink_before_digest bytea NOT NULL CHECK(octet_length(sink_before_digest)=32),sink_after_digest bytea NOT NULL CHECK(octet_length(sink_after_digest)=32),
 sink_before_revision bigint NOT NULL CHECK(sink_before_revision>0),sink_after_revision bigint NOT NULL CHECK(sink_after_revision=sink_before_revision+1),
 before_raw numeric(38,0) NOT NULL CHECK(before_raw>=0),after_raw numeric(38,0) NOT NULL CHECK(after_raw>before_raw),
 original_posting_bytes bytea NOT NULL CHECK(octet_length(original_posting_bytes) BETWEEN 1 AND 16384),original_posting_digest bytea NOT NULL UNIQUE CHECK(original_posting_digest=sha256(original_posting_bytes)),
 tx_id xid8 NOT NULL UNIQUE
);
CREATE TRIGGER atomic_risk_v1_coverage_original_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_coverage_original FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_coverage_original_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_coverage_original FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_deficit_sink_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $sink$
DECLARE i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;n bitdx_v2_authority.atomic_risk_v1_source_namespace%ROWTYPE;d jsonb;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'restricted actual deficit sink cannot be deleted' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=NEW.incident_id;
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(i.release_ref,i.release_epoch,i.lane) AND x.approved_until>clock_timestamp();
 IF TG_OP='INSERT' THEN
  -- Reciprocal enrollment locks must be reviewed in the final common
  -- lane lock order. Existing global/fee/reserve paths cannot later
  -- alias this destination through the reciprocal guard below.
  LOCK TABLE bitdx_v2_authority.dedicated_funding_claim_v1,bitdx_v2_authority.atomic_fee_v1_recipients,bitdx_v2_authority.atomic_risk_v1_reserve_custody IN SHARE MODE;
 END IF;
 IF(NEW.deficit_ledger_ref,NEW.release_ref,NEW.release_epoch,NEW.lane,NEW.symbol,NEW.asset) IS DISTINCT FROM(i.deficit_ledger_ref,i.release_ref,i.release_epoch,i.lane,i.symbol,i.asset)
 OR EXISTS(SELECT FROM bitdx_v2_authority.dedicated_funding_claim_v1 x WHERE x.custody_ref=NEW.custody_ref OR x.custody_source_digest=NEW.custody_source_digest)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_recipients x WHERE x.custody_ref=NEW.custody_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_reserve_custody x WHERE x.reserve_ref=NEW.custody_ref OR x.custody_source_digest=NEW.custody_source_digest)
 THEN RAISE EXCEPTION 'actual deficit custody identity must be separate from traders/clearing/fee/reserve' USING ERRCODE='P8701';END IF;
 IF TG_OP='INSERT' THEN
  -- Exact independent authority must establish actual nonspendable
  -- destination identity before enrollment; this function creates no
  -- funding. All global custody enrollment paths must share this check.
  d:=convert_from(NEW.approval_bytes,'UTF8')::jsonb;
  IF session_user<>'bitdx_futures_v7_risk_admitter' OR NEW.approved_until<=clock_timestamp() OR NEW.approved_until>n.approved_until OR (NEW.independent_signer_ref,NEW.independent_key_digest) IS DISTINCT FROM(n.independent_admission_signer_ref,n.independent_admission_key_digest) OR NEW.revision<>1 OR NEW.credited_raw<>0
  OR jsonb_typeof(d) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(d))<>12
  OR (d->>'Version',d->>'IncidentID',d->>'DeficitLedgerRef',d->>'Lane',d->>'ReleaseRef',d->>'ReleaseEpoch',d->>'Symbol',d->>'Asset',d->>'Owner',d->>'CustodyRef',d->>'CustodySourceSHA256',d->>'ExpiresMS')
  IS DISTINCT FROM('7',NEW.incident_id,NEW.deficit_ledger_ref,NEW.lane,NEW.release_ref,NEW.release_epoch::text,NEW.symbol,NEW.asset,NEW.destination_owner,NEW.custody_ref,encode(NEW.custody_source_digest,'hex'),floor(extract(epoch FROM NEW.approved_until)*1000)::bigint::text)
  THEN RAISE EXCEPTION 'actual independent empty deficit destination admission required' USING ERRCODE='P8701';END IF;
 ELSE
  IF (to_jsonb(NEW)-'credited_raw'-'revision') IS DISTINCT FROM(to_jsonb(OLD)-'credited_raw'-'revision') OR session_user<>'bitdx_futures_v7_risk_native_executor' OR NEW.approved_until<=clock_timestamp()
  OR NEW.revision<>OLD.revision+1 OR NEW.credited_raw<=OLD.credited_raw OR NOT EXISTS(
   SELECT FROM bitdx_v2_authority.atomic_risk_v1_coverage_plan p JOIN bitdx_v2_authority.atomic_risk_v1_capture c USING(effect_id)
   JOIN bitdx_v2_authority.atomic_risk_v1_cash_fact f ON(f.effect_id,f.leg,f.tx_id)=(p.effect_id,p.leg,c.tx_id)
   WHERE p.incident_id=NEW.incident_id AND c.tx_id=pg_current_xact_id() AND p.approved_until>clock_timestamp()
   AND p.sink_before_revision=OLD.revision AND p.sink_before_digest=bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(OLD)
   AND p.amount_raw=NEW.credited_raw-OLD.credited_raw AND f.actual_coverage_debit=p.amount_raw)
  THEN RAISE EXCEPTION 'actual independently approved same-XID cash debit required for deficit credit' USING ERRCODE='P8702';END IF;
 END IF;
 RETURN NEW;
END $sink$;
CREATE TRIGGER atomic_risk_v1_deficit_sink_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_deficit_sink FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_deficit_sink_guard();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_deficit_identity_reciprocal() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $identity$
DECLARE ref text;source_digest bytea;
BEGIN
 IF TG_TABLE_NAME='dedicated_funding_claim_v1' THEN ref:=NEW.custody_ref;source_digest:=NEW.custody_source_digest;
 ELSIF TG_TABLE_NAME='atomic_fee_v1_recipients' THEN ref:=NEW.custody_ref;source_digest:=NULL;
 ELSIF TG_TABLE_NAME='atomic_risk_v1_reserve_custody' THEN ref:=NEW.reserve_ref;source_digest:=NEW.custody_source_digest;
 ELSE RAISE EXCEPTION 'exact actual deficit custody reciprocal guard table required' USING ERRCODE='P8701';END IF;
 LOCK TABLE bitdx_v2_authority.atomic_risk_v1_deficit_sink IN SHARE MODE;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_deficit_sink x WHERE x.custody_ref=ref OR x.custody_source_digest=source_digest)
 THEN RAISE EXCEPTION 'existing native enrollment cannot alias dedicated deficit credit custody' USING ERRCODE='P8701';END IF;RETURN NEW;
END $identity$;
CREATE TRIGGER atomic_risk_v1_deficit_funding_exclusion BEFORE INSERT OR UPDATE ON bitdx_v2_authority.dedicated_funding_claim_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_deficit_identity_reciprocal();
CREATE TRIGGER atomic_risk_v1_deficit_fee_exclusion BEFORE INSERT OR UPDATE ON bitdx_v2_authority.atomic_fee_v1_recipients FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_deficit_identity_reciprocal();
CREATE TRIGGER atomic_risk_v1_deficit_reserve_exclusion BEFORE INSERT OR UPDATE ON bitdx_v2_authority.atomic_risk_v1_reserve_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_deficit_identity_reciprocal();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_coverage_plan_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $admit$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;b bitdx_v2_authority.atomic_risk_v1_deficit_sink%ROWTYPE;n bitdx_v2_authority.atomic_risk_v1_source_namespace%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_admitter' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin' THEN RAISE EXCEPTION 'fixed actual V7 independent coverage admission required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=NEW.effect_id AND x.incident_id=NEW.incident_id AND x.kind IN('ADL','RESERVE') AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT b FROM bitdx_v2_authority.atomic_risk_v1_deficit_sink x WHERE(x.incident_id,x.revision,x.approval_digest)=(NEW.incident_id,NEW.sink_before_revision,NEW.sink_approval_digest) AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(b.release_ref,b.release_epoch,b.lane) AND x.approved_until>clock_timestamp();
 IF (NEW.independent_signer_ref,NEW.independent_key_digest) IS DISTINCT FROM(n.independent_admission_signer_ref,n.independent_admission_key_digest) OR NEW.approved_until>n.approved_until OR NEW.approved_until<=clock_timestamp() OR NEW.approved_until>least(e.approved_until,b.approved_until) OR NEW.amount_raw>e.approved_max_trading_coverage_raw
 OR NEW.leg<>CASE WHEN e.kind='ADL' THEN 'ELIGIBLE' ELSE 'RESERVE' END OR NEW.sink_before_digest<>bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(b)
 THEN RAISE EXCEPTION 'exact native V7 current independent coverage plan refused' USING ERRCODE='P8701';END IF;RETURN NEW;
END $admit$;
CREATE TRIGGER atomic_risk_v1_coverage_plan_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_coverage_plan FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_coverage_plan_guard();

-- Actual source debit already exists in the same native Tx. Credit only
-- that exact amount to the separate independently authorized deficit
-- destination; no market profit, rank, unpaid fee, or proposal counts.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_credit_deficit_sink(effect_arg text,verified_plan_hash bytea,verified_plan_key bytea,verified_plan_sig bytea) RETURNS jsonb
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $credit$
DECLARE p bitdx_v2_authority.atomic_risk_v1_coverage_plan%ROWTYPE;e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;h bitdx_v2_authority.atomic_risk_v1_head%ROWTYPE;
 b bitdx_v2_authority.atomic_risk_v1_deficit_sink%ROWTYPE;a bitdx_v2_authority.atomic_risk_v1_deficit_sink%ROWTYPE;cap bitdx_v2_authority.atomic_risk_v1_capture%ROWTYPE;f bitdx_v2_authority.atomic_risk_v1_cash_fact%ROWTYPE;
 r bitdx_v2_authority.atomic_risk_v1_reserve_custody%ROWTYPE;ir bitdx_v2_authority.atomic_risk_v1_incident_reserve%ROWTYPE;prior jsonb;current_c jsonb;coverage jsonb;raw bytea;plan_doc jsonb;
BEGIN
 RAISE EXCEPTION 'UNSEALED V7 actual independent deficit destination/approval/common source integration' USING ERRCODE='P8701';
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'fixed actual V7 coverage role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_risk_v1_coverage_plan x WHERE x.effect_id=effect_arg AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=effect_arg AND x.approved_until>clock_timestamp() AND x.kind IN('ADL','RESERVE');
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id;
 SELECT * INTO STRICT h FROM bitdx_v2_authority.atomic_risk_v1_head x WHERE(x.incident_id,x.sequence,x.remaining_qty_raw)=(i.incident_id,e.expected_sequence,e.expected_remaining_raw) AND x.completion_digest IS NOT NULL FOR UPDATE;
 SELECT * INTO STRICT cap FROM bitdx_v2_authority.atomic_risk_v1_capture x WHERE(x.effect_id,x.tx_id)=(effect_arg,pg_current_xact_id());
 SELECT * INTO STRICT f FROM bitdx_v2_authority.atomic_risk_v1_cash_fact x WHERE(x.effect_id,x.leg,x.tx_id)=(effect_arg,p.leg,cap.tx_id);
 SELECT * INTO STRICT b FROM bitdx_v2_authority.atomic_risk_v1_deficit_sink x WHERE(x.incident_id,x.revision,x.approval_digest)=(i.incident_id,p.sink_before_revision,p.sink_approval_digest) AND x.approved_until>clock_timestamp() FOR UPDATE;
 plan_doc:=convert_from(p.original_bytes,'UTF8')::jsonb;
 IF(p.original_digest,p.independent_key_digest,sha256(p.signature)) IS DISTINCT FROM(verified_plan_hash,verified_plan_key,verified_plan_sig)
 OR p.incident_id<>i.incident_id OR p.leg<>CASE WHEN e.kind='ADL' THEN 'ELIGIBLE' ELSE 'RESERVE' END OR p.approved_until>least(e.approved_until,b.approved_until)
 OR p.amount_raw>least(e.approved_max_trading_coverage_raw,h.actual_trading_deficit_raw)
 OR NOT bitdx_v2_authority.atomic_risk_v1_scope_current(i,e,false,e.source_seq,e.book_seq) OR floor(extract(epoch FROM clock_timestamp())*1000)::bigint>=e.mark_expires_ms
 OR f.actual_coverage_debit<>p.amount_raw OR(f.funding_ref,f.funding_digest,f.before_digest) IS DISTINCT FROM(p.funding_ref,p.funding_digest,p.source_before_digest)
 OR b.credited_raw<>h.cumulative_coverage_raw OR p.sink_before_digest<>bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(b)
 OR jsonb_typeof(plan_doc) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(plan_doc))<>12
 OR (plan_doc->>'Version',plan_doc->>'EffectID',plan_doc->>'IncidentID',plan_doc->>'Leg',plan_doc->>'AmountRaw',plan_doc->>'DeficitLedgerRef',plan_doc->>'SinkApprovalSHA256',plan_doc->>'SinkBeforeSHA256',plan_doc->>'SinkBeforeRevision',plan_doc->>'FundingRef',plan_doc->>'FundingSHA256',plan_doc->>'SourceBeforeSHA256')
 IS DISTINCT FROM('7',effect_arg,i.incident_id,p.leg,p.amount_raw::text,i.deficit_ledger_ref,encode(p.sink_approval_digest,'hex'),encode(p.sink_before_digest,'hex'),p.sink_before_revision::text,p.funding_ref,encode(p.funding_digest,'hex'),encode(p.source_before_digest,'hex'))
 THEN RAISE EXCEPTION 'actual exact independently authorized funded coverage plan refused' USING ERRCODE='P8702';END IF;
 IF e.kind='ADL' THEN
  prior:=convert_from(cap.before_eligible,'UTF8')::jsonb->'Custody';current_c:=bitdx_v2_authority.atomic_risk_v1_current_custody(i.lane,i.release_ref,i.release_epoch,f.owner_id);
  IF(f.owner_id,f.custody_ref,f.funding_ref,encode(f.funding_digest,'hex'),f.before_version::text,encode(f.before_digest,'hex'),f.before_total::text,f.before_held::text)
  IS DISTINCT FROM(prior->>'OwnerID',prior->>'CustodyRef',prior->>'FundingEvidenceRef',prior->>'FundingSHA256',prior->>'Version',prior->>'CustodySHA256',prior->>'TotalRaw',prior->>'HeldRaw')
  OR(f.owner_id,f.custody_ref,f.funding_ref,encode(f.funding_digest,'hex'),f.after_version::text,encode(f.after_digest,'hex'),f.after_total::text,f.after_held::text)
  IS DISTINCT FROM(current_c->>'OwnerID',current_c->>'CustodyRef',current_c->>'FundingEvidenceRef',current_c->>'FundingSHA256',current_c->>'Version',current_c->>'CustodySHA256',current_c->>'TotalRaw',current_c->>'HeldRaw')
  THEN RAISE EXCEPTION 'actual eligible custody debit not current/verified' USING ERRCODE='P8702';END IF;
  coverage:=jsonb_build_object('Kind','ADL_ACTUAL_FUNDED','FundingOwner',f.owner_id,'FundingRef',f.custody_ref,'FundingEvidenceRef',f.funding_ref,'FundingSHA256',encode(f.funding_digest,'hex'),'ReserveBefore','null'::jsonb,'ReserveAfter','null'::jsonb);
 ELSE
  SELECT * INTO STRICT ir FROM bitdx_v2_authority.atomic_risk_v1_incident_reserve x WHERE x.incident_id=i.incident_id;
  SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_risk_v1_reserve_custody x WHERE x.reserve_ref=ir.reserve_ref AND x.active AND x.approved_until>clock_timestamp();
  prior:=convert_from(cap.before_reserve,'UTF8')::jsonb;
  IF(f.owner_id,f.custody_ref,f.funding_ref,f.funding_digest,f.before_version,f.before_digest,f.before_total,f.after_version,f.after_digest,f.after_total)
  IS DISTINCT FROM(r.owner_id,r.reserve_ref,r.funding_ref,r.funding_digest,(prior->>'revision')::bigint,sha256(cap.before_reserve),(prior->>'available_raw')::numeric,r.revision,bitdx_v2_authority.atomic_risk_v1_reserve_digest(r),r.available_raw)
  OR(f.actual_trading_debit,f.actual_trading_credit,f.actual_fee_paid,f.actual_fee_unpaid,f.before_held,f.after_held) IS DISTINCT FROM(0::numeric,0::numeric,0::numeric,0::numeric,0::numeric,0::numeric)
  OR f.before_total-f.after_total<>p.amount_raw OR r.spent_raw<>(prior->>'spent_raw')::numeric+p.amount_raw
  THEN RAISE EXCEPTION 'actual separate prefunded reserve debit differs' USING ERRCODE='P8702';END IF;
  coverage:=jsonb_build_object('Kind','SEPARATELY_PREFUNDED_RESERVE','FundingOwner',f.owner_id,'FundingRef',f.custody_ref,'FundingEvidenceRef',f.funding_ref,'FundingSHA256',encode(f.funding_digest,'hex'),
  'ReserveBefore',jsonb_build_object('Ref',r.reserve_ref,'OwnerID',r.owner_id,'FundingEvidenceRef',r.funding_ref,'FundingSHA256',encode(r.funding_digest,'hex'),'ApprovalSHA256',encode(ir.original_approval_digest,'hex'),'ApprovedMaxRaw',ir.approved_max_raw::text,'Version',f.before_version,'CustodySHA256',encode(f.before_digest,'hex'),'AvailableRaw',f.before_total::text),
  'ReserveAfter',jsonb_build_object('Ref',r.reserve_ref,'OwnerID',r.owner_id,'FundingEvidenceRef',r.funding_ref,'FundingSHA256',encode(r.funding_digest,'hex'),'ApprovalSHA256',encode(ir.original_approval_digest,'hex'),'ApprovedMaxRaw',ir.approved_max_raw::text,'Version',r.revision,'CustodySHA256',encode(f.after_digest,'hex'),'AvailableRaw',f.after_total::text));
 END IF;
 UPDATE bitdx_v2_authority.atomic_risk_v1_deficit_sink x SET credited_raw=credited_raw+p.amount_raw,revision=revision+1
 WHERE(x.incident_id,x.revision,x.credited_raw)=(b.incident_id,b.revision,b.credited_raw) AND x.revision<9223372036854775807 AND bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(x)=p.sink_before_digest
 AND x.approved_until>clock_timestamp() AND x.credited_raw+p.amount_raw<power(10::numeric,38) RETURNING * INTO a;
 IF NOT FOUND THEN RAISE EXCEPTION 'actual deficit destination cash credit CAS failed' USING ERRCODE='P8702';END IF;
 raw:=convert_to(jsonb_build_object('effectId',effect_arg,'incidentId',i.incident_id,'deficitLedgerRef',i.deficit_ledger_ref,'coveragePlanSha256',encode(p.original_digest,'hex'),
 'actualDebitPostingSha256',encode(f.actual_native_posting_digest,'hex'),'destinationBeforeSha256',encode(bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(b),'hex'),'destinationAfterSha256',encode(bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(a),'hex'),
 'destinationBeforeVersion',b.revision,'destinationAfterVersion',a.revision,'actualCreditBeforeRaw',b.credited_raw::text,'actualCreditAfterRaw',a.credited_raw::text,'actualAmountRaw',p.amount_raw::text,'nativeTxID',pg_current_xact_id()::text)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_coverage_original VALUES(effect_arg,i.incident_id,p.original_digest,f.actual_native_posting_digest,bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(b),bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(a),b.revision,a.revision,b.credited_raw,a.credited_raw,raw,sha256(raw),pg_current_xact_id());
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_coverage_fact VALUES(effect_arg,p.leg,i.deficit_ledger_ref,b.credited_raw,a.credited_raw,p.amount_raw,sha256(raw),pg_current_xact_id());
 RETURN coverage||jsonb_build_object('PostingSHA256',encode(sha256(raw),'hex'),'DeficitLedgerRef',i.deficit_ledger_ref,'CreditBeforeRaw',b.credited_raw::text,'CreditAfterRaw',a.credited_raw::text,'AmountRaw',p.amount_raw::text);
END $credit$;
-- Actual separately prefunded reserve debit component, solely for an
-- already captured, independently approved original RESERVE effect with
-- exact ranked availability exhausted. Never seed or approve funding.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_apply_reserve_cash(effect_arg text,verified_plan_hash bytea,verified_plan_key bytea,verified_plan_sig bytea)
 RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $reserve$
DECLARE p bitdx_v2_authority.atomic_risk_v1_coverage_plan%ROWTYPE;e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;
 h bitdx_v2_authority.atomic_risk_v1_head%ROWTYPE;cap bitdx_v2_authority.atomic_risk_v1_capture%ROWTYPE;ir bitdx_v2_authority.atomic_risk_v1_incident_reserve%ROWTYPE;
 b bitdx_v2_authority.atomic_risk_v1_reserve_custody%ROWTYPE;a bitdx_v2_authority.atomic_risk_v1_reserve_custody%ROWTYPE;
 prior_draw numeric;raw bytea;
BEGIN
 RAISE EXCEPTION 'UNSEALED V7 actual prefunded reserve and deficit credit/full source composition' USING ERRCODE='P8701';
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'fixed actual V7 native reserve role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_risk_v1_coverage_plan x WHERE x.effect_id=effect_arg AND x.leg='RESERVE' AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=effect_arg AND x.kind='RESERVE' AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id;
 SELECT * INTO STRICT h FROM bitdx_v2_authority.atomic_risk_v1_head x WHERE(x.incident_id,x.sequence,x.remaining_qty_raw)=(i.incident_id,e.expected_sequence,e.expected_remaining_raw) AND x.completion_digest IS NOT NULL FOR UPDATE;
 SELECT * INTO STRICT cap FROM bitdx_v2_authority.atomic_risk_v1_capture x WHERE(x.effect_id,x.tx_id)=(effect_arg,pg_current_xact_id());
 SELECT * INTO STRICT ir FROM bitdx_v2_authority.atomic_risk_v1_incident_reserve x WHERE x.incident_id=i.incident_id;
 SELECT * INTO STRICT b FROM bitdx_v2_authority.atomic_risk_v1_reserve_custody x WHERE x.reserve_ref=ir.reserve_ref AND x.active AND x.approved_until>clock_timestamp() FOR UPDATE;
 SELECT coalesce(sum(x.actual_trading_covered),0) INTO prior_draw FROM bitdx_v2_authority.atomic_risk_v1_native_effect x JOIN bitdx_v2_authority.atomic_risk_v1_original_receipt o USING(effect_id) WHERE o.incident_id=i.incident_id AND o.kind='RESERVE';
 IF (p.original_digest,p.independent_key_digest,sha256(p.signature)) IS DISTINCT FROM(verified_plan_hash,verified_plan_key,verified_plan_sig)
 OR p.incident_id<>i.incident_id OR (p.funding_ref,p.funding_digest,p.source_before_digest) IS DISTINCT FROM(b.funding_ref,b.funding_digest,bitdx_v2_authority.atomic_risk_v1_reserve_digest(b))
 OR cap.before_reserve_digest IS DISTINCT FROM bitdx_v2_authority.atomic_risk_v1_reserve_digest(b) OR p.approved_until>least(e.approved_until,b.approved_until)
 OR p.amount_raw<=0 OR p.amount_raw>least(e.approved_max_trading_coverage_raw,h.actual_trading_deficit_raw,ir.approved_max_raw-prior_draw,b.available_raw)
 OR NOT bitdx_v2_authority.atomic_risk_v1_scope_current(i,e,false,e.source_seq,e.book_seq)
 OR floor(extract(epoch FROM clock_timestamp())*1000)::bigint>=e.mark_expires_ms
 THEN RAISE EXCEPTION 'actual reserve source/cap/current original deficit proof required; unpaid fee excluded' USING ERRCODE='P8702';END IF;
 -- check_rank refuses reserve while any actual eligible lot remains
 -- when debtor remaining >0; no silent reranking or price inference.
 PERFORM bitdx_v2_authority.atomic_risk_v1_check_rank(i,e,h);
 UPDATE bitdx_v2_authority.atomic_risk_v1_reserve_custody x SET available_raw=available_raw-p.amount_raw,spent_raw=spent_raw+p.amount_raw,revision=revision+1
 WHERE (x.reserve_ref,x.revision,x.available_raw,x.spent_raw)=(b.reserve_ref,b.revision,b.available_raw,b.spent_raw) AND x.revision<9223372036854775807 AND x.active AND x.approved_until>clock_timestamp()
 AND bitdx_v2_authority.atomic_risk_v1_reserve_digest(x)=p.source_before_digest RETURNING * INTO a;
 IF NOT FOUND THEN RAISE EXCEPTION 'actual prefunded reserve debit CAS failed' USING ERRCODE='P8702';END IF;
 raw:=convert_to(jsonb_build_object('effectId',effect_arg,'incidentId',i.incident_id,'reserveRef',b.reserve_ref,'fundingRef',b.funding_ref,'fundingSha256',encode(b.funding_digest,'hex'),'originalApprovalSha256',encode(ir.original_approval_digest,'hex'),
 'beforeVersion',b.revision,'afterVersion',a.revision,'beforeSha256',encode(bitdx_v2_authority.atomic_risk_v1_reserve_digest(b),'hex'),'afterSha256',encode(bitdx_v2_authority.atomic_risk_v1_reserve_digest(a),'hex'),
 'availableBeforeRaw',b.available_raw::text,'availableAfterRaw',a.available_raw::text,'actualCoverageDebitRaw',p.amount_raw::text,'nativeTxID',pg_current_xact_id()::text)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_cash_fact(effect_id,leg,owner_id,custody_ref,funding_ref,funding_digest,before_version,after_version,before_digest,after_digest,before_total,after_total,before_held,after_held,actual_trading_debit,actual_trading_credit,actual_fee_paid,actual_fee_unpaid,actual_coverage_debit,actual_native_posting_bytes,actual_native_posting_digest,tx_id)
 VALUES(effect_arg,'RESERVE',b.owner_id,b.reserve_ref,b.funding_ref,b.funding_digest,b.revision,a.revision,bitdx_v2_authority.atomic_risk_v1_reserve_digest(b),bitdx_v2_authority.atomic_risk_v1_reserve_digest(a),b.available_raw,a.available_raw,0,0,0,0,0,0,p.amount_raw,raw,sha256(raw),pg_current_xact_id());
 -- Positive coverage is now actual independent debit plus actual credit
 -- within the same transaction. Existing V7 commit guard still requires
 -- final native source/original receipt; reserve wrapper not mounted.
 RETURN bitdx_v2_authority.atomic_risk_v1_credit_deficit_sink(effect_arg,verified_plan_hash,verified_plan_key,verified_plan_sig);
END $reserve$;
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_coverage_commit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.atomic_risk_v1_coverage_plan%ROWTYPE;r bitdx_v2_authority.atomic_risk_v1_original_receipt%ROWTYPE;n bitdx_v2_authority.atomic_risk_v1_native_effect%ROWTYPE;
 c bitdx_v2_authority.atomic_risk_v1_coverage_fact%ROWTYPE;f bitdx_v2_authority.atomic_risk_v1_cash_fact%ROWTYPE;a bitdx_v2_authority.atomic_risk_v1_deficit_sink%ROWTYPE;
 actual jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'actual same-XID V7 coverage commit required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_risk_v1_coverage_plan x WHERE(x.effect_id,x.original_digest)=(NEW.effect_id,NEW.plan_digest) AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT f FROM bitdx_v2_authority.atomic_risk_v1_cash_fact x WHERE(x.effect_id,x.leg,x.tx_id,x.actual_native_posting_digest)=(NEW.effect_id,p.leg,NEW.tx_id,NEW.source_posting_digest);
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_risk_v1_coverage_fact x WHERE(x.effect_id,x.leg,x.tx_id,x.original_posting_digest)=(NEW.effect_id,p.leg,NEW.tx_id,NEW.original_posting_digest);
 SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_risk_v1_original_receipt x WHERE(x.effect_id,x.tx_id)=(NEW.effect_id,NEW.tx_id);
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_native_effect x WHERE(x.effect_id,x.tx_id,x.actual_native_facts_digest)=(NEW.effect_id,NEW.tx_id,r.native_facts_digest);
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_risk_v1_deficit_sink x WHERE(x.incident_id,x.revision,x.credited_raw)=(NEW.incident_id,NEW.sink_after_revision,NEW.after_raw) AND x.approved_until>clock_timestamp();
 actual:=convert_from(r.original_bytes,'UTF8')::jsonb;
 IF bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(a)<>NEW.sink_after_digest OR p.sink_before_digest<>NEW.sink_before_digest OR p.sink_before_revision<>NEW.sink_before_revision
 OR (f.actual_coverage_debit,c.actual_amount,c.actual_credit_before,c.actual_credit_after,n.actual_trading_covered,NEW.after_raw-NEW.before_raw)
 IS DISTINCT FROM(p.amount_raw,p.amount_raw,NEW.before_raw,NEW.after_raw,p.amount_raw,p.amount_raw)
 OR actual->>'TradingCoveredRaw' IS DISTINCT FROM p.amount_raw::text OR(actual->>'DeficitBeforeRaw')::numeric-(actual->>'DeficitAfterRaw')::numeric<>p.amount_raw
 OR c.deficit_ledger_ref<>a.deficit_ledger_ref THEN RAISE EXCEPTION 'actual original native trading coverage/destination conserved mismatch' USING ERRCODE='P8702';END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER atomic_risk_v1_coverage_credit_commit AFTER INSERT ON bitdx_v2_authority.atomic_risk_v1_coverage_original DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_coverage_commit();

-- Fixed future independently verified admission entry. Namespace itself
-- requires separate actual atomic non-economic transition from current
-- V3/V4 old heads and common writer/readback integration; no fake source
-- admission can occur by inserting a hash-shaped row.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_namespace_admit_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 RAISE EXCEPTION 'UNSEALED actual V7 independent namespace transition and common source ownership' USING ERRCODE='P8701';
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_namespace_admit_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_source_namespace FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_namespace_admit_guard();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_checkpoint_admit_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE n bitdx_v2_authority.atomic_risk_v1_source_namespace%ROWTYPE;d jsonb;prior bitdx_v2_authority.atomic_risk_v1_lane_checkpoint%ROWTYPE;b bytea;s bytea;src record;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_checkpoint_admitter' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'fixed actual independently verified V7 source reader/admitter' USING ERRCODE='P8701';END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_risk_v1_lane_gate x WHERE(x.release_ref,x.release_epoch,x.lane)=(NEW.release_ref,NEW.release_epoch,NEW.lane) AND x.active AND x.approved_until>clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'actual shared V7 lane read fence unavailable' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(NEW.release_ref,NEW.release_epoch,NEW.lane) AND x.approved_until>clock_timestamp() FOR UPDATE;
 SELECT * INTO STRICT src FROM bitdx_v2_authority.atomic_risk_v1_scope_rows(NEW.lane,NEW.release_ref,NEW.release_epoch) x WHERE(x.symbol,x.writer_id,x.generation,x.lease_digest,x.source_seq,x.book_seq)=(NEW.symbol,NEW.writer_id,NEW.generation,NEW.lease_digest,NEW.source_seq,NEW.book_seq);
 b:=bitdx_v2_authority.atomic_risk_v1_book_image_v7(NEW.lane,NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.book_seq);
 s:=bitdx_v2_authority.atomic_risk_v1_source_image_v7(NEW.lane,NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.source_seq,NEW.book_seq,sha256(b),src.outbox_seq);
 d:=convert_from(NEW.manifest_bytes,'UTF8')::jsonb;
 IF (NEW.signer_ref,NEW.signer_key_digest,NEW.source_digest,NEW.book_digest) IS DISTINCT FROM(n.checkpoint_signer_ref,n.checkpoint_key_digest,sha256(s),sha256(b))
 OR NEW.issued_at>clock_timestamp() OR NEW.approved_until<=clock_timestamp() OR NEW.approved_until>least(n.approved_until,src.approved_until)
 OR jsonb_typeof(d) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(d))<>17
 OR (d->>'Version',d->>'NamespaceRef',d->>'Lane',d->>'ReleaseRef',d->>'ReleaseEpoch',d->>'Symbol',d->>'CheckpointRef',d->>'WriterID',d->>'Generation',d->>'LeaseSHA256',d->>'SourceSequence',d->>'SourceSHA256',d->>'BookSequence',d->>'BookSHA256',d->>'IssuedMS',d->>'ExpiresMS',d->>'PriorCheckpointRef')
 IS DISTINCT FROM('7',n.initial_transition_ref,NEW.lane,NEW.release_ref,NEW.release_epoch::text,NEW.symbol,NEW.checkpoint_ref,NEW.writer_id,NEW.generation::text,encode(NEW.lease_digest,'hex'),NEW.source_seq::text,encode(NEW.source_digest,'hex'),NEW.book_seq::text,encode(NEW.book_digest,'hex'),floor(extract(epoch FROM NEW.issued_at)*1000)::bigint::text,floor(extract(epoch FROM NEW.approved_until)*1000)::bigint::text,coalesce(NEW.prior_checkpoint_ref,''))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_lane_checkpoint x WHERE(x.release_ref,x.release_epoch,x.lane,x.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.lane,NEW.symbol)
 AND (x.source_seq>NEW.source_seq OR x.book_seq>NEW.book_seq OR (x.source_seq=NEW.source_seq) IS DISTINCT FROM(x.source_digest=NEW.source_digest) OR (x.book_seq=NEW.book_seq) IS DISTINCT FROM(x.book_digest=NEW.book_digest)))
 THEN RAISE EXCEPTION 'actual V7 checkpoint current proof/fork refused' USING ERRCODE='P8701';END IF;
 SELECT * INTO prior FROM bitdx_v2_authority.atomic_risk_v1_lane_checkpoint x WHERE(x.release_ref,x.release_epoch,x.lane,x.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.lane,NEW.symbol) ORDER BY x.source_seq DESC,x.issued_at DESC,x.checkpoint_ref COLLATE "C" DESC LIMIT 1;
 IF FOUND THEN
  IF NEW.prior_checkpoint_ref IS DISTINCT FROM prior.checkpoint_ref OR prior.issued_at>=NEW.issued_at OR (prior.source_seq=NEW.source_seq AND NEW.approved_until<=prior.approved_until)
  THEN RAISE EXCEPTION 'actual V7 latest immutable checkpoint reattestation required' USING ERRCODE='P8701';END IF;
 ELSE IF NEW.prior_checkpoint_ref IS NOT NULL THEN RAISE EXCEPTION 'actual first V7 checkpoint cannot invent predecessor' USING ERRCODE='P8701';END IF;END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_checkpoint_admit_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_lane_checkpoint FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_checkpoint_admit_guard();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_publication_admit_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE n bitdx_v2_authority.atomic_risk_v1_source_namespace%ROWTYPE;d jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_admitter' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'fixed independently authorized V7 publication admission required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(NEW.release_ref,NEW.release_epoch,NEW.lane) AND x.approved_until>clock_timestamp();
 d:=convert_from(NEW.approval_bytes,'UTF8')::jsonb;
 IF (NEW.independent_signer_ref,NEW.independent_key_digest) IS DISTINCT FROM(n.independent_admission_signer_ref,n.independent_admission_key_digest)
 OR NEW.approved_until<=clock_timestamp() OR NEW.approved_until>n.approved_until
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_scope_rows(NEW.lane,NEW.release_ref,NEW.release_epoch) x WHERE x.symbol=NEW.symbol)
 OR jsonb_typeof(d) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(d))<>12
 OR (d->>'Version',d->>'NamespaceRef',d->>'GrantRef',d->>'Lane',d->>'ReleaseRef',d->>'ReleaseEpoch',d->>'Symbol',d->>'Destination',d->>'Generation',d->>'PublisherRole',d->>'TokenSHA256',d->>'ExpiresMS')
 IS DISTINCT FROM('7',n.initial_transition_ref,NEW.grant_ref,NEW.lane,NEW.release_ref,NEW.release_epoch::text,NEW.symbol,NEW.destination,NEW.generation::text,NEW.publisher_role,encode(NEW.token_digest,'hex'),floor(extract(epoch FROM NEW.approved_until)*1000)::bigint::text)
 THEN RAISE EXCEPTION 'actual exact independently approved publication original refused' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_publication_admit_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_publication_grant FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_publication_admit_guard();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_publication_revoke_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE g bitdx_v2_authority.atomic_risk_v1_publication_grant%ROWTYPE;d jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_admitter' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'actual independently verified V7 publication revocation authority required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_risk_v1_publication_grant x WHERE x.grant_ref=NEW.grant_ref FOR UPDATE;
 d:=convert_from(NEW.original_bytes,'UTF8')::jsonb;
 IF (NEW.signer_ref,NEW.signer_key_digest) IS DISTINCT FROM(g.independent_signer_ref,g.independent_key_digest) OR NEW.recorded_at>clock_timestamp()
 OR jsonb_typeof(d) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(d))<>5
 OR(d->>'Version',d->>'GrantRef',d->>'GrantApprovalSHA256',d->>'Action',d->>'RecordedMS') IS DISTINCT FROM('7',g.grant_ref,encode(g.approval_digest,'hex'),'REVOKE',floor(extract(epoch FROM NEW.recorded_at)*1000)::bigint::text)
 THEN RAISE EXCEPTION 'exact actual V7 publication revocation source refused' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_publication_revoke_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_publication_revocation FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_publication_revoke_guard();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_composition_admit_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;n bitdx_v2_authority.atomic_risk_v1_source_namespace%ROWTYPE;
 p bitdx_v2_authority.atomic_risk_v1_paired_plan%ROWTYPE;g bitdx_v2_authority.atomic_risk_v1_publication_grant%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_admitter' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'fixed independently authorized V7 composition admission required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=NEW.effect_id AND x.kind='ADL' AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_risk_v1_paired_plan x WHERE(x.effect_id,x.original_plan_digest)=(NEW.effect_id,NEW.paired_plan_digest) AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_source_namespace x WHERE(x.release_ref,x.release_epoch,x.lane)=(i.release_ref,i.release_epoch,i.lane) AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_risk_v1_publication_grant x WHERE(x.grant_ref,x.approval_digest,x.release_ref,x.release_epoch,x.lane,x.symbol)=(NEW.publication_ref,NEW.publication_digest,i.release_ref,i.release_epoch,i.lane,i.symbol) AND x.approved_until>clock_timestamp() AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_publication_revocation z WHERE z.grant_ref=x.grant_ref);
 IF (NEW.independent_signer_ref,NEW.independent_key_digest) IS DISTINCT FROM(n.independent_admission_signer_ref,n.independent_admission_key_digest) OR NEW.approved_until<=clock_timestamp() OR NEW.approved_until>least(e.approved_until,p.approved_until,n.approved_until,g.approved_until)
 THEN RAISE EXCEPTION 'actual exact independently approved native composition admission refused' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_composition_admit_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_composition_plan FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_composition_admit_guard();
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_risk_v1_namespace_admit_guard(),bitdx_v2_authority.atomic_risk_v1_checkpoint_admit_guard(),bitdx_v2_authority.atomic_risk_v1_publication_admit_guard(),bitdx_v2_authority.atomic_risk_v1_publication_revoke_guard(),bitdx_v2_authority.atomic_risk_v1_composition_admit_guard() FROM PUBLIC;

-- No role, enrollment, grant, external access or runtime provisioned.
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_risk_v1_source_namespace,bitdx_v2_authority.atomic_risk_v1_lane_checkpoint,bitdx_v2_authority.atomic_risk_v1_publication_grant,bitdx_v2_authority.atomic_risk_v1_publication_revocation,
 bitdx_v2_authority.atomic_risk_v1_composition_plan,bitdx_v2_authority.atomic_risk_v1_lane_preimage,bitdx_v2_authority.atomic_risk_v1_lane_postimage,bitdx_v2_authority.atomic_risk_v1_original_outbox,
 bitdx_v2_authority.atomic_risk_v1_deficit_sink,bitdx_v2_authority.atomic_risk_v1_coverage_plan,bitdx_v2_authority.atomic_risk_v1_coverage_original FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_risk_v1_scope_rows(text,text,bigint),bitdx_v2_authority.atomic_risk_v1_physical_rows(text,text,bigint),
 bitdx_v2_authority.atomic_risk_v1_book_image_v7(text,text,bigint,text,bigint),bitdx_v2_authority.atomic_risk_v1_old_original_roster(text,text,bigint,text),
 bitdx_v2_authority.atomic_risk_v1_account_roster(text,text,bigint),bitdx_v2_authority.atomic_risk_v1_source_image_v7(text,text,bigint,text,bigint,bigint,bytea,bigint),
 bitdx_v2_authority.atomic_risk_v1_dispatch_current(text,text,bigint,text,bigint),bitdx_v2_authority.atomic_risk_v1_capture_composition_pre(text),bitdx_v2_authority.atomic_risk_v1_capture_composition_post(text),bitdx_v2_authority.atomic_risk_v1_all_head_witness(text),
 bitdx_v2_authority.execute_atomic_risk_v1_balanced_adl(text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea),bitdx_v2_authority.atomic_risk_v1_composition_commit(),
 bitdx_v2_authority.read_atomic_risk_v1_publication(text,bigint,text,text,bigint,text,bytea,bigint),
 bitdx_v2_authority.atomic_risk_v1_deficit_sink_digest(bitdx_v2_authority.atomic_risk_v1_deficit_sink),bitdx_v2_authority.atomic_risk_v1_deficit_sink_guard(),bitdx_v2_authority.atomic_risk_v1_deficit_identity_reciprocal(),bitdx_v2_authority.atomic_risk_v1_coverage_plan_guard(),
 bitdx_v2_authority.atomic_risk_v1_credit_deficit_sink(text,bytea,bytea,bytea),bitdx_v2_authority.atomic_risk_v1_apply_reserve_cash(text,bytea,bytea,bytea),bitdx_v2_authority.atomic_risk_v1_coverage_commit() FROM PUBLIC;
COMMIT;
