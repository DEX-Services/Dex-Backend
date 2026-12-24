-- Candidate: after the actual ad1b94cd stock partial/whole/cancel exit and
-- e5ac6063 bot opening grant migration. Fresh authority source only.
-- No actual role, key, grant, funding, DDL execution or mount.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
LOCK TABLE bitdx_v2_authority.atomic_v3_exit_intake,bitdx_v2_authority.atomic_v3_exit_receipts,
 bitdx_v2_authority.atomic_v3_bot_grant_intake,bitdx_v2_authority.atomic_v3_bot_grant_consumption IN SHARE ROW EXCLUSIVE MODE;
DO $fresh$
BEGIN
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_roles r ON r.oid=p.proowner
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.execute_atomic_v3_exit_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea)')
 AND p.prosecdef AND r.rolname='bitdx_futures_v2_wallet_authority'
 AND sha256(convert_to(p.prosrc,'UTF8'))=decode('8f4367a603f00befcb40f0aabdc867214a52319f066bfab0c6295c2443c9190a','hex'))
 OR NOT EXISTS(SELECT FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_roles r ON r.oid=p.proowner
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.check_atomic_v3_exit_commit()')
 AND p.prosecdef AND r.rolname='bitdx_futures_v2_wallet_authority'
 AND sha256(convert_to(p.prosrc,'UTF8'))=decode('d0830aa49aece5069509be356ccb9bbafd95ec6ca916ef36a4e5fe3946b3dca1','hex'))
 THEN RAISE EXCEPTION 'exact final dedicated exit/deferred source required' USING ERRCODE='P8701'; END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_roles r ON r.oid=p.proowner
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_v3_execute_private_core(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea)')
 AND NOT p.prosecdef AND r.rolname='bitdx_futures_v2_wallet_authority' AND sha256(convert_to(p.prosrc,'UTF8'))=decode('40b688626275b7e962551f9aa35489a906cf78f653c7bbe4c743306dc52c5d94','hex'))
 OR NOT EXISTS(SELECT FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_roles r ON r.oid=p.proowner
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.check_atomic_v3_commit()')
 AND p.prosecdef AND r.rolname='bitdx_futures_v2_wallet_authority' AND sha256(convert_to(p.prosrc,'UTF8'))=decode('80ea6dbacf86821d29fdf7f5381470a477881bd728a53af754f6c2600874dcb3','hex'))
 OR NOT EXISTS(SELECT FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_roles r ON r.oid=p.proowner
 WHERE p.oid=to_regprocedure('bitdx_v2_authority.check_atomic_v3_bot_grant_intake()')
 AND NOT p.prosecdef AND r.rolname='bitdx_futures_v2_wallet_authority' AND sha256(convert_to(p.prosrc,'UTF8'))=decode('cf6f07e2f46553cc6708934afce6a00be718783a23d06e145a0943cd3b200077','hex'))
 THEN RAISE EXCEPTION 'exact integrated bot opening source required' USING ERRCODE='P8701'; END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_intake)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_intake)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_consumption)
 THEN RAISE EXCEPTION 'fresh bot global grant namespace required; preserve prior evidence' USING ERRCODE='P8701'; END IF;
END $fresh$;
-- No default: independently admitted exit producer chooses exact actor kind.
ALTER TABLE bitdx_v2_authority.atomic_v3_exit_intake
 ADD COLUMN actor_kind text NOT NULL CHECK(actor_kind IN('OWNER','BOT_CANCEL'));

-- Shared native stable issuer nonce/ref namespace across opening and cancel,
-- including rotated key refs. Protected original grant intake only.
CREATE TABLE bitdx_v2_authority.atomic_v3_bot_global_grant(
 issuer_ref text NOT NULL,nonce text NOT NULL,grant_ref text NOT NULL,
 grant_kind text NOT NULL CHECK(grant_kind IN('OPEN','CANCEL')),
 action_key text NOT NULL,plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 evidence_digest bytea NOT NULL CHECK(octet_length(evidence_digest)=32),
 PRIMARY KEY(issuer_ref,nonce), UNIQUE(issuer_ref,grant_ref),
 UNIQUE(issuer_ref,nonce,grant_ref,grant_kind,action_key,plan_digest,evidence_digest)
);
CREATE TABLE bitdx_v2_authority.atomic_v3_bot_global_consumption(
 issuer_ref text NOT NULL,nonce text NOT NULL,grant_ref text NOT NULL,
 grant_kind text NOT NULL,action_key text NOT NULL,plan_digest bytea NOT NULL,evidence_digest bytea NOT NULL,
 outcome_digest bytea NOT NULL CHECK(octet_length(outcome_digest)=32), tx_id xid8 NOT NULL,
 PRIMARY KEY(issuer_ref,nonce),UNIQUE(issuer_ref,grant_ref),
 UNIQUE(issuer_ref,nonce,grant_ref,grant_kind,action_key,plan_digest,evidence_digest,outcome_digest),
 FOREIGN KEY(issuer_ref,nonce,grant_ref,grant_kind,action_key,plan_digest,evidence_digest)
 REFERENCES bitdx_v2_authority.atomic_v3_bot_global_grant(issuer_ref,nonce,grant_ref,grant_kind,action_key,plan_digest,evidence_digest)
);
ALTER TABLE bitdx_v2_authority.atomic_v3_bot_grant_intake ADD COLUMN grant_kind text GENERATED ALWAYS AS ('OPEN'::text) STORED;
ALTER TABLE bitdx_v2_authority.atomic_v3_bot_grant_intake ADD FOREIGN KEY(issuer_ref,nonce,grant_ref,grant_kind,plan_ref,plan_digest,evidence_digest)
 REFERENCES bitdx_v2_authority.atomic_v3_bot_global_grant(issuer_ref,nonce,grant_ref,grant_kind,action_key,plan_digest,evidence_digest);
ALTER TABLE bitdx_v2_authority.atomic_v3_bot_grant_consumption ADD COLUMN grant_kind text GENERATED ALWAYS AS ('OPEN'::text) STORED;
ALTER TABLE bitdx_v2_authority.atomic_v3_bot_grant_consumption ADD FOREIGN KEY(issuer_ref,nonce,grant_ref,grant_kind,plan_ref,plan_digest,evidence_digest,outcome_digest)
 REFERENCES bitdx_v2_authority.atomic_v3_bot_global_consumption(issuer_ref,nonce,grant_ref,grant_kind,action_key,plan_digest,evidence_digest,outcome_digest);
CREATE FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_open_grant()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $open$
BEGIN
 INSERT INTO bitdx_v2_authority.atomic_v3_bot_global_grant VALUES(
 NEW.issuer_ref,NEW.nonce,NEW.grant_ref,'OPEN',NEW.plan_ref,NEW.plan_digest,NEW.evidence_digest);
 RETURN NEW;
END $open$;
CREATE FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_open_consumption()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $open$
BEGIN
 IF NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'native opening consumption requires actual current transaction' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.atomic_v3_bot_global_consumption VALUES(
 NEW.issuer_ref,NEW.nonce,NEW.grant_ref,'OPEN',NEW.plan_ref,NEW.plan_digest,NEW.evidence_digest,NEW.outcome_digest,NEW.tx_id);
 RETURN NEW;
END $open$;
CREATE TRIGGER atomic_v3_bot_global_open_grant BEFORE INSERT ON bitdx_v2_authority.atomic_v3_bot_grant_intake
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_open_grant();
CREATE TRIGGER atomic_v3_bot_global_open_consumption BEFORE INSERT ON bitdx_v2_authority.atomic_v3_bot_grant_consumption
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_open_consumption();

-- Additional bot cancel proof is protected owner-only intake. Original
-- opening consumption is mandatory; signed shape is not an opening proof.
CREATE TABLE bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_v3_exit_intake(action_ref),
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 opening_plan_ref text NOT NULL REFERENCES bitdx_v2_authority.atomic_v3_bot_grant_consumption(plan_ref),
 issuer_ref text NOT NULL CHECK(issuer_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 issuer_key_ref text NOT NULL CHECK(issuer_key_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 issuer_key_digest bytea NOT NULL CHECK(octet_length(issuer_key_digest)=32),
 grant_ref text NOT NULL CHECK(grant_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 nonce text NOT NULL CHECK(nonce ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 bot_id text NOT NULL CHECK(bot_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 account_id text NOT NULL CHECK(account_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 bot_spec_digest bytea NOT NULL CHECK(octet_length(bot_spec_digest)=32),
 local_bot_plan_digest bytea NOT NULL CHECK(octet_length(local_bot_plan_digest)=32),
 grant_bytes bytea NOT NULL CHECK(octet_length(grant_bytes) BETWEEN 1 AND 8192),
 grant_digest bytea NOT NULL CHECK(grant_digest=sha256(grant_bytes)),
 signature_bytes bytea NOT NULL CHECK(octet_length(signature_bytes)=64),
 signature_digest bytea NOT NULL CHECK(signature_digest=sha256(signature_bytes)),
 evidence_digest bytea NOT NULL CHECK(evidence_digest=sha256(convert_to('BITDX_FUTURES_V3_BOT_CANCEL_GRANT_V1'||chr(10),'UTF8')||grant_bytes||signature_bytes)),
 issued_unix bigint NOT NULL CHECK(issued_unix>0),expires_unix bigint NOT NULL CHECK(expires_unix>issued_unix),
 independent_bot_exit_evidence_ref text NOT NULL CHECK(independent_bot_exit_evidence_ref<>'' AND length(independent_bot_exit_evidence_ref)<=120),
 grant_kind text GENERATED ALWAYS AS ('CANCEL'::text) STORED,
 UNIQUE(issuer_ref,nonce),UNIQUE(issuer_ref,grant_ref),
 FOREIGN KEY(issuer_ref,nonce,grant_ref,grant_kind,action_ref,plan_digest,evidence_digest)
 REFERENCES bitdx_v2_authority.atomic_v3_bot_global_grant(issuer_ref,nonce,grant_ref,grant_kind,action_key,plan_digest,evidence_digest)
);
CREATE TABLE bitdx_v2_authority.atomic_v3_bot_cancel_consumption(
 action_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake(action_ref)
  REFERENCES bitdx_v2_authority.atomic_v3_exit_receipts(action_ref),
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),evidence_digest bytea NOT NULL CHECK(octet_length(evidence_digest)=32),
 issuer_ref text NOT NULL,nonce text NOT NULL,grant_ref text NOT NULL,
 receipt_digest bytea NOT NULL CHECK(octet_length(receipt_digest)=32),tx_id xid8 NOT NULL,
 grant_kind text GENERATED ALWAYS AS ('CANCEL'::text) STORED,
 UNIQUE(issuer_ref,nonce),UNIQUE(issuer_ref,grant_ref),
 FOREIGN KEY(issuer_ref,nonce,grant_ref,grant_kind,action_ref,plan_digest,evidence_digest,receipt_digest)
 REFERENCES bitdx_v2_authority.atomic_v3_bot_global_consumption(issuer_ref,nonce,grant_ref,grant_kind,action_key,plan_digest,evidence_digest,outcome_digest)
);

-- Validate the independently staged CANCEL grant against the actual original
-- bot opening consumed grant/plan/outcome/witness. No prior result is
-- reconstructed. This helper does not authenticate signatures or issue grants.
CREATE FUNCTION bitdx_v2_authority.check_atomic_v3_bot_cancel_lineage(p bitdx_v2_authority.atomic_v3_exit_intake,bg bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lineage$
DECLARE op bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE; og bitdx_v2_authority.atomic_v3_bot_grant_intake%ROWTYPE;
 oc bitdx_v2_authority.atomic_v3_bot_grant_consumption%ROWTYPE; oo bitdx_v2_authority.atomic_v3_outcomes%ROWTYPE;
 ow bitdx_v2_authority.atomic_v3_witness%ROWTYPE; oa bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE; x jsonb; d jsonb; first_leg jsonb; original_plan jsonb; original_out jsonb;
BEGIN
 SELECT * INTO STRICT op FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_ref=bg.opening_plan_ref;
 SELECT * INTO STRICT og FROM bitdx_v2_authority.atomic_v3_bot_grant_intake WHERE plan_ref=op.plan_ref;
 SELECT * INTO STRICT oc FROM bitdx_v2_authority.atomic_v3_bot_grant_consumption WHERE plan_ref=op.plan_ref;
 SELECT * INTO STRICT oo FROM bitdx_v2_authority.atomic_v3_outcomes WHERE plan_ref=op.plan_ref;
 SELECT * INTO STRICT ow FROM bitdx_v2_authority.atomic_v3_witness WHERE plan_ref=op.plan_ref;
 SELECT * INTO STRICT oa FROM bitdx_v2_authority.atomic_v3_plan_authority WHERE plan_ref=op.plan_ref;
 x:=convert_from(bg.grant_bytes,'UTF8')::jsonb;d:=convert_from(p.plan_bytes,'UTF8')::jsonb;first_leg:=d->'first';
 original_plan:=convert_from(op.plan_bytes,'UTF8')::jsonb;original_out:=convert_from(oo.outcome_bytes,'UTF8')::jsonb;
 IF p.actor_kind<>'BOT_CANCEL' OR p.kind<>'CANCEL' OR bg.action_ref<>p.action_ref OR bg.plan_digest<>p.plan_digest
 OR oa.actor_kind<>'BOT' OR bg.issuer_key_digest=og.issuer_key_digest OR (bg.issuer_ref,bg.issuer_key_ref)=(og.issuer_ref,og.issuer_key_ref)
 OR (og.plan_digest,oc.plan_digest,oo.plan_digest,ow.plan_digest,oa.plan_digest) IS DISTINCT FROM
 (op.plan_digest,op.plan_digest,op.plan_digest,op.plan_digest,op.plan_digest)
 OR (oc.issuer_ref,oc.nonce,oc.grant_ref,oc.evidence_digest,oc.outcome_digest,oc.tx_id) IS DISTINCT FROM
 (og.issuer_ref,og.nonce,og.grant_ref,og.evidence_digest,oo.outcome_digest,oo.tx_id)
 OR (ow.outcome_digest,ow.tx_id) IS DISTINCT FROM (oo.outcome_digest,oo.tx_id)
 OR oo.outcome<>'COMMITTED' OR oo.outcome_digest<>sha256(oo.outcome_bytes) OR oo.order_id<>op.order_id
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_global_consumption z WHERE
 (z.issuer_ref,z.nonce,z.grant_ref,z.grant_kind,z.action_key,z.plan_digest,z.evidence_digest,z.outcome_digest,z.tx_id)
 =(oc.issuer_ref,oc.nonce,oc.grant_ref,'OPEN',oc.plan_ref,oc.plan_digest,oc.evidence_digest,oc.outcome_digest,oc.tx_id))
 OR (original_plan->'intent'->>'postOnly',original_plan->'intent'->>'reduceOnly') IS DISTINCT FROM ('true','false')
 OR original_out->>'outcome' IS DISTINCT FROM 'COMMITTED' OR coalesce(original_out->>'restingRaw','') !~ '^[1-9][0-9]{0,18}$'
 OR coalesce(first_leg->>'qtyRaw','') !~ '^[1-9][0-9]{0,18}$'
 OR (bg.bot_id,bg.account_id,bg.bot_spec_digest,bg.local_bot_plan_digest) IS DISTINCT FROM
 (og.bot_id,og.account_id,og.bot_spec_digest,og.local_bot_plan_digest)
 OR (p.release_ref,p.release_epoch,p.symbol,first_leg->>'ownerId',first_leg->>'orderId') IS DISTINCT FROM
 (op.release_ref,op.release_epoch,op.symbol,op.account_id,op.order_id)
 OR first_leg->>'side' IS DISTINCT FROM original_plan->'intent'->>'side'
 OR (x->>'version',x->>'purpose',x->>'issuerRole',x->>'issuerRef',x->>'issuerKeyRef',x->>'grantRef',x->>'nonce',x->>'botId',x->>'ownerId',
 x->>'botSpecSha256',x->>'botPlanId',x->>'clientId',x->>'orderId',x->>'symbol',x->>'releaseRef',x->>'releaseEpoch',
 x->>'openingIntentSha256',x->>'openingPlanSha256',x->>'openingGrantSha256',x->>'openingOutcomeSha256',x->>'exitActionRef',x->>'exitEffectId',x->>'exitPlanSha256',
 x->>'expectedOrderVersion',x->>'remainingQtyRaw',x->>'remainingRiskRaw',x->>'remainingFeeRaw',x->>'writerId',x->>'writerGeneration',
 x->>'sourceSha256',x->>'bookSha256',x->>'sourceSequence',x->>'bookSequence',x->>'checkpointRef',x->>'issuedUnix',x->>'expiresUnix')
 IS DISTINCT FROM ('1','V3_CANCEL','BOT_CANCEL_GRANT_ISSUER_V1',bg.issuer_ref,bg.issuer_key_ref,bg.grant_ref,bg.nonce,bg.bot_id,bg.account_id,
 encode(bg.bot_spec_digest,'hex'),encode(bg.local_bot_plan_digest,'hex'),op.client_order_id,op.order_id,p.symbol,p.release_ref,p.release_epoch::text,
 encode(op.intent_digest,'hex'),encode(op.plan_digest,'hex'),encode(oc.evidence_digest,'hex'),encode(oo.outcome_digest,'hex'),p.action_ref,p.effect_id,encode(p.plan_digest,'hex'),
 first_leg->>'version',first_leg->>'qtyRaw',first_leg->>'riskRaw',first_leg->>'feeRaw',p.writer_id,p.generation::text,
 d->>'sourceSha256',d->>'bookSha256',d->>'sourceSequence',d->>'bookSequence',d->>'checkpointRef',bg.issued_unix::text,bg.expires_unix::text)
 THEN RAISE EXCEPTION 'exact original bot opening and current cancel grant lineage required' USING ERRCODE='P8701'; END IF;
 IF (first_leg->>'qtyRaw')::numeric>(original_out->>'restingRaw')::numeric
 THEN RAISE EXCEPTION 'cancel remainder exceeds actual original opening resting quantity' USING ERRCODE='P8701'; END IF;
END $lineage$;

CREATE FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_cancel_grant()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $cancel$
DECLARE p bitdx_v2_authority.atomic_v3_exit_intake%ROWTYPE;
BEGIN
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_v3_exit_intake WHERE action_ref=NEW.action_ref;
 PERFORM bitdx_v2_authority.check_atomic_v3_bot_cancel_lineage(p,NEW);
 INSERT INTO bitdx_v2_authority.atomic_v3_bot_global_grant VALUES(
 NEW.issuer_ref,NEW.nonce,NEW.grant_ref,'CANCEL',NEW.action_ref,NEW.plan_digest,NEW.evidence_digest);
 RETURN NEW;
END $cancel$;
CREATE FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_cancel_consumption()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $cancel$
BEGIN
 IF NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'native cancel consumption requires actual current transaction' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.atomic_v3_bot_global_consumption VALUES(
 NEW.issuer_ref,NEW.nonce,NEW.grant_ref,'CANCEL',NEW.action_ref,NEW.plan_digest,NEW.evidence_digest,NEW.receipt_digest,NEW.tx_id);
 RETURN NEW;
END $cancel$;
CREATE TRIGGER atomic_v3_bot_global_cancel_grant BEFORE INSERT ON bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_cancel_grant();
CREATE TRIGGER atomic_v3_bot_global_cancel_consumption BEFORE INSERT ON bitdx_v2_authority.atomic_v3_bot_cancel_consumption
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_cancel_consumption();
CREATE TRIGGER atomic_v3_bot_global_grant_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_bot_global_grant
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_v3_bot_global_consumption_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_bot_global_consumption
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_v3_bot_cancel_grant_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_v3_bot_cancel_consumption_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_bot_cancel_consumption
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.atomic_v3_execute_exit_private_core(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 raw_proofs bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 bot_grant_bytes bytea,bot_issuer_key bytea,bot_signature_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $exit$
DECLARE p bitdx_v2_authority.atomic_v3_exit_intake%ROWTYPE; s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; ss bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 chk bitdx_v2_authority.atomic_v3_checkpoint%ROWTYPE; g bitdx_v2_authority.atomic_v3_publication_grants%ROWTYPE;
 bg bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake%ROWTYPE; bg_json jsonb; bot_call boolean;
 pool bitdx_v2_authority.atomic_v3_clearing%ROWTYPE; a bitdx_v2_authority.atomic_v3_exit_leg; b bitdx_v2_authority.atomic_v3_exit_leg; ar bitdx_v2_authority.atomic_v3_exit_leg; br bitdx_v2_authority.atomic_v3_exit_leg;
 d jsonb; result jsonb; proofs jsonb; cm jsonb; proof_count bigint; distinct_refs bigint; distinct_keys bigint;
 plan_hash bytea; pre_book bytea; pre_source bytea; post_book bytea; post_source bytea; result_bytes bytea; result_hash bytea; event_raw bytea;
 before_books jsonb:='{}'::jsonb; pre_s bigint; pre_b bigint; qty bigint; px bigint; exit_n numeric; lp numeric; sp numeric; net numeric;
 principal_after numeric; surplus_after numeric; pool_after numeric; decision_unix bigint; cancel_hold bigint:=0;
 close_kind boolean; partial_kind boolean; effect text; trade text:=''; cancel_id text:=''; cancel_version bigint:=0; ll text:=''; sl text:='';
 lref text:=''; sref text:=''; long_released bigint:=0; short_released bigint:=0;
BEGIN
 IF session_user NOT IN('bitdx_futures_v2_atomic_exit_executor','bitdx_futures_v2_atomic_bot_cancel_executor') OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR raw_plan IS NULL OR octet_length(raw_plan) NOT BETWEEN 1 AND 16384
 OR raw_proofs IS NULL OR octet_length(raw_proofs) NOT BETWEEN 1 AND 8192 OR lease_hash IS NULL OR octet_length(lease_hash)<>32
 THEN RAISE EXCEPTION 'fixed dedicated exit executor required' USING ERRCODE='P8703'; END IF;
 d:=convert_from(raw_plan,'UTF8')::jsonb; proofs:=convert_from(raw_proofs,'UTF8')::jsonb; plan_hash:=sha256(raw_plan);
 SELECT * INTO p FROM bitdx_v2_authority.atomic_v3_exit_intake x WHERE x.action_ref=d->>'actionRef' AND x.plan_bytes=raw_plan AND x.plan_digest=plan_hash
 AND x.proof_bytes=raw_proofs AND x.proof_digest=sha256(raw_proofs)
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.kind,x.effect_id,x.approval_ref,encode(x.approval_digest,'hex'))
 =(rel,ep,book,d->>'writerId',(d->>'writerGeneration')::bigint,d->>'kind',d->>'effectId',d->>'approvalRef',d->>'approvalSha256');
 IF NOT FOUND OR (d->>'version',d->>'releaseRef',d->>'releaseEpoch',d->>'symbol') IS DISTINCT FROM ('3',rel,ep::text,book)
 THEN RAISE EXCEPTION 'exact independently admitted exit plan/proofs required' USING ERRCODE='P8701'; END IF;
 -- Exact immutable exit actor admission and separate BOT_CANCEL scope.
 bot_call:=session_user='bitdx_futures_v2_atomic_bot_cancel_executor';
 IF (bot_call AND (p.actor_kind<>'BOT_CANCEL' OR p.kind<>'CANCEL')) OR (NOT bot_call AND p.actor_kind<>'OWNER')
 THEN RAISE EXCEPTION 'dedicated exit actor-kind mismatch' USING ERRCODE='P8701'; END IF;
 IF bot_call THEN
  IF bot_grant_bytes IS NULL OR octet_length(bot_grant_bytes) NOT BETWEEN 1 AND 8192 OR bot_issuer_key IS NULL OR octet_length(bot_issuer_key)<>32
  OR bot_signature_hash IS NULL OR octet_length(bot_signature_hash)<>32
  THEN RAISE EXCEPTION 'exact dedicated bot cancel grant proof required' USING ERRCODE='P8703'; END IF;
  SELECT * INTO bg FROM bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake bg_row
  WHERE bg_row.action_ref=p.action_ref AND bg_row.plan_digest=p.plan_digest AND bg_row.grant_bytes=bot_grant_bytes AND bg_row.grant_digest=sha256(bot_grant_bytes)
  AND (bg_row.issuer_key_digest,bg_row.signature_digest)=(bot_issuer_key,bot_signature_hash) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'independently admitted exact bot cancel grant unavailable' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.check_atomic_v3_bot_cancel_lineage(p,bg);
  bg_json:=convert_from(bg.grant_bytes,'UTF8')::jsonb;
  IF bg_json->>'writerLeaseSha256' IS DISTINCT FROM encode(lease_hash,'hex') OR (p.writer_id,p.generation) IS DISTINCT FROM (writer,gen)
  OR bg.issued_unix<(d->>'observedUnix')::bigint OR bg.expires_unix>(d->>'expiresUnix')::bigint
  OR bg.issued_unix>extract(epoch FROM clock_timestamp()) OR bg.expires_unix<=extract(epoch FROM clock_timestamp())
  THEN RAISE EXCEPTION 'current exact independently admitted bot cancel lease or validity mismatch' USING ERRCODE='P8701'; END IF;
 ELSE
  IF bot_grant_bytes IS NOT NULL OR bot_issuer_key IS NOT NULL OR bot_signature_hash IS NOT NULL
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake g WHERE g.action_ref=p.action_ref)
  THEN RAISE EXCEPTION 'ordinary owner exit may not use a bot cancel grant' USING ERRCODE='P8701'; END IF;
 END IF;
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
 IF bot_call AND (bg.issuer_ref=checkpoint_signer OR bg.issuer_key_digest=checkpoint_key
 OR EXISTS(SELECT FROM jsonb_array_elements(proofs) x WHERE x->>'signerRef'=bg.issuer_ref OR x->>'keySha256'=encode(bg.issuer_key_digest,'hex')))
 THEN RAISE EXCEPTION 'bot cancel issuer may not reuse independent owner/policy/checkpoint signer' USING ERRCODE='P8701'; END IF;
 SELECT * INTO chk FROM bitdx_v2_authority.atomic_v3_checkpoint x WHERE x.checkpoint_ref=d->>'checkpointRef'
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation)=(rel,ep,book,p.writer_id,p.generation)
 AND (x.independent_signer_ref,x.signer_public_key_digest,x.signed_manifest_digest,sha256(x.signature_bytes))
 IS NOT DISTINCT FROM (checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash);
 IF NOT FOUND THEN RAISE EXCEPTION 'original independent exit checkpoint unavailable' USING ERRCODE='P8701'; END IF;
 cm:=convert_from(chk.signed_manifest_bytes,'UTF8')::jsonb;
 IF (cm->>'version',cm->>'checkpointRef',cm->>'releaseRef',cm->>'releaseEpoch',cm->>'symbol',cm->>'writerId',cm->>'writerGeneration',
 cm->>'sourceSequence',cm->>'bookSequence',cm->>'sourceSha256',cm->>'bookSha256')
 IS DISTINCT FROM ('3',chk.checkpoint_ref,rel,ep::text,book,p.writer_id,p.generation::text,chk.source_seq::text,chk.book_seq::text,encode(chk.source_digest,'hex'),encode(chk.book_digest,'hex'))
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
 SELECT e.receipt_bytes INTO result_bytes FROM bitdx_v2_authority.atomic_v3_exit_receipts e JOIN bitdx_v2_authority.atomic_v3_exit_witness w USING(action_ref)
 WHERE e.action_ref=p.action_ref AND e.effect_id=p.effect_id AND e.plan_digest=plan_hash AND e.receipt_digest=sha256(e.receipt_bytes)
 AND (w.plan_digest,w.outcome_digest,w.tx_id)=(e.plan_digest,e.receipt_digest,e.tx_id);
 IF FOUND THEN
  IF bot_call THEN
   IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_cancel_consumption c
    JOIN bitdx_v2_authority.atomic_v3_exit_receipts r USING(action_ref)
    JOIN bitdx_v2_authority.atomic_v3_bot_global_consumption z ON (z.issuer_ref,z.nonce,z.grant_ref,z.grant_kind,z.action_key,z.plan_digest,z.evidence_digest,z.outcome_digest,z.tx_id)
      =(c.issuer_ref,c.nonce,c.grant_ref,'CANCEL',c.action_ref,c.plan_digest,c.evidence_digest,c.receipt_digest,c.tx_id)
    WHERE c.action_ref=p.action_ref AND
     (c.plan_digest,c.evidence_digest,c.issuer_ref,c.nonce,c.grant_ref,c.receipt_digest,c.tx_id)
     =(plan_hash,bg.evidence_digest,bg.issuer_ref,bg.nonce,bg.grant_ref,sha256(result_bytes),r.tx_id))
   THEN RAISE EXCEPTION 'exact original bot cancel consumption unavailable; reconcile' USING ERRCODE='P8701'; END IF;
  ELSIF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_cancel_consumption c WHERE c.action_ref=p.action_ref)
   THEN RAISE EXCEPTION 'ordinary owner may not replay bot cancel consumption' USING ERRCODE='P8701';
  END IF;
  RETURN result_bytes;
 END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts WHERE action_ref=p.action_ref OR effect_id=p.effect_id)
 OR (p.writer_id,p.generation) IS DISTINCT FROM (writer,gen) OR p.approved_until<=clock_timestamp() OR chk.approved_until<=clock_timestamp()
 OR (d->>'observedUnix')::bigint>extract(epoch FROM clock_timestamp()) OR (d->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp())
 OR (d->>'expiresUnix')::bigint<=(d->>'observedUnix')::bigint OR extract(epoch FROM p.approved_until)<(d->>'expiresUnix')::bigint
 THEN RAISE EXCEPTION 'current exact exit plan unavailable or unresolved' USING ERRCODE='P8701'; END IF;
 pre_s:=s.source_seq;pre_b:=s.book_seq;pre_book:=bitdx_v2_authority.atomic_v3_book_image(rel,ep,book,pre_b);
 pre_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(pre_book));
 IF (chk.source_seq,chk.book_seq,chk.source_digest,chk.book_digest) IS DISTINCT FROM (pre_s,pre_b,sha256(pre_source),sha256(pre_book))
 THEN RAISE EXCEPTION 'current dedicated exit source/Book changed' USING ERRCODE='P8701'; END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.atomic_v3_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex'));
 END LOOP;
 SELECT * INTO g FROM bitdx_v2_authority.atomic_v3_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book)
 AND z.active AND z.expires_at>clock_timestamp() AND z.publisher_role='bitdx_futures_v2_atomic_publication_caller'
 AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_v2_atomic_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_v3_publication_v1(text,bigint,text,bigint,bytea,bigint)','EXECUTE')) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'approved dedicated publication grant unavailable' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_custody c WHERE (c.release_ref,c.release_epoch)=(rel,ep)
 AND c.owner_id IN(d->'first'->>'ownerId',d->'second'->>'ownerId') ORDER BY c.owner_id FOR UPDATE;
 IF close_kind THEN
  a:=bitdx_v2_authority.atomic_v3_exit_leg_v1(rel,ep,book,d->'first','LONG',true);
  b:=bitdx_v2_authority.atomic_v3_exit_leg_v1(rel,ep,book,d->'second','SHORT',true);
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
  PERFORM bitdx_v2_authority.atomic_v3_check_clearing(pool);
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
  INSERT INTO bitdx_v2_authority.atomic_v3_exit_instruction_refs VALUES(lref,p.action_ref),(sref,p.action_ref);
  IF partial_kind THEN
   INSERT INTO bitdx_v2_authority.atomic_v3_lot_slices VALUES
   (a.lot_id,p.action_ref,a.version,a.version+1,a.qty_raw,a.qty_raw-qty,a.entry_notional_raw,a.entry_notional_raw-ar.entry_notional_raw,a.risk_raw,a.risk_raw-ar.risk_raw,a.fee_raw,a.fee_raw-ar.fee_raw,pg_current_xact_id()),
   (b.lot_id,p.action_ref,b.version,b.version+1,b.qty_raw,b.qty_raw-qty,b.entry_notional_raw,b.entry_notional_raw-br.entry_notional_raw,b.risk_raw,b.risk_raw-br.risk_raw,b.fee_raw,b.fee_raw-br.fee_raw,pg_current_xact_id());
  ELSE
   INSERT INTO bitdx_v2_authority.atomic_v3_consumed_lots VALUES(a.lot_id,p.action_ref,a.version,pg_current_xact_id()),(b.lot_id,p.action_ref,b.version,pg_current_xact_id());
  END IF;
  PERFORM bitdx_v2_authority.atomic_v3_exit_posting(p.action_ref,rel,ep,ar,lp::bigint);
  PERFORM bitdx_v2_authority.atomic_v3_exit_posting(p.action_ref,rel,ep,br,sp::bigint);
  UPDATE bitdx_v2_authority.atomic_v3_clearing x SET principal_raw=principal_after::bigint,surplus_raw=surplus_after::bigint,version=version+1
  WHERE (x.release_ref,x.release_epoch,x.symbol,x.version)=(rel,ep,book,pool.version);
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated clearing CAS failed' USING ERRCODE='P8701'; END IF;
 ELSE
  IF d->'second' IS DISTINCT FROM 'null'::jsonb OR d->'clearing' IS DISTINCT FROM 'null'::jsonb
  OR d->>'priceRaw' IS DISTINCT FROM '0' OR d->>'tradeId' IS DISTINCT FROM '' OR d->>'makerSide' IS DISTINCT FROM ''
  OR d->>'matchEvidenceRef' IS DISTINCT FROM '' OR d->>'matchEvidenceSha256' IS DISTINCT FROM '' OR d ? 'closeQtyRaw'
  THEN RAISE EXCEPTION 'only exact current resting remainder cancellation' USING ERRCODE='P8703'; END IF;
  a:=bitdx_v2_authority.atomic_v3_exit_leg_v1(rel,ep,book,d->'first','',false);
  qty:=a.qty_raw;cancel_hold:=a.risk_raw+a.fee_raw;cancel_id:=a.order_id;cancel_version:=a.version+1;
  UPDATE bitdx_v2_authority.atomic_v3_orders x SET state='CANCELED',remaining_raw=0,canceled_raw=qty,risk_raw=0,fee_raw=0,version=version+1
  WHERE x.order_id=a.order_id AND x.version=a.version AND x.state='OPEN' AND x.remaining_raw=qty;
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated remainder CAS failed' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.atomic_v3_exit_posting(p.action_ref,rel,ep,a,0);
  lp:=0;sp:=0;principal_after:=0;surplus_after:=0;
 END IF;
 decision_unix:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF decision_unix>=(d->>'expiresUnix')::bigint OR p.approved_until<=clock_timestamp() OR chk.approved_until<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated exit approval expired' USING ERRCODE='P8701'; END IF;
 -- Original result and same-Tx amount ledger evidence; not reconstructed
 -- from caller bytes. Zero execution fee is the explicitly narrow scope.
 result:=jsonb_build_object('version',3,'kind',p.kind,'actionRef',p.action_ref,'effectId',effect,'planSha256',encode(plan_hash,'hex'),
 'status','COMMITTED','writerGeneration',gen,'decisionUnix',decision_unix,'qtyRaw',qty,'canceledOrderId',cancel_id,'canceledVersion',cancel_version,
 'cancelHeldReleased',cancel_hold,'longLotId',ll,'shortLotId',sl,'tradeId',trade,'longPnlRaw',lp,'shortPnlRaw',sp,
 'longHeldReleased',long_released,'shortHeldReleased',short_released,'poolPrincipalAfter',principal_after,'poolSurplusAfter',surplus_after,
 'poolVersionAfter',CASE WHEN close_kind THEN pool.version+1 ELSE 0 END,'executionFeeRaw',0);
 IF partial_kind THEN result:=result||jsonb_build_object('slice',jsonb_build_object('long',bitdx_v2_authority.atomic_v3_partial_slice_json(a,ar),
 'short',bitdx_v2_authority.atomic_v3_partial_slice_json(b,br))); END IF;
 result_bytes:=convert_to(result::text,'UTF8');
 result_hash:=sha256(result_bytes);
 INSERT INTO bitdx_v2_authority.atomic_v3_exit_receipts VALUES(p.action_ref,effect,plan_hash,result_bytes,result_hash,pg_current_xact_id(),p.kind,qty,
 CASE WHEN close_kind THEN NULL ELSE a.order_id END,CASE WHEN close_kind THEN NULL ELSE a.version END,CASE WHEN close_kind THEN NULL ELSE cancel_version END,CASE WHEN close_kind THEN NULL ELSE cancel_hold END,
 CASE WHEN close_kind THEN ll ELSE NULL END,CASE WHEN close_kind THEN sl ELSE NULL END,CASE WHEN close_kind THEN lref ELSE NULL END,CASE WHEN close_kind THEN sref ELSE NULL END,CASE WHEN close_kind THEN trade ELSE NULL END,
 CASE WHEN close_kind THEN lp::bigint ELSE NULL END,CASE WHEN close_kind THEN sp::bigint ELSE NULL END,CASE WHEN close_kind THEN long_released ELSE NULL END,CASE WHEN close_kind THEN short_released ELSE NULL END,
 CASE WHEN close_kind THEN pool.principal_raw ELSE NULL END,CASE WHEN close_kind THEN principal_after::bigint ELSE NULL END,CASE WHEN close_kind THEN pool.surplus_raw ELSE NULL END,CASE WHEN close_kind THEN surplus_after::bigint ELSE NULL END,CASE WHEN close_kind THEN pool.version+1 ELSE NULL END);
 IF bot_call THEN
  INSERT INTO bitdx_v2_authority.atomic_v3_bot_cancel_consumption(action_ref,plan_digest,evidence_digest,issuer_ref,nonce,grant_ref,receipt_digest,tx_id)
   VALUES(p.action_ref,plan_hash,bg.evidence_digest,bg.issuer_ref,bg.nonce,bg.grant_ref,result_hash,pg_current_xact_id());
 END IF;
 IF s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated outbox exhausted' USING ERRCODE='P8701'; END IF;
 event_raw:=convert_to(jsonb_build_object('version',3,'kind','owner-exit-outcome','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'destination',g.destination,
 'planSha256',encode(plan_hash,'hex'),'outcomeSha256',encode(result_hash,'hex'),'writerId',writer,'writerGeneration',gen)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_v3_exit_outbox VALUES(p.action_ref,rel,ep,book,s.outbox_seq+1,g.destination,g.grant_epoch,plan_hash,result_hash,event_raw,sha256(event_raw),pg_current_xact_id());
 UPDATE bitdx_v2_authority.atomic_v3_scope x SET outbox_seq=outbox_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  IF ss.source_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated source sequence exhausted' USING ERRCODE='P8701'; END IF;
  IF before_books->>ss.symbol IS DISTINCT FROM encode(sha256(bitdx_v2_authority.atomic_v3_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex') THEN
   IF ss.book_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated Book sequence exhausted' USING ERRCODE='P8701'; END IF;
   UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1,book_seq=book_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol);
  ELSE UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol); END IF;
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 post_book:=bitdx_v2_authority.atomic_v3_book_image(rel,ep,book,s.book_seq);post_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(post_book));
 INSERT INTO bitdx_v2_authority.atomic_v3_exit_witness VALUES(p.action_ref,plan_hash,result_hash,pg_current_xact_id(),pre_s,pre_b,sha256(pre_source),sha256(pre_book),
 s.source_seq,s.book_seq,post_source,post_book,sha256(post_source),sha256(post_book));
 RETURN result_bytes;
END $exit$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.execute_atomic_v3_exit_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 raw_proofs bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $owner$
BEGIN
 IF session_user<>'bitdx_futures_v2_atomic_exit_executor' THEN RAISE EXCEPTION 'dedicated owner exit executor required' USING ERRCODE='P8701'; END IF;
 RETURN bitdx_v2_authority.atomic_v3_execute_exit_private_core(rel,ep,book,writer,gen,lease_hash,raw_plan,raw_proofs,checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash,NULL::bytea,NULL::bytea,NULL::bytea);
END $owner$;
-- Proposed fixed separate role, no role creation, grant or mounted adapter.
CREATE FUNCTION bitdx_v2_authority.execute_atomic_v3_bot_cancel_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 raw_proofs bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 bot_grant_bytes bytea,bot_issuer_key bytea,bot_signature_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $bot$
BEGIN
 IF session_user<>'bitdx_futures_v2_atomic_bot_cancel_executor' THEN RAISE EXCEPTION 'dedicated bot cancel executor required' USING ERRCODE='P8701'; END IF;
 RETURN bitdx_v2_authority.atomic_v3_execute_exit_private_core(rel,ep,book,writer,gen,lease_hash,raw_plan,raw_proofs,checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash,bot_grant_bytes,bot_issuer_key,bot_signature_hash);
END $bot$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.check_atomic_v3_exit_commit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.atomic_v3_exit_intake%ROWTYPE; s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; w bitdx_v2_authority.atomic_v3_exit_witness%ROWTYPE;
 e bitdx_v2_authority.atomic_v3_exit_outbox%ROWTYPE; posting bitdx_v2_authority.atomic_v3_exit_postings%ROWTYPE; c bitdx_v2_authority.atomic_v3_custody%ROWTYPE;
 bg bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake%ROWTYPE;
 pool bitdx_v2_authority.atomic_v3_clearing%ROWTYPE; slice bitdx_v2_authority.atomic_v3_lot_slices%ROWTYPE; d jsonb; party jsonb; n bigint:=0; expected_release numeric;
BEGIN
 IF session_user NOT IN('bitdx_futures_v2_atomic_exit_executor','bitdx_futures_v2_atomic_bot_cancel_executor') OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 THEN RAISE EXCEPTION 'controlled dedicated exit deferred check required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_v3_exit_intake WHERE action_ref=NEW.action_ref AND plan_digest=NEW.plan_digest AND effect_id=NEW.effect_id AND kind=NEW.kind AND approved_until>clock_timestamp();
 d:=convert_from(p.plan_bytes,'UTF8')::jsonb;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation)=(p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_v3_exit_witness WHERE action_ref=NEW.action_ref AND (plan_digest,outcome_digest,tx_id)=(NEW.plan_digest,NEW.receipt_digest,NEW.tx_id);
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_v3_exit_outbox WHERE action_ref=NEW.action_ref AND (plan_digest,outcome_digest,tx_id)=(NEW.plan_digest,NEW.receipt_digest,NEW.tx_id);
 IF p.actor_kind='BOT_CANCEL' THEN
  IF session_user<>'bitdx_futures_v2_atomic_bot_cancel_executor' OR p.kind<>'CANCEL' OR NEW.kind<>'CANCEL'
  THEN RAISE EXCEPTION 'dedicated bot cancel executor required at deferred check' USING ERRCODE='P8701'; END IF;
  SELECT * INTO STRICT bg FROM bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake WHERE action_ref=p.action_ref AND plan_digest=p.plan_digest;
  PERFORM bitdx_v2_authority.check_atomic_v3_bot_cancel_lineage(p,bg);
  IF bg.expires_unix<=extract(epoch FROM clock_timestamp()) OR bg.issued_unix>extract(epoch FROM clock_timestamp())
  OR convert_from(bg.grant_bytes,'UTF8')::jsonb->>'writerLeaseSha256' IS DISTINCT FROM encode(s.token_digest,'hex')
  OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_cancel_consumption c
   JOIN bitdx_v2_authority.atomic_v3_bot_global_consumption z ON
    (z.issuer_ref,z.nonce,z.grant_ref,z.grant_kind,z.action_key,z.plan_digest,z.evidence_digest,z.outcome_digest,z.tx_id)
    =(c.issuer_ref,c.nonce,c.grant_ref,'CANCEL',c.action_ref,c.plan_digest,c.evidence_digest,c.receipt_digest,c.tx_id)
   WHERE c.action_ref=p.action_ref AND
    (c.plan_digest,c.evidence_digest,c.issuer_ref,c.nonce,c.grant_ref,c.receipt_digest,c.tx_id)
    =(p.plan_digest,bg.evidence_digest,bg.issuer_ref,bg.nonce,bg.grant_ref,NEW.receipt_digest,NEW.tx_id))
  THEN RAISE EXCEPTION 'same-transaction original global bot cancel consumption missing or expired' USING ERRCODE='P8701'; END IF;
 ELSIF p.actor_kind<>'OWNER' OR session_user<>'bitdx_futures_v2_atomic_exit_executor'
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake b WHERE b.action_ref=p.action_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_cancel_consumption b WHERE b.action_ref=p.action_ref)
 THEN RAISE EXCEPTION 'ordinary owner exit actor-kind or bot evidence mismatch' USING ERRCODE='P8701'; END IF;
 IF NEW.tx_id<>pg_current_xact_id() OR (d->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp()) OR (s.source_seq,s.book_seq) IS DISTINCT FROM (w.post_source_seq,w.post_book_seq)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_checkpoint k WHERE k.checkpoint_ref=d->>'checkpointRef'
 AND (k.release_ref,k.release_epoch,k.symbol,k.writer_id,k.generation,k.source_seq,k.book_seq,k.source_digest,k.book_digest)
 =(s.release_ref,s.release_epoch,s.symbol,s.writer_id,s.generation,w.pre_source_seq,w.pre_book_seq,w.pre_source_digest,w.pre_book_digest) AND k.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=s.symbol AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_publication_grants a WHERE (a.release_ref,a.release_epoch,a.symbol,a.destination,a.grant_epoch)
 =(e.release_ref,e.release_epoch,e.symbol,e.destination,e.grant_epoch) AND a.active AND a.expires_at>clock_timestamp() AND a.publisher_role='bitdx_futures_v2_atomic_publication_caller'
 AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_v2_atomic_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_v3_publication_v1(text,bigint,text,bigint,bytea,bigint)','EXECUTE')))
 THEN RAISE EXCEPTION 'dedicated exit approval/fence/witness expired or changed' USING ERRCODE='P8701'; END IF;
 FOR party IN SELECT q FROM jsonb_array_elements(CASE WHEN NEW.kind='CANCEL' THEN jsonb_build_array(d->'first') ELSE jsonb_build_array(d->'first',d->'second') END) q LOOP
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_policy k WHERE (k.release_ref,k.release_epoch,k.symbol,k.policy_ref,encode(k.policy_digest,'hex'))=(s.release_ref,s.release_epoch,s.symbol,party->>'policyRef',party->>'policySha256')
  AND k.active AND k.approved_until>clock_timestamp() AND k.maker_rate=0 AND k.taker_rate=0)
  THEN RAISE EXCEPTION 'dedicated original exit policy expired' USING ERRCODE='P8701'; END IF;
  SELECT * INTO STRICT posting FROM bitdx_v2_authority.atomic_v3_exit_postings z WHERE (z.action_ref,z.owner_id,z.custody_ref,z.revision_before,z.tx_id)
  =(NEW.action_ref,party->>'ownerId',party->>'custodyRef',(party->>'custodyVersion')::bigint,NEW.tx_id);
  SELECT * INTO STRICT c FROM bitdx_v2_authority.atomic_v3_custody z WHERE (z.release_ref,z.release_epoch,z.owner_id,z.custody_ref,z.revision,z.total_raw,z.held_raw)
  =(s.release_ref,s.release_epoch,posting.owner_id,posting.custody_ref,posting.revision_after,posting.total_after,posting.held_after);
  IF NEW.kind='PARTIAL_PAIRED_CLOSE' THEN
   SELECT * INTO STRICT slice FROM bitdx_v2_authority.atomic_v3_lot_slices z WHERE (z.action_ref,z.lot_id,z.version_before,z.qty_before,z.basis_before,z.risk_before,z.fee_before,z.tx_id)
   =(NEW.action_ref,party->>'lotId',(party->>'version')::bigint,(party->>'qtyRaw')::bigint,(party->>'entryNotionalRaw')::bigint,
   (party->>'riskRaw')::bigint,(party->>'feeRaw')::bigint,NEW.tx_id);
   IF slice.qty_before-slice.qty_after<>NEW.qty_raw OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_live_lots z
    WHERE (z.lot_id,z.version,z.qty_raw,z.entry_notional_raw,z.risk_raw,z.fee_raw)
    =(slice.lot_id,slice.version_after,slice.qty_after,slice.basis_after,slice.risk_after,slice.fee_after))
   THEN RAISE EXCEPTION 'dedicated partial exact residual lineage mismatch' USING ERRCODE='P8701'; END IF;
   expected_release:=slice.risk_before::numeric-slice.risk_after+slice.fee_before-slice.fee_after;
  ELSE expected_release:=(party->>'riskRaw')::numeric+(party->>'feeRaw')::numeric; END IF;
  IF posting.total_after-posting.total_before<>CASE WHEN NEW.kind='CANCEL' THEN 0 WHEN party->>'side'='LONG' THEN NEW.long_pnl_raw ELSE NEW.short_pnl_raw END
  OR posting.held_before-posting.held_after<>expected_release
  THEN RAISE EXCEPTION 'dedicated actual exit monetary posting mismatch' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.atomic_v3_check_custody(c);
  n:=n+1;
 END LOOP;
 IF n<>(SELECT count(*) FROM bitdx_v2_authority.atomic_v3_exit_postings z WHERE z.action_ref=NEW.action_ref)
 THEN RAISE EXCEPTION 'unexpected actual dedicated exit postings' USING ERRCODE='P8701'; END IF;
 IF NEW.kind='CANCEL' THEN
  IF n<>1 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.order_id,o.state,o.version,o.remaining_raw,o.canceled_raw,o.risk_raw,o.fee_raw)
  =(NEW.cancel_order_id,'CANCELED',NEW.cancel_version_after,0,NEW.qty_raw,0,0))
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_consumed_lots z WHERE z.action_ref=NEW.action_ref)
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lot_slices z WHERE z.action_ref=NEW.action_ref)
  THEN RAISE EXCEPTION 'dedicated cancellation lineage mismatch' USING ERRCODE='P8701'; END IF;
 ELSE
  SELECT * INTO STRICT pool FROM bitdx_v2_authority.atomic_v3_clearing k WHERE (k.release_ref,k.release_epoch,k.symbol,k.version,k.principal_raw,k.surplus_raw)
  =(s.release_ref,s.release_epoch,s.symbol,NEW.pool_version_after,NEW.pool_principal_after,NEW.pool_surplus_after)
  AND k.active AND k.approved_until>clock_timestamp();
  IF NEW.kind='PARTIAL_PAIRED_CLOSE' THEN
   IF n<>2 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_lot_slices z WHERE z.action_ref=NEW.action_ref AND z.tx_id=NEW.tx_id)<>2
   OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_lot_slices z WHERE z.action_ref=NEW.action_ref)<>2
   OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_consumed_lots z WHERE z.action_ref=NEW.action_ref)
   THEN RAISE EXCEPTION 'dedicated partial lot exit lineage mismatch' USING ERRCODE='P8701'; END IF;
  ELSE
   IF n<>2 OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_consumed_lots l WHERE l.action_ref=NEW.action_ref AND l.tx_id=NEW.tx_id AND
    ((l.lot_id,l.lot_version)=(NEW.long_lot_id,(d->'first'->>'version')::bigint) OR (l.lot_id,l.lot_version)=(NEW.short_lot_id,(d->'second'->>'version')::bigint)))<>2
   OR (SELECT count(*) FROM bitdx_v2_authority.atomic_v3_consumed_lots l WHERE l.action_ref=NEW.action_ref)<>2
   OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_lot_slices z WHERE z.action_ref=NEW.action_ref)
   THEN RAISE EXCEPTION 'dedicated full lot exit lineage mismatch' USING ERRCODE='P8701'; END IF;
  END IF;
  PERFORM bitdx_v2_authority.atomic_v3_check_clearing(pool);
 END IF;
 IF w.post_book_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_v3_book_image(s.release_ref,s.release_epoch,s.symbol,s.book_seq)
 OR w.post_source_bytes IS DISTINCT FROM bitdx_v2_authority.atomic_v3_source_image(s,w.post_book_digest)
 THEN RAISE EXCEPTION 'dedicated exit post-image changed before deferred check' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $commit$;

REVOKE ALL ON TABLE bitdx_v2_authority.atomic_v3_bot_global_grant,bitdx_v2_authority.atomic_v3_bot_global_consumption,
 bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake,bitdx_v2_authority.atomic_v3_bot_cancel_consumption FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.capture_atomic_v3_bot_global_open_grant(),
 bitdx_v2_authority.capture_atomic_v3_bot_global_open_consumption(),
 bitdx_v2_authority.check_atomic_v3_bot_cancel_lineage(bitdx_v2_authority.atomic_v3_exit_intake,bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake),
 bitdx_v2_authority.capture_atomic_v3_bot_global_cancel_grant(),bitdx_v2_authority.capture_atomic_v3_bot_global_cancel_consumption(),
 bitdx_v2_authority.atomic_v3_execute_exit_private_core(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea),
 bitdx_v2_authority.execute_atomic_v3_exit_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea),bitdx_v2_authority.execute_atomic_v3_bot_cancel_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea),
 bitdx_v2_authority.check_atomic_v3_exit_commit() FROM PUBLIC;
COMMIT;
