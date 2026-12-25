-- Fee-aware STOCK_FEE_V1 native allocation prerequisite.
-- SOURCE ONLY. The first statement deliberately refuses installation;
-- remove it only together with the reviewed exclusive fee-mode admission,
-- fixed full atomic-plan executor, versioned original Book/source/outcome,
-- signed recovery and deferred same-transaction native integration.
-- No credentials, roles, grants, cash seed, service or existing ledger copy.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
DO $review_stop$ BEGIN RAISE EXCEPTION 'fee-aware full native atomic executor and source witness not integrated' USING ERRCODE='P8701'; END $review_stop$;

-- Fresh-only migration: do not reinterpret an already admitted zero-fee
-- account, policy, order, receipt or original witness.
LOCK TABLE bitdx_v2_authority.atomic_v3_scope,bitdx_v2_authority.atomic_v3_custody,
 bitdx_v2_authority.atomic_v3_policy,bitdx_v2_authority.atomic_v3_orders,bitdx_v2_authority.atomic_v3_lots,
 bitdx_v2_authority.atomic_v3_receipts,bitdx_v2_authority.atomic_v3_outcomes,
 bitdx_v2_authority.atomic_v3_witness,bitdx_v2_authority.atomic_v3_exit_receipts IN ACCESS EXCLUSIVE MODE;
DO $fresh$ BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_custody)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_policy) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lots) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_outcomes) OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_witness)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts) THEN
  RAISE EXCEPTION 'fee-aware source requires exclusive uninitialized dedicated stock ledger' USING ERRCODE='P8701';
 END IF;
END $fresh$;
-- Separate OPENING execution-fee hold, never usable as risk or position
-- bankruptcy collateral. Existing zero-fee schema's new column starts at
-- zero; the full versioned fee executor must explicitly supply it.
ALTER TABLE bitdx_v2_authority.atomic_v3_orders ADD COLUMN opening_fee_raw bigint NOT NULL DEFAULT 0 CHECK(opening_fee_raw>=0 AND (state='OPEN' OR opening_fee_raw=0));
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_scope(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 approval_ref text NOT NULL CHECK(approval_ref<>''),approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 approved_until timestamptz NOT NULL,active boolean NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_v3_scope
);
-- The original outer plan and the authenticated inner plan remain different
-- bytes. Only the independently authorized fixed fee plan adapter may bind
-- the exact cryptographic evidence; no ambient authority and no raw token.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_plan(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_mode_plan_intake_v3,
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 order_id text NOT NULL UNIQUE,owner_id text NOT NULL,writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),
 lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 inner_digest bytea NOT NULL CHECK(octet_length(inner_digest)=32),
 outer_bytes bytea NOT NULL CHECK(octet_length(outer_bytes) BETWEEN 1 AND 1048576),
 outer_digest bytea NOT NULL UNIQUE CHECK(outer_digest=sha256(outer_bytes)),
 outer_policy_key_digest bytea NOT NULL CHECK(octet_length(outer_policy_key_digest)=32),
 outer_owner_key_digest bytea NOT NULL CHECK(octet_length(outer_owner_key_digest)=32 AND outer_owner_key_digest<>outer_policy_key_digest),
 outer_policy_signature bytea NOT NULL CHECK(octet_length(outer_policy_signature)=64),
 outer_owner_signature bytea NOT NULL CHECK(octet_length(outer_owner_signature)=64),
 approved_until timestamptz NOT NULL,
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_fee_v1_scope
);
CREATE TRIGGER atomic_fee_v1_plan_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_plan
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_terms(
 terms_digest bytea PRIMARY KEY CHECK(octet_length(terms_digest)=32),terms_bytes bytea NOT NULL CHECK(octet_length(terms_bytes) BETWEEN 1 AND 8192 AND sha256(terms_bytes)=terms_digest),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,owner_id text NOT NULL,policy_ref text NOT NULL,policy_digest bytea NOT NULL CHECK(octet_length(policy_digest)=32),
 independent_signer_ref text NOT NULL CHECK(independent_signer_ref<>''),signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),
 signature bytea NOT NULL CHECK(octet_length(signature)=64),approved_until timestamptz NOT NULL,
 FOREIGN KEY(release_ref,release_epoch,symbol,policy_ref) REFERENCES bitdx_v2_authority.atomic_v3_policy
);
CREATE TRIGGER atomic_fee_v1_terms_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_terms
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Native fixed role-to-effect plan lineage; maker consent and policy terms
-- proof independently verified by the protected adapter before admission.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_legs(
 plan_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_plan,effect_id text NOT NULL,
 role text NOT NULL CHECK(role IN('MAKER','TAKER')),order_id text NOT NULL,owner_id text NOT NULL,
 terms_digest bytea NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_terms,
 expected_order_version bigint NOT NULL CHECK(expected_order_version>0),expected_custody_version bigint NOT NULL CHECK(expected_custody_version>0),
 qty_raw bigint NOT NULL CHECK(qty_raw>0),price_raw bigint NOT NULL CHECK(price_raw>0),
 maker_key_digest bytea, maker_signature bytea,
 CHECK((role='MAKER' AND maker_key_digest IS NOT NULL AND maker_signature IS NOT NULL AND octet_length(maker_key_digest)=32 AND octet_length(maker_signature)=64)
 OR (role='TAKER' AND maker_key_digest IS NULL AND maker_signature IS NULL)),
 PRIMARY KEY(effect_id,role),UNIQUE(plan_ref,effect_id,role)
);
CREATE TRIGGER atomic_fee_v1_legs_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_legs
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Explicit recipient-specific nonspendable custody, shares never credited
-- into public or trader balances. No funded cash at enrollment. Recipient
-- approval and identities are independently admitted and fixed.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_recipients(
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 recipient_id text NOT NULL,custody_ref text NOT NULL UNIQUE CHECK(custody_ref<>''),asset text NOT NULL CHECK(asset='BI2XUSD'),
 approval_ref text NOT NULL CHECK(approval_ref<>''),approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 approved_until timestamptz NOT NULL,active boolean NOT NULL,
 credited_raw numeric(38,0) NOT NULL CHECK(credited_raw>=0),revision bigint NOT NULL CHECK(revision>0),
 PRIMARY KEY(release_ref,release_epoch,symbol,recipient_id),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_fee_v1_scope
);
CREATE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_recipient() RETURNS trigger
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
 OR (NEW.credited_raw<>OLD.credited_raw AND (session_user<>'bitdx_futures_v3_fee_atomic_executor' OR NEW.revision<>OLD.revision+1))
 OR (NEW.credited_raw=OLD.credited_raw AND NEW.revision<>OLD.revision)
 THEN RAISE EXCEPTION 'recipient credit is immutable and nonspendable' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_fee_v1_recipient_guard BEFORE INSERT OR UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_recipients
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_v1_recipient();
-- Independent protected terms admitted above are exact original bytes. This
-- native calculation repeats the canonical Go atom semantics, with no rate
-- default or fallback. These functions perform no monetary mutation.
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_effective(t jsonb,OUT maker_rate bigint,OUT taker_rate bigint)
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $rate$
DECLARE gm numeric; gt numeric; sm numeric; st numeric; disc numeric; cls text;
BEGIN
 IF t->>'version' IS DISTINCT FROM '1' OR t->>'lane' IS DISTINCT FROM 'STOCK_FEE_V1'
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
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_reserve(t jsonb,q bigint,ceiling bigint) RETURNS bigint
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $reserve$
DECLARE rates record;n numeric;f numeric;
BEGIN
 IF q<1 OR ceiling<1 THEN RAISE EXCEPTION 'invalid independent opening-fee quantity' USING ERRCODE='P8703'; END IF;
 SELECT * INTO STRICT rates FROM bitdx_v2_authority.atomic_fee_v1_effective(t);
 n:=div(q::numeric*ceiling+9999999999,10000000000);
 f:=div(n*greatest(rates.maker_rate,rates.taker_rate)+99999999,100000000);
 IF n<1 OR n>9223372036854775807 OR f>9223372036854775807 THEN RAISE EXCEPTION 'fee reserve outside atom range' USING ERRCODE='P8702'; END IF;
 RETURN f::bigint;
END $reserve$;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_allocation(t jsonb,role_arg text,q bigint,px bigint,
 OUT notional_raw bigint,OUT effective_rate bigint,OUT fee_raw bigint,OUT referral_raw bigint,OUT treasury_raw bigint)
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $allocation$
DECLARE rates record;n numeric;f numeric;share numeric;ref numeric;
BEGIN
 IF q<1 OR px<1 OR role_arg NOT IN('MAKER','TAKER') THEN RAISE EXCEPTION 'invalid exact fee allocation request' USING ERRCODE='P8703'; END IF;
 SELECT * INTO STRICT rates FROM bitdx_v2_authority.atomic_fee_v1_effective(t);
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
-- Native observed before/after ledger proof must be written by the actual
-- fee-aware effect, never reconstructed from a planned allocation.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_leg_receipts(
 plan_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_plan,effect_id text NOT NULL,role text NOT NULL,
 terms_digest bytea NOT NULL REFERENCES bitdx_v2_authority.atomic_fee_v1_terms,
 order_id text NOT NULL,owner_id text NOT NULL,qty_raw bigint NOT NULL CHECK(qty_raw>0),price_raw bigint NOT NULL CHECK(price_raw>0),
 order_version_before bigint NOT NULL,order_version_after bigint NOT NULL CHECK(order_version_after=order_version_before+1),
 custody_version_before bigint NOT NULL,custody_version_after bigint NOT NULL CHECK(custody_version_after=custody_version_before+1),
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,
 held_before numeric(38,0) NOT NULL,held_after numeric(38,0) NOT NULL,
 opening_before bigint NOT NULL CHECK(opening_before>=0),opening_after bigint NOT NULL CHECK(opening_after>=0),
 notional_raw bigint NOT NULL CHECK(notional_raw>0),effective_rate bigint NOT NULL CHECK(effective_rate BETWEEN 0 AND 100000000),
 fee_raw bigint NOT NULL CHECK(fee_raw>=0),referral_raw bigint NOT NULL CHECK(referral_raw>=0),treasury_raw bigint NOT NULL CHECK(treasury_raw>=0),
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),
 original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),tx_id xid8 NOT NULL,
 PRIMARY KEY(effect_id,role),FOREIGN KEY(plan_ref,effect_id,role) REFERENCES bitdx_v2_authority.atomic_fee_v1_legs(plan_ref,effect_id,role),
 CHECK(total_before-total_after=fee_raw AND total_after>=held_after AND held_after>=0 AND total_before>=held_before AND held_before>=0
 AND fee_raw::numeric+opening_after<=opening_before AND referral_raw::numeric+treasury_raw=fee_raw)
);
CREATE TRIGGER atomic_fee_v1_leg_receipt_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_leg_receipts
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_postings(
 effect_id text NOT NULL,role text NOT NULL,kind text NOT NULL CHECK(kind IN('REFERRAL','TREASURY')),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,recipient_id text NOT NULL,
 custody_ref text NOT NULL,approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 credited_before numeric(38,0) NOT NULL,credited_after numeric(38,0) NOT NULL,amount_raw bigint NOT NULL CHECK(amount_raw>=0),
 revision_before bigint NOT NULL,revision_after bigint NOT NULL,
 original_bytes bytea NOT NULL CHECK(octet_length(original_bytes) BETWEEN 1 AND 8192),
 original_digest bytea NOT NULL UNIQUE CHECK(original_digest=sha256(original_bytes)),
 tx_id xid8 NOT NULL,PRIMARY KEY(effect_id,role,kind),
 FOREIGN KEY(effect_id,role) REFERENCES bitdx_v2_authority.atomic_fee_v1_leg_receipts DEFERRABLE INITIALLY DEFERRED,
 FOREIGN KEY(release_ref,release_epoch,symbol,recipient_id) REFERENCES bitdx_v2_authority.atomic_fee_v1_recipients,
 CHECK(credited_before>=0 AND credited_after-credited_before=amount_raw
 AND revision_after=revision_before+CASE WHEN amount_raw>0 THEN 1 ELSE 0 END)
);
CREATE TRIGGER atomic_fee_v1_posting_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_postings
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Native recipient totals must equal original posting ledger, not mutable
-- approval totals. Deferred checks are under the controlled executor; no
-- claim of arbitrary transaction-control or wall-clock after COMMIT.
CREATE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_recipient_balance() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $balance$
DECLARE total numeric;posted numeric;
BEGIN
 SELECT credited_raw INTO STRICT total FROM bitdx_v2_authority.atomic_fee_v1_recipients WHERE
 (release_ref,release_epoch,symbol,recipient_id)=(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.recipient_id);
 SELECT coalesce(sum(amount_raw),0) INTO posted FROM bitdx_v2_authority.atomic_fee_v1_postings WHERE
 (release_ref,release_epoch,symbol,recipient_id)=(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.recipient_id);
 IF total<>posted THEN RAISE EXCEPTION 'fee recipient balance lacks actual immutable postings' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $balance$;
CREATE CONSTRAINT TRIGGER atomic_fee_v1_recipient_balance AFTER UPDATE ON bitdx_v2_authority.atomic_fee_v1_recipients
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW WHEN(OLD.credited_raw IS DISTINCT FROM NEW.credited_raw)
 EXECUTE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_recipient_balance();
CREATE CONSTRAINT TRIGGER atomic_fee_v1_posting_balance AFTER INSERT ON bitdx_v2_authority.atomic_fee_v1_postings
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_recipient_balance();

-- Native fee-aware held reconciliation. The full fee mode must use this at
-- reservation, fills, cancellation, close and deferred end-of-transaction.
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_check_custody(c bitdx_v2_authority.atomic_v3_custody)
 RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $check$
DECLARE held numeric;
BEGIN
 SELECT coalesce(sum(o.risk_raw::numeric+o.fee_raw+o.opening_fee_raw),0)+
 (SELECT coalesce(sum(l.risk_raw::numeric+l.fee_raw),0) FROM bitdx_v2_authority.atomic_v3_live_lots l
 WHERE (l.release_ref,l.release_epoch,l.owner_id)=(c.release_ref,c.release_epoch,c.owner_id))
 INTO held FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.owner_id,o.state)=(c.release_ref,c.release_epoch,c.owner_id,'OPEN');
 IF c.held_raw<>held OR c.total_raw<c.held_raw OR c.held_raw<0 THEN
  RAISE EXCEPTION 'fee-aware actual dedicated held components not reconciled' USING ERRCODE='P8701';
 END IF;
END $check$;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_recipient_digest(r bitdx_v2_authority.atomic_fee_v1_recipients,credited numeric,rev bigint)
 RETURNS bytea LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $digest$
 SELECT sha256(convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','releaseRef',r.release_ref,'releaseEpoch',r.release_epoch,
 'symbol',r.symbol,'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'asset',r.asset,
 'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),'creditedRaw',credited::text,'revision',rev)::text,'UTF8'));
$digest$;
-- Credit an actual locked nonspendable recipient, preserving the original
-- prehead across repeated legs in this same transaction. No positive
-- credit can arise without an original same-tx native leg and proof.
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_credit(rec bitdx_v2_authority.atomic_fee_v1_leg_receipts,kind_arg text,terms jsonb)
 RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $credit$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE; r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;
 expected jsonb;amt bigint;pre_amount numeric;pre_revision bigint;after_amount numeric;after_revision bigint;original bytea;actual bitdx_v2_authority.atomic_fee_v1_leg_receipts%ROWTYPE;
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
 WHERE (a.release_ref,a.release_epoch,a.symbol,a.recipient_id)=(r.release_ref,r.release_epoch,r.symbol,r.recipient_id); END IF;
 original:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'effectId',rec.effect_id,'role',rec.role,'kind',kind_arg,
 'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),
 'custodyVersionBefore',r.revision,'custodyVersionAfter',after_revision,'custodySha256Before',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,r.credited_raw,r.revision),'hex'),
 'custodySha256After',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,after_amount,after_revision),'hex'),
 'creditedBeforeRaw',r.credited_raw::text,'creditedAfterRaw',after_amount::text,'creditRaw',amt)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_postings VALUES(rec.effect_id,rec.role,kind_arg,r.release_ref,r.release_epoch,r.symbol,r.recipient_id,r.custody_ref,r.approval_digest,
 r.credited_raw,after_amount,amt,r.revision,after_revision,original,sha256(original),rec.tx_id);
END $credit$;

-- Genuine native opening-leg accounting for the future single fee-plan
-- core. The installation gate above remains: the complete plan admission,
-- reserve/remainder, original effect outcome+source witness and exclusive
-- dispatch must be wired and reviewed before this function can be mounted.
-- No caller-supplied debit/fee/output amounts or legacy ledger operations.
CREATE FUNCTION bitdx_v2_authority.atomic_fee_v1_apply_opening_leg(plan_arg text,effect_arg text,role_arg text,lease_hash bytea)
 RETURNS bitdx_v2_authority.atomic_fee_v1_leg_receipts LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE; ip bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 sc bitdx_v2_authority.atomic_v3_scope%ROWTYPE; fs bitdx_v2_authority.atomic_fee_v1_scope%ROWTYPE;
 l bitdx_v2_authority.atomic_fee_v1_legs%ROWTYPE; terms bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE;
 o bitdx_v2_authority.atomic_v3_orders%ROWTYPE; c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; after_c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; pol bitdx_v2_authority.atomic_v3_policy%ROWTYPE;
 outer_json jsonb; inner_json jsonb; fill jsonb; fee_fill jsonb; t jsonb; alloc record; actual_approval bitdx_v2_authority.atomic_v3_effect_approvals%ROWTYPE;
 entry_hold record; left_hold record; left_q bigint;rr bigint:=0;ff bigint:=0;oo bigint:=0;new_held numeric;new_total numeric;
 original bytea; rec bitdx_v2_authority.atomic_fee_v1_leg_receipts%ROWTYPE;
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
 IF role_arg='MAKER' AND (o.version::text,c.revision::text,encode(bitdx_v2_authority.atomic_v3_custody_digest(c),'hex'),encode(o.policy_digest,'hex'),o.remaining_raw::text)
 IS DISTINCT FROM (fill->>'makerOrderVersion',fill->>'makerCustodyVersion',fill->>'makerCustodySha256',fill->>'makerPolicySha256',fill->>'makerAvailableQtyRaw')
 THEN RAISE EXCEPTION 'fee maker actual prehead differs from original consent' USING ERRCODE='P8701'; END IF;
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
 INSERT INTO bitdx_v2_authority.atomic_v3_lots VALUES(actual_approval.trade_id||':'||o.side,o.order_id,effect_arg,o.release_ref,o.release_epoch,o.symbol,o.owner_id,o.side,l.qty_raw,l.price_raw,entry_hold.notional,entry_hold.risk,entry_hold.fee,1);
 UPDATE bitdx_v2_authority.atomic_v3_orders SET remaining_raw=left_q,filled_raw=filled_raw+l.qty_raw,risk_raw=rr,fee_raw=ff,opening_fee_raw=oo,version=version+1,
 state=CASE WHEN left_q=0 THEN 'FILLED' ELSE 'OPEN' END WHERE order_id=o.order_id;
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
 PERFORM bitdx_v2_authority.atomic_fee_v1_credit(rec,'REFERRAL',t);
 PERFORM bitdx_v2_authority.atomic_fee_v1_credit(rec,'TREASURY',t);
 SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody x WHERE (x.release_ref,x.release_epoch,x.owner_id)=(o.release_ref,o.release_epoch,o.owner_id);
 PERFORM bitdx_v2_authority.atomic_fee_v1_check_custody(c);
 RETURN rec;
END $leg$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_fee_v1_check_custody(bitdx_v2_authority.atomic_v3_custody),
 bitdx_v2_authority.atomic_fee_v1_recipient_digest(bitdx_v2_authority.atomic_fee_v1_recipients,numeric,bigint),
 bitdx_v2_authority.atomic_fee_v1_credit(bitdx_v2_authority.atomic_fee_v1_leg_receipts,text,jsonb),
 bitdx_v2_authority.atomic_fee_v1_apply_opening_leg(text,text,text,bytea) FROM PUBLIC;


-- Future full atomic plan writes exactly one original fee outcome and one
-- original fee-aware source/Book witness. This component never fabricates
-- that outcome. The deferred leg gate prevents standalone fee mutation
-- from committing without their exact same-transaction lineage.
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_outcomes(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_v1_plan,
 outer_digest bytea NOT NULL UNIQUE CHECK(octet_length(outer_digest)=32),
 outcome_bytes bytea NOT NULL CHECK(octet_length(outcome_bytes) BETWEEN 1 AND 2097152),
 outcome_digest bytea NOT NULL UNIQUE CHECK(outcome_digest=sha256(outcome_bytes)),
 tx_id xid8 NOT NULL
);
CREATE TABLE bitdx_v2_authority.atomic_fee_v1_witness(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_v1_outcomes,
 outer_digest bytea NOT NULL CHECK(octet_length(outer_digest)=32),
 outcome_digest bytea NOT NULL CHECK(octet_length(outcome_digest)=32),
 pre_source_digest bytea NOT NULL CHECK(octet_length(pre_source_digest)=32),
 pre_book_digest bytea NOT NULL CHECK(octet_length(pre_book_digest)=32),
 post_source_bytes bytea NOT NULL CHECK(octet_length(post_source_bytes) BETWEEN 1 AND 2097152),
 post_book_bytes bytea NOT NULL CHECK(octet_length(post_book_bytes) BETWEEN 1 AND 1048576),
 post_source_digest bytea NOT NULL CHECK(post_source_digest=sha256(post_source_bytes)),
 post_book_digest bytea NOT NULL CHECK(post_book_digest=sha256(post_book_bytes)),
 tx_id xid8 NOT NULL
);
CREATE TRIGGER atomic_fee_v1_outcome_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_outcomes
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_fee_v1_witness_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_v1_witness
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_leg_commit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE; terms bitdx_v2_authority.atomic_fee_v1_terms%ROWTYPE; d jsonb; t jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'fixed controlled fee native transaction required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=NEW.plan_ref AND approved_until>clock_timestamp();
 SELECT * INTO STRICT terms FROM bitdx_v2_authority.atomic_fee_v1_terms WHERE terms_digest=NEW.terms_digest AND approved_until>clock_timestamp();
 t:=convert_from(terms.terms_bytes,'UTF8')::jsonb;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope s WHERE (s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,s.token_digest)
 =(p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,p.lease_digest) AND s.active AND least(s.approved_until,s.lease_expires_at)>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope s WHERE (s.release_ref,s.release_epoch,s.symbol)=(p.release_ref,p.release_epoch,p.symbol) AND s.active AND s.approved_until>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_policy z WHERE (z.release_ref,z.release_epoch,z.symbol,z.policy_ref,z.policy_digest)
 =(terms.release_ref,terms.release_epoch,terms.symbol,terms.policy_ref,terms.policy_digest) AND z.active AND z.approved_until>clock_timestamp())
 OR coalesce((t->>'expiresUnix')::numeric,0)<=extract(epoch FROM clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_outcomes o JOIN bitdx_v2_authority.atomic_fee_v1_witness w USING(plan_ref)
 WHERE (o.plan_ref,o.outer_digest,o.tx_id,w.outer_digest,w.outcome_digest,w.tx_id)=(p.plan_ref,p.outer_digest,NEW.tx_id,p.outer_digest,o.outcome_digest,NEW.tx_id))
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts peer WHERE peer.effect_id=NEW.effect_id AND peer.role<>NEW.role AND peer.plan_ref=NEW.plan_ref AND peer.tx_id=NEW.tx_id)
 THEN RAISE EXCEPTION 'fee leg cannot commit outside complete matching native plan/witness' USING ERRCODE='P8701'; END IF;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_postings z WHERE (z.effect_id,z.role,z.kind,z.amount_raw,z.tx_id)
 =(NEW.effect_id,NEW.role,'TREASURY',NEW.treasury_raw,NEW.tx_id) AND
 (z.release_ref,z.release_epoch,z.symbol,z.recipient_id,z.custody_ref,encode(z.approval_digest,'hex'))=
 (p.release_ref,p.release_epoch,p.symbol,t->'treasury'->>'recipientId',t->'treasury'->>'custodyRef',t->'treasury'->>'approvalSha256'))
 OR ((t->'referral'='null'::jsonb) AND EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_postings z WHERE (z.effect_id,z.role,z.kind)=(NEW.effect_id,NEW.role,'REFERRAL')))
 OR ((t->'referral'<>'null'::jsonb) AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_postings z WHERE (z.effect_id,z.role,z.kind,z.amount_raw,z.tx_id)
 =(NEW.effect_id,NEW.role,'REFERRAL',NEW.referral_raw,NEW.tx_id) AND
 (z.release_ref,z.release_epoch,z.symbol,z.recipient_id,z.custody_ref,encode(z.approval_digest,'hex'))=
 (p.release_ref,p.release_epoch,p.symbol,t->'referral'->>'recipientId',t->'referral'->>'custodyRef',t->'referral'->>'approvalSha256')))
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_postings z WHERE (z.effect_id,z.role)=(NEW.effect_id,NEW.role)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_recipients r WHERE (r.release_ref,r.release_epoch,r.symbol,r.recipient_id,r.custody_ref,r.approval_digest)
 =(z.release_ref,z.release_epoch,z.symbol,z.recipient_id,z.custody_ref,z.approval_digest) AND r.active AND r.approved_until>clock_timestamp()))
 THEN RAISE EXCEPTION 'fee original split or recipient authorization incomplete at deferred check' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER atomic_fee_v1_leg_commit AFTER INSERT ON bitdx_v2_authority.atomic_fee_v1_leg_receipts
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_atomic_fee_v1_leg_commit();
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_fee_v1_outcomes,bitdx_v2_authority.atomic_fee_v1_witness FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_atomic_fee_v1_leg_commit() FROM PUBLIC;

-- Do not expose helper functions to PUBLIC or an executor role in this
-- prerequisite. Full dedicated wrapper and role ACL review are mandatory.
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_fee_v1_effective(jsonb),
 bitdx_v2_authority.atomic_fee_v1_reserve(jsonb,bigint,bigint),
 bitdx_v2_authority.atomic_fee_v1_allocation(jsonb,text,bigint,bigint) FROM PUBLIC;
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_fee_v1_scope,bitdx_v2_authority.atomic_fee_v1_plan,
 bitdx_v2_authority.atomic_fee_v1_terms,bitdx_v2_authority.atomic_fee_v1_legs,
 bitdx_v2_authority.atomic_fee_v1_recipients,bitdx_v2_authority.atomic_fee_v1_leg_receipts,
 bitdx_v2_authority.atomic_fee_v1_postings FROM PUBLIC;
COMMIT;
