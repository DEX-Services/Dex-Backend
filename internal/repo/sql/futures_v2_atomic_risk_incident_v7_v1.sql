-- REVIEW ONLY. Actual native risk incident/receipt producer contract V7,
-- derived from actual dedicated stock V3/V5 and BI2X V4 source, matcher
-- evaluator dbf076685aef69fd8565d438566c30c754b19ff7 SHA7a98e17b...
-- Native ordinary close primitives are NOT forced/ADL settlement. This
-- source does not authorize new matching, liquidation, bankruptcy price,
-- actual ADL funding, reserve funding, grants, orders or moving money.
BEGIN;
DO $review_stop$ BEGIN RAISE EXCEPTION 'UNMOUNTED RISK V7: actual controlled forced/ADL settlement, residual/source and independent evidence producer mandatory' USING ERRCODE='P8701';END $review_stop$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- Immutable independently verified incident start and cap. Fixed cap uses
-- original start qty minus cumulative actual settled ADL; conservative local
-- interpretation, separately seal actual admin policy before any live use.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_incident(
 incident_id text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),
 lane text NOT NULL CHECK(lane IN('STOCK_NINE','BI2X_ONLY')),asset text NOT NULL CHECK(asset='BI2XUSD'),
 symbol text NOT NULL,debtor_owner text NOT NULL,debtor_lot_id text NOT NULL,debtor_side text NOT NULL CHECK(debtor_side IN('LONG','SHORT')),
 margin_mode text NOT NULL CHECK(margin_mode IN('ISOLATED','CROSS')),
 policy_ref text NOT NULL,policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),
 cap_approval_digest bytea NOT NULL CHECK(octet_length(cap_approval_digest)=32),
 cap_numerator bigint NOT NULL CHECK(cap_numerator>0),cap_denominator bigint NOT NULL CHECK(cap_denominator>=cap_numerator),
 initial_qty_raw bigint NOT NULL CHECK(initial_qty_raw>0),
 debtor_start_version bigint NOT NULL CHECK(debtor_start_version>0),debtor_start_digest bytea NOT NULL CHECK(octet_length(debtor_start_digest)=32),
 start_bytes bytea NOT NULL CHECK(octet_length(start_bytes) BETWEEN 1 AND 4194304),
 start_digest bytea NOT NULL UNIQUE CHECK(start_digest=sha256(start_bytes)),
 complete_start_roster_digest bytea NOT NULL CHECK(octet_length(complete_start_roster_digest)=32),
 trigger_snapshot_digest bytea NOT NULL CHECK(octet_length(trigger_snapshot_digest)=32),
 bankruptcy_fee_policy_digest bytea NOT NULL CHECK(octet_length(bankruptcy_fee_policy_digest)=32),
 effective_bankruptcy_rate bigint NOT NULL CHECK(effective_bankruptcy_rate BETWEEN 0 AND 100000000),
 deficit_ledger_ref text NOT NULL UNIQUE,
 independent_signer_ref text NOT NULL,signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),signature bytea NOT NULL CHECK(octet_length(signature)=64),
 decision_ms bigint NOT NULL CHECK(decision_ms>0),
 CHECK((lane='BI2X_ONLY' AND symbol='BI2X-BI2XUSD') OR(lane='STOCK_NINE' AND symbol IN('ADA-BI2XUSD','AVAX-BI2XUSD','BTC-BI2XUSD','DOGE-BI2XUSD','ETH-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','TAO-BI2XUSD','XRP-BI2XUSD')))
);
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_start_lot(
 incident_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_incident,
 lot_id text NOT NULL,owner_id text NOT NULL,side text NOT NULL CHECK(side IN('LONG','SHORT')),
 start_version bigint NOT NULL CHECK(start_version>0),start_qty_raw bigint NOT NULL CHECK(start_qty_raw>0),
 start_lot_digest bytea NOT NULL CHECK(octet_length(start_lot_digest)=32),
 independently_verified_start_proof bytea NOT NULL CHECK(octet_length(independently_verified_start_proof)=32),
 custody_ref text NOT NULL,funding_ref text NOT NULL,funding_digest bytea NOT NULL CHECK(octet_length(funding_digest)=32),
 cap_qty_raw bigint NOT NULL CHECK(cap_qty_raw>=0 AND cap_qty_raw<=start_qty_raw),
 PRIMARY KEY(incident_id,lot_id)
);
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_head(
 incident_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_incident,sequence bigint NOT NULL CHECK(sequence>=0),
 remaining_qty_raw bigint NOT NULL CHECK(remaining_qty_raw>=0),
 actual_trading_deficit_raw numeric(38,0) NOT NULL CHECK(actual_trading_deficit_raw>=0),
 unpaid_fee_raw numeric(38,0) NOT NULL CHECK(unpaid_fee_raw>=0),
 cumulative_coverage_raw numeric(38,0) NOT NULL CHECK(cumulative_coverage_raw>=0),
 completion_digest bytea CHECK(completion_digest IS NULL OR octet_length(completion_digest)=32),
 source_seq bigint NOT NULL CHECK(source_seq>0),source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),
 book_seq bigint NOT NULL CHECK(book_seq>0),book_digest bytea NOT NULL CHECK(octet_length(book_digest)=32),
 last_receipt_digest bytea CHECK(last_receipt_digest IS NULL OR octet_length(last_receipt_digest)=32),
 CHECK((sequence=0 AND last_receipt_digest IS NULL AND completion_digest IS NULL) OR(sequence>0 AND last_receipt_digest IS NOT NULL))
);
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_consumed(
 incident_id text NOT NULL,lot_id text NOT NULL,total_qty_raw bigint NOT NULL CHECK(total_qty_raw>=0),
 last_version bigint NOT NULL CHECK(last_version>0),terminal_receipt_digest bytea CHECK(terminal_receipt_digest IS NULL OR octet_length(terminal_receipt_digest)=32),
 PRIMARY KEY(incident_id,lot_id),FOREIGN KEY(incident_id,lot_id) REFERENCES bitdx_v2_authority.atomic_risk_v1_start_lot
);
-- Actual prefunded reserve must have distinct new approved global funding
-- lane STOCK_RISK_RESERVE or BI2X_RISK_RESERVE. Existing global claim CHECK
-- has no such labels; this row therefore cannot be admitted present source.
-- Deliberately do not borrow ordinary clearing or any trader custody.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_reserve_custody(
 reserve_ref text PRIMARY KEY,release_ref text NOT NULL,release_epoch bigint NOT NULL,lane text NOT NULL CHECK(lane IN('STOCK_RISK_RESERVE','BI2X_RISK_RESERVE')),
 symbol text NOT NULL,asset text NOT NULL CHECK(asset='BI2XUSD'),owner_id text NOT NULL UNIQUE,
 funding_ref text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.dedicated_funding_claim_v1,
 funding_digest bytea NOT NULL UNIQUE CHECK(octet_length(funding_digest)=32),custody_source_digest bytea NOT NULL UNIQUE CHECK(octet_length(custody_source_digest)=32),
 approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),approved_until timestamptz NOT NULL,active boolean NOT NULL,
 funded_raw numeric(38,0) NOT NULL CHECK(funded_raw>0),available_raw numeric(38,0) NOT NULL CHECK(available_raw>=0),spent_raw numeric(38,0) NOT NULL CHECK(spent_raw>=0),
 revision bigint NOT NULL CHECK(revision>0),CHECK(available_raw+spent_raw=funded_raw),
 CHECK((lane='BI2X_RISK_RESERVE' AND symbol='BI2X-BI2XUSD') OR(lane='STOCK_RISK_RESERVE' AND symbol IN('ADA-BI2XUSD','AVAX-BI2XUSD','BTC-BI2XUSD','DOGE-BI2XUSD','ETH-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','TAO-BI2XUSD','XRP-BI2XUSD')))
);
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_reserve_digest(r bitdx_v2_authority.atomic_risk_v1_reserve_custody) RETURNS bytea
 LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $hash$
 SELECT sha256(convert_to(to_jsonb(r)::text,'UTF8'))
$hash$;
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_reserve_guard() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE f bitdx_v2_authority.dedicated_funding_claim_v1%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'separate reserve never deletes' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT f FROM bitdx_v2_authority.dedicated_funding_claim_v1 q WHERE (q.funding_ref,q.funding_digest,q.custody_source_digest,q.lane,q.release_ref,q.release_epoch,q.owner_id,q.asset,q.custody_ref)
 =(NEW.funding_ref,NEW.funding_digest,NEW.custody_source_digest,NEW.lane,NEW.release_ref,NEW.release_epoch,NEW.owner_id,NEW.asset,NEW.reserve_ref);
 IF TG_OP='INSERT' THEN
  IF NEW.revision<>1 OR NEW.funded_raw<>f.funded_raw OR NEW.available_raw<>f.funded_raw OR NEW.spent_raw<>0 OR NOT NEW.active OR NEW.approved_until<=clock_timestamp() OR f.enrollment_expires_at<=clock_timestamp()
  THEN RAISE EXCEPTION 'reserve begins only from separately verified actual prefunding' USING ERRCODE='P8702';END IF;
 ELSE
  IF (to_jsonb(NEW)-'active'-'available_raw'-'spent_raw'-'revision') IS DISTINCT FROM(to_jsonb(OLD)-'active'-'available_raw'-'spent_raw'-'revision') OR NEW.active AND NOT OLD.active
  THEN RAISE EXCEPTION 'reserve original funding and policy immutable' USING ERRCODE='P8701';END IF;
  IF (NEW.available_raw,NEW.spent_raw,NEW.revision) IS DISTINCT FROM(OLD.available_raw,OLD.spent_raw,OLD.revision)
  AND (session_user<>'bitdx_futures_v7_risk_native_executor' OR NEW.revision<>OLD.revision+1 OR NEW.available_raw>=OLD.available_raw OR NEW.spent_raw<=OLD.spent_raw OR NOT OLD.active OR OLD.approved_until<=clock_timestamp())
  THEN RAISE EXCEPTION 'only actual controlled reserve draw may mutate' USING ERRCODE='P8701';END IF;
 END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_reserve_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_reserve_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_reserve_guard();
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_incident_reserve(
 incident_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_incident,
 reserve_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_reserve_custody,
 approved_max_raw numeric(38,0) NOT NULL CHECK(approved_max_raw>0),
 original_approval_digest bytea NOT NULL CHECK(octet_length(original_approval_digest)=32),
 original_reserve_version bigint NOT NULL CHECK(original_reserve_version>0),
 original_reserve_digest bytea NOT NULL CHECK(octet_length(original_reserve_digest)=32)
);
CREATE TRIGGER atomic_risk_v1_incident_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_incident FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_start_lot_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_start_lot FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_incident_reserve_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_incident_reserve FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Separately externally authenticated fixed exact native action approval.
-- Actual mark/source/checkpoint/lease/role, current complete rank and actual
-- effect plan independently verified before native physical executor.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_effect_admission(
 effect_id text PRIMARY KEY,incident_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_incident,
 kind text NOT NULL CHECK(kind IN('LIQUIDATION','LIQUIDATION_COMPLETE','ADL','RESERVE')),
 expected_sequence bigint NOT NULL CHECK(expected_sequence>=0),
 expected_remaining_raw bigint NOT NULL CHECK(expected_remaining_raw>=0),
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 source_seq bigint NOT NULL CHECK(source_seq>0),source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),
 book_seq bigint NOT NULL CHECK(book_seq>0),book_digest bytea NOT NULL CHECK(octet_length(book_digest)=32),checkpoint_ref text NOT NULL,authority_ref text NOT NULL,authority_digest bytea NOT NULL CHECK(octet_length(authority_digest)=32),
 mark_proof_digest bytea NOT NULL CHECK(octet_length(mark_proof_digest)=32),mark_frame_digest bytea NOT NULL CHECK(octet_length(mark_frame_digest)=32),
 mark_price_raw bigint NOT NULL CHECK(mark_price_raw>0),maintenance_rate bigint NOT NULL CHECK(maintenance_rate BETWEEN 1 AND 99999999),mark_source_ms bigint NOT NULL CHECK(mark_source_ms>0),mark_observed_ms bigint NOT NULL CHECK(mark_observed_ms>=mark_source_ms),mark_expires_ms bigint NOT NULL CHECK(mark_expires_ms>mark_observed_ms AND mark_expires_ms-mark_source_ms<=4000),
 policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),
 execution_price_mode text CHECK(execution_price_mode IN('APPROVED_MATCHED_LIQUIDATION','ALLOCATED_BANKRUPTCY')),
 execution_price_policy_digest bytea CHECK(execution_price_policy_digest IS NULL OR octet_length(execution_price_policy_digest)=32),
 execution_price_proof_digest bytea CHECK(execution_price_proof_digest IS NULL OR octet_length(execution_price_proof_digest)=32),
 execution_price_bounds_digest bytea CHECK(execution_price_bounds_digest IS NULL OR octet_length(execution_price_bounds_digest)=32),
 approved_execution_price bigint CHECK(approved_execution_price>0),execution_tick_raw bigint CHECK(execution_tick_raw>0),execution_min_raw bigint CHECK(execution_min_raw>0),execution_max_raw bigint CHECK(execution_max_raw>=execution_min_raw),
 execution_exhaustion_digest bytea CHECK(execution_exhaustion_digest IS NULL OR (kind='RESERVE' AND octet_length(execution_exhaustion_digest)=32)),
 CHECK((kind IN('ADL','LIQUIDATION') AND execution_price_mode IS NOT NULL AND execution_price_policy_digest IS NOT NULL AND execution_price_proof_digest IS NOT NULL AND execution_price_bounds_digest IS NOT NULL
 AND approved_execution_price IS NOT NULL AND execution_tick_raw IS NOT NULL AND execution_min_raw IS NOT NULL AND execution_max_raw IS NOT NULL AND approved_execution_price BETWEEN execution_min_raw AND execution_max_raw AND mod(approved_execution_price,execution_tick_raw)=0
 AND execution_price_mode=CASE WHEN kind='ADL' THEN 'ALLOCATED_BANKRUPTCY' ELSE 'APPROVED_MATCHED_LIQUIDATION' END)
 OR(kind IN('RESERVE','LIQUIDATION_COMPLETE') AND execution_price_mode IS NULL AND execution_price_policy_digest IS NULL AND execution_price_proof_digest IS NULL AND execution_price_bounds_digest IS NULL AND approved_execution_price IS NULL AND execution_tick_raw IS NULL AND execution_min_raw IS NULL AND execution_max_raw IS NULL)),
 bankruptcy_fee_policy_digest bytea CHECK(bankruptcy_fee_policy_digest IS NULL OR octet_length(bankruptcy_fee_policy_digest)=32),effective_bankruptcy_rate bigint CHECK(effective_bankruptcy_rate BETWEEN 0 AND 100000000),
 CHECK((kind IN('LIQUIDATION','ADL') AND bankruptcy_fee_policy_digest IS NOT NULL AND effective_bankruptcy_rate IS NOT NULL) OR(kind IN('LIQUIDATION_COMPLETE','RESERVE') AND bankruptcy_fee_policy_digest IS NULL AND effective_bankruptcy_rate IS NULL)),
 approval_bytes bytea NOT NULL CHECK(octet_length(approval_bytes) BETWEEN 1 AND 16384),approval_digest bytea NOT NULL CHECK(approval_digest=sha256(approval_bytes)),
 approval_signer_ref text NOT NULL,approval_key_digest bytea NOT NULL CHECK(octet_length(approval_key_digest)=32),approval_signature bytea NOT NULL CHECK(octet_length(approval_signature)=64),
 rank_bytes bytea CHECK(rank_bytes IS NULL OR octet_length(rank_bytes) BETWEEN 1 AND 4194304),rank_digest bytea CHECK(rank_digest IS NULL OR rank_digest=sha256(rank_bytes)),
 rank_proof_digest bytea CHECK(rank_proof_digest IS NULL OR octet_length(rank_proof_digest)=32),
 independently_verified_eligible_lot text,independently_verified_eligible_version bigint,
 approved_max_qty_raw bigint NOT NULL CHECK(approved_max_qty_raw>=0),approved_max_trading_coverage_raw numeric(38,0) NOT NULL CHECK(approved_max_trading_coverage_raw>=0),
 approved_until timestamptz NOT NULL,
 CHECK((kind IN('ADL','RESERVE'))=(rank_bytes IS NOT NULL)),
 CHECK((rank_bytes IS NULL AND rank_digest IS NULL AND rank_proof_digest IS NULL) OR(rank_bytes IS NOT NULL AND rank_digest IS NOT NULL AND rank_proof_digest IS NOT NULL)),
 CHECK((kind='ADL' AND independently_verified_eligible_lot IS NOT NULL AND independently_verified_eligible_version>0) OR(kind<>'ADL' AND independently_verified_eligible_lot IS NULL AND independently_verified_eligible_version IS NULL))
);
CREATE TRIGGER atomic_risk_v1_admission_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_effect_admission FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Native physical BEFORE capture. Actual future common scope lock/custody
-- lock and fixed forced execution entry point needed; never use caller
-- supplied old state as actual before. These rows are not externally insertable.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_capture(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_effect_admission,
 incident_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_incident,tx_id xid8 NOT NULL UNIQUE,
 current_mark_policy_proof bytea NOT NULL CHECK(octet_length(current_mark_policy_proof)=32),
 before_debtor bytea NOT NULL CHECK(octet_length(before_debtor) BETWEEN 1 AND 8192),before_debtor_digest bytea NOT NULL CHECK(before_debtor_digest=sha256(before_debtor)),
 before_eligible bytea CHECK(before_eligible IS NULL OR octet_length(before_eligible) BETWEEN 1 AND 8192),before_eligible_digest bytea CHECK(before_eligible_digest IS NULL OR before_eligible_digest=sha256(before_eligible)),
 before_reserve bytea CHECK(before_reserve IS NULL OR octet_length(before_reserve) BETWEEN 1 AND 8192),before_reserve_digest bytea CHECK(before_reserve_digest IS NULL OR before_reserve_digest=sha256(before_reserve)),
 capture_ms bigint NOT NULL CHECK(capture_ms>0),
 CHECK((before_eligible IS NULL)=(before_eligible_digest IS NULL)),CHECK((before_reserve IS NULL)=(before_reserve_digest IS NULL))
);
-- New actual native forced lot slices/terminal lineage, deliberately not
-- ordinary voluntary exit tables. Existing ordinary live_lots/source
-- projections must be extended/exclusive before this physical writer is mounted.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_lot_slice(
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_capture,leg text NOT NULL CHECK(leg IN('DEBTOR','ELIGIBLE')),
 lane text NOT NULL,release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,owner_id text NOT NULL,lot_id text NOT NULL,
 before_version bigint NOT NULL CHECK(before_version>0),after_version bigint NOT NULL CHECK(after_version=before_version+1),
 before_qty bigint NOT NULL CHECK(before_qty>0),after_qty bigint NOT NULL CHECK(after_qty>=0 AND after_qty<before_qty),
 before_basis numeric(38,0) NOT NULL CHECK(before_basis>0),after_basis numeric(38,0) NOT NULL CHECK(after_basis>=0 AND after_basis<before_basis),
 before_risk bigint NOT NULL CHECK(before_risk>0),after_risk bigint NOT NULL CHECK(after_risk>=0 AND after_risk<before_risk),
 before_fee bigint NOT NULL CHECK(before_fee>=0),after_fee bigint NOT NULL CHECK(after_fee BETWEEN 0 AND before_fee),
 actual_after_lot_bytes bytea NOT NULL CHECK(octet_length(actual_after_lot_bytes) BETWEEN 1 AND 8192),actual_after_lot_digest bytea NOT NULL CHECK(actual_after_lot_digest=sha256(actual_after_lot_bytes)),
 terminal_proof_digest bytea CHECK(terminal_proof_digest IS NULL OR octet_length(terminal_proof_digest)=32),tx_id xid8 NOT NULL,
 PRIMARY KEY(effect_id,leg),UNIQUE(lane,release_ref,release_epoch,lot_id,after_version),
 CHECK((after_qty=0 AND after_basis=0 AND after_risk=0 AND after_fee=0 AND terminal_proof_digest IS NOT NULL)
 OR(after_qty>0 AND after_basis>0 AND after_risk>0 AND terminal_proof_digest IS NULL)),
 CHECK((before_basis-after_basis)=CASE WHEN after_qty=0 THEN before_basis ELSE div(before_basis*(before_qty-after_qty),before_qty) END),
 CHECK((before_risk-after_risk)::numeric=CASE WHEN after_qty=0 THEN before_risk::numeric ELSE div(before_risk::numeric*(before_qty-after_qty),before_qty) END),
 CHECK((before_fee-after_fee)::numeric=CASE WHEN after_qty=0 THEN before_fee::numeric ELSE div(before_fee::numeric*(before_qty-after_qty),before_qty) END)
);
-- Native actual funded postings. No prospective P&L/match/offer considered
-- coverage; all actual debit/credit/fee classes separate, actual custody
-- CAS and actual independently authenticated settlement approval mandatory.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_cash_fact(
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_capture,leg text NOT NULL CHECK(leg IN('DEBTOR','ELIGIBLE','RESERVE')),
 owner_id text NOT NULL,custody_ref text NOT NULL,funding_ref text NOT NULL,funding_digest bytea NOT NULL CHECK(octet_length(funding_digest)=32),
 before_version bigint NOT NULL CHECK(before_version>0),after_version bigint NOT NULL CHECK(after_version=before_version+1),
 before_digest bytea NOT NULL CHECK(octet_length(before_digest)=32),after_digest bytea NOT NULL CHECK(octet_length(after_digest)=32 AND after_digest<>before_digest),
 before_total numeric(38,0) NOT NULL CHECK(before_total>=0),after_total numeric(38,0) NOT NULL CHECK(after_total>=0),
 before_held numeric(38,0) NOT NULL CHECK(before_held BETWEEN 0 AND before_total),after_held numeric(38,0) NOT NULL CHECK(after_held BETWEEN 0 AND after_total),
 actual_trading_debit numeric(38,0) NOT NULL CHECK(actual_trading_debit>=0),actual_trading_credit numeric(38,0) NOT NULL CHECK(actual_trading_credit>=0),
 actual_fee_paid numeric(38,0) NOT NULL CHECK(actual_fee_paid>=0),actual_fee_unpaid numeric(38,0) NOT NULL CHECK(actual_fee_unpaid>=0),
 actual_coverage_debit numeric(38,0) NOT NULL CHECK(actual_coverage_debit>=0),
 actual_native_posting_bytes bytea NOT NULL CHECK(octet_length(actual_native_posting_bytes) BETWEEN 1 AND 16384),
 actual_native_posting_digest bytea NOT NULL UNIQUE CHECK(actual_native_posting_digest=sha256(actual_native_posting_bytes)),
 tx_id xid8 NOT NULL,PRIMARY KEY(effect_id,leg),
 CHECK(after_total=before_total+actual_trading_credit-actual_trading_debit-actual_fee_paid-actual_coverage_debit)
);
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_coverage_fact(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_capture,
 leg text NOT NULL CHECK(leg IN('ELIGIBLE','RESERVE')),deficit_ledger_ref text NOT NULL,
 actual_credit_before numeric(38,0) NOT NULL CHECK(actual_credit_before>=0),actual_credit_after numeric(38,0) NOT NULL CHECK(actual_credit_after>actual_credit_before),
 actual_amount numeric(38,0) NOT NULL CHECK(actual_amount>0 AND actual_credit_after=actual_credit_before+actual_amount),
 original_posting_digest bytea NOT NULL UNIQUE CHECK(octet_length(original_posting_digest)=32),
 tx_id xid8 NOT NULL,FOREIGN KEY(effect_id,leg) REFERENCES bitdx_v2_authority.atomic_risk_v1_cash_fact
);
-- Only future actual native forced transaction can supply physical facts.
-- A caller cannot construct success by writing a plan or hashing itself.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_native_effect(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_capture,
 tx_id xid8 NOT NULL UNIQUE,actual_qty bigint NOT NULL CHECK(actual_qty>=0),actual_execution_price bigint NOT NULL CHECK(actual_execution_price>=0),
 actual_trading_loss_raw numeric(38,0) NOT NULL CHECK(actual_trading_loss_raw>=0),
 actual_debtor_paid_raw numeric(38,0) NOT NULL CHECK(actual_debtor_paid_raw>=0 AND actual_debtor_paid_raw<=actual_trading_loss_raw),
 actual_trading_deficit_added numeric(38,0) NOT NULL CHECK(actual_trading_deficit_added=actual_trading_loss_raw-actual_debtor_paid_raw),
 actual_trading_covered numeric(38,0) NOT NULL CHECK(actual_trading_covered>=0),
 actual_unpaid_fee_added numeric(38,0) NOT NULL CHECK(actual_unpaid_fee_added>=0),
 actual_completion_proof bytea CHECK(actual_completion_proof IS NULL OR octet_length(actual_completion_proof)=32),
 actual_source_post_seq bigint NOT NULL CHECK(actual_source_post_seq>0),actual_source_post_digest bytea NOT NULL CHECK(octet_length(actual_source_post_digest)=32),
 actual_book_post_seq bigint NOT NULL CHECK(actual_book_post_seq>0),actual_book_post_digest bytea NOT NULL CHECK(octet_length(actual_book_post_digest)=32),
 actual_native_facts_bytes bytea NOT NULL CHECK(octet_length(actual_native_facts_bytes) BETWEEN 1 AND 65536),
 actual_native_facts_digest bytea NOT NULL UNIQUE CHECK(actual_native_facts_digest=sha256(actual_native_facts_bytes)),
 actual_native_source_witness_digest bytea NOT NULL UNIQUE CHECK(octet_length(actual_native_source_witness_digest)=32)
);
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_original_receipt(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_native_effect,incident_id text NOT NULL REFERENCES bitdx_v2_authority.atomic_risk_v1_incident,
 sequence bigint NOT NULL CHECK(sequence>0),kind text NOT NULL CHECK(kind IN('LIQUIDATION','LIQUIDATION_COMPLETE','ADL','RESERVE')),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 32768),original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),
 native_facts_digest bytea NOT NULL UNIQUE CHECK(octet_length(native_facts_digest)=32),same_xid_witness_bytes bytea NOT NULL CHECK(octet_length(same_xid_witness_bytes) BETWEEN 1 AND 8192),same_xid_witness_digest bytea NOT NULL UNIQUE CHECK(same_xid_witness_digest=sha256(same_xid_witness_bytes)),
 tx_id xid8 NOT NULL UNIQUE,UNIQUE(incident_id,sequence)
);
CREATE TRIGGER atomic_risk_v1_capture_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_capture FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_slice_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_lot_slice FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_cash_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_cash_fact FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_coverage_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_coverage_fact FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_native_effect_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_native_effect FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_original_receipt_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_original_receipt FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Exact actual physical current custody read by approved dedicated native
-- lane, never public legacy wallet/ordinary clearing/fee recipient.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_current_custody(lane_arg text,rel text,ep bigint,acct text) RETURNS jsonb
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $actual$
DECLARE c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;b bitdx_v2_authority.bi2x_atomic_v4_custody%ROWTYPE;f bitdx_v2_authority.dedicated_funding_claim_v1%ROWTYPE;
BEGIN
 IF lane_arg='STOCK_NINE' THEN
  SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id,x.asset)=(rel,ep,acct,'BI2XUSD');
  SELECT * INTO STRICT f FROM bitdx_v2_authority.dedicated_funding_claim_v1 x WHERE(x.funding_ref,x.custody_ref,x.release_ref,x.release_epoch,x.owner_id,x.lane)=(c.independent_funding_evidence_ref,c.custody_ref,rel,ep,acct,lane_arg);
  RETURN jsonb_build_object('OwnerID',acct,'CustodyRef',c.custody_ref,'FundingEvidenceRef',f.funding_ref,'FundingSHA256',encode(f.funding_digest,'hex'),'CustodySHA256',encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),'TotalRaw',c.total_raw::text,'HeldRaw',c.held_raw::text,'Version',c.revision);
 ELSIF lane_arg='BI2X_ONLY' THEN
  SELECT * INTO STRICT b FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id,x.asset)=(rel,ep,acct,'BI2XUSD');
  SELECT * INTO STRICT f FROM bitdx_v2_authority.dedicated_funding_claim_v1 x WHERE(x.funding_ref,x.custody_ref,x.release_ref,x.release_epoch,x.owner_id,x.lane)=(b.independent_funding_evidence_ref,b.custody_ref,rel,ep,acct,lane_arg);
  RETURN jsonb_build_object('OwnerID',acct,'CustodyRef',b.custody_ref,'FundingEvidenceRef',f.funding_ref,'FundingSHA256',encode(f.funding_digest,'hex'),'CustodySHA256',encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(b),'hex'),'TotalRaw',b.total_raw::text,'HeldRaw',b.held_raw::text,'Version',b.revision);
 END IF;
 RAISE EXCEPTION 'actual dedicated risk custody partition required' USING ERRCODE='P8701';
END $actual$;
-- Current native physical lot lineage. Initial current ordinary residual
-- from exact existing dedicated sources; new V7 risk slices must become
-- part of actual common live-lot/source projections before mounting.
-- This source deliberately refuses Cross until actual V6 native producer.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_current_lot(lane_arg text,rel text,ep bigint,sym text,acct text,lid text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $actual$
DECLARE doc jsonb;residual jsonb;z bitdx_v2_authority.atomic_risk_v1_lot_slice%ROWTYPE;custody jsonb;
BEGIN
 custody:=bitdx_v2_authority.atomic_risk_v1_current_custody(lane_arg,rel,ep,acct);
 IF lane_arg='STOCK_NINE' THEN
  SELECT jsonb_build_object('ID',l.lot_id,'OwnerID',l.owner_id,'Symbol',l.symbol,'Side',l.side,'Mode','ISOLATED','PolicyRef',o.policy_ref,'PolicySHA256',encode(o.policy_digest,'hex'),
   'LotSHA256',encode(sha256(convert_to(to_jsonb(l)::text,'UTF8')),'hex'),'EntryNotionalRaw',l.entry_notional_raw::text,'Version',l.version,'QtyRaw',l.qty_raw,'RiskRaw',l.risk_raw,'FeeRaw',l.fee_raw,'TerminalProofSHA256','')
   INTO STRICT doc FROM bitdx_v2_authority.atomic_v3_live_lots l JOIN bitdx_v2_authority.atomic_v3_orders o ON o.order_id=l.origin_order_id
   WHERE(l.release_ref,l.release_epoch,l.symbol,l.owner_id,l.lot_id)=(rel,ep,sym,acct,lid);
 ELSIF lane_arg='BI2X_ONLY' THEN
  SELECT jsonb_build_object('ID',l.lot_id,'OwnerID',l.owner_id,'Symbol',l.symbol,'Side',l.side,'Mode','ISOLATED','PolicyRef',o.policy_ref,'PolicySHA256',encode(o.policy_digest,'hex'),
   'LotSHA256',encode(sha256(convert_to(to_jsonb(l)::text,'UTF8')),'hex'),'EntryNotionalRaw',l.entry_notional_raw::text,'Version',l.version,'QtyRaw',l.qty_raw,'RiskRaw',l.risk_raw,'FeeRaw',l.fee_raw,'TerminalProofSHA256','')
   INTO STRICT doc FROM bitdx_v2_authority.bi2x_atomic_v4_live_lots l JOIN bitdx_v2_authority.bi2x_atomic_v4_orders o ON o.order_id=l.origin_order_id
   WHERE(l.release_ref,l.release_epoch,l.symbol,l.owner_id,l.lot_id)=(rel,ep,sym,acct,lid);
 ELSE RAISE EXCEPTION 'actual risk lot lane unavailable' USING ERRCODE='P8701';END IF;
 SELECT * INTO z FROM bitdx_v2_authority.atomic_risk_v1_lot_slice x WHERE(x.lane,x.release_ref,x.release_epoch,x.symbol,x.owner_id,x.lot_id)=(lane_arg,rel,ep,sym,acct,lid) ORDER BY x.after_version DESC LIMIT 1;
 IF FOUND THEN
  -- Controlled V7 integration must maintain this exact common residual
  -- chain. If ordinary source advanced independently beyond first V7 base,
  -- ambiguous mixed native versions refuse; no old close inferred.
  IF (doc->>'Version')::bigint<>(SELECT min(x.before_version) FROM bitdx_v2_authority.atomic_risk_v1_lot_slice x WHERE(x.lane,x.release_ref,x.release_epoch,x.lot_id)=(lane_arg,rel,ep,lid))
  THEN RAISE EXCEPTION 'ordinary and forced residual lineage requires integrated common source' USING ERRCODE='P8701';END IF;
  residual:=convert_from(z.actual_after_lot_bytes,'UTF8')::jsonb;
  IF (residual->>'ID',residual->>'OwnerID',residual->>'Symbol',residual->>'Side',residual->>'Mode',residual->>'PolicyRef',residual->>'PolicySHA256')
  IS DISTINCT FROM(doc->>'ID',doc->>'OwnerID',doc->>'Symbol',doc->>'Side',doc->>'Mode',doc->>'PolicyRef',doc->>'PolicySHA256')
  OR (residual->>'Version',residual->>'QtyRaw',residual->>'EntryNotionalRaw',residual->>'RiskRaw',residual->>'FeeRaw',residual->>'TerminalProofSHA256')
  IS DISTINCT FROM(z.after_version::text,z.after_qty::text,z.after_basis::text,z.after_risk::text,z.after_fee::text,coalesce(encode(z.terminal_proof_digest,'hex'),''))
  THEN RAISE EXCEPTION 'actual forced residual physical lineage mismatch' USING ERRCODE='P8701';END IF;
  doc:=residual-'Custody';
 END IF;
 RETURN doc||jsonb_build_object('Custody',custody);
END $actual$;
-- Separately approved common lane revision fence. Existing stock/fee/BI2X
-- writers/readers must be jointly extended to take this gate before scope
-- locks or refuse the newly admitted V7 lane. Not mounted or created live.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_lane_gate(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,lane text NOT NULL CHECK(lane IN('STOCK_NINE','BI2X_ONLY')),
 approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),approved_until timestamptz NOT NULL,active boolean NOT NULL,
 revision bigint NOT NULL CHECK(revision>0),lock_xid xid8,
 PRIMARY KEY(release_ref,release_epoch,lane)
);
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_gate_guard() RETURNS trigger LANGUAGE plpgsql
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR (to_jsonb(NEW)-'active'-'revision'-'lock_xid') IS DISTINCT FROM(to_jsonb(OLD)-'active'-'revision'-'lock_xid') OR NEW.active AND NOT OLD.active
 THEN RAISE EXCEPTION 'V7 native gate approval immutable' USING ERRCODE='P8701';END IF;
 IF (NEW.revision,NEW.lock_xid) IS DISTINCT FROM(OLD.revision,OLD.lock_xid)
 AND(session_user NOT IN('bitdx_futures_v7_risk_native_executor','bitdx_futures_v7_risk_admitter') OR NEW.revision<>OLD.revision+1 OR NEW.lock_xid<>pg_current_xact_id() OR NOT NEW.active OR NEW.approved_until<=clock_timestamp())
 THEN RAISE EXCEPTION 'actual V7 common lock revision required' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_lane_gate_guard BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_lane_gate FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_gate_guard();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_lock_scope(rel text,ep bigint,lane_arg text,sym text,writer text,gen bigint,lease_hash bytea) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $scope$
BEGIN
 IF session_user NOT IN('bitdx_futures_v7_risk_native_executor','bitdx_futures_v7_risk_admitter') OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'fixed independently authorized V7 native lane required' USING ERRCODE='P8701';END IF;
 IF lane_arg='BI2X_ONLY' THEN PERFORM bitdx_v2_authority.lock_bi2x_atomic_lane_v4();END IF;
 IF lane_arg='STOCK_NINE' THEN
  -- Current fee V5 has a persistent release-wide membership and own
  -- fee residual/receipt/source role. Do not treat shared stock rows as
  -- zero-fee. Lock membership against concurrent installation before
  -- current risk lane revision; final integrated lock order mandatory.
  LOCK TABLE bitdx_v2_authority.atomic_fee_v1_scope IN SHARE MODE;
  IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope q WHERE(q.release_ref,q.release_epoch)=(rel,ep))
  THEN RAISE EXCEPTION 'actual fee V5 stock release excluded from V7 isolated zero-lane source' USING ERRCODE='P8701';END IF;
 END IF;
 UPDATE bitdx_v2_authority.atomic_risk_v1_lane_gate q SET revision=revision+1,lock_xid=pg_current_xact_id()
 WHERE(q.release_ref,q.release_epoch,q.lane)=(rel,ep,lane_arg) AND q.active AND q.approved_until>clock_timestamp() AND q.revision<9223372036854775807;
 IF NOT FOUND THEN RAISE EXCEPTION 'V7 independent common gate unavailable' USING ERRCODE='P8701';END IF;
 IF lane_arg='STOCK_NINE' THEN
  PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope q WHERE(q.release_ref,q.release_epoch)=(rel,ep) ORDER BY q.symbol COLLATE "C" FOR UPDATE;
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope q WHERE(q.release_ref,q.release_epoch,q.symbol,q.writer_id,q.generation,q.token_digest)=(rel,ep,sym,writer,gen,lease_hash)
  AND q.active AND least(q.approved_until,q.lease_expires_at)>clock_timestamp()) OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 q WHERE q.symbol=sym AND q.active AND least(q.approved_until,q.lease_expires_at)>clock_timestamp())
  THEN RAISE EXCEPTION 'actual current stock risk lease/old held exclusion required' USING ERRCODE='P8701';END IF;
 ELSIF lane_arg='BI2X_ONLY' AND sym='BI2X-BI2XUSD' THEN
  PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_scope q WHERE(q.release_ref,q.release_epoch,q.symbol,q.writer_id,q.generation,q.token_digest)=(rel,ep,sym,writer,gen,lease_hash)
  AND q.active AND least(q.approved_until,q.lease_expires_at)>clock_timestamp() FOR UPDATE;
  IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 q WHERE q.symbol=sym AND q.active AND least(q.approved_until,q.lease_expires_at)>clock_timestamp())
  THEN RAISE EXCEPTION 'actual current singleton risk lease/old held exclusion required' USING ERRCODE='P8701';END IF;
 ELSE RAISE EXCEPTION 'V7 exact physical risk lane required' USING ERRCODE='P8701';END IF;
END $scope$;
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_scope_current(i bitdx_v2_authority.atomic_risk_v1_incident,e bitdx_v2_authority.atomic_risk_v1_effect_admission,post boolean,seq_arg bigint,book_arg bigint)
 RETURNS boolean LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $scope$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_lane_gate z WHERE(z.release_ref,z.release_epoch,z.lane)=(i.release_ref,i.release_epoch,i.lane) AND z.active AND z.approved_until>clock_timestamp() AND z.lock_xid=pg_current_xact_id_if_assigned())
 THEN RETURN false;END IF;
 IF i.lane='STOCK_NINE' THEN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope q WHERE(q.release_ref,q.release_epoch)=(i.release_ref,i.release_epoch)) THEN RETURN false;END IF;
 RETURN EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope s WHERE(s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest,s.source_seq,s.book_seq)
 =(i.release_ref,i.release_epoch,i.symbol,e.writer_id,e.generation,e.lease_digest,seq_arg,book_arg) AND s.independent_release_approval_ref=e.authority_ref AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp());
 ELSE RETURN EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_scope s WHERE(s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest,s.source_seq,s.book_seq)
 =(i.release_ref,i.release_epoch,i.symbol,e.writer_id,e.generation,e.lease_digest,seq_arg,book_arg) AND s.independent_release_approval_ref=e.authority_ref AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp());END IF;
END $scope$;

-- Immutable actual eligible roster admission and incident head init. No
-- caller-supplied current quantity/economic state: exact native lot/custody.
-- Actual independent complete trigger/rank proof verified outside SQL by
-- fixed protected adapter; SQL compares original scope and actual native.
CREATE FUNCTION bitdx_v2_authority.initialize_atomic_risk_v1_incident(incident_arg text,writer text,gen bigint,lease_hash bytea,verified_start_sha bytea,verified_key bytea,verified_signature_sha bytea)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $init$
DECLARE i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;k bitdx_v2_authority.atomic_risk_v1_start_lot%ROWTYPE;
 d jsonb;head_doc jsonb;lot_doc jsonb;candidate jsonb;actual jsonb;marked numeric;gross numeric;mmr numeric;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_admitter' THEN RAISE EXCEPTION 'fixed risk incident admission role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident q WHERE q.incident_id=incident_arg;
 IF (i.start_digest,i.signer_key_digest,sha256(i.signature)) IS DISTINCT FROM(verified_start_sha,verified_key,verified_signature_sha)
 OR i.margin_mode<>'ISOLATED' THEN RAISE EXCEPTION 'exact independent native start proof; Cross needs actual V6 producer' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.atomic_risk_v1_lock_scope(i.release_ref,i.release_epoch,i.lane,i.symbol,writer,gen,lease_hash);
 d:=convert_from(i.start_bytes,'UTF8')::jsonb;head_doc:=d->'Head';lot_doc:=d->'Debtor';
 IF d->>'Version' IS DISTINCT FROM '1' OR (d->'Scope'->>'IncidentID',d->'Scope'->>'ReleaseRef',d->'Scope'->>'ReleaseEpoch',d->'Scope'->>'Lane',d->'Scope'->>'Asset',d->'Scope'->>'Symbol',d->'Scope'->>'DebtorOwner',d->'Scope'->>'DebtorLotID',d->'Scope'->>'DebtorSide',d->'Scope'->>'Mode',d->'Scope'->>'PolicyRef',d->'Scope'->>'PolicySHA256')
 IS DISTINCT FROM(i.incident_id,i.release_ref,i.release_epoch::text,i.lane,i.asset,i.symbol,i.debtor_owner,i.debtor_lot_id,i.debtor_side,i.margin_mode,i.policy_ref,encode(i.policy_digest,'hex'))
 OR (d->>'CapNumerator',d->>'CapDenominator',d->>'CapApprovalSHA256',d->>'CompleteStartRosterSHA256',d->>'TriggerSnapshotSHA256',d->>'LiquidationFeePolicySHA256',d->>'EffectiveBankruptcyRateRaw8',d->>'DeficitLedgerRef')
 IS DISTINCT FROM(i.cap_numerator::text,i.cap_denominator::text,encode(i.cap_approval_digest,'hex'),encode(i.complete_start_roster_digest,'hex'),encode(i.trigger_snapshot_digest,'hex'),encode(i.bankruptcy_fee_policy_digest,'hex'),i.effective_bankruptcy_rate::text,i.deficit_ledger_ref)
 OR (head_doc->>'WriterID',head_doc->>'Generation',head_doc->>'LeaseSHA256') IS DISTINCT FROM(writer,gen::text,encode(lease_hash,'hex'))
 OR (d->>'ObservedMS')::bigint<>i.decision_ms OR floor(extract(epoch FROM clock_timestamp())*1000)::bigint<(head_doc->>'ObservedMS')::bigint OR floor(extract(epoch FROM clock_timestamp())*1000)::bigint-(head_doc->>'SourceMS')::bigint>=4000 OR floor(extract(epoch FROM clock_timestamp())*1000)::bigint>=(head_doc->>'ExpiresMS')::bigint
 THEN RAISE EXCEPTION 'actual original risk start scope/mark/cap proof unavailable' USING ERRCODE='P8701';END IF;
 IF i.lane='STOCK_NINE' THEN
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope q WHERE(q.release_ref,q.release_epoch,q.symbol,q.source_seq,q.book_seq)=(i.release_ref,i.release_epoch,i.symbol,(head_doc->>'SourceSequence')::bigint,(head_doc->>'BookSequence')::bigint))
  THEN RAISE EXCEPTION 'actual stock start source changed' USING ERRCODE='P8701';END IF;
 ELSE
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_scope q WHERE(q.release_ref,q.release_epoch,q.symbol,q.source_seq,q.book_seq)=(i.release_ref,i.release_epoch,i.symbol,(head_doc->>'SourceSequence')::bigint,(head_doc->>'BookSequence')::bigint))
  THEN RAISE EXCEPTION 'actual BI2X start source changed' USING ERRCODE='P8701';END IF;
 END IF;
 actual:=bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,i.debtor_owner,i.debtor_lot_id);
 IF actual IS DISTINCT FROM lot_doc OR (lot_doc->>'QtyRaw',lot_doc->>'Version',lot_doc->>'LotSHA256') IS DISTINCT FROM(i.initial_qty_raw::text,i.debtor_start_version::text,encode(i.debtor_start_digest,'hex'))
 THEN RAISE EXCEPTION 'actual debtor start lot/custody changed' USING ERRCODE='P8701';END IF;
 marked:=div((lot_doc->>'QtyRaw')::numeric*(head_doc->>'PriceRaw')::numeric,10000000000);
 gross:=CASE WHEN i.debtor_side='LONG' THEN marked-(lot_doc->>'EntryNotionalRaw')::numeric ELSE (lot_doc->>'EntryNotionalRaw')::numeric-marked END;
 mmr:=div(marked*(head_doc->>'MaintenanceRateRaw8')::numeric+99999999,100000000);
 IF marked<=0 OR mmr<=0 OR (d->>'TriggerEquityRaw')::numeric<>(lot_doc->>'RiskRaw')::numeric+gross OR (d->>'TriggerMaintenanceRaw')::numeric<>mmr OR (d->>'TriggerEquityRaw')::numeric>mmr
 THEN RAISE EXCEPTION 'actual isolated equity inclusive trigger and fee exclusion required' USING ERRCODE='P8701';END IF;
 IF jsonb_typeof(d->'Starts') IS DISTINCT FROM 'array' OR jsonb_array_length(d->'Starts')>4096 OR jsonb_array_length(d->'Starts')<>(SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_start_lot q WHERE q.incident_id=i.incident_id)
 THEN RAISE EXCEPTION 'complete immutable start roster unavailable' USING ERRCODE='P8701';END IF;
 FOR candidate IN SELECT x FROM jsonb_array_elements(d->'Starts') x LOOP
  lot_doc:=candidate->'Lot';
  SELECT * INTO STRICT k FROM bitdx_v2_authority.atomic_risk_v1_start_lot q WHERE(q.incident_id,q.lot_id)=(i.incident_id,lot_doc->>'ID');
  actual:=bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,k.owner_id,k.lot_id);
  IF actual IS DISTINCT FROM lot_doc OR k.owner_id=i.debtor_owner OR k.side=i.debtor_side OR (candidate->>'NetProfitRaw')::numeric<=0
  OR (lot_doc->>'Version',lot_doc->>'QtyRaw',lot_doc->>'LotSHA256',candidate->>'CurrentLotProofSHA256',lot_doc->'Custody'->>'CustodyRef',lot_doc->'Custody'->>'FundingEvidenceRef',lot_doc->'Custody'->>'FundingSHA256')
  IS DISTINCT FROM(k.start_version::text,k.start_qty_raw::text,encode(k.start_lot_digest,'hex'),encode(k.independently_verified_start_proof,'hex'),k.custody_ref,k.funding_ref,encode(k.funding_digest,'hex'))
  OR k.cap_qty_raw<>div(k.start_qty_raw::numeric*i.cap_numerator,i.cap_denominator)
  THEN RAISE EXCEPTION 'same-contract actual funded start cap mismatch' USING ERRCODE='P8701';END IF;
  INSERT INTO bitdx_v2_authority.atomic_risk_v1_consumed VALUES(i.incident_id,k.lot_id,0,k.start_version,NULL);
 END LOOP;
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_head VALUES(i.incident_id,0,i.initial_qty_raw,0,0,0,NULL,(head_doc->>'SourceSequence')::bigint,decode(head_doc->>'SourceSHA256','hex'),(head_doc->>'BookSequence')::bigint,decode(head_doc->>'BookSHA256','hex'),NULL);
END $init$;

-- Actual current rank policy: immutable start roster only, exact integer
-- ratio cross-products, current net positive, no new-lot allowance.
-- Protected verifier separately proves complete native current rank snapshot,
-- its mark and native source. Native matches every admitted candidate current
-- actual lot/custody and applies the configured fixed remaining cap.
-- Owner approved actual bankruptcy quote, current allocated loss-bearing
-- entry/risk only. Exact directed atom rounding from tracked isolatedlab,
-- actual q8*price8/1e10 units, no additional tick rounding.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_bankruptcy_quote_v7(entry_basis numeric,risk bigint,q bigint,side text) RETURNS bigint
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $quote$
DECLARE target numeric;num numeric;px numeric;
BEGIN
 IF entry_basis IS NULL OR entry_basis<=0 OR risk IS NULL OR risk<=0 OR q IS NULL OR q<=0 OR side IS NULL OR side NOT IN('LONG','SHORT')
 THEN RAISE EXCEPTION 'actual allocated bankruptcy inputs invalid' USING ERRCODE='P8702';END IF;
 target:=CASE WHEN side='LONG' THEN entry_basis-risk ELSE entry_basis+risk END;
 IF target<=0 THEN RAISE EXCEPTION 'positive representable actual bankruptcy quote required' USING ERRCODE='P8702';END IF;
 num:=target*10000000000;px:=div(num,q);
 IF side='LONG' AND mod(num,q)<>0 THEN px:=px+1;END IF;
 IF px<=0 OR px>9223372036854775807 THEN RAISE EXCEPTION 'actual bankruptcy quote atom boundary' USING ERRCODE='P8702';END IF;
 RETURN px::bigint;
END $quote$;

CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_check_rank(i bitdx_v2_authority.atomic_risk_v1_incident,e bitdx_v2_authority.atomic_risk_v1_effect_admission,h bitdx_v2_authority.atomic_risk_v1_head) RETURNS void
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $rank$
DECLARE d jsonb;k bitdx_v2_authority.atomic_risk_v1_start_lot%ROWTYPE;v bitdx_v2_authority.atomic_risk_v1_consumed%ROWTYPE;c jsonb;l jsonb;actual jsonb;
 ranked jsonb:='[]'::jsonb;cursor_doc jsonb;proof jsonb;candidate jsonb;best jsonb;debtor jsonb;visited text[]:=ARRAY[]::text[];seen text[]:=ARRAY[]::text[];
 net numeric;rr numeric;mm numeric;den numeric;gross numeric;av bigint;best_net numeric;best_risk numeric;best_mark numeric;best_den numeric;best_id text;max_qty bigint;q bigint;quote bigint;
 debt_e numeric;debt_r bigint;eligible_e numeric;marked_n numeric;execution_pnl numeric;entry_fee_rate bigint;due numeric;execution_net numeric;proof_count int:=0;selected boolean:=false;
BEGIN
 IF e.kind NOT IN('ADL','RESERVE') THEN RETURN;END IF;
 d:=convert_from(e.rank_bytes,'UTF8')::jsonb;
 IF i.margin_mode<>'ISOLATED' OR d->>'Version' IS DISTINCT FROM '1' OR coalesce(d->>'CompleteCurrentRosterSHA256','') !~ '^[a-f0-9]{64}$' OR coalesce(d->>'RankSourceProofSHA256','') !~ '^[a-f0-9]{64}$'
 OR jsonb_typeof(d->'Candidates') IS DISTINCT FROM 'array' OR jsonb_array_length(d->'Candidates')>4096 OR d->'Scope' IS DISTINCT FROM convert_from(i.start_bytes,'UTF8')::jsonb->'Scope'
 OR(d->'Head'->>'WriterID',d->'Head'->>'Generation',d->'Head'->>'LeaseSHA256',d->'Head'->>'CheckpointRef',d->'Head'->>'SourceSequence',d->'Head'->>'SourceSHA256',
 d->'Head'->>'BookSequence',d->'Head'->>'BookSHA256',d->'Head'->>'MarkProofSHA256',d->'Head'->>'FrameSHA256',d->'Head'->>'PriceRaw',d->'Head'->>'SourceMS',d->'Head'->>'ObservedMS',d->'Head'->>'ExpiresMS',
 d->'Head'->>'PolicyRef',d->'Head'->>'PolicySHA256',d->'Head'->>'MaintenanceRateRaw8',d->'Head'->>'AuthorityRef',d->'Head'->>'AuthoritySHA256')
 IS DISTINCT FROM(e.writer_id,e.generation::text,encode(e.lease_digest,'hex'),e.checkpoint_ref,e.source_seq::text,encode(e.source_digest,'hex'),
 e.book_seq::text,encode(e.book_digest,'hex'),encode(e.mark_proof_digest,'hex'),encode(e.mark_frame_digest,'hex'),e.mark_price_raw::text,e.mark_source_ms::text,e.mark_observed_ms::text,e.mark_expires_ms::text,
 i.policy_ref,encode(e.policy_digest,'hex'),e.maintenance_rate::text,e.authority_ref,encode(e.authority_digest,'hex'))
 THEN RAISE EXCEPTION 'complete independently admitted actual isolated rank scope required' USING ERRCODE='P8701';END IF;
 FOR c IN SELECT x FROM jsonb_array_elements(d->'Candidates') x LOOP
  l:=c->'Lot';IF l->>'ID' IS NULL OR l->>'ID'=ANY(seen) THEN RAISE EXCEPTION 'duplicate rank lot' USING ERRCODE='P8701';END IF;seen:=array_append(seen,l->>'ID');
  SELECT * INTO k FROM bitdx_v2_authority.atomic_risk_v1_start_lot x WHERE(x.incident_id,x.lot_id)=(i.incident_id,l->>'ID');
  IF NOT FOUND THEN CONTINUE;END IF;
  SELECT * INTO STRICT v FROM bitdx_v2_authority.atomic_risk_v1_consumed x WHERE(x.incident_id,x.lot_id)=(i.incident_id,k.lot_id);
  actual:=bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,k.owner_id,k.lot_id);
  IF l IS DISTINCT FROM actual OR l->>'Mode' IS DISTINCT FROM 'ISOLATED' OR k.owner_id=i.debtor_owner OR k.side=i.debtor_side OR (l->>'Version')::bigint<v.last_version
  OR(l->>'QtyRaw')::bigint>k.start_qty_raw-v.total_qty_raw OR v.total_qty_raw>k.cap_qty_raw
  THEN RAISE EXCEPTION 'actual immutable-start rank lot/cap lineage mismatch' USING ERRCODE='P8701';END IF;
  net:=(c->>'NetProfitRaw')::numeric;rr:=(l->>'RiskRaw')::numeric;mm:=div((l->>'QtyRaw')::numeric*e.mark_price_raw,10000000000);den:=rr+net;
  gross:=CASE WHEN k.side='LONG' THEN mm-(l->>'EntryNotionalRaw')::numeric ELSE (l->>'EntryNotionalRaw')::numeric-mm END;
  IF mm<=0 OR net>gross THEN RAISE EXCEPTION 'current rank net exceeds actual gross marked profit' USING ERRCODE='P8701';END IF;
  av:=least((l->>'QtyRaw')::bigint,k.cap_qty_raw-v.total_qty_raw);
  IF net>0 AND av>0 THEN
   IF rr<=0 OR mm<=0 OR den<=0 THEN RAISE EXCEPTION 'exact actual mark rank required' USING ERRCODE='P8701';END IF;
   ranked:=ranked||jsonb_build_array(jsonb_build_object('Candidate',c,'Net',net::text,'Risk',rr::text,'Marked',mm::text,'Den',den::text,'Available',av));
  END IF;
 END LOOP;
 FOR k IN SELECT * FROM bitdx_v2_authority.atomic_risk_v1_start_lot x WHERE x.incident_id=i.incident_id LOOP
  IF NOT(k.lot_id=ANY(seen)) THEN
   SELECT * INTO STRICT v FROM bitdx_v2_authority.atomic_risk_v1_consumed x WHERE(x.incident_id,x.lot_id)=(i.incident_id,k.lot_id);
   IF v.total_qty_raw<>k.start_qty_raw OR v.terminal_receipt_digest IS NULL THEN RAISE EXCEPTION 'missing start lot, no inferred ordinary terminal' USING ERRCODE='P8701';END IF;
  END IF;
 END LOOP;
 cursor_doc:=d->'ExecutionCursor';IF cursor_doc='null'::jsonb THEN cursor_doc:='[]'::jsonb;END IF;
 IF jsonb_typeof(cursor_doc) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'actual exact ordered execution cursor required' USING ERRCODE='P8701';END IF;
 IF h.remaining_qty_raw=0 OR jsonb_array_length(ranked)=0 THEN
  IF e.kind<>'RESERVE' OR jsonb_array_length(cursor_doc)<>0 OR (d->>'ExecutionMaxQtyRaw') IS DISTINCT FROM '0'
  OR(d->>'ExecutionPricePolicySHA256',d->>'ExecutionExhaustionProofSHA256') IS DISTINCT FROM('','') OR e.execution_exhaustion_digest IS NOT NULL
  THEN RAISE EXCEPTION 'no actual eligible quantity to consume' USING ERRCODE='P8701';END IF;RETURN;
 END IF;
 max_qty:=(d->>'ExecutionMaxQtyRaw')::bigint;
 IF max_qty IS NULL OR max_qty<=0 OR max_qty>h.remaining_qty_raw OR jsonb_array_length(cursor_doc)=0 OR jsonb_array_length(cursor_doc)>jsonb_array_length(ranked)
 OR coalesce(d->>'ExecutionPricePolicySHA256','') !~ '^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'missing actual current ordered execution eligibility proof' USING ERRCODE='P8701';END IF;
 debtor:=bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,i.debtor_owner,i.debtor_lot_id);
 FOR proof IN SELECT x FROM jsonb_array_elements(cursor_doc) x LOOP
  proof_count:=proof_count+1;best_id:=NULL;best:=NULL;
  -- Original mark ranking comparator exact, no execution-price rerank.
  -- A proven nonpositive earlier candidate is marked visited only here;
  -- no stored consumption, no mutation, no synthesized native receipt.
  FOR candidate IN SELECT x FROM jsonb_array_elements(ranked) x LOOP
   l:=candidate->'Candidate'->'Lot';
   IF l->>'ID'=ANY(visited) THEN CONTINUE;END IF;
   net:=(candidate->>'Net')::numeric;rr:=(candidate->>'Risk')::numeric;mm:=(candidate->>'Marked')::numeric;den:=(candidate->>'Den')::numeric;
   IF best_id IS NULL OR net*best_risk>best_net*rr OR(net*best_risk=best_net*rr AND(mm*best_den>best_mark*den OR(mm*best_den=best_mark*den AND (l->>'ID') COLLATE "C"<best_id COLLATE "C"))) THEN
    best_id:=l->>'ID';best:=candidate;best_net:=net;best_risk:=rr;best_mark:=mm;best_den:=den;
   END IF;
  END LOOP;
  IF best_id IS NULL THEN RAISE EXCEPTION 'execution cursor outside original mark roster' USING ERRCODE='P8701';END IF;
  c:=best->'Candidate';l:=c->'Lot';q:=least(max_qty,(best->>'Available')::bigint);entry_fee_rate:=(proof->>'EffectiveEntryFeeRateRaw8')::bigint;
  IF jsonb_typeof(proof) IS DISTINCT FROM 'object' OR(SELECT count(*) FROM jsonb_object_keys(proof))<>16
  OR(proof->>'LotID',proof->>'LotVersion',proof->>'QuantityRaw',proof->>'CurrentLotProofSHA256',proof->>'PricePolicySHA256')
  IS DISTINCT FROM(best_id,l->>'Version',q::text,c->>'CurrentLotProofSHA256',d->>'ExecutionPricePolicySHA256')
  OR coalesce(c->>'CurrentLotProofSHA256','') !~ '^[a-f0-9]{64}$' OR coalesce(proof->>'PriceProofSHA256','') !~ '^[a-f0-9]{64}$' OR coalesce(proof->>'PriceBoundsSHA256','') !~ '^[a-f0-9]{64}$' OR coalesce(proof->>'FeePolicySHA256','') !~ '^[a-f0-9]{64}$' OR coalesce(proof->>'EligibilityProofSHA256','') !~ '^[a-f0-9]{64}$'
  OR entry_fee_rate IS NULL OR entry_fee_rate NOT BETWEEN 0 AND 100000000 OR coalesce(proof->>'FeeClass','') NOT IN('ENTRY_BANKRUPTCY','EXPLICIT_ZERO') OR(proof->>'FeeClass'='EXPLICIT_ZERO' AND entry_fee_rate<>0)
  THEN RAISE EXCEPTION 'missing/out-of-order exact current execution eligibility proof HOLD' USING ERRCODE='P8701';END IF;
  debt_e:=CASE WHEN q=(debtor->>'QtyRaw')::bigint THEN(debtor->>'EntryNotionalRaw')::numeric ELSE div((debtor->>'EntryNotionalRaw')::numeric*q,(debtor->>'QtyRaw')::bigint) END;
  debt_r:=CASE WHEN q=(debtor->>'QtyRaw')::bigint THEN(debtor->>'RiskRaw')::bigint ELSE div((debtor->>'RiskRaw')::numeric*q,(debtor->>'QtyRaw')::bigint)::bigint END;
  quote:=bitdx_v2_authority.atomic_risk_v1_bankruptcy_quote_v7(debt_e,debt_r,q,i.debtor_side);
  IF (proof->>'ExecutionPriceRaw')::bigint IS DISTINCT FROM quote OR coalesce((proof->>'ExecutionPriceTickRaw')::bigint,0)<=0
  OR coalesce((proof->>'ExecutionPriceMinRaw')::bigint,0)<=0 OR (proof->>'ExecutionPriceMaxRaw')::bigint IS NULL
  OR quote NOT BETWEEN (proof->>'ExecutionPriceMinRaw')::bigint AND(proof->>'ExecutionPriceMaxRaw')::bigint OR mod(quote,(proof->>'ExecutionPriceTickRaw')::bigint)<>0
  THEN RAISE EXCEPTION 'actual independently authorized allocated bankruptcy price/bounds/tick differs HOLD' USING ERRCODE='P8702';END IF;
  eligible_e:=CASE WHEN q=(l->>'QtyRaw')::bigint THEN(l->>'EntryNotionalRaw')::numeric ELSE div((l->>'EntryNotionalRaw')::numeric*q,(l->>'QtyRaw')::bigint) END;
  marked_n:=div(q::numeric*quote,10000000000);IF eligible_e<=0 OR marked_n<=0 THEN RAISE EXCEPTION 'actual execution eligibility atom allocation invalid' USING ERRCODE='P8702';END IF;
  execution_pnl:=CASE WHEN l->>'Side'='LONG' THEN marked_n-eligible_e ELSE eligible_e-marked_n END;
  due:=div(eligible_e*entry_fee_rate,100000000);execution_net:=execution_pnl-due;
  IF (proof->>'ExecutionNetRaw')::numeric IS DISTINCT FROM execution_net THEN RAISE EXCEPTION 'actual execution net positivity proof not exact HOLD' USING ERRCODE='P8702';END IF;
  IF execution_net>0 THEN
   IF e.kind<>'ADL' OR proof_count<>jsonb_array_length(cursor_doc) OR(d->>'ExecutionExhaustionProofSHA256') IS DISTINCT FROM '' OR e.execution_exhaustion_digest IS NOT NULL
   OR(best_id,(l->>'Version')::bigint,q,quote,proof->>'PricePolicySHA256',proof->>'PriceProofSHA256',proof->>'PriceBoundsSHA256',(proof->>'ExecutionPriceTickRaw')::bigint,(proof->>'ExecutionPriceMinRaw')::bigint,(proof->>'ExecutionPriceMaxRaw')::bigint)
   IS DISTINCT FROM(e.independently_verified_eligible_lot,e.independently_verified_eligible_version,e.approved_max_qty_raw,e.approved_execution_price,encode(e.execution_price_policy_digest,'hex'),encode(e.execution_price_proof_digest,'hex'),encode(e.execution_price_bounds_digest,'hex'),e.execution_tick_raw,e.execution_min_raw,e.execution_max_raw)
   THEN RAISE EXCEPTION 'first actually price-profitable original mark rank candidate required; no reserve jump' USING ERRCODE='P8702';END IF;
   selected:=true;EXIT;
  END IF;
  visited:=array_append(visited,best_id);
 END LOOP;
 IF e.kind='ADL' AND NOT selected OR e.kind='RESERVE' AND (selected OR cardinality(visited)<>jsonb_array_length(ranked)
 OR e.execution_exhaustion_digest IS NULL OR(d->>'ExecutionExhaustionProofSHA256') IS DISTINCT FROM encode(e.execution_exhaustion_digest,'hex'))
 THEN RAISE EXCEPTION 'actual complete eligible quantity exhaustion/current rank selection required HOLD' USING ERRCODE='P8702';END IF;
END $rank$;
-- FIXED actual BEFORE capture entry. No planned quantity can consume cap.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_capture_before(effect_arg text,verified_approval_digest bytea,verified_key bytea,verified_signature_digest bytea,verified_rank_proof bytea)
 RETURNS bitdx_v2_authority.atomic_risk_v1_capture
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $capture$
DECLARE i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;h bitdx_v2_authority.atomic_risk_v1_head%ROWTYPE;
 k bitdx_v2_authority.atomic_risk_v1_start_lot%ROWTYPE;res bitdx_v2_authority.atomic_risk_v1_reserve_custody%ROWTYPE;ir bitdx_v2_authority.atomic_risk_v1_incident_reserve%ROWTYPE;
 a bytea;b bytea;c bytea;ret bitdx_v2_authority.atomic_risk_v1_capture%ROWTYPE;now_ms bigint;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'fixed independently verified actual native V7 executor required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission q WHERE q.effect_id=effect_arg AND q.approved_until>clock_timestamp();
 IF (e.approval_digest,e.approval_key_digest,sha256(e.approval_signature),e.rank_proof_digest)
 IS DISTINCT FROM(verified_approval_digest,verified_key,verified_signature_digest,verified_rank_proof)
 THEN RAISE EXCEPTION 'original independent risk effect/rank approval differs' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident q WHERE q.incident_id=e.incident_id;
 IF i.margin_mode<>'ISOLATED' OR e.policy_digest<>i.policy_digest OR (e.kind IN('LIQUIDATION','ADL') AND (e.bankruptcy_fee_policy_digest,e.effective_bankruptcy_rate) IS DISTINCT FROM(i.bankruptcy_fee_policy_digest,i.effective_bankruptcy_rate)) THEN RAISE EXCEPTION 'actual Cross forced V6 native producer not admitted here' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.atomic_risk_v1_lock_scope(i.release_ref,i.release_epoch,i.lane,i.symbol,e.writer_id,e.generation,e.lease_digest);
 SELECT * INTO STRICT h FROM bitdx_v2_authority.atomic_risk_v1_head q WHERE q.incident_id=i.incident_id AND q.sequence=e.expected_sequence AND q.remaining_qty_raw=e.expected_remaining_raw FOR UPDATE;
 now_ms:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;
 IF now_ms<e.mark_observed_ms OR now_ms-e.mark_source_ms>=4000 OR now_ms>=e.mark_expires_ms OR
 NOT bitdx_v2_authority.atomic_risk_v1_scope_current(i,e,false,e.source_seq,e.book_seq)
 OR e.source_seq<h.source_seq OR (e.source_seq=h.source_seq) IS DISTINCT FROM(e.source_digest=h.source_digest)
 OR e.book_seq<h.book_seq OR (e.book_seq=h.book_seq) IS DISTINCT FROM(e.book_digest=h.book_digest)
 OR e.kind IN('LIQUIDATION','LIQUIDATION_COMPLETE') AND h.completion_digest IS NOT NULL
 OR e.kind IN('ADL','RESERVE') AND h.completion_digest IS NULL
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity x WHERE x.effect_id=e.effect_id)
 THEN RAISE EXCEPTION 'current actual native incident/mark/source or unique effect unavailable' USING ERRCODE='P8701';END IF;
 IF i.lane='STOCK_NINE' THEN
  PERFORM 1 FROM bitdx_v2_authority.atomic_v3_policy q WHERE(q.release_ref,q.release_epoch,q.symbol,q.policy_ref,q.policy_digest)=(i.release_ref,i.release_epoch,i.symbol,i.policy_ref,i.policy_digest) AND q.active AND q.approved_until>clock_timestamp() AND q.maintenance_rate=e.maintenance_rate FOR SHARE;
 ELSE
  PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_policy q WHERE(q.release_ref,q.release_epoch,q.symbol,q.policy_ref,q.policy_digest)=(i.release_ref,i.release_epoch,i.symbol,i.policy_ref,i.policy_digest) AND q.active AND q.approved_until>clock_timestamp() AND q.maintenance_rate=e.maintenance_rate FOR SHARE;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'actual current independent risk policy required' USING ERRCODE='P8701';END IF;
 -- All applicable custody/account rows locked deterministically after common
 -- scope. Existing ordinary/risk writer joint source integration required.
 IF e.kind='ADL' THEN SELECT * INTO STRICT k FROM bitdx_v2_authority.atomic_risk_v1_start_lot q WHERE(q.incident_id,q.lot_id)=(i.incident_id,e.independently_verified_eligible_lot);END IF;
 IF i.lane='STOCK_NINE' THEN
  PERFORM 1 FROM bitdx_v2_authority.atomic_v3_custody x WHERE(x.release_ref,x.release_epoch)=(i.release_ref,i.release_epoch) AND (x.owner_id=i.debtor_owner OR x.owner_id=k.owner_id) ORDER BY x.owner_id COLLATE "C" FOR UPDATE;
  PERFORM 1 FROM bitdx_v2_authority.atomic_v3_lots x WHERE(x.release_ref,x.release_epoch,x.symbol)=(i.release_ref,i.release_epoch,i.symbol) AND (x.lot_id=i.debtor_lot_id OR x.lot_id=k.lot_id) ORDER BY x.lot_id COLLATE "C" FOR UPDATE;
 ELSE
  PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_custody x WHERE(x.release_ref,x.release_epoch)=(i.release_ref,i.release_epoch) AND (x.owner_id=i.debtor_owner OR x.owner_id=k.owner_id) ORDER BY x.owner_id COLLATE "C" FOR UPDATE;
  PERFORM 1 FROM bitdx_v2_authority.bi2x_atomic_v4_lots x WHERE(x.release_ref,x.release_epoch,x.symbol)=(i.release_ref,i.release_epoch,i.symbol) AND (x.lot_id=i.debtor_lot_id OR x.lot_id=k.lot_id) ORDER BY x.lot_id COLLATE "C" FOR UPDATE;
 END IF;
 PERFORM bitdx_v2_authority.atomic_risk_v1_check_rank(i,e,h);
 a:=convert_to(bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,i.debtor_owner,i.debtor_lot_id)::text,'UTF8');
 IF (convert_from(a,'UTF8')::jsonb->>'QtyRaw')::bigint<>h.remaining_qty_raw THEN RAISE EXCEPTION 'actual debtor native residual differs from committed incident quantity' USING ERRCODE='P8701';END IF;
 IF e.kind='ADL' THEN b:=convert_to(bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,k.owner_id,k.lot_id)::text,'UTF8');END IF;
 IF e.kind='RESERVE' THEN
  SELECT * INTO STRICT ir FROM bitdx_v2_authority.atomic_risk_v1_incident_reserve q WHERE q.incident_id=i.incident_id;
  SELECT * INTO STRICT res FROM bitdx_v2_authority.atomic_risk_v1_reserve_custody q WHERE q.reserve_ref=ir.reserve_ref AND q.active AND q.approved_until>clock_timestamp() FOR UPDATE;
  IF(res.release_ref,res.release_epoch,res.asset,res.symbol,res.lane,res.approval_digest) IS DISTINCT FROM(i.release_ref,i.release_epoch,i.asset,i.symbol,CASE WHEN i.lane='BI2X_ONLY' THEN 'BI2X_RISK_RESERVE' ELSE 'STOCK_RISK_RESERVE' END,ir.original_approval_digest)
  OR res.owner_id=i.debtor_owner OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_start_lot x WHERE x.incident_id=i.incident_id AND (x.owner_id=res.owner_id OR x.custody_ref=res.reserve_ref OR x.funding_ref=res.funding_ref OR x.funding_digest=res.funding_digest))
  THEN RAISE EXCEPTION 'separately prefunded actual same-contract reserve required' USING ERRCODE='P8701';END IF;
  c:=convert_to(to_jsonb(res)::text,'UTF8');
 END IF;
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_capture VALUES(e.effect_id,i.incident_id,pg_current_xact_id(),e.mark_proof_digest,a,sha256(a),b,sha256(b),c,sha256(c),now_ms) RETURNING * INTO ret;
 RETURN ret;
END $capture$;
-- Native actual source bytes captured by the future integrated V7 source
-- projector, no reconstructing from caller result text or falsely using the
-- old ordinary Book/live-lots source as forced post state.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_source_fact(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_capture,
 pre_source_bytes bytea NOT NULL CHECK(octet_length(pre_source_bytes) BETWEEN 1 AND 2097152),pre_source_digest bytea NOT NULL CHECK(pre_source_digest=sha256(pre_source_bytes)),
 pre_book_bytes bytea NOT NULL CHECK(octet_length(pre_book_bytes) BETWEEN 1 AND 524288),pre_book_digest bytea NOT NULL CHECK(pre_book_digest=sha256(pre_book_bytes)),
 post_source_bytes bytea NOT NULL CHECK(octet_length(post_source_bytes) BETWEEN 1 AND 2097152),post_source_digest bytea NOT NULL CHECK(post_source_digest=sha256(post_source_bytes)),
 post_book_bytes bytea NOT NULL CHECK(octet_length(post_book_bytes) BETWEEN 1 AND 524288),post_book_digest bytea NOT NULL CHECK(post_book_digest=sha256(post_book_bytes)),
 witness_bytes bytea NOT NULL CHECK(octet_length(witness_bytes) BETWEEN 1 AND 65536),witness_digest bytea NOT NULL UNIQUE CHECK(witness_digest=sha256(witness_bytes)),tx_id xid8 NOT NULL
);
CREATE TRIGGER atomic_risk_v1_source_fact_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_source_fact FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard() RETURNS trigger LANGUAGE plpgsql
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR current_setting('transaction_isolation')<>'serializable' OR NEW.tx_id<>pg_current_xact_id()
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_capture c JOIN bitdx_v2_authority.atomic_risk_v1_incident i USING(incident_id)
 JOIN bitdx_v2_authority.atomic_risk_v1_lane_gate g ON(g.release_ref,g.release_epoch,g.lane)=(i.release_ref,i.release_epoch,i.lane)
 WHERE c.effect_id=NEW.effect_id AND c.tx_id=NEW.tx_id AND g.lock_xid=NEW.tx_id AND g.active AND g.approved_until>clock_timestamp())
 THEN RAISE EXCEPTION 'same actual captured V7 native transaction required' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_slice_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_lot_slice FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();
CREATE TRIGGER atomic_risk_v1_cash_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_cash_fact FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();
CREATE TRIGGER atomic_risk_v1_coverage_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_coverage_fact FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();
CREATE TRIGGER atomic_risk_v1_native_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_native_effect FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();
CREATE TRIGGER atomic_risk_v1_source_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_source_fact FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();

-- Compare actual native physical slice and actual custody/posting to exact
-- native captured before and returned post. No economic mutation here.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_check_native_leg(i bitdx_v2_authority.atomic_risk_v1_incident,effect_arg text,leg_arg text,before_bytes bytea,doc jsonb)
 RETURNS bitdx_v2_authority.atomic_risk_v1_cash_fact LANGUAGE plpgsql STABLE
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
DECLARE l bitdx_v2_authority.atomic_risk_v1_lot_slice%ROWTYPE;c bitdx_v2_authority.atomic_risk_v1_cash_fact%ROWTYPE;
 before_doc jsonb;after_doc jsonb;before_c jsonb;after_c jsonb;
BEGIN
 SELECT * INTO STRICT l FROM bitdx_v2_authority.atomic_risk_v1_lot_slice x WHERE(x.effect_id,x.leg,x.tx_id)=(effect_arg,leg_arg,pg_current_xact_id());
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_risk_v1_cash_fact x WHERE(x.effect_id,x.leg,x.tx_id)=(effect_arg,leg_arg,pg_current_xact_id());
 before_doc:=convert_from(before_bytes,'UTF8')::jsonb;after_doc:=bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,l.owner_id,l.lot_id);
 before_c:=before_doc->'Custody';after_c:=after_doc->'Custody';
 IF doc->'Before' IS DISTINCT FROM before_doc OR doc->'After' IS DISTINCT FROM after_doc
 OR(l.lane,l.release_ref,l.release_epoch,l.symbol,l.owner_id,l.lot_id,l.before_version,l.before_qty,l.before_basis,l.before_risk,l.before_fee)
 IS DISTINCT FROM(i.lane,i.release_ref,i.release_epoch,i.symbol,before_doc->>'OwnerID',before_doc->>'ID',(before_doc->>'Version')::bigint,(before_doc->>'QtyRaw')::bigint,(before_doc->>'EntryNotionalRaw')::numeric,(before_doc->>'RiskRaw')::bigint,(before_doc->>'FeeRaw')::bigint)
 OR(l.after_version,l.after_qty,l.after_basis,l.after_risk,l.after_fee) IS DISTINCT FROM((after_doc->>'Version')::bigint,(after_doc->>'QtyRaw')::bigint,(after_doc->>'EntryNotionalRaw')::numeric,(after_doc->>'RiskRaw')::bigint,(after_doc->>'FeeRaw')::bigint)
 OR (doc->>'QuantityRaw',doc->>'EntryReleasedRaw',doc->>'RiskReleasedRaw',doc->>'PositionFeeReleasedRaw',doc->>'NativeLotSliceSHA256',doc->>'NativeCashPostingSHA256')
 IS DISTINCT FROM((l.before_qty-l.after_qty)::text,(l.before_basis-l.after_basis)::text,(l.before_risk-l.after_risk)::text,(l.before_fee-l.after_fee)::text,encode(sha256(convert_to(to_jsonb(l)::text,'UTF8')),'hex'),encode(c.actual_native_posting_digest,'hex'))
 OR(c.owner_id,c.custody_ref,c.funding_ref,encode(c.funding_digest,'hex'),c.before_version::text,encode(c.before_digest,'hex'),c.before_total::text,c.before_held::text)
 IS DISTINCT FROM(before_c->>'OwnerID',before_c->>'CustodyRef',before_c->>'FundingEvidenceRef',before_c->>'FundingSHA256',before_c->>'Version',before_c->>'CustodySHA256',before_c->>'TotalRaw',before_c->>'HeldRaw')
 OR(c.owner_id,c.custody_ref,c.funding_ref,encode(c.funding_digest,'hex'),c.after_version::text,encode(c.after_digest,'hex'),c.after_total::text,c.after_held::text)
 IS DISTINCT FROM(after_c->>'OwnerID',after_c->>'CustodyRef',after_c->>'FundingEvidenceRef',after_c->>'FundingSHA256',after_c->>'Version',after_c->>'CustodySHA256',after_c->>'TotalRaw',after_c->>'HeldRaw')
 OR (doc->>'TradingDebitRaw',doc->>'TradingCreditRaw',doc->>'FeePaidRaw',doc->>'FeeUnpaidRaw',doc->>'CoverageDebitRaw')
 IS DISTINCT FROM(c.actual_trading_debit::text,c.actual_trading_credit::text,c.actual_fee_paid::text,c.actual_fee_unpaid::text,c.actual_coverage_debit::text)
 OR c.before_held-c.after_held<>(l.before_risk-l.after_risk)::numeric+(l.before_fee-l.after_fee)::numeric OR c.actual_fee_paid>(l.before_fee-l.after_fee)
 THEN RAISE EXCEPTION 'actual native same-XID risk lot/custody/cash posting conservation mismatch' USING ERRCODE='P8701';END IF;
 RETURN c;
END $leg$;

-- Append native original receipt ONLY when future actual controlled forced
-- mutator has already committed its same-XID physical slice/cash/source
-- facts in the same transaction. No CALL in any actual native service yet.
CREATE FUNCTION bitdx_v2_authority.append_atomic_risk_v1_original(effect_arg text) RETURNS bytea
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $append$
DECLARE i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;h bitdx_v2_authority.atomic_risk_v1_head%ROWTYPE;
 cap bitdx_v2_authority.atomic_risk_v1_capture%ROWTYPE;n bitdx_v2_authority.atomic_risk_v1_native_effect%ROWTYPE;sf bitdx_v2_authority.atomic_risk_v1_source_fact%ROWTYPE;
 debtor bitdx_v2_authority.atomic_risk_v1_cash_fact%ROWTYPE;eligible bitdx_v2_authority.atomic_risk_v1_cash_fact%ROWTYPE;cov bitdx_v2_authority.atomic_risk_v1_coverage_fact%ROWTYPE;
 k bitdx_v2_authority.atomic_risk_v1_start_lot%ROWTYPE;v bitdx_v2_authority.atomic_risk_v1_consumed%ROWTYPE;
 r bitdx_v2_authority.atomic_risk_v1_reserve_custody%ROWTYPE;ir bitdx_v2_authority.atomic_risk_v1_incident_reserve%ROWTYPE;rc bitdx_v2_authority.atomic_risk_v1_cash_fact%ROWTYPE;
 f jsonb;d jsonb;before_head jsonb;after_head jsonb;before_res jsonb;coverage_doc jsonb;receipt jsonb;out_bytes bytea;witness_raw bytea;witness_hash bytea;
 lost numeric;entry_basis numeric;fee_due numeric;eligible_pnl numeric;eligible_fee_due numeric;selected_price jsonb;now_ms bigint;next_remaining bigint;next_deficit numeric;next_unpaid numeric;completion bytea;reserve_prior numeric;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'actual fixed V7 native effect required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=effect_arg AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id;
 SELECT * INTO STRICT cap FROM bitdx_v2_authority.atomic_risk_v1_capture x WHERE (x.effect_id,x.incident_id,x.tx_id)=(e.effect_id,i.incident_id,pg_current_xact_id());
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_native_effect x WHERE(x.effect_id,x.tx_id)=(e.effect_id,cap.tx_id);
 SELECT * INTO STRICT sf FROM bitdx_v2_authority.atomic_risk_v1_source_fact x WHERE(x.effect_id,x.tx_id)=(e.effect_id,cap.tx_id);
 SELECT * INTO STRICT h FROM bitdx_v2_authority.atomic_risk_v1_head x WHERE(x.incident_id,x.sequence,x.remaining_qty_raw)=(i.incident_id,e.expected_sequence,e.expected_remaining_raw) FOR UPDATE;
 now_ms:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;
 IF now_ms>=e.mark_expires_ms OR e.source_seq=9223372036854775807 OR h.sequence=9223372036854775807 OR n.actual_source_post_seq<=e.source_seq OR n.actual_book_post_seq<e.book_seq OR n.actual_source_post_digest=e.source_digest
 OR (n.actual_book_post_seq=e.book_seq) IS DISTINCT FROM(n.actual_book_post_digest=e.book_digest)
 OR n.actual_qty>h.remaining_qty_raw OR n.actual_qty>e.approved_max_qty_raw OR n.actual_trading_covered>e.approved_max_trading_coverage_raw
 OR (sf.pre_source_digest,sf.pre_book_digest,sf.post_source_digest,sf.post_book_digest,sf.witness_digest) IS DISTINCT FROM(e.source_digest,e.book_digest,n.actual_source_post_digest,n.actual_book_post_digest,n.actual_native_source_witness_digest)
 OR NOT bitdx_v2_authority.atomic_risk_v1_scope_current(i,e,true,n.actual_source_post_seq,n.actual_book_post_seq)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity x WHERE(x.effect_id,x.kind,x.tx_id)=(effect_arg,'EXIT',pg_current_xact_id()))
 THEN RAISE EXCEPTION 'actual integrated native source/global committed effect proof required' USING ERRCODE='P8701';END IF;
 f:=convert_from(n.actual_native_facts_bytes,'UTF8')::jsonb;d:=convert_from(i.start_bytes,'UTF8')::jsonb;
 before_head:=f->'BeforeHead';after_head:=f->'AfterHead';
 IF f->'Scope' IS DISTINCT FROM d->'Scope' OR (f->>'Version',f->>'EffectID',f->>'Kind',f->>'NativeTxID',f->>'NativeSourceWitnessSHA256',f->>'IndependentSettlementApprovalSHA256')
 IS DISTINCT FROM('1',e.effect_id,e.kind,pg_current_xact_id()::text,encode(sf.witness_digest,'hex'),encode(e.approval_digest,'hex'))
 OR (before_head->>'WriterID',before_head->>'Generation',before_head->>'LeaseSHA256',before_head->>'SourceSequence',before_head->>'SourceSHA256',before_head->>'BookSequence',before_head->>'BookSHA256',before_head->>'CheckpointRef',before_head->>'AuthorityRef',before_head->>'AuthoritySHA256',before_head->>'MarkProofSHA256',before_head->>'FrameSHA256',before_head->>'PolicySHA256',before_head->>'PriceRaw',before_head->>'MaintenanceRateRaw8',before_head->>'SourceMS',before_head->>'ObservedMS',before_head->>'ExpiresMS')
 IS DISTINCT FROM(e.writer_id,e.generation::text,encode(e.lease_digest,'hex'),e.source_seq::text,encode(e.source_digest,'hex'),e.book_seq::text,encode(e.book_digest,'hex'),e.checkpoint_ref,e.authority_ref,encode(e.authority_digest,'hex'),encode(e.mark_proof_digest,'hex'),encode(e.mark_frame_digest,'hex'),encode(e.policy_digest,'hex'),e.mark_price_raw::text,e.maintenance_rate::text,e.mark_source_ms::text,e.mark_observed_ms::text,e.mark_expires_ms::text)
 OR (after_head->>'SourceSequence',after_head->>'SourceSHA256',after_head->>'BookSequence',after_head->>'BookSHA256')
 IS DISTINCT FROM(n.actual_source_post_seq::text,encode(n.actual_source_post_digest,'hex'),n.actual_book_post_seq::text,encode(n.actual_book_post_digest,'hex'))
 OR (after_head-ARRAY['SourceSequence','SourceSHA256','BookSequence','BookSHA256']) IS DISTINCT FROM (before_head-ARRAY['SourceSequence','SourceSHA256','BookSequence','BookSHA256'])
 THEN RAISE EXCEPTION 'exact actual native facts scope/current mark/source mismatch' USING ERRCODE='P8701';END IF;
 IF e.kind IN('LIQUIDATION','ADL') THEN
  IF (f->>'ExecutionPriceMode',f->>'ExecutionPricePolicySHA256',f->>'ExecutionPriceProofSHA256',f->>'ExecutionPriceBoundsSHA256',f->>'ExecutionPriceTickRaw',f->>'ExecutionPriceMinRaw',f->>'ExecutionPriceMaxRaw')
  IS DISTINCT FROM(e.execution_price_mode,encode(e.execution_price_policy_digest,'hex'),encode(e.execution_price_proof_digest,'hex'),encode(e.execution_price_bounds_digest,'hex'),e.execution_tick_raw::text,e.execution_min_raw::text,e.execution_max_raw::text)
  OR n.actual_execution_price<>e.approved_execution_price
  THEN RAISE EXCEPTION 'actual independently approved execution price mode/bounds/tick required' USING ERRCODE='P8701';END IF;
  IF (f->>'BankruptcyFeePolicySHA256',f->>'EffectiveBankruptcyRateRaw8') IS DISTINCT FROM(encode(i.bankruptcy_fee_policy_digest,'hex'),i.effective_bankruptcy_rate::text)
  THEN RAISE EXCEPTION 'exact approved original bankruptcy entry-fee policy required' USING ERRCODE='P8701';END IF;
  debtor:=bitdx_v2_authority.atomic_risk_v1_check_native_leg(i,effect_arg,'DEBTOR',cap.before_debtor,f->'Debtor');
  entry_basis:=(f->'Debtor'->>'EntryReleasedRaw')::numeric;
  fee_due:=div(entry_basis*i.effective_bankruptcy_rate,100000000);
  IF n.actual_qty<=0 OR n.actual_execution_price<=0 OR (f->'Debtor'->>'QuantityRaw')::bigint<>n.actual_qty
  OR debtor.actual_fee_paid<>least(fee_due,(f->'Debtor'->>'PositionFeeReleasedRaw')::numeric) OR debtor.actual_fee_paid+debtor.actual_fee_unpaid<>fee_due OR debtor.actual_coverage_debit<>0
  THEN RAISE EXCEPTION 'actual debtor lot and separate bankruptcy fee conservation required' USING ERRCODE='P8702';END IF;
 ELSE
  IF (f->>'BankruptcyFeePolicySHA256',f->>'EffectiveBankruptcyRateRaw8',f->>'ExecutionPriceMode',f->>'ExecutionPricePolicySHA256',f->>'ExecutionPriceProofSHA256',f->>'ExecutionPriceBoundsSHA256',f->>'ExecutionPriceTickRaw',f->>'ExecutionPriceMinRaw',f->>'ExecutionPriceMaxRaw') IS DISTINCT FROM('','0','','','','','0','0','0') OR f->'Debtor' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'non-position risk effect cannot allocate a fee or lot' USING ERRCODE='P8703';END IF;
 END IF;
 completion:=h.completion_digest;
 CASE e.kind
 WHEN 'LIQUIDATION' THEN
  IF completion IS NOT NULL OR f->'Eligible' IS DISTINCT FROM 'null'::jsonb OR f->'Coverage' IS DISTINCT FROM 'null'::jsonb OR n.actual_completion_proof IS NOT NULL
  OR n.actual_trading_covered<>0 OR debtor.actual_trading_credit<>0 OR debtor.actual_trading_debit<>n.actual_debtor_paid_raw OR n.actual_debtor_paid_raw>(f->'Debtor'->>'RiskReleasedRaw')::numeric
  THEN RAISE EXCEPTION 'actual isolated liquidation debit only, no coverage or fee borrowing' USING ERRCODE='P8702';END IF;
  lost:=CASE WHEN i.debtor_side='LONG' THEN entry_basis-div(n.actual_qty::numeric*n.actual_execution_price,10000000000)
   ELSE div(n.actual_qty::numeric*n.actual_execution_price,10000000000)-entry_basis END;
  IF lost<0 OR lost<>n.actual_trading_loss_raw OR n.actual_debtor_paid_raw<>least(lost,(f->'Debtor'->>'RiskReleasedRaw')::numeric) OR debtor.actual_fee_unpaid<>n.actual_unpaid_fee_added OR n.actual_trading_deficit_added<>lost-n.actual_debtor_paid_raw
  THEN RAISE EXCEPTION 'actual realized liquidation deficit excludes unpaid fee' USING ERRCODE='P8702';END IF;
 WHEN 'LIQUIDATION_COMPLETE' THEN
  IF completion IS NOT NULL OR n.actual_completion_proof IS NULL OR f->>'LiquidationCompletionProofSHA256' IS DISTINCT FROM encode(n.actual_completion_proof,'hex')
  OR(n.actual_qty,n.actual_execution_price,n.actual_trading_loss_raw,n.actual_debtor_paid_raw,n.actual_trading_deficit_added,n.actual_trading_covered,n.actual_unpaid_fee_added)
  IS DISTINCT FROM(0::bigint,0::bigint,0::numeric,0::numeric,0::numeric,0::numeric,0::numeric)
  OR f->'Eligible' IS DISTINCT FROM 'null'::jsonb OR f->'Coverage' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'explicit actual original liquidation terminal marker required' USING ERRCODE='P8701';END IF;
  completion:=sha256(n.actual_native_facts_bytes); -- replaced below with original receipt SHA
 WHEN 'ADL' THEN
  IF completion IS NULL OR n.actual_completion_proof IS NOT NULL OR n.actual_trading_loss_raw<>n.actual_debtor_paid_raw OR n.actual_trading_deficit_added<>0
  OR n.actual_trading_covered>h.actual_trading_deficit_raw OR n.actual_qty<>e.approved_max_qty_raw
  THEN RAISE EXCEPTION 'actual prior liquidation completion/deficit required; no invented ADL shortfall' USING ERRCODE='P8702';END IF;
  eligible:=bitdx_v2_authority.atomic_risk_v1_check_native_leg(i,effect_arg,'ELIGIBLE',cap.before_eligible,f->'Eligible');
  -- Actual selected original rank cursor proof (all earlier candidates
  -- certified nonpositive at their authorized quote, no cap consumption).
  selected_price:=convert_from(e.rank_bytes,'UTF8')::jsonb->'ExecutionCursor'->-1;
  IF selected_price->>'LotID' IS DISTINCT FROM e.independently_verified_eligible_lot OR(selected_price->>'QuantityRaw')::bigint IS DISTINCT FROM n.actual_qty
  OR n.actual_execution_price IS DISTINCT FROM bitdx_v2_authority.atomic_risk_v1_bankruptcy_quote_v7(entry_basis,(f->'Debtor'->>'RiskReleasedRaw')::bigint,n.actual_qty,i.debtor_side)
  THEN RAISE EXCEPTION 'actual selected allocated bankruptcy quote/quantity cursor differs' USING ERRCODE='P8702';END IF;
  eligible_fee_due:=div((f->'Eligible'->>'EntryReleasedRaw')::numeric*(selected_price->>'EffectiveEntryFeeRateRaw8')::bigint,100000000);
  IF eligible.actual_fee_paid<>least(eligible_fee_due,(f->'Eligible'->>'PositionFeeReleasedRaw')::numeric) OR eligible.actual_fee_paid+eligible.actual_fee_unpaid<>eligible_fee_due
  THEN RAISE EXCEPTION 'actual independently admitted opposite entry fee arithmetic required' USING ERRCODE='P8702';END IF;
  -- Record actual realized loss/debit even when fully funded. Never
  -- add paid loss again to the original liquidation trading deficit.
  lost:=CASE WHEN i.debtor_side='LONG' THEN entry_basis-div(n.actual_qty::numeric*n.actual_execution_price,10000000000)
   ELSE div(n.actual_qty::numeric*n.actual_execution_price,10000000000)-entry_basis END;
  eligible_pnl:=CASE WHEN f->'Eligible'->'Before'->>'Side'='LONG' THEN div(n.actual_qty::numeric*n.actual_execution_price,10000000000)-(f->'Eligible'->>'EntryReleasedRaw')::numeric
   ELSE (f->'Eligible'->>'EntryReleasedRaw')::numeric-div(n.actual_qty::numeric*n.actual_execution_price,10000000000) END;
  IF lost<0 OR eligible_pnl<0 OR lost<>n.actual_trading_loss_raw OR debtor.actual_trading_debit<>n.actual_debtor_paid_raw
  OR n.actual_debtor_paid_raw<>lost OR lost>(f->'Debtor'->>'RiskReleasedRaw')::numeric
  OR debtor.actual_trading_credit<>0 OR eligible.actual_trading_debit<>0 OR eligible.actual_trading_credit<>eligible_pnl
  OR f->'Eligible'->'Before'->>'Mode' IS DISTINCT FROM 'ISOLATED'
  THEN RAISE EXCEPTION 'actual fully paid paired ADL loss/profit/debit required, no additional deficit' USING ERRCODE='P8702';END IF;
  SELECT * INTO STRICT k FROM bitdx_v2_authority.atomic_risk_v1_start_lot x WHERE(x.incident_id,x.lot_id)=(i.incident_id,e.independently_verified_eligible_lot);
  SELECT * INTO STRICT v FROM bitdx_v2_authority.atomic_risk_v1_consumed x WHERE(x.incident_id,x.lot_id)=(i.incident_id,k.lot_id) FOR UPDATE;
  IF (f->'Eligible'->'Before'->>'ID',f->'Eligible'->'Before'->>'OwnerID',f->'Eligible'->'Before'->>'Version',f->'Eligible'->>'QuantityRaw')
  IS DISTINCT FROM(k.lot_id,k.owner_id,e.independently_verified_eligible_version::text,n.actual_qty::text)
  OR k.owner_id=i.debtor_owner OR k.side=i.debtor_side OR v.total_qty_raw::numeric+n.actual_qty>k.cap_qty_raw OR eligible.actual_coverage_debit<>n.actual_trading_covered
  OR debtor.actual_fee_unpaid+eligible.actual_fee_unpaid<>n.actual_unpaid_fee_added
  THEN RAISE EXCEPTION 'actual ranked same-contract start lot/cumulative cap/coverage mismatch' USING ERRCODE='P8702';END IF;
 WHEN 'RESERVE' THEN
  IF completion IS NULL OR n.actual_completion_proof IS NOT NULL OR (n.actual_qty,n.actual_execution_price,n.actual_trading_loss_raw,n.actual_debtor_paid_raw,n.actual_trading_deficit_added,n.actual_unpaid_fee_added)
  IS DISTINCT FROM(0::bigint,0::bigint,0::numeric,0::numeric,0::numeric,0::numeric) OR n.actual_trading_covered<=0 OR n.actual_trading_covered>h.actual_trading_deficit_raw
  OR f->'Eligible' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'reserve only actual outstanding prior trading deficit, never unpaid fee or quantity' USING ERRCODE='P8702';END IF;
  SELECT * INTO STRICT ir FROM bitdx_v2_authority.atomic_risk_v1_incident_reserve q WHERE q.incident_id=i.incident_id;
  SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_risk_v1_reserve_custody q WHERE q.reserve_ref=ir.reserve_ref AND q.active AND q.approved_until>clock_timestamp();
  SELECT * INTO STRICT rc FROM bitdx_v2_authority.atomic_risk_v1_cash_fact q WHERE(q.effect_id,q.leg,q.tx_id)=(effect_arg,'RESERVE',cap.tx_id);
  before_res:=convert_from(cap.before_reserve,'UTF8')::jsonb;
  SELECT coalesce(sum(x.actual_trading_covered),0) INTO reserve_prior FROM bitdx_v2_authority.atomic_risk_v1_native_effect x JOIN bitdx_v2_authority.atomic_risk_v1_original_receipt o USING(effect_id) WHERE o.incident_id=i.incident_id AND o.kind='RESERVE';
  IF (rc.owner_id,rc.custody_ref,rc.funding_ref,rc.funding_digest,rc.before_version,rc.after_version,rc.after_digest,rc.before_total,rc.after_total)
  IS DISTINCT FROM(r.owner_id,r.reserve_ref,r.funding_ref,r.funding_digest,(before_res->>'revision')::bigint,r.revision,bitdx_v2_authority.atomic_risk_v1_reserve_digest(r),(before_res->>'available_raw')::numeric,r.available_raw)
  OR rc.before_digest<>sha256(cap.before_reserve) OR rc.actual_coverage_debit<>n.actual_trading_covered OR(rc.actual_trading_debit,rc.actual_trading_credit,rc.actual_fee_paid,rc.actual_fee_unpaid,rc.before_held,rc.after_held)
  IS DISTINCT FROM(0::numeric,0::numeric,0::numeric,0::numeric,0::numeric,0::numeric)
  OR r.spent_raw<>(before_res->>'spent_raw')::numeric+n.actual_trading_covered OR reserve_prior+n.actual_trading_covered>ir.approved_max_raw
  THEN RAISE EXCEPTION 'actual separately prefunded reserve balance/cap debit required' USING ERRCODE='P8702';END IF;
 ELSE RAISE EXCEPTION 'unsupported actual native risk effect' USING ERRCODE='P8703';END CASE;
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_lot_slice q WHERE q.effect_id=effect_arg)<>CASE WHEN e.kind='LIQUIDATION' THEN 1 WHEN e.kind='ADL' THEN 2 ELSE 0 END
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_cash_fact q WHERE q.effect_id=effect_arg)<>CASE WHEN e.kind IN('LIQUIDATION','RESERVE') THEN 1 WHEN e.kind='ADL' THEN 2 ELSE 0 END
 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_coverage_fact q WHERE q.effect_id=effect_arg)<>CASE WHEN n.actual_trading_covered>0 THEN 1 ELSE 0 END
 THEN RAISE EXCEPTION 'unexpected unrelated or missing actual native lot/cash/coverage fact' USING ERRCODE='P8701';END IF;
 IF n.actual_trading_covered>0 THEN
  SELECT * INTO STRICT cov FROM bitdx_v2_authority.atomic_risk_v1_coverage_fact q WHERE(q.effect_id,q.tx_id)=(effect_arg,cap.tx_id);
  coverage_doc:=f->'Coverage';
  IF cov.deficit_ledger_ref<>i.deficit_ledger_ref OR cov.actual_credit_before<>h.cumulative_coverage_raw OR cov.actual_credit_after<>h.cumulative_coverage_raw+n.actual_trading_covered
  OR cov.actual_amount<>n.actual_trading_covered OR cov.leg<>CASE WHEN e.kind='ADL' THEN 'ELIGIBLE' ELSE 'RESERVE' END
  OR(coverage_doc->>'AmountRaw',coverage_doc->>'CreditBeforeRaw',coverage_doc->>'CreditAfterRaw',coverage_doc->>'DeficitLedgerRef',coverage_doc->>'PostingSHA256')
  IS DISTINCT FROM(cov.actual_amount::text,cov.actual_credit_before::text,cov.actual_credit_after::text,cov.deficit_ledger_ref,encode(cov.original_posting_digest,'hex'))
  THEN RAISE EXCEPTION 'actual funded debit and exact trading-deficit credit required, never prospective profit' USING ERRCODE='P8702';END IF;
  IF e.kind='ADL' THEN
   IF (coverage_doc->>'Kind',coverage_doc->>'FundingOwner',coverage_doc->>'FundingRef',coverage_doc->>'FundingEvidenceRef',coverage_doc->>'FundingSHA256')
   IS DISTINCT FROM('ADL_ACTUAL_FUNDED',eligible.owner_id,eligible.custody_ref,eligible.funding_ref,encode(eligible.funding_digest,'hex'))
   OR coverage_doc->'ReserveBefore' IS DISTINCT FROM 'null'::jsonb OR coverage_doc->'ReserveAfter' IS DISTINCT FROM 'null'::jsonb
   THEN RAISE EXCEPTION 'actual eligible trader funded ADL posting required' USING ERRCODE='P8702';END IF;
  ELSE
   IF (coverage_doc->>'Kind',coverage_doc->>'FundingOwner',coverage_doc->>'FundingRef',coverage_doc->>'FundingEvidenceRef',coverage_doc->>'FundingSHA256')
   IS DISTINCT FROM('SEPARATELY_PREFUNDED_RESERVE',r.owner_id,r.reserve_ref,r.funding_ref,encode(r.funding_digest,'hex'))
   OR coverage_doc->'ReserveBefore' IS DISTINCT FROM jsonb_build_object('Ref',r.reserve_ref,'OwnerID',r.owner_id,'FundingEvidenceRef',r.funding_ref,'FundingSHA256',encode(r.funding_digest,'hex'),'ApprovalSHA256',encode(ir.original_approval_digest,'hex'),'ApprovedMaxRaw',ir.approved_max_raw::text,
   'Version',rc.before_version,'CustodySHA256',encode(rc.before_digest,'hex'),'AvailableRaw',rc.before_total::text)
   OR coverage_doc->'ReserveAfter' IS DISTINCT FROM jsonb_build_object('Ref',r.reserve_ref,'OwnerID',r.owner_id,'FundingEvidenceRef',r.funding_ref,'FundingSHA256',encode(r.funding_digest,'hex'),'ApprovalSHA256',encode(ir.original_approval_digest,'hex'),'ApprovedMaxRaw',ir.approved_max_raw::text,
   'Version',r.revision,'CustodySHA256',encode(bitdx_v2_authority.atomic_risk_v1_reserve_digest(r),'hex'),'AvailableRaw',r.available_raw::text)
   THEN RAISE EXCEPTION 'actual separate reserve proof current original approval/custody mismatch' USING ERRCODE='P8702';END IF;
  END IF;
 ELSE
  IF f->'Coverage' IS DISTINCT FROM 'null'::jsonb OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_coverage_fact x WHERE x.effect_id=effect_arg)
  THEN RAISE EXCEPTION 'no actual coverage can be counted' USING ERRCODE='P8702';END IF;
 END IF;
 next_remaining:=h.remaining_qty_raw-n.actual_qty;next_deficit:=h.actual_trading_deficit_raw+n.actual_trading_deficit_added-n.actual_trading_covered;next_unpaid:=h.unpaid_fee_raw+n.actual_unpaid_fee_added;
 IF next_remaining<0 OR next_deficit<0 THEN RAISE EXCEPTION 'actual native risk effect overconsumes quantity or cash deficit' USING ERRCODE='P8702';END IF;
 receipt:=jsonb_build_object('Version',1,'Scope',d->'Scope','Kind',e.kind,'EffectID',effect_arg,'NativeFactsSHA256',encode(n.actual_native_facts_digest,'hex'),'RankSHA256',coalesce(encode(e.rank_digest,'hex'),''),
 'Sequence',h.sequence+1,'DecisionMS',now_ms,'QuantityRaw',n.actual_qty,'ExecutionPriceRaw',n.actual_execution_price,'RemainingBeforeRaw',h.remaining_qty_raw,'RemainingAfterRaw',next_remaining,
 'ActualTradingLossRaw',n.actual_trading_loss_raw::text,'DebtorTradingPaidRaw',n.actual_debtor_paid_raw::text,'TradingDeficitAddedRaw',n.actual_trading_deficit_added::text,
 'TradingCoveredRaw',n.actual_trading_covered::text,'UnpaidFeeAddedRaw',n.actual_unpaid_fee_added::text,'DeficitBeforeRaw',h.actual_trading_deficit_raw::text,'DeficitAfterRaw',next_deficit::text,
 'UnpaidFeeBeforeRaw',h.unpaid_fee_raw::text,'UnpaidFeeAfterRaw',next_unpaid::text);
 out_bytes:=convert_to(receipt::text,'UTF8');
 witness_raw:=convert_to(jsonb_build_object('effectId',e.effect_id,'originalReceiptSha256',encode(sha256(out_bytes),'hex'),'nativeFactsSha256',encode(n.actual_native_facts_digest,'hex'),
 'actualNativeSourceWitnessSha256',encode(sf.witness_digest,'hex'),'txId',pg_current_xact_id()::text)::text,'UTF8');witness_hash:=sha256(witness_raw);
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_original_receipt VALUES(effect_arg,i.incident_id,h.sequence+1,e.kind,out_bytes,sha256(out_bytes),n.actual_native_facts_digest,witness_raw,witness_hash,pg_current_xact_id());
 IF e.kind='ADL' THEN
  UPDATE bitdx_v2_authority.atomic_risk_v1_consumed q SET total_qty_raw=total_qty_raw+n.actual_qty,last_version=(f->'Eligible'->'After'->>'Version')::bigint,
  terminal_receipt_digest=CASE WHEN (f->'Eligible'->'After'->>'QtyRaw')::bigint=0 THEN sha256(out_bytes) ELSE NULL END
  WHERE(q.incident_id,q.lot_id,q.total_qty_raw,q.last_version)=(i.incident_id,k.lot_id,v.total_qty_raw,v.last_version);
  IF NOT FOUND THEN RAISE EXCEPTION 'actual cumulative ADL cap CAS failed' USING ERRCODE='P8701';END IF;
 END IF;
 UPDATE bitdx_v2_authority.atomic_risk_v1_head q SET sequence=sequence+1,remaining_qty_raw=next_remaining,actual_trading_deficit_raw=next_deficit,unpaid_fee_raw=next_unpaid,
 cumulative_coverage_raw=cumulative_coverage_raw+n.actual_trading_covered,completion_digest=CASE WHEN e.kind='LIQUIDATION_COMPLETE' THEN sha256(out_bytes) ELSE h.completion_digest END,
 source_seq=n.actual_source_post_seq,source_digest=n.actual_source_post_digest,book_seq=n.actual_book_post_seq,book_digest=n.actual_book_post_digest,last_receipt_digest=sha256(out_bytes)
 WHERE(q.incident_id,q.sequence,q.remaining_qty_raw,q.actual_trading_deficit_raw,q.unpaid_fee_raw)=(i.incident_id,h.sequence,h.remaining_qty_raw,h.actual_trading_deficit_raw,h.unpaid_fee_raw);
 IF NOT FOUND THEN RAISE EXCEPTION 'actual committed incident head CAS failed' USING ERRCODE='P8701';END IF;
 RETURN out_bytes;
END $append$;
-- Deferred: a capture or native physical effect cannot commit without exact
-- same-XID original receipt, original witness and actual current native
-- source/custody. No planned/proposed effect advances the incident head.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_commit_guard() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $deferred$
DECLARE i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;
 h bitdx_v2_authority.atomic_risk_v1_head%ROWTYPE;n bitdx_v2_authority.atomic_risk_v1_native_effect%ROWTYPE;r bitdx_v2_authority.atomic_risk_v1_original_receipt%ROWTYPE;
 sf bitdx_v2_authority.atomic_risk_v1_source_fact%ROWTYPE;f jsonb;cap bitdx_v2_authority.atomic_risk_v1_capture%ROWTYPE;doc jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR NEW.tx_id<>pg_current_xact_id()
 THEN RAISE EXCEPTION 'actual native V7 same-XID commit required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT cap FROM bitdx_v2_authority.atomic_risk_v1_capture q WHERE q.effect_id=NEW.effect_id AND q.tx_id=NEW.tx_id;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission q WHERE q.effect_id=cap.effect_id AND q.approved_until>clock_timestamp();
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident q WHERE q.incident_id=e.incident_id;
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_native_effect q WHERE q.effect_id=cap.effect_id AND q.tx_id=cap.tx_id;
 SELECT * INTO STRICT sf FROM bitdx_v2_authority.atomic_risk_v1_source_fact q WHERE q.effect_id=cap.effect_id AND q.tx_id=cap.tx_id;
 SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_risk_v1_original_receipt q WHERE q.effect_id=cap.effect_id AND q.tx_id=cap.tx_id AND q.native_facts_digest=n.actual_native_facts_digest;
 SELECT * INTO STRICT h FROM bitdx_v2_authority.atomic_risk_v1_head q WHERE q.incident_id=i.incident_id AND q.sequence=r.sequence AND q.last_receipt_digest=r.original_digest;
 f:=convert_from(n.actual_native_facts_bytes,'UTF8')::jsonb;doc:=convert_from(r.original_bytes,'UTF8')::jsonb;
 IF floor(extract(epoch FROM clock_timestamp())*1000)::bigint>=e.mark_expires_ms
 OR NOT bitdx_v2_authority.atomic_risk_v1_scope_current(i,e,true,n.actual_source_post_seq,n.actual_book_post_seq)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_identity x WHERE(x.effect_id,x.kind,x.tx_id)=(e.effect_id,'EXIT',cap.tx_id))
 OR(h.remaining_qty_raw::text,h.actual_trading_deficit_raw::text,h.unpaid_fee_raw::text,h.source_seq,encode(h.source_digest,'hex'),h.book_seq,encode(h.book_digest,'hex')) IS DISTINCT FROM
 (doc->>'RemainingAfterRaw',doc->>'DeficitAfterRaw',doc->>'UnpaidFeeAfterRaw',n.actual_source_post_seq,encode(n.actual_source_post_digest,'hex'),n.actual_book_post_seq,encode(n.actual_book_post_digest,'hex'))
 OR convert_from(r.same_xid_witness_bytes,'UTF8')::jsonb IS DISTINCT FROM jsonb_build_object('effectId',e.effect_id,'originalReceiptSha256',encode(r.original_digest,'hex'),'nativeFactsSha256',encode(n.actual_native_facts_digest,'hex'),'actualNativeSourceWitnessSha256',encode(sf.witness_digest,'hex'),'txId',cap.tx_id::text)
 THEN RAISE EXCEPTION 'actual native V7 original receipt/source/cap state not conserved at commit' USING ERRCODE='P8701';END IF;
 IF e.kind IN('LIQUIDATION','ADL') THEN PERFORM bitdx_v2_authority.atomic_risk_v1_check_native_leg(i,e.effect_id,'DEBTOR',cap.before_debtor,f->'Debtor');END IF;
 IF e.kind='ADL' THEN PERFORM bitdx_v2_authority.atomic_risk_v1_check_native_leg(i,e.effect_id,'ELIGIBLE',cap.before_eligible,f->'Eligible');END IF;
 IF e.kind='RESERVE' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_cash_fact x JOIN bitdx_v2_authority.atomic_risk_v1_reserve_custody q ON q.reserve_ref=x.custody_ref
 WHERE (x.effect_id,x.leg,x.tx_id,q.revision,q.available_raw,bitdx_v2_authority.atomic_risk_v1_reserve_digest(q))=(e.effect_id,'RESERVE',cap.tx_id,x.after_version,x.after_total,x.after_digest))
 THEN RAISE EXCEPTION 'actual prefunded reserve debit not current at commit' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $deferred$;
CREATE CONSTRAINT TRIGGER atomic_risk_v1_capture_commit AFTER INSERT ON bitdx_v2_authority.atomic_risk_v1_capture DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_commit_guard();
CREATE CONSTRAINT TRIGGER atomic_risk_v1_receipt_commit AFTER INSERT ON bitdx_v2_authority.atomic_risk_v1_original_receipt DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_commit_guard();

-- Head and cap counters only owner-admitted immutable start or exact same
-- native capture and committed original. No direct caller mutation grant.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_ledger_guard() RETURNS trigger LANGUAGE plpgsql
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'immutable risk ledger cannot be deleted' USING ERRCODE='P8701';END IF;
 IF TG_OP='INSERT' THEN
  IF session_user<>'bitdx_futures_v7_risk_admitter' THEN RAISE EXCEPTION 'fixed actual risk start first admission required' USING ERRCODE='P8701';END IF;
  IF TG_TABLE_NAME='atomic_risk_v1_head' THEN IF NEW.sequence<>0 OR NEW.actual_trading_deficit_raw<>0 OR NEW.unpaid_fee_raw<>0 OR NEW.cumulative_coverage_raw<>0 THEN RAISE EXCEPTION 'no fabricated initial settlement' USING ERRCODE='P8701';END IF;
  ELSE IF NEW.total_qty_raw<>0 OR NEW.terminal_receipt_digest IS NOT NULL THEN RAISE EXCEPTION 'no fabricated initial ADL consumption' USING ERRCODE='P8701';END IF;END IF;
 ELSE
  IF session_user<>'bitdx_futures_v7_risk_native_executor' OR NEW.incident_id<>OLD.incident_id
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_capture c JOIN bitdx_v2_authority.atomic_risk_v1_original_receipt r USING(effect_id)
  WHERE c.incident_id=NEW.incident_id AND(c.tx_id,r.tx_id)=(pg_current_xact_id(),pg_current_xact_id()))
  THEN RAISE EXCEPTION 'only actual new same-XID original advances risk ledger' USING ERRCODE='P8701';END IF;
  IF TG_TABLE_NAME='atomic_risk_v1_head' THEN
   IF NEW.sequence<>OLD.sequence+1 OR NEW.source_seq<=OLD.source_seq OR NEW.source_digest=OLD.source_digest OR NEW.book_seq<OLD.book_seq OR (NEW.book_seq=OLD.book_seq) IS DISTINCT FROM(NEW.book_digest=OLD.book_digest) OR NEW.remaining_qty_raw>OLD.remaining_qty_raw OR NEW.unpaid_fee_raw<OLD.unpaid_fee_raw OR NEW.cumulative_coverage_raw<OLD.cumulative_coverage_raw
   THEN RAISE EXCEPTION 'actual risk immutable sequence/quantity/coverage monotonicity' USING ERRCODE='P8701';END IF;
  ELSE
   IF NEW.lot_id<>OLD.lot_id OR NEW.total_qty_raw<=OLD.total_qty_raw OR NEW.last_version<=OLD.last_version OR OLD.terminal_receipt_digest IS NOT NULL
   THEN RAISE EXCEPTION 'actual incident cap consumption cannot reset' USING ERRCODE='P8701';END IF;
  END IF;
 END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_head_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_head FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_ledger_guard();
CREATE TRIGGER atomic_risk_v1_consumed_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_consumed FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_ledger_guard();

-- Fixed protected independent reader: original exact receipt/facts/witness
-- in native sequence; no current authority fabricated, no output as payout.
CREATE FUNCTION bitdx_v2_authority.read_atomic_risk_v1_originals(incident_arg text,writer text,gen bigint,lease_hash bytea)
 RETURNS TABLE(sequence bigint,original_bytes bytea,native_facts_bytes bytea,same_xid_witness_bytes bytea,source_witness_bytes bytea,rank_bytes bytea,approval_original bytea,approval_signer_ref text,approval_key_digest bytea,approval_signature bytea)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_recovery_reader' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 THEN RAISE EXCEPTION 'fixed independently authorized original risk reader required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident q WHERE q.incident_id=incident_arg;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_lane_gate z WHERE(z.release_ref,z.release_epoch,z.lane)=(i.release_ref,i.release_epoch,i.lane) AND z.active AND z.approved_until>clock_timestamp())
 OR (i.lane='STOCK_NINE' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope s WHERE(s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest)=(i.release_ref,i.release_epoch,i.symbol,writer,gen,lease_hash) AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp()))
 OR (i.lane='BI2X_ONLY' AND NOT EXISTS(SELECT FROM bitdx_v2_authority.bi2x_atomic_v4_scope s WHERE(s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest)=(i.release_ref,i.release_epoch,i.symbol,writer,gen,lease_hash) AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp()))
 THEN RAISE EXCEPTION 'actual current separate risk reader scope required' USING ERRCODE='P8701';END IF;
 IF (SELECT count(*) FROM bitdx_v2_authority.atomic_risk_v1_original_receipt q WHERE q.incident_id=i.incident_id)>8192
 THEN RAISE EXCEPTION 'bounded actual incident originals exceeded' USING ERRCODE='P8701';END IF;
 RETURN QUERY SELECT r.sequence,r.original_bytes,n.actual_native_facts_bytes,r.same_xid_witness_bytes,f.witness_bytes,e.rank_bytes,e.approval_bytes,e.approval_signer_ref,e.approval_key_digest,e.approval_signature FROM bitdx_v2_authority.atomic_risk_v1_original_receipt r
 JOIN bitdx_v2_authority.atomic_risk_v1_native_effect n USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_source_fact f USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_effect_admission e USING(effect_id)
 WHERE r.incident_id=i.incident_id AND(r.tx_id,r.native_facts_digest)=(n.tx_id,n.actual_native_facts_digest) AND f.tx_id=r.tx_id ORDER BY r.sequence;
END $read$;

-- Actual reserved source debit may only occur in a captured native reserve
-- effect of that exact admitted incident/current separate funding role.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_reserve_capture_guard() RETURNS trigger LANGUAGE plpgsql
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF (NEW.available_raw,NEW.spent_raw,NEW.revision) IS DISTINCT FROM(OLD.available_raw,OLD.spent_raw,OLD.revision)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_risk_v1_capture c JOIN bitdx_v2_authority.atomic_risk_v1_effect_admission e USING(effect_id) JOIN bitdx_v2_authority.atomic_risk_v1_incident_reserve r ON r.incident_id=c.incident_id
 WHERE c.tx_id=pg_current_xact_id() AND e.kind='RESERVE' AND r.reserve_ref=OLD.reserve_ref AND c.before_reserve_digest=bitdx_v2_authority.atomic_risk_v1_reserve_digest(OLD))
 THEN RAISE EXCEPTION 'no actual captured same-XID approved reserve debit' USING ERRCODE='P8701';END IF;RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_risk_v1_reserve_capture_guard BEFORE UPDATE ON bitdx_v2_authority.atomic_risk_v1_reserve_custody FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_reserve_capture_guard();

-- No direct role grants or public access. The actual new forced/ADL native
-- transaction and integrated physical common source are unresolved.
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_risk_v1_incident,bitdx_v2_authority.atomic_risk_v1_start_lot,bitdx_v2_authority.atomic_risk_v1_head,
 bitdx_v2_authority.atomic_risk_v1_consumed,bitdx_v2_authority.atomic_risk_v1_reserve_custody,bitdx_v2_authority.atomic_risk_v1_incident_reserve,
 bitdx_v2_authority.atomic_risk_v1_effect_admission,bitdx_v2_authority.atomic_risk_v1_capture,bitdx_v2_authority.atomic_risk_v1_lot_slice,bitdx_v2_authority.atomic_risk_v1_cash_fact,
 bitdx_v2_authority.atomic_risk_v1_coverage_fact,bitdx_v2_authority.atomic_risk_v1_native_effect,bitdx_v2_authority.atomic_risk_v1_original_receipt,
 bitdx_v2_authority.atomic_risk_v1_lane_gate,bitdx_v2_authority.atomic_risk_v1_source_fact FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_risk_v1_reserve_digest(bitdx_v2_authority.atomic_risk_v1_reserve_custody),
 bitdx_v2_authority.atomic_risk_v1_reserve_guard(),bitdx_v2_authority.atomic_risk_v1_current_custody(text,text,bigint,text),
 bitdx_v2_authority.atomic_risk_v1_current_lot(text,text,bigint,text,text,text),bitdx_v2_authority.atomic_risk_v1_gate_guard(),
 bitdx_v2_authority.atomic_risk_v1_lock_scope(text,bigint,text,text,text,bigint,bytea),
 bitdx_v2_authority.atomic_risk_v1_scope_current(bitdx_v2_authority.atomic_risk_v1_incident,bitdx_v2_authority.atomic_risk_v1_effect_admission,boolean,bigint,bigint),
 bitdx_v2_authority.initialize_atomic_risk_v1_incident(text,text,bigint,bytea,bytea,bytea,bytea),
 bitdx_v2_authority.atomic_risk_v1_bankruptcy_quote_v7(numeric,bigint,bigint,text),bitdx_v2_authority.atomic_risk_v1_check_rank(bitdx_v2_authority.atomic_risk_v1_incident,bitdx_v2_authority.atomic_risk_v1_effect_admission,bitdx_v2_authority.atomic_risk_v1_head),
 bitdx_v2_authority.atomic_risk_v1_capture_before(text,bytea,bytea,bytea,bytea),bitdx_v2_authority.atomic_risk_v1_physical_fact_guard(),
 bitdx_v2_authority.atomic_risk_v1_check_native_leg(bitdx_v2_authority.atomic_risk_v1_incident,text,text,bytea,jsonb),
 bitdx_v2_authority.append_atomic_risk_v1_original(text),bitdx_v2_authority.atomic_risk_v1_commit_guard(),bitdx_v2_authority.atomic_risk_v1_ledger_guard(),
 bitdx_v2_authority.read_atomic_risk_v1_originals(text,text,bigint,bytea),bitdx_v2_authority.atomic_risk_v1_reserve_capture_guard() FROM PUBLIC;
COMMIT;
