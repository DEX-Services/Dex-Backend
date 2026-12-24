-- Candidate extra immutable actor classification and bot-only grant intake.
-- Fresh install only: no existing authority or outcome rows are reclassified.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
LOCK TABLE bitdx_v2_authority.ordinary_mode_plan_intake_v3, bitdx_v2_authority.atomic_v3_plan_authority,
 bitdx_v2_authority.atomic_v3_outcomes, bitdx_v2_authority.ordinary_mode_identity_fence_v3 IN SHARE ROW EXCLUSIVE MODE;
DO $fresh$
BEGIN
 -- Exact final post-exit opening body and prior deferred check are the
 -- source prerequisites. Fail rather than replace an unknown later body.
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_roles r ON r.oid=p.proowner
  WHERE p.oid=to_regprocedure('bitdx_v2_authority.execute_atomic_owner_mode_v3(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea)')
  AND p.prosecdef AND r.rolname='bitdx_futures_v2_wallet_authority'
  AND sha256(convert_to(p.prosrc,'UTF8'))=decode('5c7f724d9aadfb84e01eaefd4c2eded27b364a576bb7cc24eabcb68179ff50e2','hex'))
 OR NOT EXISTS(SELECT FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_roles r ON r.oid=p.proowner
  WHERE p.oid=to_regprocedure('bitdx_v2_authority.check_atomic_v3_commit()')
  AND p.prosecdef AND r.rolname='bitdx_futures_v2_wallet_authority'
  AND sha256(convert_to(p.prosrc,'UTF8'))=decode('3416b5ef0534d93c5e79f3a91f1005302284b981057a79f37ad9f01e3b227472','hex'))
 THEN RAISE EXCEPTION 'exact final stock opening/deferred source prerequisite required' USING ERRCODE='P8701'; END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_plan_authority)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_outcomes)
 THEN RAISE EXCEPTION 'fresh atomic actor-kind source required; preserve existing plan authority' USING ERRCODE='P8701'; END IF;
END $fresh$;

-- The protected independently admitted producer, never the runtime caller,
-- must set explicit actor_kind. Existing ordinary owner proof still mandatory.
ALTER TABLE bitdx_v2_authority.atomic_v3_plan_authority
 ADD COLUMN actor_kind text NOT NULL CHECK(actor_kind IN('OWNER','BOT'));

CREATE TABLE bitdx_v2_authority.atomic_v3_bot_grant_intake(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_v3_plan_authority(plan_ref),
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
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
 evidence_digest bytea NOT NULL CHECK(evidence_digest=sha256(convert_to('BITDX_FUTURES_V3_BOT_GRANT_V1'||chr(10),'UTF8')||grant_bytes||signature_bytes)),
 issued_unix bigint NOT NULL CHECK(issued_unix>0),
 expires_unix bigint NOT NULL CHECK(expires_unix>issued_unix),
 independently_verified_bot_evidence_ref text NOT NULL CHECK(independently_verified_bot_evidence_ref<>'' AND length(independently_verified_bot_evidence_ref)<=120),
 UNIQUE(issuer_ref,nonce), UNIQUE(issuer_ref,grant_ref)
);
CREATE TABLE bitdx_v2_authority.atomic_v3_bot_grant_consumption(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_v3_bot_grant_intake(plan_ref)
  REFERENCES bitdx_v2_authority.atomic_v3_outcomes(plan_ref),
 plan_digest bytea NOT NULL CHECK(octet_length(plan_digest)=32),
 evidence_digest bytea NOT NULL CHECK(octet_length(evidence_digest)=32),
 issuer_ref text NOT NULL, nonce text NOT NULL, grant_ref text NOT NULL,
 outcome_digest bytea NOT NULL CHECK(octet_length(outcome_digest)=32),
 tx_id xid8 NOT NULL,
 UNIQUE(issuer_ref,nonce), UNIQUE(issuer_ref,grant_ref)
);
CREATE TRIGGER atomic_v3_bot_grant_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_bot_grant_intake
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_v3_bot_consumption_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_bot_grant_consumption
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Intake stays owner-only. Separate independently approved bot issuer and
-- actual role/custody provisioning are mandatory before any installation.
-- No INSERT or EXECUTE is granted to any runtime role by this migration.
CREATE FUNCTION bitdx_v2_authority.check_atomic_v3_bot_grant_intake()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $grant$
DECLARE a bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE; p bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE; x jsonb;
BEGIN
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_v3_plan_authority WHERE plan_ref=NEW.plan_ref;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_ref=NEW.plan_ref;
 x:=convert_from(NEW.grant_bytes,'UTF8')::jsonb;
 IF a.actor_kind<>'BOT' OR NEW.plan_digest<>p.plan_digest OR NEW.plan_digest<>a.plan_digest OR NEW.account_id<>p.account_id
 OR NEW.issuer_ref IN(a.owner_signer_ref,a.policy_signer_ref) OR NEW.issuer_key_digest IN(a.owner_key_digest,a.policy_key_digest)
 OR jsonb_typeof(x) IS DISTINCT FROM 'object'
 OR (x->>'version',x->>'purpose',x->>'issuerRole',x->>'issuerRef',x->>'issuerKeyRef',x->>'grantRef',x->>'nonce',x->>'botId',x->>'ownerId',
     x->>'botSpecSha256',x->>'botPlanId',x->>'clientId',x->>'orderId',x->>'planSha256',x->>'issuedUnix',x->>'expiresUnix')
 IS DISTINCT FROM ('1','V3_OPEN_MODE','BOT_GRANT_ISSUER_V1',NEW.issuer_ref,NEW.issuer_key_ref,NEW.grant_ref,NEW.nonce,NEW.bot_id,NEW.account_id,
     encode(NEW.bot_spec_digest,'hex'),encode(NEW.local_bot_plan_digest,'hex'),p.client_order_id,p.order_id,encode(p.plan_digest,'hex'),NEW.issued_unix::text,NEW.expires_unix::text)
 THEN RAISE EXCEPTION 'exact independently admitted bot grant identity mismatch' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $grant$;
CREATE TRIGGER atomic_v3_bot_grant_shape BEFORE INSERT ON bitdx_v2_authority.atomic_v3_bot_grant_intake
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_atomic_v3_bot_grant_intake();

CREATE FUNCTION bitdx_v2_authority.atomic_v3_execute_private_core(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 owner_signer text,policy_signer text,owner_key bytea,policy_key bytea,owner_signature_hash bytea,policy_signature_hash bytea,
 maker_proofs_raw bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 bot_grant_bytes bytea,bot_issuer_key bytea,bot_signature_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE
 p bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE; auth bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE;
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; ss bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 chk bitdx_v2_authority.atomic_v3_checkpoint%ROWTYPE; pol bitdx_v2_authority.atomic_v3_policy%ROWTYPE; mp bitdx_v2_authority.atomic_v3_policy%ROWTYPE;
 co bitdx_v2_authority.atomic_v3_custody%ROWTYPE; mc bitdx_v2_authority.atomic_v3_custody%ROWTYPE; m bitdx_v2_authority.atomic_v3_orders%ROWTYPE;
 a bitdx_v2_authority.atomic_v3_effect_approvals%ROWTYPE; f jsonb; d jsonb; i jsonb; mpf jsonb; maker_proofs jsonb; checkpoint_manifest jsonb;
 identity_row bitdx_v2_authority.ordinary_mode_identity_fence_v3%ROWTYPE;
 g bitdx_v2_authority.atomic_v3_publication_grants%ROWTYPE;
 bg bitdx_v2_authority.atomic_v3_bot_grant_intake%ROWTYPE; bg_json jsonb; bot_call boolean;

 plan_hash bytea; pre_book bytea; pre_source bytea; post_book bytea; post_source bytea; result_bytes bytea; result_hash bytea; event_raw bytea; evidence_hash bytea;
 before_books jsonb:='{}'::jsonb; hold_result record; taker_order bitdx_v2_authority.atomic_v3_orders%ROWTYPE;
 reserve_json text:='null'; fills_json text:='['; remainder_json text:='null'; outcome_kind text; refusal text;
 side_arg text; mode_arg text; tif text; qty bigint; left_q bigint; fill_qty bigint; index_arg int:=0; matching_qty bigint;
 lim bigint; cap bigint; bound bigint; lev bigint; best bigint:=0; post_only boolean; cross_flag boolean; actual_refusal text:='';
 filled bigint:=0;canceled bigint:=0;resting bigint:=0; created_ns bigint; decision_unix bigint; reserve_hold numeric;
 pre_s bigint; pre_b bigint; commit_ref text:='';
BEGIN
 IF session_user NOT IN('bitdx_futures_v2_atomic_plan_executor','bitdx_futures_v2_atomic_bot_executor') OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR raw_plan IS NULL OR octet_length(raw_plan) NOT BETWEEN 1 AND 131072
 OR lease_hash IS NULL OR octet_length(lease_hash)<>32 OR maker_proofs_raw IS NULL OR octet_length(maker_proofs_raw) NOT BETWEEN 2 AND 65536
 THEN RAISE EXCEPTION 'dedicated atomic executor scope required' USING ERRCODE='P8703'; END IF;
 d:=convert_from(raw_plan,'UTF8')::jsonb; i:=d->'intent'; plan_hash:=sha256(raw_plan);
 maker_proofs:=convert_from(maker_proofs_raw,'UTF8')::jsonb;
 IF jsonb_typeof(maker_proofs) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'dedicated maker proof array required' USING ERRCODE='P8703'; END IF;
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 x WHERE x.plan_ref=d->>'planRef'
 AND x.plan_digest=plan_hash AND x.plan_bytes=raw_plan AND (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 IF NOT FOUND THEN RAISE EXCEPTION 'independently admitted exact atomic plan unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO auth FROM bitdx_v2_authority.atomic_v3_plan_authority x WHERE x.plan_ref=p.plan_ref AND x.plan_digest=plan_hash
 AND (x.owner_signer_ref,x.policy_signer_ref,x.owner_key_digest,x.policy_key_digest,sha256(x.owner_signature),sha256(x.policy_signature))
 IS NOT DISTINCT FROM (owner_signer,policy_signer,owner_key,policy_key,owner_signature_hash,policy_signature_hash);
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independent plan signatures unavailable' USING ERRCODE='P8701'; END IF;
 -- Actor classification is independently admitted and immutable. An
 -- ordinary owner wrapper cannot execute a BOT plan, even if its grant
 -- has not yet been provisioned.
 bot_call:=session_user='bitdx_futures_v2_atomic_bot_executor';
 IF (bot_call AND auth.actor_kind<>'BOT') OR (NOT bot_call AND auth.actor_kind<>'OWNER')
 THEN RAISE EXCEPTION 'dedicated actor-kind mismatch' USING ERRCODE='P8701'; END IF;
 IF bot_call THEN
  IF bot_grant_bytes IS NULL OR octet_length(bot_grant_bytes) NOT BETWEEN 1 AND 8192 OR bot_issuer_key IS NULL OR octet_length(bot_issuer_key)<>32
  OR bot_signature_hash IS NULL OR octet_length(bot_signature_hash)<>32
  THEN RAISE EXCEPTION 'exact dedicated bot grant proof required' USING ERRCODE='P8703'; END IF;
  SELECT * INTO bg FROM bitdx_v2_authority.atomic_v3_bot_grant_intake b
  WHERE b.plan_ref=p.plan_ref AND b.plan_digest=plan_hash AND b.account_id=p.account_id
    AND b.grant_bytes=bot_grant_bytes AND b.grant_digest=sha256(bot_grant_bytes)
    AND (b.issuer_key_digest,b.signature_digest)=(bot_issuer_key,bot_signature_hash)
  FOR SHARE;
  IF NOT FOUND OR bg.issuer_ref IN(auth.owner_signer_ref,auth.policy_signer_ref) OR bg.issuer_key_digest IN(auth.owner_key_digest,auth.policy_key_digest)
  THEN RAISE EXCEPTION 'exact independently verified bot grant unavailable' USING ERRCODE='P8701'; END IF;
  bg_json:=convert_from(bg.grant_bytes,'UTF8')::jsonb;
  IF (bg_json->>'version',bg_json->>'purpose',bg_json->>'issuerRole',bg_json->>'issuerRef',bg_json->>'issuerKeyRef',bg_json->>'grantRef',bg_json->>'nonce',
     bg_json->>'botId',bg_json->>'ownerId',bg_json->>'botSpecSha256',bg_json->>'botPlanId',bg_json->>'clientId',bg_json->>'orderId',
     bg_json->>'symbol',bg_json->>'releaseRef',bg_json->>'releaseEpoch',bg_json->>'writerId',bg_json->>'writerGeneration',bg_json->>'writerLeaseSha256',
     bg_json->>'sourceHeadSha256',bg_json->>'bookHeadSha256',bg_json->>'bookSequence',bg_json->>'checkpointRef',bg_json->>'checkpointSequence',
     bg_json->>'intentSha256',bg_json->>'planSha256',bg_json->>'issuedUnix',bg_json->>'expiresUnix')
  IS DISTINCT FROM ('1','V3_OPEN_MODE','BOT_GRANT_ISSUER_V1',bg.issuer_ref,bg.issuer_key_ref,bg.grant_ref,bg.nonce,bg.bot_id,bg.account_id,
     encode(bg.bot_spec_digest,'hex'),encode(bg.local_bot_plan_digest,'hex'),p.client_order_id,p.order_id,p.symbol,p.release_ref,p.release_epoch::text,
     p.writer_id,p.generation::text,encode(lease_hash,'hex'),d->>'sourceHeadSha256',d->>'bookHeadSha256',d->>'bookSequence',p.checkpoint_ref,
     d->>'checkpointSequence',encode(p.intent_digest,'hex'),encode(plan_hash,'hex'),bg.issued_unix::text,bg.expires_unix::text)
  OR bg.issued_unix<p.observed_unix OR bg.expires_unix>p.expires_unix
  OR bg.issued_unix>extract(epoch FROM clock_timestamp()) OR bg.expires_unix<=extract(epoch FROM clock_timestamp())
  OR (writer,gen) IS DISTINCT FROM (p.writer_id,p.generation)
  THEN RAISE EXCEPTION 'bot grant scope, original plan, live lease or expiry mismatch' USING ERRCODE='P8701'; END IF;
 ELSE
  IF bot_grant_bytes IS NOT NULL OR bot_issuer_key IS NOT NULL OR bot_signature_hash IS NOT NULL
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_intake b WHERE b.plan_ref=p.plan_ref)
  THEN RAISE EXCEPTION 'ordinary owner plan may not use bot grant' USING ERRCODE='P8701'; END IF;
 END IF;
 -- Original independent pre-state proof must bind its exact signed bytes
 -- to the protected row and the original plan, including replay. Fresh
 -- execution separately checks current head/expiry; replay changes no state.
 SELECT * INTO chk FROM bitdx_v2_authority.atomic_v3_checkpoint x WHERE x.checkpoint_ref=p.checkpoint_ref
 AND (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation)=(p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation)
 AND (x.independent_signer_ref,x.signer_public_key_digest,x.signed_manifest_digest,sha256(x.signature_bytes))
 IS NOT DISTINCT FROM (checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash)
 AND x.signer_public_key_digest NOT IN(auth.owner_key_digest,auth.policy_key_digest)
 AND x.independent_signer_ref NOT IN(auth.owner_signer_ref,auth.policy_signer_ref);
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independently verified checkpoint signature unavailable' USING ERRCODE='P8701'; END IF;
 IF bot_call AND (bg.issuer_ref=chk.independent_signer_ref OR bg.issuer_key_digest=chk.signer_public_key_digest
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_approvals e WHERE e.plan_ref=p.plan_ref AND e.kind='execute'
  AND (e.maker_signer_ref=bg.issuer_ref OR e.maker_key_digest=bg.issuer_key_digest)))
 THEN RAISE EXCEPTION 'bot issuer may not reuse owner, maker, policy or checkpoint signer' USING ERRCODE='P8701'; END IF;
 checkpoint_manifest:=convert_from(chk.signed_manifest_bytes,'UTF8')::jsonb;
 IF (checkpoint_manifest->>'version',checkpoint_manifest->>'checkpointRef',checkpoint_manifest->>'releaseRef',checkpoint_manifest->>'releaseEpoch',
 checkpoint_manifest->>'symbol',checkpoint_manifest->>'writerId',checkpoint_manifest->>'writerGeneration',
 checkpoint_manifest->>'sourceSequence',checkpoint_manifest->>'bookSequence',checkpoint_manifest->>'sourceSha256',checkpoint_manifest->>'bookSha256')
 IS DISTINCT FROM ('3',chk.checkpoint_ref,chk.release_ref,chk.release_epoch::text,chk.symbol,chk.writer_id,chk.generation::text,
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
 SELECT * INTO identity_row FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 WHERE order_id=p.order_id;
 IF FOUND THEN
  IF identity_row.protocol_version<>3 OR identity_row.v3_plan_ref<>p.plan_ref OR identity_row.source_digest<>plan_hash
  THEN RAISE EXCEPTION 'cross-mode or changed plan identity; reconcile' USING ERRCODE='P8701'; END IF;
  SELECT o.outcome_bytes INTO result_bytes FROM bitdx_v2_authority.atomic_v3_outcomes o JOIN bitdx_v2_authority.atomic_v3_witness w USING(plan_ref)
  WHERE o.plan_ref=p.plan_ref AND o.order_id=p.order_id AND o.plan_digest=plan_hash AND o.outcome_digest=sha256(o.outcome_bytes)
  AND (w.plan_digest,w.outcome_digest,w.tx_id)=(o.plan_digest,o.outcome_digest,o.tx_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'unresolved dedicated identity; reconcile' USING ERRCODE='P8701'; END IF;
  IF bot_call THEN
   IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_consumption c JOIN bitdx_v2_authority.atomic_v3_outcomes o USING(plan_ref)
    WHERE c.plan_ref=p.plan_ref AND (c.plan_digest,c.evidence_digest,c.issuer_ref,c.nonce,c.grant_ref,c.outcome_digest,c.tx_id)
    =(plan_hash,bg.evidence_digest,bg.issuer_ref,bg.nonce,bg.grant_ref,sha256(result_bytes),o.tx_id)
    AND o.plan_digest=c.plan_digest AND o.outcome_digest=c.outcome_digest)
   THEN RAISE EXCEPTION 'exact original bot grant consumption unavailable; reconcile' USING ERRCODE='P8701'; END IF;
  ELSIF EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_bot_grant_consumption c WHERE c.plan_ref=p.plan_ref)
   THEN RAISE EXCEPTION 'ordinary owner may not replay bot consumption' USING ERRCODE='P8701';
  END IF;
  -- Exact original replay only. This does not assert that the old post
  -- snapshot is the current Book or that publication was delivered.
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
 PERFORM bitdx_v2_authority.atomic_v3_check_custody(co);
 pre_s:=s.source_seq;pre_b:=s.book_seq;
 pre_book:=bitdx_v2_authority.atomic_v3_book_image(rel,ep,book,pre_b);
 pre_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(pre_book));
 SELECT * INTO chk FROM bitdx_v2_authority.atomic_v3_checkpoint c WHERE c.checkpoint_ref=p.checkpoint_ref
 AND (c.release_ref,c.release_epoch,c.symbol,c.writer_id,c.generation,c.source_seq,c.book_seq)=(rel,ep,book,writer,gen,pre_s,pre_b)
 AND c.source_digest=sha256(pre_source) AND c.book_digest=sha256(pre_book) AND c.approved_until>clock_timestamp();
 IF NOT FOUND OR pre_s::text IS DISTINCT FROM d->>'checkpointSequence' OR pre_b::text IS DISTINCT FROM d->>'bookSequence'
 OR encode(sha256(pre_source),'hex') IS DISTINCT FROM d->>'sourceHeadSha256' OR encode(sha256(pre_book),'hex') IS DISTINCT FROM d->>'bookHeadSha256'
 THEN RAISE EXCEPTION 'current independently approved dedicated source and Book required' USING ERRCODE='P8701'; END IF;
 -- Preserve the exact pre projections for all release-wide accounts' Books.
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  before_books:=before_books||jsonb_build_object(ss.symbol,encode(sha256(bitdx_v2_authority.atomic_v3_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex'));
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
    PERFORM bitdx_v2_authority.atomic_v3_check_custody(mc);
    a:=bitdx_v2_authority.atomic_v3_check_effect(p,f->'effect','execute',m.order_id,m.owner_id,m.version,mc.revision,
     f->>'tradeId',f->>'evidenceId',f->>'evidenceSha256',fill_qty,m.limit_raw);
    mpf:=maker_proofs->index_arg;
    IF (mpf->>'effectId',mpf->>'makerOwnerId',mpf->>'signerRef',mpf->>'keySha256',mpf->>'signatureSha256')
     IS DISTINCT FROM (a.effect_id,m.owner_id,a.maker_signer_ref,encode(a.maker_key_digest,'hex'),encode(sha256(a.maker_signature),'hex'))
    OR a.maker_signer_ref=chk.independent_signer_ref OR a.maker_key_digest=chk.signer_public_key_digest
    OR a.maker_consent_digest<>sha256(convert_to('BITDX_FUTURES_V3_MAKER_PLAN_V1'||chr(10)||a.effect_id||chr(10)||m.owner_id||chr(10),'UTF8')||raw_plan)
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
 INSERT INTO bitdx_v2_authority.ordinary_mode_identity_fence_v3
 VALUES(p.order_id,rel,ep,book,p.account_id,p.client_order_id,3,plan_hash,writer,gen,NULL,p.plan_ref) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'dedicated order identity already claimed' USING ERRCODE='P8701'; END IF;
 IF refusal<>'' THEN
  IF d->'reserve' IS DISTINCT FROM 'null'::jsonb OR d->'remainder' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'no-effect refusal cannot contain reserve or remainder' USING ERRCODE='P8701'; END IF;
  outcome_kind:='REFUSED';
 ELSE
  SELECT * INTO g FROM bitdx_v2_authority.atomic_v3_publication_grants z WHERE (z.release_ref,z.release_epoch,z.symbol)=(rel,ep,book)
   AND z.active AND z.expires_at>clock_timestamp() AND z.publisher_role='bitdx_futures_v2_atomic_publication_caller' AND EXISTS(SELECT FROM pg_catalog.pg_roles r WHERE r.rolname='bitdx_futures_v2_atomic_publication_caller' AND r.rolcanlogin
 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND pg_catalog.has_function_privilege(r.oid,'bitdx_v2_authority.read_atomic_v3_publication_v1(text,bigint,text,bigint,bytea,bigint)','EXECUTE')) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dedicated approved publication destination unavailable' USING ERRCODE='P8701'; END IF;
  a:=bitdx_v2_authority.atomic_v3_check_effect(p,d->'reserve','reserve','','',0,0,'','','',qty,cap);
  SELECT * INTO STRICT hold_result FROM bitdx_v2_authority.atomic_v3_hold(qty,cap,lev,pol.reserve_rate,false);
  reserve_hold:=hold_result.risk::numeric+hold_result.fee;
  IF co.held_raw+reserve_hold>co.total_raw OR co.revision=9223372036854775807
  THEN RAISE EXCEPTION 'dedicated opening reservation is not funded' USING ERRCODE='P8702'; END IF;
  SELECT greatest(floor(extract(epoch FROM clock_timestamp())*1000000000),coalesce(max(o.created_ns)::numeric+1,1))::bigint INTO created_ns FROM bitdx_v2_authority.atomic_v3_orders o WHERE (o.release_ref,o.release_epoch,o.symbol)=(rel,ep,book);
  INSERT INTO bitdx_v2_authority.atomic_v3_orders VALUES(p.order_id,p.plan_ref,rel,ep,book,p.account_id,p.client_order_id,side_arg,
   pol.policy_ref,pol.policy_digest,tif,lim,cap,lev,qty,0,qty,0,hold_result.risk,hold_result.fee,created_ns,1,'OPEN');
  UPDATE bitdx_v2_authority.atomic_v3_custody SET held_raw=held_raw+reserve_hold,revision=revision+1 WHERE (release_ref,release_epoch,owner_id)=(rel,ep,p.account_id) RETURNING * INTO co;
  PERFORM bitdx_v2_authority.atomic_v3_check_custody(co);
  reserve_json:=bitdx_v2_authority.atomic_v3_record_receipt(p,a,1);
  -- Each already checked leg executes against its actual locked native order,
  -- and the taker is never made visible to another transaction mid-plan.
  FOR f IN SELECT el FROM jsonb_array_elements(d->'fills') el LOOP
   SELECT * INTO STRICT m FROM bitdx_v2_authority.atomic_v3_orders o WHERE o.order_id=f->>'makerOrderId' FOR UPDATE;
   fill_qty:=(f->>'qtyRaw')::bigint;
   IF m.version::text IS DISTINCT FROM f->>'makerOrderVersion' OR m.remaining_raw::text IS DISTINCT FROM f->>'makerAvailableQtyRaw'
   THEN RAISE EXCEPTION 'locked native maker version changed' USING ERRCODE='P8701'; END IF;
   a:=bitdx_v2_authority.atomic_v3_check_effect(p,f->'effect','execute',m.order_id,m.owner_id,m.version,
    (f->>'makerCustodyVersion')::bigint,f->>'tradeId',f->>'evidenceId',f->>'evidenceSha256',fill_qty,m.limit_raw);
   PERFORM bitdx_v2_authority.atomic_v3_apply_leg(m.order_id,a.effect_id,a.trade_id,a.evidence_id,fill_qty,m.limit_raw);
   PERFORM bitdx_v2_authority.atomic_v3_apply_leg(p.order_id,a.effect_id,a.trade_id,a.evidence_id,fill_qty,m.limit_raw);
   SELECT * INTO STRICT taker_order FROM bitdx_v2_authority.atomic_v3_orders WHERE order_id=p.order_id;
   IF filled>0 THEN fills_json:=fills_json||','; END IF;
   fills_json:=fills_json||bitdx_v2_authority.atomic_v3_record_receipt(p,a,taker_order.version);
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
   a:=bitdx_v2_authority.atomic_v3_check_effect(p,d->'remainder','cancel','','',0,0,'','','',canceled,0);
   SELECT * INTO STRICT co FROM bitdx_v2_authority.atomic_v3_custody WHERE (release_ref,release_epoch,owner_id)=(rel,ep,p.account_id) FOR UPDATE;
   PERFORM bitdx_v2_authority.atomic_v3_check_custody(co);
   IF taker_order.version=9223372036854775807 OR co.revision=9223372036854775807 THEN RAISE EXCEPTION 'dedicated remainder version exhausted' USING ERRCODE='P8701'; END IF;
   UPDATE bitdx_v2_authority.atomic_v3_orders SET state='CANCELED',remaining_raw=0,canceled_raw=canceled,risk_raw=0,fee_raw=0,version=version+1 WHERE order_id=p.order_id;
   UPDATE bitdx_v2_authority.atomic_v3_custody SET held_raw=held_raw-taker_order.risk_raw-taker_order.fee_raw,revision=revision+1 WHERE (release_ref,release_epoch,owner_id)=(rel,ep,p.account_id) RETURNING * INTO co;
   PERFORM bitdx_v2_authority.atomic_v3_check_custody(co);
   remainder_json:=bitdx_v2_authority.atomic_v3_record_receipt(p,a,taker_order.version+1);
  ELSIF d->'remainder' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'unexpected terminal remainder spec' USING ERRCODE='P8701'; END IF;
  IF filled::numeric+canceled+resting<>qty THEN RAISE EXCEPTION 'dedicated exact order quantity conservation failed' USING ERRCODE='P8701'; END IF;
  outcome_kind:='COMMITTED'; commit_ref:='atomic-'||encode(plan_hash,'hex');
 END IF;
 fills_json:=fills_json||']';
 -- Recheck time before formatting original receipt/outcome bytes. Actual
 -- deferred end-of-transaction checks below protect the controlled executor.
 decision_unix:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF decision_unix>=p.expires_unix OR chk.approved_until<=clock_timestamp() OR pol.approved_until<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated original approval expired' USING ERRCODE='P8701'; END IF;
 evidence_hash:=sha256(convert_to(jsonb_build_object('planSha256',encode(plan_hash,'hex'),'txId',pg_current_xact_id()::text,
 'preSourceSha256',encode(sha256(pre_source),'hex'),'preBookSha256',encode(sha256(pre_book),'hex'),
 'receiptDigests',(SELECT coalesce(jsonb_agg(encode(r.receipt_digest,'hex') ORDER BY r.effect_id),'[]'::jsonb)
 FROM bitdx_v2_authority.atomic_v3_receipts r WHERE r.plan_ref=p.plan_ref),'decision',outcome_kind)::text,'UTF8'));
 result_bytes:=convert_to('{"version":3,"planSha256":'||to_json(encode(plan_hash,'hex'))::text||',"outcome":'||to_json(outcome_kind)::text||
 ',"refusalReason":'||to_json(refusal)::text||',"decisionUnix":'||decision_unix::text||',"writerGeneration":'||gen::text||
 ',"filledRaw":'||filled::text||',"canceledRaw":'||canceled::text||',"restingRaw":'||resting::text||
 ',"reserve":'||reserve_json||',"fills":'||fills_json||',"remainder":'||remainder_json||',"lot":null,"atomicCommitRef":'||to_json(commit_ref)::text||
 ',"decisionEvidenceSha256":'||to_json(encode(evidence_hash,'hex'))::text||'}','UTF8');
 result_hash:=sha256(result_bytes);
 INSERT INTO bitdx_v2_authority.atomic_v3_outcomes VALUES(p.plan_ref,p.order_id,plan_hash,result_bytes,result_hash,outcome_kind,pg_current_xact_id());
 IF bot_call THEN
  INSERT INTO bitdx_v2_authority.atomic_v3_bot_grant_consumption(plan_ref,plan_digest,evidence_digest,issuer_ref,nonce,grant_ref,outcome_digest,tx_id)
   VALUES(p.plan_ref,plan_hash,bg.evidence_digest,bg.issuer_ref,bg.nonce,bg.grant_ref,result_hash,pg_current_xact_id());
 END IF;
 IF outcome_kind='COMMITTED' THEN
  IF s.outbox_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated outbox exhausted' USING ERRCODE='P8701'; END IF;
  event_raw:=convert_to(jsonb_build_object('version',3,'kind','owner-mode-outcome','releaseRef',rel,'releaseEpoch',ep,'symbol',book,
  'destination',g.destination,'planSha256',encode(plan_hash,'hex'),'outcomeSha256',encode(result_hash,'hex'),'writerId',writer,'writerGeneration',gen)::text,'UTF8');
  INSERT INTO bitdx_v2_authority.atomic_v3_outbox VALUES(p.plan_ref,rel,ep,book,s.outbox_seq+1,g.destination,g.grant_epoch,plan_hash,result_hash,event_raw,sha256(event_raw),pg_current_xact_id());
  UPDATE bitdx_v2_authority.atomic_v3_scope x SET outbox_seq=outbox_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 END IF;
 FOR ss IN SELECT * FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol LOOP
  IF ss.source_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated source sequence exhausted' USING ERRCODE='P8701'; END IF;
  IF before_books->>ss.symbol IS DISTINCT FROM encode(sha256(bitdx_v2_authority.atomic_v3_book_image(rel,ep,ss.symbol,ss.book_seq)),'hex') THEN
   IF ss.book_seq=9223372036854775807 THEN RAISE EXCEPTION 'dedicated Book sequence exhausted' USING ERRCODE='P8701'; END IF;
   UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1,book_seq=book_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol);
  ELSE UPDATE bitdx_v2_authority.atomic_v3_scope x SET source_seq=source_seq+1 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,ss.symbol); END IF;
 END LOOP;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 post_book:=bitdx_v2_authority.atomic_v3_book_image(rel,ep,book,s.book_seq);
 post_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(post_book));
 INSERT INTO bitdx_v2_authority.atomic_v3_witness VALUES(p.plan_ref,plan_hash,result_hash,pg_current_xact_id(),pre_s,pre_b,sha256(pre_source),sha256(pre_book),
 s.source_seq,s.book_seq,post_source,post_book,sha256(post_source),sha256(post_book));
 RETURN result_bytes;
END $execute$;

-- Same owner procedure name/signature and same owner role. The private
-- native core is not granted to either caller and is SECURITY INVOKER.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.execute_atomic_owner_mode_v3(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 owner_signer text,policy_signer text,owner_key bytea,policy_key bytea,owner_signature_hash bytea,policy_signature_hash bytea,
 maker_proofs_raw bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $owner$
BEGIN
 IF session_user<>'bitdx_futures_v2_atomic_plan_executor' THEN RAISE EXCEPTION 'dedicated owner executor required' USING ERRCODE='P8701'; END IF;
 RETURN bitdx_v2_authority.atomic_v3_execute_private_core(rel,ep,book,writer,gen,lease_hash,raw_plan,owner_signer,policy_signer,owner_key,policy_key,owner_signature_hash,policy_signature_hash,maker_proofs_raw,checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash,NULL::bytea,NULL::bytea,NULL::bytea);
END $owner$;

-- Proposed separate role/function. No role is created or granted here.
CREATE FUNCTION bitdx_v2_authority.execute_atomic_bot_mode_v3(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 owner_signer text,policy_signer text,owner_key bytea,policy_key bytea,owner_signature_hash bytea,policy_signature_hash bytea,
 maker_proofs_raw bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 bot_grant_bytes bytea,bot_issuer_key bytea,bot_signature_hash bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $bot$
BEGIN
 IF session_user<>'bitdx_futures_v2_atomic_bot_executor' THEN RAISE EXCEPTION 'dedicated bot executor required' USING ERRCODE='P8701'; END IF;
 RETURN bitdx_v2_authority.atomic_v3_execute_private_core(rel,ep,book,writer,gen,lease_hash,raw_plan,owner_signer,policy_signer,owner_key,policy_key,owner_signature_hash,policy_signature_hash,maker_proofs_raw,checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash,bot_grant_bytes,bot_issuer_key,bot_signature_hash);
END $bot$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.check_atomic_v3_commit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE; o bitdx_v2_authority.atomic_v3_outcomes%ROWTYPE;
 w bitdx_v2_authority.atomic_v3_witness%ROWTYPE; s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; g bitdx_v2_authority.atomic_v3_outbox%ROWTYPE;
 c bitdx_v2_authority.atomic_v3_custody%ROWTYPE; bot_auth bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE;
 bg bitdx_v2_authority.atomic_v3_bot_grant_intake%ROWTYPE;
BEGIN
 IF NEW.protocol_version=2 THEN RETURN NULL; END IF;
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

REVOKE ALL ON TABLE bitdx_v2_authority.atomic_v3_bot_grant_intake,bitdx_v2_authority.atomic_v3_bot_grant_consumption FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_atomic_v3_bot_grant_intake(),
 bitdx_v2_authority.atomic_v3_execute_private_core(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea),
 bitdx_v2_authority.execute_atomic_owner_mode_v3(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea),
 bitdx_v2_authority.execute_atomic_bot_mode_v3(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea),
 bitdx_v2_authority.check_atomic_v3_commit() FROM PUBLIC;
COMMIT;
