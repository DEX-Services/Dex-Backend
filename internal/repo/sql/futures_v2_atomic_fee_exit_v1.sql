-- Fee-bearing stock V5 dedicated exit and exact safety cancellation.
-- SOURCE ONLY; hard unconditional stop before any installation.
BEGIN;
DO $review_stop$ BEGIN RAISE EXCEPTION 'fee exit source requires exact native/peer and current authority review' USING ERRCODE='P8701';END $review_stop$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
DO $prior$
BEGIN
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.guard_atomic_fee_v1_scope_mode()') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='abf3787d1b49060667ac017d37fab77a20bcb998863003c366d3286917920164') THEN RAISE EXCEPTION 'exact fee exit predecessor guard_atomic_fee_v1_scope_mode not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_source_image(bitdx_v2_authority.atomic_v3_scope,bytea)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='89eeca63b7868e4788513c4a69db85e42dbbaa941b33bf72fb8fb053589b7725') THEN RAISE EXCEPTION 'exact fee exit predecessor atomic_fee_v1_source_image not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.guard_atomic_fee_v1_recipient()') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='d0fbe8c235bd432368dbabad985045113b4ee04485ee8229aadbc7b2d3659d0d') THEN RAISE EXCEPTION 'exact fee exit predecessor guard_atomic_fee_v1_recipient not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.check_atomic_fee_v1_recipient_balance()') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='3d32b9a2f2ead1d5f3ea89319baffb8f8ac9377d3a5af32affea233953550870') THEN RAISE EXCEPTION 'exact fee exit predecessor check_atomic_fee_v1_recipient_balance not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_check_custody(bitdx_v2_authority.atomic_v3_custody)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='748d660c1eac64cd296191a6092204dd4b89aa3a91af08ac6d6952191a089a21') THEN RAISE EXCEPTION 'exact fee exit predecessor atomic_fee_v1_check_custody not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_apply_opening_leg(text,text,text,bytea)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='818713aa64d5ff555515ed6da014243651147f18c83595c52b40a772a49a978c') THEN RAISE EXCEPTION 'exact fee exit predecessor atomic_fee_v1_apply_opening_leg not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.read_atomic_fee_v1_publication(text,bigint,text,bigint,bytea,bigint)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='a5d1d60dbc496bb5f077f6c9ee18b82f08fb2b2befa99a26079c3ca3eb53a122') THEN RAISE EXCEPTION 'exact fee exit predecessor read_atomic_fee_v1_publication not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.execute_atomic_fee_owner_mode_v1(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='6b5eaa42878038d8b5106c1dea46c96f0f5c780f11ff6f21447db4e2355b1fb8') THEN RAISE EXCEPTION 'exact fee exit predecessor execute_atomic_fee_owner_mode_v1 not installed' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.check_atomic_v3_clearing_commit()') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='57f2a71c4b39cd1ba8fc049d21c89d211b1f3f07d35e12a8fa16468532afb065') THEN RAISE EXCEPTION 'exact fee exit predecessor clearing commit not installed' USING ERRCODE='P8701';END IF;
END $prior$;
LOCK TABLE bitdx_v2_authority.atomic_v3_scope,bitdx_v2_authority.atomic_v3_custody,bitdx_v2_authority.atomic_v3_orders,bitdx_v2_authority.atomic_v3_lots,
 bitdx_v2_authority.atomic_fee_v1_plan,bitdx_v2_authority.atomic_fee_v1_outcomes,bitdx_v2_authority.atomic_fee_v1_witness,
 bitdx_v2_authority.atomic_fee_v1_order_receipts,bitdx_v2_authority.atomic_fee_v1_leg_receipts,bitdx_v2_authority.atomic_fee_v1_postings,
 bitdx_v2_authority.atomic_fee_v1_outbox,bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1,
 bitdx_v2_authority.historical_release_receipts_v1,bitdx_v2_authority.historical_release_outbox_v1,bitdx_v2_authority.historical_release_witness_v1 IN ACCESS EXCLUSIVE MODE;
DO $fresh$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_custody)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_plan) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_outcomes) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_witness)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_receipts) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_postings) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_outbox)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1) OR EXISTS(SELECT FROM bitdx_v2_authority.historical_release_receipts_v1 WHERE lane='STOCK_FEE_V1')
 THEN RAISE EXCEPTION 'fresh exclusive fee exit source required' USING ERRCODE='P8701';END IF;
END $fresh$;
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_intake(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_v3_exit_intake,
 effect_id text NOT NULL UNIQUE,kind text NOT NULL CHECK(kind IN('CANCEL','WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE')),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),
 lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),inner_digest bytea NOT NULL CHECK(octet_length(inner_digest)=32),
 plan_bytes bytea NOT NULL CHECK(octet_length(plan_bytes) BETWEEN 1 AND 65536),plan_digest bytea NOT NULL UNIQUE CHECK(plan_digest=sha256(plan_bytes)),
 proof_bytes bytea NOT NULL CHECK(octet_length(proof_bytes) BETWEEN 1 AND 8192),proof_digest bytea NOT NULL CHECK(proof_digest=sha256(proof_bytes)),
 first_terms_signature_hash bytea,second_terms_signature_hash bytea,
 current_proof_bytes bytea,current_proof_digest bytea,current_signer_ref text,current_key_digest bytea,current_signature bytea,
 approved_until timestamptz NOT NULL, independent_admission_ref text NOT NULL CHECK(independent_admission_ref<>''),
 CHECK((kind='CANCEL' AND first_terms_signature_hash IS NULL AND second_terms_signature_hash IS NULL AND current_proof_bytes IS NULL AND current_proof_digest IS NULL AND current_signer_ref IS NULL AND current_key_digest IS NULL AND current_signature IS NULL)
 OR (kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE') AND octet_length(first_terms_signature_hash) IS NOT DISTINCT FROM 32 AND octet_length(second_terms_signature_hash) IS NOT DISTINCT FROM 32
 AND current_proof_bytes IS NOT NULL AND octet_length(current_proof_bytes) BETWEEN 1 AND 262144 AND current_proof_digest IS NOT DISTINCT FROM sha256(current_proof_bytes)
 AND current_signer_ref IS NOT NULL AND current_signer_ref<>'' AND octet_length(current_key_digest) IS NOT DISTINCT FROM 32 AND octet_length(current_signature) IS NOT DISTINCT FROM 64)),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_fee_v1_scope
);
CREATE TRIGGER atomic_fee_v1_exit_intake_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_intake FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_inflight(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_intake,tx_id xid8 NOT NULL UNIQUE
);
CREATE TRIGGER atomic_fee_v1_exit_inflight_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_inflight FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness(
 action_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_intake,recipient_id text NOT NULL,direction text NOT NULL CHECK(direction IN('HEAD','TAIL')),
 fact_bytes bytea NOT NULL CHECK(octet_length(fact_bytes) BETWEEN 1 AND 8192),fact_digest bytea NOT NULL CHECK(fact_digest=sha256(fact_bytes)),tx_id xid8 NOT NULL,
 PRIMARY KEY(action_ref,recipient_id,direction)
);
CREATE TRIGGER atomic_fee_v1_exit_recipient_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_receipts(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_intake,effect_id text NOT NULL UNIQUE,
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),receipt_bytes bytea NOT NULL CHECK(octet_length(receipt_bytes) BETWEEN 1 AND 131072),
 receipt_digest bytea NOT NULL CHECK(receipt_digest=sha256(receipt_bytes)),tx_id xid8 NOT NULL,
 kind text NOT NULL CHECK(kind IN('CANCEL','WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE')),qty_raw bigint NOT NULL CHECK(qty_raw>0),
 cancel_order_id text,cancel_version_before bigint,cancel_version_after bigint,cancel_held_released bigint,
 long_lot_id text,short_lot_id text,long_close_order_ref text UNIQUE,short_close_order_ref text UNIQUE,trade_id text UNIQUE,
 long_pnl_raw bigint,short_pnl_raw bigint,long_held_released bigint,short_held_released bigint,
 pool_principal_before bigint,pool_principal_after bigint,pool_surplus_before bigint,pool_surplus_after bigint,pool_version_after bigint,
 fee_total_raw bigint NOT NULL CHECK(fee_total_raw>=0),referral_raw bigint NOT NULL CHECK(referral_raw>=0),treasury_raw bigint NOT NULL CHECK(treasury_raw>=0),
 CHECK(referral_raw::numeric+treasury_raw=fee_total_raw AND (kind<>'CANCEL' OR fee_total_raw=0)),
 CHECK((kind='CANCEL' AND cancel_order_id IS NOT NULL AND cancel_version_before IS NOT NULL AND cancel_version_before>0 AND cancel_version_after IS NOT NULL AND cancel_version_after=cancel_version_before+1 AND cancel_held_released IS NOT NULL AND cancel_held_released>0
 AND long_lot_id IS NULL AND short_lot_id IS NULL AND long_close_order_ref IS NULL AND short_close_order_ref IS NULL AND trade_id IS NULL
 AND long_pnl_raw IS NULL AND short_pnl_raw IS NULL AND long_held_released IS NULL AND short_held_released IS NULL AND pool_principal_before IS NULL AND pool_principal_after IS NULL AND pool_surplus_before IS NULL AND pool_surplus_after IS NULL AND pool_version_after IS NULL)
 OR (kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE') AND cancel_order_id IS NULL AND cancel_version_before IS NULL AND cancel_version_after IS NULL AND cancel_held_released IS NULL
 AND long_lot_id IS NOT NULL AND short_lot_id IS NOT NULL AND long_lot_id<>short_lot_id AND long_close_order_ref IS NOT NULL AND short_close_order_ref IS NOT NULL
 AND long_close_order_ref<>short_close_order_ref AND trade_id IS NOT NULL AND long_pnl_raw IS NOT NULL AND short_pnl_raw IS NOT NULL
 AND long_held_released IS NOT NULL AND short_held_released IS NOT NULL AND long_held_released>0 AND short_held_released>0 AND pool_principal_before IS NOT NULL AND pool_principal_after IS NOT NULL AND pool_surplus_before IS NOT NULL AND pool_surplus_after IS NOT NULL AND pool_version_after IS NOT NULL AND pool_principal_before>=0 AND pool_principal_after>=0 AND pool_surplus_before>=0 AND pool_surplus_after>=0 AND pool_version_after>1
 AND long_pnl_raw::numeric+short_pnl_raw+pool_principal_after::numeric-pool_principal_before+pool_surplus_after::numeric-pool_surplus_before=0))
);
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_consumed_lots(
 lot_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_v3_lots,action_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_receipts DEFERRABLE INITIALLY DEFERRED,
 lot_version bigint NOT NULL CHECK(lot_version>0),tx_id xid8 NOT NULL
);
-- Original opening lot is immutable. A nonfinal slice records exact
-- current-before/current-after atoms; final consumes the exact residual
-- through the established whole-close path.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_lot_slices(
 lot_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_v3_lots,
 action_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_receipts DEFERRABLE INITIALLY DEFERRED,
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
CREATE TRIGGER atomic_fee_v1_lot_slices_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_lot_slices FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE VIEW bitdx_v2_authority.atomic_fee_v1_live_lots AS
 SELECT l.lot_id,l.origin_order_id,l.effect_id,l.release_ref,l.release_epoch,l.symbol,l.owner_id,l.side,
 coalesce(z.qty_after,l.qty_raw) qty_raw,l.entry_price_raw,coalesce(z.basis_after::numeric,l.entry_notional_raw) entry_notional_raw,
 coalesce(z.risk_after,l.risk_raw) risk_raw,coalesce(z.fee_after,l.fee_raw) fee_raw,coalesce(z.version_after,l.version) version
 FROM bitdx_v2_authority.atomic_v3_lots l
 LEFT JOIN LATERAL (SELECT x.* FROM bitdx_v2_authority.atomic_fee_v1_lot_slices x WHERE x.lot_id=l.lot_id ORDER BY version_after DESC LIMIT 1) z ON true
 WHERE l.fee_v1_effect_id IS NOT NULL AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_consumed_lots x WHERE x.lot_id=l.lot_id);
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_outbox(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_receipts,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 dispatch_no bigint NOT NULL CHECK(dispatch_no>0),destination text NOT NULL,grant_epoch bigint NOT NULL,
 plan_digest bytea NOT NULL,outcome_digest bytea NOT NULL,event_bytes bytea NOT NULL CHECK(octet_length(event_bytes) BETWEEN 1 AND 16384),
 event_digest bytea NOT NULL CHECK(event_digest=sha256(event_bytes)),tx_id xid8 NOT NULL,UNIQUE(release_ref,release_epoch,symbol,dispatch_no)
);
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_witness(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_receipts,plan_digest bytea NOT NULL,outcome_digest bytea NOT NULL,tx_id xid8 NOT NULL,
 pre_source_seq bigint NOT NULL,pre_book_seq bigint NOT NULL,pre_source_digest bytea NOT NULL,pre_book_digest bytea NOT NULL,
 post_source_seq bigint NOT NULL,post_book_seq bigint NOT NULL,post_source_bytes bytea NOT NULL,post_book_bytes bytea NOT NULL,
 post_source_digest bytea NOT NULL CHECK(post_source_digest=sha256(post_source_bytes)),post_book_digest bytea NOT NULL CHECK(post_book_digest=sha256(post_book_bytes)),
 conservation_bytes bytea NOT NULL CHECK(octet_length(conservation_bytes) BETWEEN 1 AND 262144),conservation_digest bytea NOT NULL CHECK(conservation_digest=sha256(conservation_bytes)),
 CHECK(post_source_seq=pre_source_seq+1 AND post_book_seq BETWEEN pre_book_seq AND pre_book_seq+1)
);

CREATE TRIGGER atomic_fee_v1_exit_receipts_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_fee_v1_consumed_lots_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_consumed_lots FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_fee_v1_exit_outbox_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_outbox FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_fee_v1_exit_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_witness FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_instruction_refs(instruction_ref text PRIMARY KEY,action_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_receipts DEFERRABLE INITIALLY DEFERRED);
CREATE TRIGGER atomic_fee_v1_exit_instruction_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_instruction_refs FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.claim_atomic_fee_v1_exit_effect() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $claim$
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_exit_executor' OR NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'fixed fee exit effect identity required' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.atomic_v3_effect_identity VALUES(NEW.effect_id,'EXIT',NEW.tx_id);RETURN NEW;
END $claim$;
CREATE TRIGGER atomic_fee_v1_exit_effect_global BEFORE INSERT ON bitdx_v2_authority.atomic_fee_v1_exit_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.claim_atomic_fee_v1_exit_effect();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts(
 action_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_receipts DEFERRABLE INITIALLY DEFERRED,
 owner_id text NOT NULL,order_id text NOT NULL,lot_id text NOT NULL,role text NOT NULL CHECK(role IN('CANCEL','MAKER','TAKER')),
 terms_digest bytea NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_terms,
 custody_ref text NOT NULL,custody_version_before bigint NOT NULL,custody_version_after bigint NOT NULL CHECK(custody_version_after=custody_version_before+1),
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,held_before numeric(38,0) NOT NULL,held_after numeric(38,0) NOT NULL,
 pnl_raw bigint NOT NULL,risk_released bigint NOT NULL CHECK(risk_released>0),position_fee_released bigint NOT NULL CHECK(position_fee_released>=0),
 opening_fee_released bigint NOT NULL CHECK(opening_fee_released>=0),
 fee_raw bigint NOT NULL CHECK(fee_raw>=0),referral_raw bigint NOT NULL CHECK(referral_raw>=0),treasury_raw bigint NOT NULL CHECK(treasury_raw>=0),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),
 fact_bytes bytea NOT NULL CHECK(octet_length(fact_bytes) BETWEEN 1 AND 16384),fact_digest bytea NOT NULL CHECK(fact_digest=sha256(fact_bytes)),tx_id xid8 NOT NULL,
 PRIMARY KEY(action_ref,role),
 CHECK(total_before>=held_before AND total_after>=held_after AND held_after>=0 AND held_before-held_after=risk_released::numeric+position_fee_released+opening_fee_released
 AND total_after=total_before+pnl_raw::numeric-fee_raw AND -pnl_raw::numeric<=risk_released AND referral_raw::numeric+treasury_raw=fee_raw
 AND ((role='CANCEL' AND lot_id='' AND pnl_raw=0 AND fee_raw=0) OR (role IN('MAKER','TAKER') AND lot_id<>'' AND opening_fee_released=0)))
);
CREATE TRIGGER atomic_fee_v1_exit_leg_receipt_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_exit_fee_postings(
 action_ref text NOT NULL,role text NOT NULL,kind text NOT NULL CHECK(kind IN('REFERRAL','TREASURY')),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,recipient_id text NOT NULL,custody_ref text NOT NULL,
 approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),credited_before numeric(38,0) NOT NULL,credited_after numeric(38,0) NOT NULL,
 amount_raw bigint NOT NULL CHECK(amount_raw>=0),revision_before bigint NOT NULL,revision_after bigint NOT NULL,
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),
 fact_bytes bytea NOT NULL CHECK(octet_length(fact_bytes) BETWEEN 1 AND 16384),fact_digest bytea NOT NULL CHECK(fact_digest=sha256(fact_bytes)),tx_id xid8 NOT NULL,
 PRIMARY KEY(action_ref,role,kind),FOREIGN KEY(action_ref,role) REFERENCES bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts DEFERRABLE INITIALLY DEFERRED,
 FOREIGN KEY(release_ref,release_epoch,symbol,recipient_id) REFERENCES bitdx_v2_authority.atomic_fee_v1_recipients,
 CHECK(credited_before>=0 AND credited_after-credited_before=amount_raw AND revision_after=revision_before+CASE WHEN amount_raw>0 THEN 1 ELSE 0 END)
);
CREATE TRIGGER atomic_fee_v1_exit_fee_posting_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_exit_fee_postings FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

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
 ELSIF belongs AND session_user<>'bitdx_futures_v3_fee_atomic_executor' THEN
  IF TG_TABLE_NAME='atomic_v3_scope' AND TG_OP='UPDATE' THEN
   IF (NEW.source_seq,NEW.book_seq,NEW.outbox_seq) IS DISTINCT FROM (OLD.source_seq,OLD.book_seq,OLD.outbox_seq) THEN RAISE EXCEPTION 'fee scope cannot fall back to zero-mode source mutation' USING ERRCODE='P8701';END IF;
  ELSIF NOT (TG_TABLE_NAME IN('atomic_v3_scope','atomic_v3_custody') AND TG_OP='INSERT') THEN
   RAISE EXCEPTION 'fee scope excludes old economic mutation' USING ERRCODE='P8701';
  END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $guard$;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_recipient() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.credited_raw<>0 OR NEW.revision<>1
  OR EXISTS(SELECT FROM bitdx_v2_authority.dedicated_funding_claim_v1 f WHERE f.custody_ref=NEW.custody_ref)
  THEN RAISE EXCEPTION 'nonspendable recipient must begin empty and separate' USING ERRCODE='P8701'; END IF;
  RETURN NEW;
 END IF;
 IF TG_OP='DELETE' OR (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.recipient_id,NEW.custody_ref,NEW.asset,NEW.approval_ref,NEW.approval_digest)
 IS DISTINCT FROM (OLD.release_ref,OLD.release_epoch,OLD.symbol,OLD.recipient_id,OLD.custody_ref,OLD.asset,OLD.approval_ref,OLD.approval_digest)
 OR NEW.credited_raw<OLD.credited_raw OR NEW.revision<OLD.revision
 OR (NEW.credited_raw<>OLD.credited_raw AND (session_user NOT IN('bitdx_futures_v3_fee_atomic_executor','bitdx_futures_v3_fee_exit_executor') OR NEW.revision<>OLD.revision+1
 OR (session_user='bitdx_futures_v3_fee_exit_executor' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_inflight z JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake q USING(action_ref) WHERE z.tx_id=pg_current_xact_id() AND (q.release_ref,q.release_epoch,q.symbol)=(OLD.release_ref,OLD.release_epoch,OLD.symbol)))))
 OR (NEW.credited_raw=OLD.credited_raw AND NEW.revision<>OLD.revision)
 THEN RAISE EXCEPTION 'recipient credit is immutable and nonspendable' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_recipient_balance() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $balance$
DECLARE total numeric;posted numeric;
BEGIN
 SELECT credited_raw INTO STRICT total FROM bitdx_v2_authority.atomic_fee_v1_recipients WHERE
 (release_ref,release_epoch,symbol,recipient_id)=(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.recipient_id);
 SELECT coalesce(sum(amount_raw),0) INTO posted FROM(
 SELECT z.amount_raw FROM bitdx_v2_authority.atomic_fee_v1_postings z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id)=(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.recipient_id)
 UNION ALL SELECT z.amount_raw FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id)=(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.recipient_id)) x;
 IF total<>posted THEN RAISE EXCEPTION 'fee recipient balance lacks actual immutable postings' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $balance$;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_check_custody(c bitdx_v2_authority.atomic_v3_custody)
 RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $check$
DECLARE held numeric;
BEGIN
 SELECT coalesce(sum(o.risk_raw::numeric+o.fee_raw+o.opening_fee_raw),0)+
 (SELECT coalesce(sum(l.risk_raw::numeric+l.fee_raw),0) FROM bitdx_v2_authority.atomic_fee_v1_live_lots l
 WHERE (l.release_ref,l.release_epoch,l.owner_id)=(c.release_ref,c.release_epoch,c.owner_id))
 INTO held FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(c.release_ref,c.release_epoch,c.owner_id,'OPEN');
 IF c.held_raw<>held OR c.total_raw<c.held_raw OR c.held_raw<0 THEN
  RAISE EXCEPTION 'fee-aware actual dedicated held components not reconciled' USING ERRCODE='P8701';
 END IF;
END $check$;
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
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_live_lots x WHERE (x.release_ref,x.release_epoch,x.symbol,x.owner_id)=(o.release_ref,o.release_epoch,o.symbol,o.owner_id) AND x.side<>o.side)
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
CREATE OR REPLACE FUNCTION bitdx_v2_authority.execute_atomic_fee_owner_mode_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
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
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_approval_v1 z WHERE z.outer_digest=outer_hash)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 z WHERE z.outer_digest=outer_hash AND z.tx_id=pg_current_xact_id())
 THEN RAISE EXCEPTION 'current-recipient admitted plan requires explicit independent current proof executor' USING ERRCODE='P8701';END IF;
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
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_exit_leg(rel text,ep bigint,book text,raw jsonb,expected_side text,whole boolean)
RETURNS bitdx_v2_authority.atomic_v3_exit_leg LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
DECLARE o bitdx_v2_authority.atomic_v3_orders%ROWTYPE; l bitdx_v2_authority.atomic_v3_lots%ROWTYPE; live_l bitdx_v2_authority.atomic_fee_v1_live_lots%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; p bitdx_v2_authority.atomic_v3_policy%ROWTYPE;
 result bitdx_v2_authority.atomic_v3_exit_leg;
BEGIN
 IF jsonb_typeof(raw) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'exact dedicated exit leg required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO o FROM bitdx_v2_authority.atomic_v3_orders x WHERE (x.order_id,x.release_ref,x.release_epoch,x.symbol,x.owner_id)=(raw->>'orderId',rel,ep,book,raw->>'ownerId') FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact native opening lineage unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO c FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(rel,ep,o.owner_id) FOR UPDATE;
 IF NOT FOUND OR c.revision=9223372036854775807 OR (c.custody_ref,c.revision::text,encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'))
 IS DISTINCT FROM (raw->>'custodyRef',raw->>'custodyVersion',raw->>'custodySha256')
 THEN RAISE EXCEPTION 'exact current dedicated custody required' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);
 SELECT * INTO p FROM bitdx_v2_authority.atomic_v3_policy x WHERE (x.release_ref,x.release_epoch,x.symbol,x.policy_ref)=(rel,ep,book,o.policy_ref)
 AND x.policy_digest=o.policy_digest AND x.active AND x.approved_until>clock_timestamp() AND x.maker_rate=0 AND x.taker_rate=0 FOR SHARE;
 IF NOT FOUND OR (p.policy_ref,encode(p.policy_digest,'hex')) IS DISTINCT FROM (raw->>'policyRef',raw->>'policySha256')
 THEN RAISE EXCEPTION 'current exact independent zero-fee exit policy required' USING ERRCODE='P8701'; END IF;
 IF whole THEN
  SELECT * INTO l FROM bitdx_v2_authority.atomic_v3_lots x WHERE (x.lot_id,x.origin_order_id,x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.side)
  =(raw->>'lotId',o.order_id,rel,ep,book,o.owner_id,expected_side)
  AND x.fee_v1_effect_id IS NOT NULL AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_consumed_lots z WHERE z.lot_id=x.lot_id) FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'exact unconsumed opening lot required' USING ERRCODE='P8701'; END IF;
  SELECT * INTO live_l FROM bitdx_v2_authority.atomic_fee_v1_live_lots x WHERE x.lot_id=raw->>'lotId';
  IF NOT FOUND OR (live_l.version::text,live_l.qty_raw::text,live_l.risk_raw::text,live_l.fee_raw::text,live_l.entry_notional_raw::text,live_l.side)
  IS DISTINCT FROM (raw->>'version',raw->>'qtyRaw',raw->>'riskRaw',raw->>'feeRaw',raw->>'entryNotionalRaw',raw->>'side')
  THEN RAISE EXCEPTION 'exact unconsumed full lot required' USING ERRCODE='P8701'; END IF;
  result:=ROW(o.owner_id,o.order_id,live_l.lot_id,live_l.side,live_l.version,live_l.qty_raw,live_l.risk_raw,live_l.fee_raw,live_l.entry_notional_raw::bigint,p.policy_ref,p.policy_digest,c.custody_ref,bitdx_v2_authority.atomic_v3_custody_digest(c),c.revision,c.total_raw,c.held_raw);
 ELSE
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_order_terms z WHERE z.order_id=o.order_id) OR o.state<>'OPEN' OR o.time_in_force<>'GTC' OR o.version=9223372036854775807
  OR (o.side,o.version::text,o.remaining_raw::text,o.risk_raw::text,o.fee_raw::text)
  IS DISTINCT FROM (raw->>'side',raw->>'version',raw->>'qtyRaw',raw->>'riskRaw',raw->>'feeRaw')
  OR raw->>'lotId' IS DISTINCT FROM '' OR raw->>'entryNotionalRaw' IS DISTINCT FROM '0'
  THEN RAISE EXCEPTION 'exact current resting remainder required' USING ERRCODE='P8701'; END IF;
  result:=ROW(o.owner_id,o.order_id,'',o.side,o.version,o.remaining_raw,o.risk_raw,o.fee_raw,0,p.policy_ref,p.policy_digest,c.custody_ref,bitdx_v2_authority.atomic_v3_custody_digest(c),c.revision,c.total_raw,c.held_raw);
 END IF;
 RETURN result;
END $leg$;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_check_clearing(c bitdx_v2_authority.atomic_v3_clearing)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $clearing$
DECLARE principal numeric; surplus numeric; movement_count bigint;
BEGIN
 SELECT c.funded_raw+coalesce(sum(e.pool_principal_after::numeric-e.pool_principal_before),0),coalesce(sum(e.pool_surplus_after::numeric-e.pool_surplus_before),0),count(*)
 INTO principal,surplus,movement_count FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts e JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake q USING(action_ref)
 WHERE (q.release_ref,q.release_epoch,q.symbol)=(c.release_ref,c.release_epoch,c.symbol) AND q.kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE');
 IF (principal,surplus,movement_count+1) IS DISTINCT FROM (c.principal_raw::numeric,c.surplus_raw::numeric,c.version)
 THEN RAISE EXCEPTION 'dedicated clearing source not reconciled to original movements' USING ERRCODE='P8701'; END IF;
END $clearing$;
CREATE CONSTRAINT TRIGGER atomic_fee_v1_exit_posting_balance AFTER INSERT ON bitdx_v2_authority.atomic_fee_v1_exit_fee_postings
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_recipient_balance();

CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_source_image(s bitdx_v2_authority.atomic_v3_scope,book_digest bytea)
 RETURNS bytea LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $image$
DECLARE raw bytea; custody jsonb; positions jsonb; recipients jsonb; effects jsonb; postings jsonb; outcomes jsonb; outbox jsonb;
BEGIN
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

-- Exact independently admitted current close fee recipient roster; ordinary
-- cancellation has no trade/recipient proof or posting.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.check_atomic_v3_clearing_commit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $clearing$
BEGIN
 IF (NEW.version,NEW.principal_raw,NEW.surplus_raw) IS DISTINCT FROM (OLD.version,OLD.principal_raw,OLD.surplus_raw) THEN
  IF session_user='bitdx_futures_v3_fee_exit_executor' THEN
   IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts e
    JOIN bitdx_v2_authority.atomic_fee_v1_exit_intake p USING(action_ref)
    JOIN bitdx_v2_authority.atomic_fee_v1_exit_inflight f USING(action_ref)
    WHERE (p.release_ref,p.release_epoch,p.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.symbol)
    AND p.kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE') AND e.kind=p.kind
    AND (e.plan_digest,e.effect_id,e.tx_id)=(p.plan_digest,p.effect_id,f.tx_id) AND f.tx_id=pg_current_xact_id()
    AND (e.pool_version_after,e.pool_principal_before,e.pool_principal_after,e.pool_surplus_before,e.pool_surplus_after)
    =(NEW.version,OLD.principal_raw,NEW.principal_raw,OLD.surplus_raw,NEW.surplus_raw))
   THEN RAISE EXCEPTION 'fee clearing movement lacks exact same-Tx native fee exit receipt' USING ERRCODE='P8701';END IF;
  ELSIF session_user<>'bitdx_futures_v2_atomic_exit_executor' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts e JOIN bitdx_v2_authority.atomic_v3_exit_intake p USING(action_ref)
  WHERE (p.release_ref,p.release_epoch,p.symbol)=(NEW.release_ref,NEW.release_epoch,NEW.symbol) AND p.kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE') AND e.tx_id=pg_current_xact_id()
  AND (e.pool_version_after,e.pool_principal_before,e.pool_principal_after,e.pool_surplus_before,e.pool_surplus_after)
  =(NEW.version,OLD.principal_raw,NEW.principal_raw,OLD.surplus_raw,NEW.surplus_raw))
  THEN RAISE EXCEPTION 'dedicated clearing movement lacks exact same-Tx exit receipt' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN NULL;
END $clearing$;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_exit_capture_heads(a bitdx_v2_authority.atomic_fee_v1_exit_intake,t1 bitdx_v2_authority.atomic_fee_v1_terms,t2 bitdx_v2_authority.atomic_fee_v1_terms)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $heads$
DECLARE d jsonb:=convert_from(a.current_proof_bytes,'UTF8')::jsonb;q jsonb;r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;head jsonb;raw bytea;roster jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_exit_executor' OR a.kind='CANCEL' OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_inflight WHERE action_ref=a.action_ref AND tx_id=pg_current_xact_id())
 THEN RAISE EXCEPTION 'fixed native fee exit recipient prehead required' USING ERRCODE='P8701';END IF;
 WITH terms AS(SELECT encode(t1.terms_digest,'hex') h,convert_from(t1.terms_bytes,'UTF8')::jsonb v UNION ALL SELECT encode(t2.terms_digest,'hex'),convert_from(t2.terms_bytes,'UTF8')::jsonb),
 needed AS(SELECT h,v->'treasury' r FROM terms UNION ALL SELECT h,v->'referral' FROM terms WHERE v->'referral'<>'null'::jsonb),
 identities AS(SELECT h,r-ARRAY['custodyVersion','custodySha256'] r FROM needed),
 groups AS(SELECT r||jsonb_build_object('termsSha256s',jsonb_agg(DISTINCT h ORDER BY h)) v FROM identities GROUP BY r)
 SELECT coalesce(jsonb_agg(v ORDER BY v->>'recipientId'),'[]'::jsonb) INTO roster FROM groups;
 IF jsonb_array_length(roster)<>jsonb_array_length(d->'recipients')
 OR EXISTS(SELECT FROM jsonb_array_elements(roster) x WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(d->'recipients') z WHERE z-ARRAY['custodyVersion','custodySha256','creditedRaw']=x))
 THEN RAISE EXCEPTION 'exact immutable close recipient roster changed' USING ERRCODE='P8701';END IF;
 IF EXISTS(WITH terms AS(SELECT convert_from(t1.terms_bytes,'UTF8')::jsonb v UNION ALL SELECT convert_from(t2.terms_bytes,'UTF8')::jsonb),
 needed AS(SELECT v->'treasury' r FROM terms UNION ALL SELECT v->'referral' FROM terms WHERE v->'referral'<>'null'::jsonb)
 SELECT FROM needed z GROUP BY z.r->>'recipientId',z.r->>'custodyVersion' HAVING count(DISTINCT z.r->>'custodySha256')<>1)
 OR EXISTS(WITH terms AS(SELECT convert_from(t1.terms_bytes,'UTF8')::jsonb v UNION ALL SELECT convert_from(t2.terms_bytes,'UTF8')::jsonb),
 needed AS(SELECT v->'treasury' r FROM terms UNION ALL SELECT v->'referral' FROM terms WHERE v->'referral'<>'null'::jsonb)
 SELECT FROM needed z WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(d->'recipients') q WHERE q->>'recipientId'=z.r->>'recipientId'
 AND ((q->>'custodyVersion')::bigint>(z.r->>'custodyVersion')::bigint OR ((q->>'custodyVersion')::bigint=(z.r->>'custodyVersion')::bigint AND q->>'custodySha256'=z.r->>'custodySha256'))))
 THEN RAISE EXCEPTION 'close recipient current head cannot precede/contradict original terms' USING ERRCODE='P8701';END IF;
 FOR q IN SELECT x FROM jsonb_array_elements(d->'recipients') x ORDER BY x->>'recipientId' LOOP
  SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_fee_v1_recipients z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id)=(a.release_ref,a.release_epoch,a.symbol,q->>'recipientId')
  AND z.active AND z.approved_until>clock_timestamp() FOR UPDATE;
  head:=bitdx_v2_authority.atomic_fee_v1_recipient_fact(r);
  IF (head->'recipient',head->>'creditedRaw') IS DISTINCT FROM (q-ARRAY['creditedRaw','termsSha256s'],q->>'creditedRaw') THEN RAISE EXCEPTION 'actual locked close fee recipient head changed' USING ERRCODE='P8701';END IF;
  raw:=convert_to(head::text,'UTF8');
  INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness VALUES(a.action_ref,r.recipient_id,'HEAD',raw,sha256(raw),pg_current_xact_id());
 END LOOP;
END $heads$;

CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_exit_posting(action_arg text,fullleg bitdx_v2_authority.atomic_v3_exit_leg,allocated bitdx_v2_authority.atomic_v3_exit_leg,
 role_arg text,pnl bigint,term_hash bytea,opening_release bigint)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $post$
DECLARE a bitdx_v2_authority.atomic_fee_v1_exit_intake%ROWTYPE;ct bitdx_v2_authority.atomic_v3_custody%ROWTYPE;after_c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;
 t bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;doc jsonb;outer_doc jsonb;inner_doc jsonb;allocation record;
 ff bigint:=0;ref bigint:=0;treasury bigint:=0;n bigint:=0;rate bigint:=0;release_sum numeric;original bytea;fact bytea;residual jsonb;after_order jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_exit_executor' OR role_arg NOT IN('CANCEL','MAKER','TAKER') OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_inflight z WHERE z.action_ref=action_arg AND z.tx_id=pg_current_xact_id())
 THEN RAISE EXCEPTION 'fixed native fee exit posting required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_fee_v1_exit_intake WHERE action_ref=action_arg AND approved_until>clock_timestamp();
 SELECT convert_from(z.plan_bytes,'UTF8')::jsonb INTO STRICT inner_doc FROM bitdx_v2_authority.atomic_v3_exit_intake z WHERE z.action_ref=a.action_ref AND z.plan_digest=a.inner_digest;
 outer_doc:=convert_from(a.plan_bytes,'UTF8')::jsonb;
 SELECT * INTO STRICT t FROM bitdx_v2_authority.atomic_fee_v1_terms z WHERE z.terms_digest=term_hash AND (z.release_ref,z.release_epoch,z.symbol,z.owner_id,z.policy_ref,z.policy_digest)
 =(a.release_ref,a.release_epoch,a.symbol,fullleg.owner_id,fullleg.policy_ref,fullleg.policy_digest) AND z.approved_until>clock_timestamp() FOR SHARE;
 doc:=convert_from(t.terms_bytes,'UTF8')::jsonb;
 IF a.kind='CANCEL' THEN
  IF role_arg<>'CANCEL' OR pnl<>0 OR fullleg.lot_id<>'' OR opening_release<0 OR encode(term_hash,'hex') IS DISTINCT FROM outer_doc->>'cancelOriginalTermsSha256'
  OR opening_release::text IS DISTINCT FROM outer_doc->>'cancelOpeningFeeRaw'
  THEN RAISE EXCEPTION 'fee cancellation can release only original exact escrow' USING ERRCODE='P8701';END IF;
 ELSE
  IF role_arg NOT IN('MAKER','TAKER') OR fullleg.lot_id='' OR opening_release<>0 OR fullleg.owner_id<>allocated.owner_id OR fullleg.lot_id<>allocated.lot_id
  THEN RAISE EXCEPTION 'exact native close lot allocation required' USING ERRCODE='P8701';END IF;
  SELECT * INTO STRICT allocation FROM bitdx_v2_authority.atomic_fee_v1_allocation(doc,role_arg,allocated.qty_raw,(inner_doc->>'priceRaw')::bigint);
  n:=allocation.notional_raw;rate:=allocation.effective_rate;ff:=allocation.fee_raw;ref:=allocation.referral_raw;treasury:=allocation.treasury_raw;
  IF (CASE WHEN fullleg.side='LONG' THEN outer_doc->'firstAllocation' ELSE outer_doc->'secondAllocation' END) IS DISTINCT FROM
   jsonb_build_object('qtyRaw',allocated.qty_raw,'entryNotionalRaw',allocated.entry_notional_raw,'riskReleasedRaw',allocated.risk_raw,'positionFeeReleasedRaw',allocated.fee_raw,'pnlRaw',pnl,'role',role_arg,
   'fee',jsonb_build_object('notionalRaw',n,'effectiveRateRaw8',rate,'feeRaw',ff,'referralRaw',ref,'treasuryRaw',treasury))
  THEN RAISE EXCEPTION 'approved exact close fee allocation differs from actual native math' USING ERRCODE='P8701';END IF;
 END IF;
 release_sum:=allocated.risk_raw::numeric+allocated.fee_raw+opening_release;
 SELECT * INTO STRICT ct FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id)=(a.release_ref,a.release_epoch,fullleg.owner_id) FOR UPDATE;
 IF (ct.custody_ref,ct.revision,bitdx_v2_authority.atomic_v3_custody_digest(ct),ct.total_raw,ct.held_raw) IS DISTINCT FROM
 (fullleg.custody_ref,fullleg.custody_version,fullleg.custody_digest,fullleg.total_before,fullleg.held_before)
 OR ct.revision=9223372036854775807 OR release_sum<=0 OR release_sum>ct.held_raw OR -pnl::numeric>allocated.risk_raw
 OR ct.total_raw+pnl::numeric-ff<ct.held_raw-release_sum
 THEN RAISE EXCEPTION 'exact fee close one-atom payout/fee/custody shortfall' USING ERRCODE='P8702';END IF;
 UPDATE bitdx_v2_authority.atomic_v3_custody SET total_raw=ct.total_raw+pnl::numeric-ff,held_raw=ct.held_raw-release_sum,revision=ct.revision+1
 WHERE (release_ref,release_epoch,owner_id,revision)=(ct.release_ref,ct.release_epoch,ct.owner_id,ct.revision) RETURNING * INTO STRICT after_c;
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(after_c);
 IF a.kind='CANCEL' THEN
  SELECT to_jsonb(z) INTO STRICT after_order FROM bitdx_v2_authority.atomic_v3_orders z WHERE z.order_id=fullleg.order_id AND z.state='CANCELED' AND z.version=fullleg.version+1;
 ELSE
  SELECT to_jsonb(z) INTO residual FROM bitdx_v2_authority.atomic_fee_v1_live_lots z WHERE z.lot_id=fullleg.lot_id;
 END IF;
 original:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(a.plan_digest,'hex'),'actionRef',a.action_ref,'effectId',a.effect_id,
 'ownerId',fullleg.owner_id,'orderId',fullleg.order_id,'lotId',fullleg.lot_id,'role',role_arg,'termsSha256',encode(term_hash,'hex'),
 'qtyRaw',allocated.qty_raw,'entryNotionalRaw',allocated.entry_notional_raw,'pnlRaw',pnl,'riskReleasedRaw',allocated.risk_raw,'positionFeeReleasedRaw',allocated.fee_raw,'openingFeeReleasedRaw',opening_release,
 'notionalRaw',n,'effectiveRateRaw8',rate,'feeRaw',ff,'referralRaw',ref,'treasuryRaw',treasury,
 'custodyRef',ct.custody_ref,'custodyVersionBefore',ct.revision,'custodyVersionAfter',after_c.revision,'custodySha256Before',encode(bitdx_v2_authority.atomic_v3_custody_digest(ct),'hex'),
 'custodySha256After',encode(bitdx_v2_authority.atomic_v3_custody_digest(after_c),'hex'),'totalBeforeRaw',ct.total_raw::text,'totalAfterRaw',after_c.total_raw::text,'heldBeforeRaw',ct.held_raw::text,'heldAfterRaw',after_c.held_raw::text)::text,'UTF8');
 fact:=convert_to(jsonb_build_object('originalSha256',encode(sha256(original),'hex'),'lockedLeg',to_jsonb(fullleg),'allocatedLeg',to_jsonb(allocated),
 'custodyBefore',to_jsonb(ct),'custodyAfter',to_jsonb(after_c),'actualRemainingLot',residual,'actualCanceledOrder',after_order)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts VALUES(a.action_ref,fullleg.owner_id,fullleg.order_id,fullleg.lot_id,role_arg,term_hash,ct.custody_ref,ct.revision,after_c.revision,
 ct.total_raw,after_c.total_raw,ct.held_raw,after_c.held_raw,pnl,allocated.risk_raw,allocated.fee_raw,opening_release,ff,ref,treasury,original,sha256(original),fact,sha256(fact),pg_current_xact_id());
END $post$;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_exit_credit(action_arg text,role_arg text,kind_arg text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $credit$
DECLARE a bitdx_v2_authority.atomic_fee_v1_exit_intake%ROWTYPE;leg bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts%ROWTYPE;t bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;
 r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;after_r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;
 original_recipient jsonb;current_recipient jsonb;proof jsonb;head jsonb;amt bigint;raw bytea;fact bytea;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_exit_executor' OR role_arg NOT IN('MAKER','TAKER') OR kind_arg NOT IN('REFERRAL','TREASURY') THEN RAISE EXCEPTION 'fixed fee exit credit role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_fee_v1_exit_intake WHERE action_ref=action_arg AND approved_until>clock_timestamp() AND kind<>'CANCEL';
 SELECT * INTO STRICT leg FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts WHERE action_ref=a.action_ref AND role=role_arg AND tx_id=pg_current_xact_id();
 SELECT * INTO STRICT t FROM bitdx_v2_authority.atomic_fee_v1_terms WHERE terms_digest=leg.terms_digest AND approved_until>clock_timestamp() FOR SHARE;
 original_recipient:=convert_from(t.terms_bytes,'UTF8')::jsonb->(CASE WHEN kind_arg='REFERRAL' THEN 'referral' ELSE 'treasury' END);
 amt:=CASE WHEN kind_arg='REFERRAL' THEN leg.referral_raw ELSE leg.treasury_raw END;
 IF kind_arg='REFERRAL' AND original_recipient='null'::jsonb THEN IF amt<>0 THEN RAISE EXCEPTION 'unapproved close referral' USING ERRCODE='P8701';END IF;RETURN;END IF;
 proof:=convert_from(a.current_proof_bytes,'UTF8')::jsonb;
 SELECT q INTO STRICT current_recipient FROM jsonb_array_elements(proof->'recipients') q WHERE q->>'recipientId'=original_recipient->>'recipientId';
 IF current_recipient-ARRAY['custodyVersion','custodySha256','creditedRaw','termsSha256s'] IS DISTINCT FROM original_recipient-ARRAY['custodyVersion','custodySha256']
 OR NOT (current_recipient->'termsSha256s' ? encode(t.terms_digest,'hex'))
 THEN RAISE EXCEPTION 'close fee recipients differ from independently current original identity' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_fee_v1_recipients z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id,z.custody_ref,z.approval_ref,encode(z.approval_digest,'hex'))=
 (a.release_ref,a.release_epoch,a.symbol,original_recipient->>'recipientId',original_recipient->>'custodyRef',original_recipient->>'approvalRef',original_recipient->>'approvalSha256') AND z.active AND z.approved_until>clock_timestamp() FOR UPDATE;
 SELECT convert_from(fact_bytes,'UTF8')::jsonb INTO STRICT head FROM bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness z WHERE z.action_ref=a.action_ref AND z.recipient_id=r.recipient_id AND z.direction='HEAD' AND z.tx_id=pg_current_xact_id();
 IF (head->'recipient',head->>'creditedRaw') IS DISTINCT FROM (current_recipient-ARRAY['creditedRaw','termsSha256s'],current_recipient->>'creditedRaw')
 OR r.revision=9223372036854775807 THEN RAISE EXCEPTION 'close actual recipient prehead unavailable' USING ERRCODE='P8701';END IF;
 IF amt>0 THEN UPDATE bitdx_v2_authority.atomic_fee_v1_recipients SET credited_raw=r.credited_raw+amt,revision=r.revision+1 WHERE (release_ref,release_epoch,symbol,recipient_id,revision)=(r.release_ref,r.release_epoch,r.symbol,r.recipient_id,r.revision) RETURNING * INTO STRICT after_r;
 ELSE after_r:=r;END IF;
 raw:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(a.plan_digest,'hex'),'effectId',a.effect_id,'role',role_arg,'kind',kind_arg,
 'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),'custodyVersionBefore',r.revision,'custodyVersionAfter',after_r.revision,
 'custodySha256Before',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,r.credited_raw,r.revision),'hex'),'custodySha256After',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(after_r,after_r.credited_raw,after_r.revision),'hex'),
 'creditedBeforeRaw',r.credited_raw::text,'creditedAfterRaw',after_r.credited_raw::text,'creditRaw',amt)::text,'UTF8');
 fact:=convert_to(jsonb_build_object('originalSha256',encode(sha256(raw),'hex'),'recipientBefore',bitdx_v2_authority.atomic_fee_v1_recipient_fact(r),'recipientAfter',bitdx_v2_authority.atomic_fee_v1_recipient_fact(after_r))::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_fee_postings VALUES(a.action_ref,role_arg,kind_arg,r.release_ref,r.release_epoch,r.symbol,r.recipient_id,r.custody_ref,r.approval_digest,r.credited_raw,after_r.credited_raw,amt,r.revision,after_r.revision,raw,sha256(raw),fact,sha256(fact),pg_current_xact_id());
END $credit$;

CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_exit_conservation(action_arg text,outcome_hash bytea,tx xid8,first_role text)
RETURNS bytea LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $conserve$
DECLARE a bitdx_v2_authority.atomic_fee_v1_exit_intake%ROWTYPE;e bitdx_v2_authority.atomic_fee_v1_exit_receipts%ROWTYPE;
 legs jsonb;postings jsonb;heads jsonb;tails jsonb;raw bytea;
BEGIN
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_fee_v1_exit_intake WHERE action_ref=action_arg;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts WHERE action_ref=action_arg AND receipt_digest=outcome_hash AND tx_id=tx AND plan_digest=a.plan_digest;
 SELECT coalesce(jsonb_agg(convert_from(z.fact_bytes,'UTF8')::jsonb ORDER BY CASE WHEN z.role=first_role THEN 0 ELSE 1 END),'[]'::jsonb) INTO legs FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts z WHERE z.action_ref=a.action_ref AND z.tx_id=tx;
 SELECT coalesce(jsonb_agg(convert_from(z.fact_bytes,'UTF8')::jsonb ORDER BY CASE WHEN z.role=first_role THEN 0 ELSE 1 END,CASE WHEN z.kind='REFERRAL' THEN 0 ELSE 1 END),'[]'::jsonb) INTO postings FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z WHERE z.action_ref=a.action_ref AND z.tx_id=tx;
 SELECT coalesce(jsonb_agg(convert_from(z.fact_bytes,'UTF8')::jsonb ORDER BY z.recipient_id),'[]'::jsonb) INTO heads FROM bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness z WHERE z.action_ref=a.action_ref AND z.tx_id=tx AND z.direction='HEAD';
 SELECT coalesce(jsonb_agg(convert_from(z.fact_bytes,'UTF8')::jsonb ORDER BY z.recipient_id),'[]'::jsonb) INTO tails FROM bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness z WHERE z.action_ref=a.action_ref AND z.tx_id=tx AND z.direction='TAIL';
 IF jsonb_array_length(legs)<>CASE WHEN a.kind='CANCEL' THEN 1 ELSE 2 END OR jsonb_array_length(heads)<>jsonb_array_length(tails)
 OR (a.kind='CANCEL' AND (jsonb_array_length(postings)<>0 OR jsonb_array_length(heads)<>0))
 OR (a.kind<>'CANCEL' AND (jsonb_array_length(postings) NOT BETWEEN 2 AND 4 OR jsonb_array_length(heads)<>jsonb_array_length(convert_from(a.current_proof_bytes,'UTF8')::jsonb->'recipients')))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts z WHERE z.action_ref=a.action_ref AND z.tx_id<>tx)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z WHERE z.action_ref=a.action_ref AND z.tx_id<>tx)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness z WHERE z.action_ref=a.action_ref AND z.tx_id<>tx)
 THEN RAISE EXCEPTION 'exact complete same-XID fee exit conservation fact roster required' USING ERRCODE='P8701';END IF;
 raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','kind',a.kind,'outerPlanSha256',encode(a.plan_digest,'hex'),'innerPlanSha256',encode(a.inner_digest,'hex'),'receiptSha256',encode(outcome_hash,'hex'),
 'legs',legs,'postings',postings,'recipientHeads',heads,'recipientTails',tails,
 'currentRecipientProofBytes',replace(encode(a.current_proof_bytes,'base64'),chr(10),''),'currentRecipientProofSha256',encode(a.current_proof_digest,'hex'),
 'currentRecipientSignerRef',a.current_signer_ref,'currentRecipientSignerKeySha256',encode(a.current_key_digest,'hex'),'currentRecipientSignature',replace(encode(a.current_signature,'base64'),chr(10),''))::text,'UTF8');
 IF octet_length(raw)>262144 THEN RAISE EXCEPTION 'fee exit native conservation exceeds exact bound' USING ERRCODE='P8701';END IF;RETURN raw;
END $conserve$;
CREATE FUNCTION bitdx_v2_authority.execute_atomic_fee_exit_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 raw_proofs bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 raw_fee_exit bytea,raw_outer_proofs bytea,first_terms_sig_hash bytea,second_terms_sig_hash bytea,raw_current_proof bytea,current_signer_arg text,current_key_arg bytea,current_sig_arg bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $exit$
DECLARE p bitdx_v2_authority.atomic_v3_exit_intake%ROWTYPE; s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; ss bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 chk bitdx_v2_authority.atomic_fee_v1_checkpoint%ROWTYPE; g bitdx_v2_authority.atomic_fee_v1_publication_grants%ROWTYPE;
 fx bitdx_v2_authority.atomic_fee_v1_exit_intake%ROWTYPE; t1 bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;t2 bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;
 outer_doc jsonb;outer_proofs jsonb;current_doc jsonb;outer_hash bytea;first_role text;second_role text;opening_release bigint:=0;fee_total bigint:=0;referral_total bigint:=0;treasury_total bigint:=0;legs_json jsonb;postings_json jsonb;conservation_raw bytea;head bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness%ROWTYPE;recipient bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;fact bytea;
 pool bitdx_v2_authority.atomic_v3_clearing%ROWTYPE; a bitdx_v2_authority.atomic_v3_exit_leg; b bitdx_v2_authority.atomic_v3_exit_leg; ar bitdx_v2_authority.atomic_v3_exit_leg; br bitdx_v2_authority.atomic_v3_exit_leg;
 d jsonb; result jsonb; proofs jsonb; cm jsonb; proof_count bigint; distinct_refs bigint; distinct_keys bigint;
 plan_hash bytea; pre_book bytea; pre_source bytea; post_book bytea; post_source bytea; result_bytes bytea; result_hash bytea; event_raw bytea;
 before_books jsonb:='{}'::jsonb; pre_s bigint; pre_b bigint; qty bigint; px bigint; exit_n numeric; lp numeric; sp numeric; net numeric;
 principal_after numeric; surplus_after numeric; pool_after numeric; decision_unix bigint; cancel_hold bigint:=0;
 close_kind boolean; partial_kind boolean; effect text; trade text:=''; cancel_id text:=''; cancel_version bigint:=0; ll text:=''; sl text:='';
 lref text:=''; sref text:=''; long_released bigint:=0; short_released bigint:=0;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_exit_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR raw_plan IS NULL OR octet_length(raw_plan) NOT BETWEEN 1 AND 16384
 OR raw_proofs IS NULL OR octet_length(raw_proofs) NOT BETWEEN 1 AND 8192
 OR raw_fee_exit IS NULL OR octet_length(raw_fee_exit) NOT BETWEEN 1 AND 65536 OR raw_outer_proofs IS NULL OR octet_length(raw_outer_proofs) NOT BETWEEN 1 AND 8192 OR lease_hash IS NULL OR octet_length(lease_hash)<>32
 THEN RAISE EXCEPTION 'fixed dedicated exit executor required' USING ERRCODE='P8703'; END IF;
 d:=convert_from(raw_plan,'UTF8')::jsonb; proofs:=convert_from(raw_proofs,'UTF8')::jsonb; plan_hash:=sha256(raw_plan);
 SELECT * INTO p FROM bitdx_v2_authority.atomic_v3_exit_intake x WHERE x.action_ref=d->>'actionRef' AND x.plan_bytes=raw_plan AND x.plan_digest=plan_hash
 AND x.proof_bytes=raw_proofs AND x.proof_digest=sha256(raw_proofs)
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.kind,x.effect_id,x.approval_ref,encode(x.approval_digest,'hex'))
 =(rel,ep,book,d->>'writerId',(d->>'writerGeneration')::bigint,d->>'kind',d->>'effectId',d->>'approvalRef',d->>'approvalSha256');
 IF NOT FOUND OR (d->>'version',d->>'releaseRef',d->>'releaseEpoch',d->>'symbol') IS DISTINCT FROM ('3',rel,ep::text,book)
 THEN RAISE EXCEPTION 'exact independently admitted exit plan/proofs required' USING ERRCODE='P8701'; END IF;
 IF p.actor_kind<>'OWNER' THEN RAISE EXCEPTION 'fee exit cannot reinterpret bot or other actor authority' USING ERRCODE='P8701';END IF;
 outer_doc:=convert_from(raw_fee_exit,'UTF8')::jsonb;outer_proofs:=convert_from(raw_outer_proofs,'UTF8')::jsonb;outer_hash:=sha256(raw_fee_exit);
 SELECT * INTO STRICT fx FROM bitdx_v2_authority.atomic_fee_v1_exit_intake z WHERE (z.action_ref,z.effect_id,z.kind,z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.lease_digest,z.inner_digest,z.plan_bytes,z.plan_digest,z.proof_bytes,z.proof_digest)
 =(p.action_ref,p.effect_id,p.kind,rel,ep,book,writer,gen,lease_hash,plan_hash,raw_fee_exit,outer_hash,raw_outer_proofs,sha256(raw_outer_proofs))
 AND z.first_terms_signature_hash IS NOT DISTINCT FROM first_terms_sig_hash AND z.second_terms_signature_hash IS NOT DISTINCT FROM second_terms_sig_hash
 AND z.current_proof_bytes IS NOT DISTINCT FROM raw_current_proof AND z.current_signer_ref IS NOT DISTINCT FROM current_signer_arg AND z.current_key_digest IS NOT DISTINCT FROM current_key_arg AND z.current_signature IS NOT DISTINCT FROM current_sig_arg FOR SHARE;
 IF (outer_doc->>'version',outer_doc->>'lane',outer_doc->>'innerExitPlanSha256',decode(outer_doc->>'innerExitPlan','base64')) IS DISTINCT FROM ('1','STOCK_FEE_V1',encode(plan_hash,'hex'),raw_plan)
 THEN RAISE EXCEPTION 'exact independently admitted fee exit outer plan required' USING ERRCODE='P8701';END IF;
 close_kind:=p.kind IN('WHOLE_PAIRED_CLOSE','PARTIAL_PAIRED_CLOSE');partial_kind:=p.kind='PARTIAL_PAIRED_CLOSE'; effect:=p.effect_id;
 IF jsonb_typeof(proofs) IS DISTINCT FROM 'array' OR jsonb_array_length(proofs)<>CASE WHEN close_kind THEN 5 ELSE 2 END
 THEN RAISE EXCEPTION 'exact independent exit proof roster required' USING ERRCODE='P8701'; END IF;
 SELECT count(*),count(DISTINCT x->>'signerRef'),count(DISTINCT x->>'keySha256') INTO proof_count,distinct_refs,distinct_keys FROM jsonb_array_elements(proofs) x
 WHERE coalesce(x->>'signerRef','')<>'' AND coalesce(x->>'keySha256','') ~ '^[a-f0-9]{64}$' AND octet_length(decode(x->>'signature','base64'))=64
 AND x->>'signerRef'<>checkpoint_signer AND x->>'keySha256'<>encode(checkpoint_key,'hex');
 IF proof_count<>jsonb_array_length(proofs) OR distinct_refs<>proof_count OR distinct_keys<>proof_count
 OR (proofs->0->>'role',proofs->0->>'ownerId') IS DISTINCT FROM (CASE WHEN close_kind THEN 'LONG' ELSE 'OWNER' END,d->'first'->>'ownerId')
 OR (close_kind AND ((proofs->1->>'role',proofs->1->>'ownerId') IS DISTINCT FROM ('SHORT',d->'second'->>'ownerId')
 OR (proofs->2->>'role',proofs->2->>'ownerId') IS DISTINCT FROM ('POLICY','')
 OR (proofs->3->>'role',proofs->3->>'ownerId') IS DISTINCT FROM ('CLEARING',d->'clearing'->>'ownerId')
 OR (proofs->4->>'role',proofs->4->>'ownerId') IS DISTINCT FROM ('MATCH','')))
 OR (NOT close_kind AND (proofs->1->>'role',proofs->1->>'ownerId') IS DISTINCT FROM ('POLICY',''))
 THEN RAISE EXCEPTION 'independent fixed exit signer scope mismatch' USING ERRCODE='P8701'; END IF;
 IF jsonb_typeof(outer_proofs) IS DISTINCT FROM 'array' OR jsonb_array_length(outer_proofs)<>jsonb_array_length(proofs)
 OR EXISTS(SELECT FROM jsonb_array_elements(proofs) WITH ORDINALITY x(v,n) JOIN jsonb_array_elements(outer_proofs) WITH ORDINALITY y(v,n) USING(n)
 WHERE x.v-'signature' IS DISTINCT FROM y.v-'signature' OR octet_length(decode(y.v->>'signature','base64')) IS DISTINCT FROM 64)
 THEN RAISE EXCEPTION 'exact outer fee exit proof roster differs from independently admitted inner roles' USING ERRCODE='P8701';END IF;
 IF close_kind THEN
  IF raw_current_proof IS NULL OR octet_length(raw_current_proof) NOT BETWEEN 1 AND 262144 OR octet_length(current_key_arg) IS DISTINCT FROM 32 OR octet_length(current_sig_arg) IS DISTINCT FROM 64
  OR current_signer_arg IS NULL OR current_signer_arg=checkpoint_signer OR current_key_arg=checkpoint_key
  OR EXISTS(SELECT FROM jsonb_array_elements(proofs) x WHERE x->>'signerRef'=current_signer_arg OR x->>'keySha256'=encode(current_key_arg,'hex'))
  THEN RAISE EXCEPTION 'independent current close recipient role required' USING ERRCODE='P8701';END IF;
  current_doc:=convert_from(raw_current_proof,'UTF8')::jsonb;
  IF (current_doc->>'version',current_doc->>'lane',current_doc->>'signerRef',current_doc->>'outerPlanSha256',current_doc->>'innerPlanSha256',current_doc->>'releaseRef',current_doc->>'releaseEpoch',current_doc->>'symbol',
   current_doc->>'writerId',current_doc->>'writerGeneration',current_doc->>'leaseSha256',current_doc->>'checkpointRef',current_doc->>'sourceSequence',current_doc->>'bookSequence',current_doc->>'sourceSha256',current_doc->>'bookSha256')
  IS DISTINCT FROM ('1','STOCK_FEE_V1',current_signer_arg,encode(outer_hash,'hex'),encode(plan_hash,'hex'),rel,ep::text,book,writer,gen::text,encode(lease_hash,'hex'),d->>'checkpointRef',d->>'sourceSequence',d->>'bookSequence',d->>'sourceSha256',d->>'bookSha256')
  OR (current_doc->>'observedUnix')::bigint<(d->>'observedUnix')::bigint OR (current_doc->>'observedUnix')::bigint>extract(epoch FROM clock_timestamp())
  OR (current_doc->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp()) OR (current_doc->>'expiresUnix')::bigint>(d->>'expiresUnix')::bigint
  THEN RAISE EXCEPTION 'exact current close recipient proof scope/time changed' USING ERRCODE='P8701';END IF;
 ELSE
  IF raw_current_proof IS NOT NULL OR current_signer_arg IS NOT NULL OR current_key_arg IS NOT NULL OR current_sig_arg IS NOT NULL
  OR first_terms_sig_hash IS NOT NULL OR second_terms_sig_hash IS NOT NULL OR outer_doc->'firstTerms' IS DISTINCT FROM 'null'::jsonb OR outer_doc->'secondTerms' IS DISTINCT FROM 'null'::jsonb
  OR outer_doc->'firstAllocation' IS DISTINCT FROM 'null'::jsonb OR outer_doc->'secondAllocation' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'fee remainder cancellation may not charge/expose recipient or price effect' USING ERRCODE='P8701';END IF;
 END IF;
 SELECT * INTO chk FROM bitdx_v2_authority.atomic_fee_v1_checkpoint x WHERE x.checkpoint_ref=d->>'checkpointRef'
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation)=(rel,ep,book,p.writer_id,p.generation)
 AND (x.independent_signer_ref,x.signer_public_key_digest,x.signed_manifest_digest,sha256(x.signature_bytes))
 IS NOT DISTINCT FROM (checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash);
 IF NOT FOUND THEN RAISE EXCEPTION 'original independent exit checkpoint unavailable' USING ERRCODE='P8701'; END IF;
 cm:=convert_from(chk.signed_manifest_bytes,'UTF8')::jsonb;
 IF (cm->>'version',cm->>'lane',cm->>'checkpointRef',cm->>'releaseRef',cm->>'releaseEpoch',cm->>'symbol',cm->>'writerId',cm->>'writerGeneration',
 cm->>'sourceSequence',cm->>'bookSequence',cm->>'sourceSha256',cm->>'bookSha256')
 IS DISTINCT FROM ('5','STOCK_FEE_V1',chk.checkpoint_ref,rel,ep::text,book,p.writer_id,p.generation::text,chk.source_seq::text,chk.book_seq::text,encode(chk.source_digest,'hex'),encode(chk.book_digest,'hex'))
 OR (cm->>'sourceSequence',cm->>'bookSequence',cm->>'sourceSha256',cm->>'bookSha256') IS DISTINCT FROM (d->>'sourceSequence',d->>'bookSequence',d->>'sourceSha256',d->>'bookSha256')
 OR coalesce(cm->>'observedUnix','') !~ '^[1-9][0-9]{0,11}$' OR coalesce(cm->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR coalesce(d->>'observedUnix','') !~ '^[1-9][0-9]{0,11}$' OR coalesce(d->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR (cm->>'observedUnix')::bigint>(d->>'observedUnix')::bigint OR (cm->>'expiresUnix')::bigint<(d->>'expiresUnix')::bigint
 OR extract(epoch FROM chk.approved_until)<>(cm->>'expiresUnix')::bigint
 THEN RAISE EXCEPTION 'independent exit checkpoint exact binding failed' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol FOR UPDATE;
 SELECT * INTO s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exclusive current dedicated exit writer required' USING ERRCODE='P8701'; END IF;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book) AND z.active AND z.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(x.release_ref,x.release_epoch,x.symbol) AND z.active AND z.approved_until>clock_timestamp()))
 THEN RAISE EXCEPTION 'exact current shared fee scope required' USING ERRCODE='P8701';END IF;
 SELECT e.receipt_bytes INTO result_bytes FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts e JOIN bitdx_v2_authority.atomic_fee_v1_exit_witness w USING(action_ref)
 JOIN bitdx_v2_authority.atomic_fee_v1_exit_outbox o USING(action_ref)
 JOIN bitdx_v2_authority.atomic_fee_v1_exit_inflight f USING(action_ref)
 JOIN bitdx_v2_authority.atomic_v3_effect_identity g0 ON (g0.effect_id,g0.kind,g0.tx_id)=(e.effect_id,'EXIT',e.tx_id)
 WHERE (o.plan_digest,o.outcome_digest,o.tx_id)=(e.plan_digest,e.receipt_digest,e.tx_id) AND f.tx_id=e.tx_id
 AND (o.release_ref,o.release_epoch,o.symbol)=(rel,ep,book) AND o.event_digest=sha256(o.event_bytes)
 AND e.action_ref=p.action_ref AND e.effect_id=p.effect_id AND e.plan_digest=outer_hash AND e.receipt_digest=sha256(e.receipt_bytes)
 AND (w.plan_digest,w.outcome_digest,w.tx_id)=(e.plan_digest,e.receipt_digest,e.tx_id) AND w.conservation_digest=sha256(w.conservation_bytes);
 IF FOUND THEN RETURN result_bytes;END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts WHERE action_ref=p.action_ref OR effect_id=p.effect_id)
 OR (p.writer_id,p.generation) IS DISTINCT FROM (writer,gen) OR p.approved_until<=clock_timestamp() OR fx.approved_until<=clock_timestamp() OR chk.approved_until<=clock_timestamp()
 OR (d->>'observedUnix')::bigint>extract(epoch FROM clock_timestamp()) OR (d->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp())
 OR (d->>'expiresUnix')::bigint<=(d->>'observedUnix')::bigint OR extract(epoch FROM p.approved_until)<(d->>'expiresUnix')::bigint
 THEN RAISE EXCEPTION 'current exact exit plan unavailable or unresolved' USING ERRCODE='P8701'; END IF;
 pre_s:=s.source_seq;pre_b:=s.book_seq;pre_book:=bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,book,pre_b);
 pre_source:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(pre_book));
 IF (chk.source_seq,chk.book_seq,chk.source_digest,chk.book_digest) IS DISTINCT FROM (pre_s,pre_b,sha256(pre_source),sha256(pre_book))
 THEN RAISE EXCEPTION 'current dedicated exit source/Book changed' USING ERRCODE='P8701'; END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex'));
 END LOOP;
 SELECT * INTO g FROM bitdx_v2_authority.atomic_fee_v1_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book)
 AND z.active AND z.expires_at>clock_timestamp() AND z.publisher_role='bitdx_futures_v3_fee_publication_caller'
 AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_v3_fee_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_fee_v1_publication(text,bigint,text,bigint,bytea,bigint)','EXECUTE')) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'approved dedicated publication grant unavailable' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)=(rel,ep)
 AND c.owner_id IN(d->'first'->>'ownerId',d->'second'->>'ownerId') ORDER BY c.owner_id FOR UPDATE;
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_inflight VALUES(p.action_ref,pg_current_xact_id());
 IF close_kind THEN
  a:=bitdx_v2_authority.atomic_fee_v1_exit_leg(rel,ep,book,d->'first','LONG',true);
  b:=bitdx_v2_authority.atomic_fee_v1_exit_leg(rel,ep,book,d->'second','SHORT',true);
  qty:=a.qty_raw;px:=(d->>'priceRaw')::bigint;trade:=d->>'tradeId';ll:=a.lot_id;sl:=b.lot_id;
  IF partial_kind THEN
   IF coalesce(d->>'closeQtyRaw','') !~ '^[1-9][0-9]{0,18}$' THEN RAISE EXCEPTION 'explicit partial close quantity required' USING ERRCODE='P8703'; END IF;
   qty:=(d->>'closeQtyRaw')::bigint;
   ar:=bitdx_v2_authority.atomic_v3_partial_allocation_v1(a,qty);br:=bitdx_v2_authority.atomic_v3_partial_allocation_v1(b,qty);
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
  SELECT * INTO pool FROM bitdx_v2_authority.atomic_v3_clearing x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book)
  AND x.active AND x.approved_until>clock_timestamp() FOR UPDATE;
  IF NOT FOUND OR pool.version=9223372036854775807 OR pool.owner_id IN(a.owner_id,b.owner_id)
  OR (pool.owner_id,pool.custody_ref,pool.version::text,encode(bitdx_v2_authority.atomic_v3_clearing_digest(pool),'hex'),pool.principal_raw::text,pool.surplus_raw::text,pool.funded_raw::text)
  IS DISTINCT FROM (d->'clearing'->>'ownerId',d->'clearing'->>'custodyRef',d->'clearing'->>'version',d->'clearing'->>'custodySha256',d->'clearing'->>'principalRaw',d->'clearing'->>'surplusRaw',d->'clearing'->>'fundedRaw')
  THEN RAISE EXCEPTION 'actual independently prefunded same-contract clearing unavailable' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.atomic_fee_v1_check_clearing(pool);
  SELECT * INTO STRICT t1 FROM bitdx_v2_authority.atomic_fee_v1_terms z WHERE z.terms_digest=decode(outer_doc->>'firstTermsSha256','hex') AND z.terms_bytes=decode(outer_doc->>'firstTerms','base64') AND z.approved_until>clock_timestamp()
  AND (z.release_ref,z.release_epoch,z.symbol,z.owner_id,z.policy_ref,z.policy_digest,z.signer_key_digest,sha256(z.signature))=(rel,ep,book,a.owner_id,a.policy_ref,a.policy_digest,decode(proofs->2->>'keySha256','hex'),first_terms_sig_hash) FOR SHARE;
  SELECT * INTO STRICT t2 FROM bitdx_v2_authority.atomic_fee_v1_terms z WHERE z.terms_digest=decode(outer_doc->>'secondTermsSha256','hex') AND z.terms_bytes=decode(outer_doc->>'secondTerms','base64') AND z.approved_until>clock_timestamp()
  AND (z.release_ref,z.release_epoch,z.symbol,z.owner_id,z.policy_ref,z.policy_digest,z.signer_key_digest,sha256(z.signature))=(rel,ep,book,b.owner_id,b.policy_ref,b.policy_digest,decode(proofs->2->>'keySha256','hex'),second_terms_sig_hash) FOR SHARE;
  PERFORM bitdx_v2_authority.atomic_fee_v1_exit_capture_heads(fx,t1,t2);
  first_role:=CASE WHEN d->>'makerSide'='LONG' THEN 'MAKER' ELSE 'TAKER' END;second_role:=CASE WHEN first_role='MAKER' THEN 'TAKER' ELSE 'MAKER' END;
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
  INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_instruction_refs VALUES(lref,p.action_ref),(sref,p.action_ref);
  IF partial_kind THEN
   INSERT INTO bitdx_v2_authority.atomic_fee_v1_lot_slices VALUES
   (a.lot_id,p.action_ref,a.version,a.version+1,a.qty_raw,a.qty_raw-qty,a.entry_notional_raw,a.entry_notional_raw-ar.entry_notional_raw,a.risk_raw,a.risk_raw-ar.risk_raw,a.fee_raw,a.fee_raw-ar.fee_raw,pg_current_xact_id()),
   (b.lot_id,p.action_ref,b.version,b.version+1,b.qty_raw,b.qty_raw-qty,b.entry_notional_raw,b.entry_notional_raw-br.entry_notional_raw,b.risk_raw,b.risk_raw-br.risk_raw,b.fee_raw,b.fee_raw-br.fee_raw,pg_current_xact_id());
  ELSE
   INSERT INTO bitdx_v2_authority.atomic_fee_v1_consumed_lots VALUES(a.lot_id,p.action_ref,a.version,pg_current_xact_id()),(b.lot_id,p.action_ref,b.version,pg_current_xact_id());
  END IF;
  PERFORM bitdx_v2_authority.atomic_fee_v1_exit_posting(p.action_ref,a,ar,first_role,lp::bigint,t1.terms_digest,0);
  PERFORM bitdx_v2_authority.atomic_fee_v1_exit_credit(p.action_ref,first_role,'REFERRAL');PERFORM bitdx_v2_authority.atomic_fee_v1_exit_credit(p.action_ref,first_role,'TREASURY');
  PERFORM bitdx_v2_authority.atomic_fee_v1_exit_posting(p.action_ref,b,br,second_role,sp::bigint,t2.terms_digest,0);
  PERFORM bitdx_v2_authority.atomic_fee_v1_exit_credit(p.action_ref,second_role,'REFERRAL');PERFORM bitdx_v2_authority.atomic_fee_v1_exit_credit(p.action_ref,second_role,'TREASURY');
  FOR head IN SELECT z.* FROM bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness z WHERE z.action_ref=p.action_ref AND z.direction='HEAD' AND z.tx_id=pg_current_xact_id() ORDER BY z.recipient_id LOOP
   SELECT * INTO STRICT recipient FROM bitdx_v2_authority.atomic_fee_v1_recipients z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id)=(rel,ep,book,head.recipient_id) AND z.active AND z.approved_until>clock_timestamp() FOR UPDATE;
   fact:=convert_to(bitdx_v2_authority.atomic_fee_v1_recipient_fact(recipient)::text,'UTF8');
   INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness VALUES(p.action_ref,recipient.recipient_id,'TAIL',fact,sha256(fact),pg_current_xact_id());
  END LOOP;
  UPDATE bitdx_v2_authority.atomic_v3_clearing x SET principal_raw=principal_after::bigint,surplus_raw=surplus_after::bigint,version=version+1
  WHERE (x.release_ref,x.release_epoch,x.symbol,x.version)=(rel,ep,book,pool.version);
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated clearing CAS failed' USING ERRCODE='P8701'; END IF;
 ELSE
  IF d->'second' IS DISTINCT FROM 'null'::jsonb OR d->'clearing' IS DISTINCT FROM 'null'::jsonb
  OR d->>'priceRaw' IS DISTINCT FROM '0' OR d->>'tradeId' IS DISTINCT FROM '' OR d->>'makerSide' IS DISTINCT FROM ''
  OR d->>'matchEvidenceRef' IS DISTINCT FROM '' OR d->>'matchEvidenceSha256' IS DISTINCT FROM '' OR d ? 'closeQtyRaw'
  THEN RAISE EXCEPTION 'only exact current resting remainder cancellation' USING ERRCODE='P8703'; END IF;
  a:=bitdx_v2_authority.atomic_fee_v1_exit_leg(rel,ep,book,d->'first','',false);
  SELECT z.opening_fee_raw INTO STRICT opening_release FROM bitdx_v2_authority.atomic_v3_orders z WHERE z.order_id=a.order_id;
  SELECT t.* INTO STRICT t1 FROM bitdx_v2_authority.atomic_fee_v1_order_terms z JOIN bitdx_v2_authority.atomic_fee_v1_terms t USING(terms_digest) WHERE z.order_id=a.order_id AND t.approved_until>clock_timestamp() AND encode(t.terms_digest,'hex')=outer_doc->>'cancelOriginalTermsSha256';
  qty:=a.qty_raw;cancel_hold:=a.risk_raw+a.fee_raw+opening_release;cancel_id:=a.order_id;cancel_version:=a.version+1;first_role:='CANCEL';
  UPDATE bitdx_v2_authority.atomic_v3_orders x SET state='CANCELED',remaining_raw=0,canceled_raw=qty,risk_raw=0,fee_raw=0,opening_fee_raw=0,version=version+1
  WHERE x.order_id=a.order_id AND x.version=a.version AND x.state='OPEN' AND x.remaining_raw=qty;
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated remainder CAS failed' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.atomic_fee_v1_exit_posting(p.action_ref,a,a,'CANCEL',0,t1.terms_digest,opening_release);
  lp:=0;sp:=0;principal_after:=0;surplus_after:=0;
 END IF;
 decision_unix:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF decision_unix>=(d->>'expiresUnix')::bigint OR p.approved_until<=clock_timestamp() OR chk.approved_until<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated exit approval expired' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(sum(fee_raw),0),coalesce(sum(referral_raw),0),coalesce(sum(treasury_raw),0) INTO fee_total,referral_total,treasury_total FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts z WHERE z.action_ref=p.action_ref AND z.tx_id=pg_current_xact_id();
 SELECT coalesce(jsonb_agg(jsonb_build_object('originalBytes',replace(encode(z.original_bytes,'base64'),chr(10),''),'originalSha256',encode(z.original_digest,'hex')) ORDER BY CASE WHEN z.role=first_role THEN 0 ELSE 1 END),'[]'::jsonb) INTO legs_json FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts z WHERE z.action_ref=p.action_ref AND z.tx_id=pg_current_xact_id();
 SELECT coalesce(jsonb_agg(jsonb_build_object('originalBytes',replace(encode(z.original_bytes,'base64'),chr(10),''),'originalSha256',encode(z.original_digest,'hex')) ORDER BY CASE WHEN z.role=first_role THEN 0 ELSE 1 END,CASE WHEN z.kind='REFERRAL' THEN 0 ELSE 1 END),'[]'::jsonb) INTO postings_json FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z WHERE z.action_ref=p.action_ref AND z.tx_id=pg_current_xact_id();
 result:=jsonb_build_object('version',1,'lane','STOCK_FEE_V1','kind',p.kind,'actionRef',p.action_ref,'effectId',effect,'outerPlanSha256',encode(outer_hash,'hex'),'innerPlanSha256',encode(plan_hash,'hex'),
 'status','COMMITTED','writerGeneration',gen,'decisionUnix',decision_unix,'qtyRaw',qty,'canceledOrderId',cancel_id,'canceledVersion',cancel_version,
 'cancelHeldReleased',cancel_hold,'longLotId',ll,'shortLotId',sl,'tradeId',trade,'longPnlRaw',lp,'shortPnlRaw',sp,
 'longHeldReleased',long_released,'shortHeldReleased',short_released,'poolPrincipalAfter',principal_after,'poolSurplusAfter',surplus_after,
 'poolVersionAfter',CASE WHEN close_kind THEN pool.version+1 ELSE 0 END,'executionFeeRaw',fee_total,'referralRaw',referral_total,'treasuryRaw',treasury_total,'legs',legs_json,'postings',postings_json);
 IF partial_kind THEN result:=result||jsonb_build_object('slice',jsonb_build_object('long',bitdx_v2_authority.atomic_v3_partial_slice_json(a,ar),
 'short',bitdx_v2_authority.atomic_v3_partial_slice_json(b,br))); END IF;
 result_bytes:=convert_to(result::text,'UTF8');
 result_hash:=sha256(result_bytes);
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_receipts VALUES(p.action_ref,effect,outer_hash,result_bytes,result_hash,pg_current_xact_id(),p.kind,qty,
 CASE WHEN close_kind THEN NULL ELSE a.order_id END,CASE WHEN close_kind THEN NULL ELSE a.version END,CASE WHEN close_kind THEN NULL ELSE cancel_version END,CASE WHEN close_kind THEN NULL ELSE cancel_hold END,
 CASE WHEN close_kind THEN ll ELSE NULL END,CASE WHEN close_kind THEN sl ELSE NULL END,CASE WHEN close_kind THEN lref ELSE NULL END,CASE WHEN close_kind THEN sref ELSE NULL END,CASE WHEN close_kind THEN trade ELSE NULL END,
 CASE WHEN close_kind THEN lp::bigint ELSE NULL END,CASE WHEN close_kind THEN sp::bigint ELSE NULL END,CASE WHEN close_kind THEN long_released ELSE NULL END,CASE WHEN close_kind THEN short_released ELSE NULL END,
 CASE WHEN close_kind THEN pool.principal_raw ELSE NULL END,CASE WHEN close_kind THEN principal_after::bigint ELSE NULL END,CASE WHEN close_kind THEN pool.surplus_raw ELSE NULL END,CASE WHEN close_kind THEN surplus_after::bigint ELSE NULL END,CASE WHEN close_kind THEN pool.version+1 ELSE NULL END,fee_total,referral_total,treasury_total);
 IF s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated outbox exhausted' USING ERRCODE='P8701'; END IF;
 event_raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','kind','owner-fee-exit-outcome','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'destination',g.destination,
 'outerPlanSha256',encode(outer_hash,'hex'),'innerPlanSha256',encode(plan_hash,'hex'),'outcomeSha256',encode(result_hash,'hex'),'writerId',writer,'writerGeneration',gen)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_outbox VALUES(p.action_ref,rel,ep,book,s.outbox_seq+1,g.destination,g.grant_epoch,outer_hash,result_hash,event_raw,sha256(event_raw),pg_current_xact_id());
 UPDATE bitdx_v2_authority.atomic_v3_scope x SET outbox_seq=outbox_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  IF ss.source_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated source sequence exhausted' USING ERRCODE='P8701'; END IF;
  IF before_books->>ss.symbol IS DISTINCT FROM encode(sha256(bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex') THEN
   IF ss.book_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated Book sequence exhausted' USING ERRCODE='P8701'; END IF;
   UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1,book_seq=book_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol);
  ELSE UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol); END IF;
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 post_book:=bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,book,s.book_seq);post_source:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(post_book));
 conservation_raw:=bitdx_v2_authority.atomic_fee_v1_exit_conservation(p.action_ref,result_hash,pg_current_xact_id(),first_role);
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_exit_witness VALUES(p.action_ref,outer_hash,result_hash,pg_current_xact_id(),pre_s,pre_b,sha256(pre_source),sha256(pre_book),
 s.source_seq,s.book_seq,post_source,post_book,sha256(post_source),sha256(post_book),conservation_raw,sha256(conservation_raw));
 RETURN result_bytes;
END $exit$;

CREATE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_exit_commit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE a bitdx_v2_authority.atomic_fee_v1_exit_intake%ROWTYPE;i bitdx_v2_authority.atomic_v3_exit_intake%ROWTYPE;
 e bitdx_v2_authority.atomic_fee_v1_exit_receipts%ROWTYPE;w bitdx_v2_authority.atomic_fee_v1_exit_witness%ROWTYPE;o bitdx_v2_authority.atomic_fee_v1_exit_outbox%ROWTYPE;
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;d jsonb;od jsonb;term bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;leg bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;pool bitdx_v2_authority.atomic_v3_clearing%ROWTYPE;first_role text;actual_book bytea;actual_source bytea;recipient jsonb;fee_sum bigint;referral_sum bigint;treasury_sum bigint;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_exit_executor' OR NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'fixed native fee exit commit role/Tx mismatch' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_fee_v1_exit_intake WHERE action_ref=NEW.action_ref AND approved_until>clock_timestamp();
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_v3_exit_intake WHERE action_ref=a.action_ref AND plan_digest=a.inner_digest AND actor_kind='OWNER' AND approved_until>clock_timestamp();
 d:=convert_from(i.plan_bytes,'UTF8')::jsonb;od:=convert_from(a.plan_bytes,'UTF8')::jsonb;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.token_digest)=(a.release_ref,a.release_epoch,a.symbol,a.writer_id,a.generation,a.lease_digest) AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp();
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts WHERE action_ref=a.action_ref AND tx_id=NEW.tx_id AND plan_digest=a.plan_digest AND effect_id=a.effect_id;
 SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_fee_v1_exit_witness WHERE action_ref=a.action_ref AND (plan_digest,outcome_digest,tx_id)=(a.plan_digest,e.receipt_digest,NEW.tx_id);
 SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_fee_v1_exit_outbox WHERE action_ref=a.action_ref AND (plan_digest,outcome_digest,tx_id)=(a.plan_digest,e.receipt_digest,NEW.tx_id);
 IF (d->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp()) OR (a.kind<>'CANCEL' AND (convert_from(a.current_proof_bytes,'UTF8')::jsonb->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp()))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=a.symbol AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(a.release_ref,a.release_epoch)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope y WHERE (y.release_ref,y.release_epoch,y.symbol)=(z.release_ref,z.release_epoch,z.symbol) AND y.active AND y.approved_until>clock_timestamp()))
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_checkpoint z WHERE (z.checkpoint_ref,z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.source_seq,z.book_seq,z.source_digest,z.book_digest)=(i.checkpoint_ref,a.release_ref,a.release_epoch,a.symbol,a.writer_id,a.generation,w.pre_source_seq,w.pre_book_seq,w.pre_source_digest,w.pre_book_digest) AND z.approved_until>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol,z.destination,z.grant_epoch)=(a.release_ref,a.release_epoch,a.symbol,o.destination,o.grant_epoch)
 AND z.active AND z.expires_at>clock_timestamp() AND z.publisher_role='bitdx_futures_v3_fee_publication_caller'
 AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname=z.publisher_role AND r.rolcanlogin AND NOT(r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls) AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_fee_v1_publication(text,bigint,text,bigint,bytea,bigint)','EXECUTE')))
 OR (s.source_seq,s.book_seq,s.outbox_seq) IS DISTINCT FROM (w.post_source_seq,w.post_book_seq,o.dispatch_no)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity z WHERE z.effect_id=a.effect_id AND z.kind='EXIT' AND z.tx_id=NEW.tx_id)
 THEN RAISE EXCEPTION 'native fee exit current policy/scope/publication witness unavailable' USING ERRCODE='P8701';END IF;
 first_role:=CASE WHEN a.kind='CANCEL' THEN 'CANCEL' WHEN d->>'makerSide'='LONG' THEN 'MAKER' ELSE 'TAKER' END;
 FOR leg IN SELECT z.* FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts z WHERE z.action_ref=a.action_ref AND z.tx_id=NEW.tx_id LOOP
  SELECT * INTO STRICT term FROM bitdx_v2_authority.atomic_fee_v1_terms z WHERE z.terms_digest=leg.terms_digest AND z.approved_until>clock_timestamp();
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders oo JOIN bitdx_v2_authority.atomic_v3_policy p ON (p.release_ref,p.release_epoch,p.symbol,p.policy_ref,p.policy_digest)=(oo.release_ref,oo.release_epoch,oo.symbol,oo.policy_ref,oo.policy_digest)
   WHERE oo.order_id=leg.order_id AND (p.release_ref,p.release_epoch,p.symbol,p.policy_ref,p.policy_digest)=(term.release_ref,term.release_epoch,term.symbol,term.policy_ref,term.policy_digest) AND p.active AND p.approved_until>clock_timestamp())
  THEN RAISE EXCEPTION 'original fee exit policy/terms no longer exact' USING ERRCODE='P8701';END IF;
  SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id,z.custody_ref,z.revision,z.total_raw,z.held_raw)=(a.release_ref,a.release_epoch,leg.owner_id,leg.custody_ref,leg.custody_version_after,leg.total_after,leg.held_after);
  PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);
  IF leg.role='CANCEL' THEN
   IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders z WHERE z.order_id=leg.order_id AND z.state='CANCELED' AND z.version=e.cancel_version_after AND z.remaining_raw=0 AND z.risk_raw=0 AND z.fee_raw=0 AND z.opening_fee_raw=0)
   OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z WHERE z.action_ref=a.action_ref)
   THEN RAISE EXCEPTION 'fee cancel actual residue/zero charge evidence missing' USING ERRCODE='P8701';END IF;
  ELSE
   IF a.kind='PARTIAL_PAIRED_CLOSE' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_lot_slices z WHERE z.action_ref=a.action_ref AND z.lot_id=leg.lot_id AND z.tx_id=NEW.tx_id AND z.risk_before-z.risk_after=leg.risk_released AND z.fee_before-z.fee_after=leg.position_fee_released)
   OR a.kind='WHOLE_PAIRED_CLOSE' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_consumed_lots z WHERE z.action_ref=a.action_ref AND z.lot_id=leg.lot_id AND z.tx_id=NEW.tx_id)
   THEN RAISE EXCEPTION 'native fee exit lot lineage missing' USING ERRCODE='P8701';END IF;
   FOR recipient IN SELECT q FROM jsonb_array_elements(jsonb_build_array(convert_from(term.terms_bytes,'UTF8')::jsonb->'referral',convert_from(term.terms_bytes,'UTF8')::jsonb->'treasury')) q WHERE q<>'null'::jsonb LOOP
    IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z JOIN bitdx_v2_authority.atomic_fee_v1_recipients rr ON (z.release_ref,z.release_epoch,z.symbol,z.recipient_id,z.custody_ref,z.approval_digest)=(rr.release_ref,rr.release_epoch,rr.symbol,rr.recipient_id,rr.custody_ref,rr.approval_digest)
    WHERE z.action_ref=a.action_ref AND z.role=leg.role AND z.tx_id=NEW.tx_id AND (z.recipient_id,z.custody_ref,rr.approval_ref,encode(z.approval_digest,'hex'))=(recipient->>'recipientId',recipient->>'custodyRef',recipient->>'approvalRef',recipient->>'approvalSha256') AND rr.active AND rr.approved_until>clock_timestamp())
    THEN RAISE EXCEPTION 'exact close fee recipient posting/approval unavailable' USING ERRCODE='P8701';END IF;
   END LOOP;
   IF (SELECT coalesce(sum(z.amount_raw),0) FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z WHERE action_ref=a.action_ref AND role=leg.role AND kind='REFERRAL' AND tx_id=NEW.tx_id)<>leg.referral_raw
   OR (SELECT coalesce(sum(z.amount_raw),0) FROM bitdx_v2_authority.atomic_fee_v1_exit_fee_postings z WHERE action_ref=a.action_ref AND role=leg.role AND kind='TREASURY' AND tx_id=NEW.tx_id)<>leg.treasury_raw
   THEN RAISE EXCEPTION 'actual close fee posting conservation failed' USING ERRCODE='P8701';END IF;
  END IF;
 END LOOP;
 SELECT coalesce(sum(z.fee_raw),0)::bigint,coalesce(sum(z.referral_raw),0)::bigint,coalesce(sum(z.treasury_raw),0)::bigint INTO fee_sum,referral_sum,treasury_sum FROM bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts z WHERE z.action_ref=a.action_ref AND z.tx_id=NEW.tx_id;
 IF (e.fee_total_raw,e.referral_raw,e.treasury_raw) IS DISTINCT FROM (fee_sum,referral_sum,treasury_sum)
 THEN RAISE EXCEPTION 'native original aggregate fee differs from actual legs' USING ERRCODE='P8701';END IF;
 IF a.kind<>'CANCEL' THEN
  SELECT * INTO STRICT pool FROM bitdx_v2_authority.atomic_v3_clearing z WHERE (z.release_ref,z.release_epoch,z.symbol,z.version,z.principal_raw,z.surplus_raw)=(a.release_ref,a.release_epoch,a.symbol,e.pool_version_after,e.pool_principal_after,e.pool_surplus_after) AND z.active AND z.approved_until>clock_timestamp();
  PERFORM bitdx_v2_authority.atomic_fee_v1_check_clearing(pool);
 END IF;
 actual_book:=bitdx_v2_authority.atomic_fee_v1_book_image(a.release_ref,a.release_epoch,a.symbol,s.book_seq);actual_source:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(actual_book));
 IF (actual_book,actual_source) IS DISTINCT FROM (w.post_book_bytes,w.post_source_bytes)
 OR w.conservation_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_fee_v1_exit_conservation(a.action_ref,e.receipt_digest,NEW.tx_id,first_role)
 THEN RAISE EXCEPTION 'current fee exit native original proof/source mismatch' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER atomic_fee_v1_exit_commit AFTER INSERT ON bitdx_v2_authority.atomic_fee_v1_exit_inflight DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_exit_commit();

CREATE OR REPLACE FUNCTION bitdx_v2_authority.read_atomic_fee_v1_publication(rel text,ep bigint,book text,grant_gen bigint,grant_hash bytea,dispatch bigint)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $publication$
DECLARE g bitdx_v2_authority.atomic_fee_v1_publication_grants%ROWTYPE;o record;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_publication_caller' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on' OR octet_length(grant_hash) IS DISTINCT FROM 32 OR dispatch<1
 THEN RAISE EXCEPTION 'explicit fee publication role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.atomic_fee_v1_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol,z.grant_epoch,z.grant_digest)=(rel,ep,book,grant_gen,grant_hash) AND z.active AND z.expires_at>clock_timestamp();
 IF EXISTS(SELECT FROM bitdx_v2_authority.historical_release_outbox_v1 h WHERE h.lane='STOCK_FEE_V1' AND (h.release_ref,h.release_epoch,h.symbol,h.dispatch_no)=(rel,ep,book,dispatch))
 THEN RAISE EXCEPTION 'historical release publication requires separate authorized reader' USING ERRCODE='P8701';END IF;
 BEGIN
 SELECT * INTO STRICT o FROM (
 SELECT z.dispatch_no,z.destination,z.outer_digest,z.outcome_digest,z.event_digest,z.event_bytes FROM bitdx_v2_authority.atomic_fee_v1_outbox z WHERE (z.release_ref,z.release_epoch,z.symbol,z.dispatch_no,z.destination,z.grant_epoch)=(rel,ep,book,dispatch,g.destination,grant_gen)
 UNION ALL SELECT z.dispatch_no,z.destination,z.plan_digest,z.outcome_digest,z.event_digest,z.event_bytes FROM bitdx_v2_authority.atomic_fee_v1_exit_outbox z WHERE (z.release_ref,z.release_epoch,z.symbol,z.dispatch_no,z.destination,z.grant_epoch)=(rel,ep,book,dispatch,g.destination,grant_gen)) q;
 EXCEPTION WHEN no_data_found THEN RETURN NULL;WHEN too_many_rows THEN RAISE EXCEPTION 'fee dispatch identity collision' USING ERRCODE='P8701';END;
 RETURN jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'dispatchNo',o.dispatch_no,'destination',o.destination,
 'outerPlanSha256',encode(o.outer_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex'),'eventSha256',encode(o.event_digest,'hex'),'eventBytes',replace(encode(o.event_bytes,'base64'),chr(10),''));
END $publication$;

CREATE FUNCTION bitdx_v2_authority.read_atomic_fee_v1_exit(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,plan_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;a bitdx_v2_authority.atomic_fee_v1_exit_intake%ROWTYPE;
 e bitdx_v2_authority.atomic_fee_v1_exit_receipts%ROWTYPE;w bitdx_v2_authority.atomic_fee_v1_exit_witness%ROWTYPE;b bytea;src bytea;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_exit_recovery_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR octet_length(lease_hash) IS DISTINCT FROM 32 OR octet_length(plan_hash) IS DISTINCT FROM 32 THEN RAISE EXCEPTION 'fixed current fee exit recovery reader role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp();
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book) AND z.active AND z.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(x.release_ref,x.release_epoch,x.symbol) AND z.active AND z.approved_until>clock_timestamp()))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=book AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'current exclusive fee exit recovery scope unavailable' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_fee_v1_exit_intake z WHERE (z.release_ref,z.release_epoch,z.symbol,z.plan_digest)=(rel,ep,book,plan_hash);
 SELECT r.* INTO STRICT e FROM bitdx_v2_authority.atomic_fee_v1_exit_receipts r JOIN bitdx_v2_authority.atomic_fee_v1_exit_outbox o USING(action_ref)
 JOIN bitdx_v2_authority.atomic_v3_effect_identity g ON (g.effect_id,g.kind,g.tx_id)=(r.effect_id,'EXIT',r.tx_id)
 WHERE r.action_ref=a.action_ref AND (r.effect_id,r.plan_digest)=(a.effect_id,a.plan_digest) AND (o.plan_digest,o.outcome_digest,o.tx_id)=(r.plan_digest,r.receipt_digest,r.tx_id);
 SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_fee_v1_exit_witness z WHERE z.action_ref=a.action_ref AND (z.plan_digest,z.outcome_digest,z.tx_id)=(e.plan_digest,e.receipt_digest,e.tx_id);
 b:=bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,book,s.book_seq);src:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(b));
 IF least(s.approved_until,s.lease_expires_at)<=clock_timestamp() OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book) AND z.active AND z.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch,z.symbol)=(x.release_ref,x.release_epoch,x.symbol) AND z.active AND z.approved_until>clock_timestamp()))
 THEN RAISE EXCEPTION 'fee recovery scope expired before readback' USING ERRCODE='P8701';END IF;
 RETURN jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,
 'actionRef',a.action_ref,'effectId',a.effect_id,'kind',a.kind,'outerPlanSha256',encode(a.plan_digest,'hex'),'innerPlanSha256',encode(a.inner_digest,'hex'),'receiptSha256',encode(e.receipt_digest,'hex'),'receiptBytes',replace(encode(e.receipt_bytes,'base64'),chr(10),''),
 'conservationSha256',encode(w.conservation_digest,'hex'),'conservationBytes',replace(encode(w.conservation_bytes,'base64'),chr(10),''),
 'preSourceSequence',w.pre_source_seq,'preBookSequence',w.pre_book_seq,'preSourceSha256',encode(w.pre_source_digest,'hex'),'preBookSha256',encode(w.pre_book_digest,'hex'),
 'postSourceSequence',w.post_source_seq,'postBookSequence',w.post_book_seq,'postSourceSha256',encode(w.post_source_digest,'hex'),'postBookSha256',encode(w.post_book_digest,'hex'),
 'postSourceBytes',replace(encode(w.post_source_bytes,'base64'),chr(10),''),'postBookBytes',replace(encode(w.post_book_bytes,'base64'),chr(10),''),
 'currentSourceSequence',s.source_seq,'currentBookSequence',s.book_seq,'currentSourceSha256',encode(sha256(src),'hex'),'currentBookSha256',encode(sha256(b),'hex'));
END $read$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_atomic_fee_v1_exit(text,bigint,text,text,bigint,bytea,bytea) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.execute_atomic_fee_exit_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.claim_atomic_fee_v1_exit_effect(),bitdx_v2_authority.atomic_fee_v1_exit_leg(text,bigint,text,jsonb,text,boolean),bitdx_v2_authority.atomic_fee_v1_check_clearing(bitdx_v2_authority.atomic_v3_clearing) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_fee_v1_exit_capture_heads(bitdx_v2_authority.atomic_fee_v1_exit_intake,bitdx_v2_authority.atomic_fee_v1_terms,bitdx_v2_authority.atomic_fee_v1_terms),
 bitdx_v2_authority.atomic_fee_v1_exit_posting(text,bitdx_v2_authority.atomic_v3_exit_leg,bitdx_v2_authority.atomic_v3_exit_leg,text,bigint,bytea,bigint),
 bitdx_v2_authority.atomic_fee_v1_exit_credit(text,text,text),bitdx_v2_authority.atomic_fee_v1_exit_conservation(text,bytea,xid8,text),bitdx_v2_authority.check_atomic_fee_v1_exit_commit() FROM PUBLIC;
REVOKE ALL ON bitdx_v2_authority.atomic_fee_v1_exit_intake,bitdx_v2_authority.atomic_fee_v1_exit_inflight,bitdx_v2_authority.atomic_fee_v1_exit_receipts,bitdx_v2_authority.atomic_fee_v1_consumed_lots,bitdx_v2_authority.atomic_fee_v1_lot_slices,
 bitdx_v2_authority.atomic_fee_v1_exit_outbox,bitdx_v2_authority.atomic_fee_v1_exit_witness,bitdx_v2_authority.atomic_fee_v1_exit_leg_receipts,bitdx_v2_authority.atomic_fee_v1_exit_fee_postings,bitdx_v2_authority.atomic_fee_v1_exit_instruction_refs,bitdx_v2_authority.atomic_fee_v1_exit_recipient_witness FROM PUBLIC;
COMMIT;
