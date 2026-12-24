-- Optional fresh stock-nine identity namespace and immutable V3 plan intake.
-- Install before the first standard owned order, only in the separately
-- approved fresh schema. No caller grants, approval issuance, balances or
-- runtime mode activation. BI2X keeps its existing separate held domain.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
LOCK TABLE bitdx_v2_authority.ordinary_owned_place_admissions_v1,
 bitdx_v2_authority.ordinary_order_holds_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $fresh$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE symbol<>'BI2X-BI2XUSD')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE symbol<>'BI2X-BI2XUSD')
 THEN RAISE EXCEPTION 'fresh stock identity namespace requires no prior ordinary order holds or admissions' USING ERRCODE='P8701'; END IF;
END $fresh$;

CREATE FUNCTION bitdx_v2_authority.ordinary_mode_order_identity_v3(book text,rel text,account text,client_arg text)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $id$
BEGIN
 IF book IS NULL OR book NOT IN('ADA-BI2XUSD','AVAX-BI2XUSD','BTC-BI2XUSD','DOGE-BI2XUSD','ETH-BI2XUSD',
 'LINK-BI2XUSD','SOL-BI2XUSD','TAO-BI2XUSD','XRP-BI2XUSD') OR rel IS NULL OR account IS NULL OR client_arg IS NULL
 OR rel !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$' OR account !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 OR client_arg !~ '^[A-Za-z0-9._:-]{1,64}$'
 THEN RAISE EXCEPTION 'invalid ordinary mode identity' USING ERRCODE='P8703'; END IF;
 RETURN 'v2-'||encode(sha256(convert_to('['||to_json(book)::text||','||to_json(rel)::text||','||
   to_json(account)::text||','||to_json(client_arg)::text||']','UTF8')),'hex');
END $id$;

-- Only an independently authorized plan-intake source may provision exact
-- original canonical V3 bytes and approval commitments. This store does not
-- independently authenticate the signer, approve a mode, reserve funds or
-- assert current custody or Book state. No runtime caller receives INSERT.
CREATE TABLE bitdx_v2_authority.ordinary_mode_plan_intake_v3(
 plan_ref text PRIMARY KEY CHECK(plan_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 order_id text NOT NULL UNIQUE,
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),symbol text NOT NULL,
 account_id text NOT NULL,client_order_id text NOT NULL,
 writer_id text NOT NULL CHECK(writer_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 generation bigint NOT NULL CHECK(generation>0),
 checkpoint_ref text NOT NULL CHECK(checkpoint_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 intent_digest bytea NOT NULL CHECK(octet_length(intent_digest)=32),
 approval_ref text NOT NULL CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 independently_verified_owner_evidence_ref text NOT NULL CHECK(independently_verified_owner_evidence_ref<>'' AND length(independently_verified_owner_evidence_ref)<=120),
 observed_unix bigint NOT NULL CHECK(observed_unix>0),expires_unix bigint NOT NULL CHECK(expires_unix>observed_unix),
 plan_bytes bytea NOT NULL CHECK(octet_length(plan_bytes) BETWEEN 1 AND 131072),
 plan_digest bytea NOT NULL UNIQUE CHECK(octet_length(plan_digest)=32 AND plan_digest=sha256(plan_bytes)),
 CHECK(order_id=bitdx_v2_authority.ordinary_mode_order_identity_v3(symbol,release_ref,account_id,client_order_id))
);
CREATE FUNCTION bitdx_v2_authority.check_mode_plan_intake_v3()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $intake$
DECLARE d jsonb:=convert_from(NEW.plan_bytes,'UTF8')::jsonb; i jsonb:=d->'intent';
BEGIN
 IF jsonb_typeof(d) IS DISTINCT FROM 'object' OR jsonb_typeof(i) IS DISTINCT FROM 'object'
 OR (d->>'version',d->>'planRef',d->>'writerId',d->>'writerGeneration',d->>'checkpointRef',
     d->>'intentSha256',d->>'approvalRef',d->>'approvalSha256',d->>'observedUnix',d->>'expiresUnix')
  IS DISTINCT FROM ('3',NEW.plan_ref,NEW.writer_id,NEW.generation::text,NEW.checkpoint_ref,
     encode(NEW.intent_digest,'hex'),NEW.approval_ref,encode(NEW.approval_digest,'hex'),NEW.observed_unix::text,NEW.expires_unix::text)
 OR (i->>'version',i->>'orderId',i->>'releaseRef',i->>'releaseEpoch',i->>'symbol',i->>'ownerId',i->>'clientId')
  IS DISTINCT FROM ('3',NEW.order_id,NEW.release_ref,NEW.release_epoch::text,NEW.symbol,NEW.account_id,NEW.client_order_id)
 THEN RAISE EXCEPTION 'immutable V3 intake identity mismatch' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $intake$;
CREATE TRIGGER ordinary_mode_plan_intake_shape_v3 BEFORE INSERT ON bitdx_v2_authority.ordinary_mode_plan_intake_v3
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_mode_plan_intake_v3();
CREATE TRIGGER ordinary_mode_plan_intake_immutable_v3 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_mode_plan_intake_v3
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Identity is a deny-only namespace guard, not a V3 outcome or receipt.
-- V2 capture is pre-effect and linked to an actual admission at deferred
-- transaction completion. A later dedicated V3 executor must claim the same
-- key before any effects, under its own exact independent admission checks.
CREATE TABLE bitdx_v2_authority.ordinary_mode_identity_fence_v3(
 order_id text PRIMARY KEY,
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),symbol text NOT NULL,
 account_id text NOT NULL,client_order_id text NOT NULL,
 protocol_version integer NOT NULL CHECK(protocol_version IN(2,3)),
 source_digest bytea NOT NULL CHECK(octet_length(source_digest)=32),
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),
 v2_admission_order_id text UNIQUE REFERENCES bitdx_v2_authority.ordinary_owned_place_admissions_v1(order_id) DEFERRABLE INITIALLY DEFERRED,
 v3_plan_ref text UNIQUE REFERENCES bitdx_v2_authority.ordinary_mode_plan_intake_v3(plan_ref),
 CHECK(order_id=bitdx_v2_authority.ordinary_mode_order_identity_v3(symbol,release_ref,account_id,client_order_id)),
 CHECK((protocol_version=2 AND v2_admission_order_id IS NOT NULL AND v2_admission_order_id=order_id AND v3_plan_ref IS NULL)
    OR (protocol_version=3 AND v2_admission_order_id IS NULL AND v3_plan_ref IS NOT NULL)),
 UNIQUE(release_ref,symbol,account_id,client_order_id)
);
CREATE TRIGGER ordinary_mode_identity_immutable_v3 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_mode_identity_fence_v3
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- The actual V2 admission, not a protocol flag or digest alone, completes
-- the V2 marker. V3 claims remain deny-only until the actual native executor
-- independently verifies its plan and persists an original outcome.
CREATE FUNCTION bitdx_v2_authority.check_mode_identity_lineage_v3()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lineage$
BEGIN
 IF NEW.protocol_version=2 THEN
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p WHERE p.order_id=NEW.order_id
    AND (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.command_digest,p.writer_id,p.generation)
     IS NOT DISTINCT FROM (NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.account_id,NEW.client_order_id,NEW.source_digest,NEW.writer_id,NEW.generation))
  THEN RAISE EXCEPTION 'ordinary V2 identity lacks actual matching admission' USING ERRCODE='P8701'; END IF;
 ELSE
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 p WHERE p.plan_ref=NEW.v3_plan_ref
    AND (p.order_id,p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.plan_digest,p.writer_id,p.generation)
     IS NOT DISTINCT FROM (NEW.order_id,NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.account_id,NEW.client_order_id,NEW.source_digest,NEW.writer_id,NEW.generation))
  THEN RAISE EXCEPTION 'ordinary V3 identity lacks exact immutable intake' USING ERRCODE='P8701'; END IF;
 END IF;
 RETURN NULL;
END $lineage$;
CREATE CONSTRAINT TRIGGER ordinary_mode_identity_lineage_v3 AFTER INSERT ON bitdx_v2_authority.ordinary_mode_identity_fence_v3
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_mode_identity_lineage_v3();

CREATE FUNCTION bitdx_v2_authority.claim_ordinary_v2_identity_v3(book text,rel text,ep bigint,account text,client_arg text,oid text,
 command_hash bytea,writer text,gen bigint,lease_hash bytea)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $claim$
BEGIN
 IF book='BI2X-BI2XUSD' THEN RETURN; END IF;
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR oid IS DISTINCT FROM bitdx_v2_authority.ordinary_mode_order_identity_v3(book,rel,account,client_arg)
 OR command_hash IS NULL OR octet_length(command_hash)<>32
 THEN RAISE EXCEPTION 'invalid ordinary V2 identity capture' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
 INSERT INTO bitdx_v2_authority.ordinary_mode_identity_fence_v3
 VALUES(oid,rel,ep,book,account,client_arg,2,command_hash,writer,gen,oid,NULL)
 ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'ordinary order identity already claimed; reconcile' USING ERRCODE='P8701'; END IF;
END $claim$;

-- Read/legacy replay never converts a V3 identity into V2 absence. An
-- existing V2 identity must reconcile to the actual old admission, and a
-- missing registry row for a V2 admission is a conservative refusal.
CREATE FUNCTION bitdx_v2_authority.assert_ordinary_v2_identity_v3(book text,rel text,ep bigint,account text,client_arg text,oid text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $assert$
DECLARE f bitdx_v2_authority.ordinary_mode_identity_fence_v3%ROWTYPE;
BEGIN
 IF book='BI2X-BI2XUSD' THEN RETURN; END IF;
 IF oid IS DISTINCT FROM bitdx_v2_authority.ordinary_mode_order_identity_v3(book,rel,account,client_arg)
 THEN RAISE EXCEPTION 'ordinary owned identity mismatch' USING ERRCODE='P8701'; END IF;
 SELECT * INTO f FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 WHERE order_id=oid;
 IF NOT FOUND THEN
  IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE order_id=oid)
  THEN RAISE EXCEPTION 'ordinary V2 identity evidence missing; reconcile' USING ERRCODE='P8701'; END IF;
  RETURN;
 END IF;
 IF f.protocol_version<>2 OR (f.release_ref,f.release_epoch,f.symbol,f.account_id,f.client_order_id)
   IS DISTINCT FROM (rel,ep,book,account,client_arg)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p WHERE p.order_id=oid
    AND (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.command_digest,p.writer_id,p.generation)
      IS NOT DISTINCT FROM (f.release_ref,f.release_epoch,f.symbol,f.account_id,f.client_order_id,f.source_digest,f.writer_id,f.generation))
 THEN RAISE EXCEPTION 'ordinary owned identity unavailable to V2; reconcile' USING ERRCODE='P8701'; END IF;
END $assert$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.admit_ordinary_owned_place_v1(rel text,ep bigint,book text,gen bigint,writer text,
 token bytea,ticket_hash bytea,approval text,command_bytes bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $admit$
DECLARE
 a bitdx_v2_authority.ordinary_owned_place_approvals_v1%ROWTYPE;
 prior bitdx_v2_authority.ordinary_owned_place_admissions_v1%ROWTYPE;
 order_key text; effect text; candidate jsonb; expected jsonb; receipt jsonb; d bytea;
 n numeric; risk numeric; fee numeric; opening numeric;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR command_bytes IS NULL OR octet_length(command_bytes)>16384
    OR ticket_hash IS NULL OR octet_length(ticket_hash)<>32 THEN
  RAISE EXCEPTION 'invalid scoped placement envelope' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,token);
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_owned_place_approvals_v1
 WHERE approval_id=approval AND release_ref=rel AND release_epoch=ep AND symbol=book AND gateway_ticket_digest=ticket_hash
  AND issued_at<=clock_timestamp() AND expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'exact authorized gateway account intent required' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,a.checkpoint_ref);
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1
 WHERE user_id=a.account_id AND release_ref=rel AND release_epoch=ep AND custody_kind='TRADER' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'account is not admitted under this V2 release' USING ERRCODE='P8701'; END IF;
 -- These strings have strictly validated identifier alphabets; use exact
 -- whitespace-free Go JSON identity used by standardV2OrderID.
 order_key:='v2-'||encode(sha256(convert_to('['||to_json(book)::text||','||to_json(rel)::text||','||
   to_json(a.account_id)::text||','||to_json(a.client_order_id)::text||']','UTF8')),'hex');
 effect:='reserve-'||order_key;
 d:=sha256(command_bytes);
 IF a.expected_command_digest<>d THEN RAISE EXCEPTION 'placement bytes differ from verified gateway approval' USING ERRCODE='P8701'; END IF;
 n:=div(a.qty_raw::numeric*a.ceiling_raw+9999999999,10000000000);
 risk:=div(n+a.leverage-1,a.leverage);
 fee:=div(n*a.reserve_rate+99999999,100000000);
 opening:=div(n*greatest(a.maker_rate,a.taker_rate)+99999999,100000000);
 IF n<=0 OR risk+fee+opening>9223372036854775807 THEN
  RAISE EXCEPTION 'approved collateral outside canonical atom range' USING ERRCODE='P8703'; END IF;
 expected:=jsonb_strip_nulls(jsonb_build_object('version',2,'kind','reserve','effectId',effect,'symbol',book,
  'policyId',a.policy_id,'orderId',order_key,'userId',a.account_id,'qtyRaw',a.qty_raw,'limitPriceRaw',a.limit_raw,
  'maxPriceRaw',a.ceiling_raw,'leverage',a.leverage,'side',a.side,'timeInForce','GTC','riskRaw',risk,
  'feeRaw',nullif(fee,0),'openingRaw',nullif(opening,0)));
 candidate:=convert_from(command_bytes,'UTF8')::jsonb;
 IF candidate IS DISTINCT FROM expected THEN
  RAISE EXCEPTION 'canonical wallet order or fee bounds differ from command' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.assert_ordinary_v2_identity_v3(book,rel,ep,a.account_id,a.client_order_id,order_key);
 SELECT * INTO prior FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE order_id=order_key;
 IF FOUND THEN
  IF prior.approval_id<>approval OR prior.command_digest<>d OR prior.release_ref<>rel OR prior.release_epoch<>ep
   OR prior.symbol<>book OR prior.account_id<>a.account_id OR prior.client_order_id<>a.client_order_id THEN
   RAISE EXCEPTION 'changed owned placement replay' USING ERRCODE='P8701'; END IF;
  SELECT jsonb_set(r.receipt,'{replayed}','true'::jsonb) INTO STRICT receipt FROM bitdx_v2_authority.ordinary_hold_receipts_v1 r
    WHERE r.effect_id=prior.reserve_effect_id AND r.command_digest=d;
  RETURN receipt;
 END IF;
 PERFORM bitdx_v2_authority.require_ordinary_owned_inventory_v1(rel,ep,book,NULL);
 -- Fail before committing money rather than invoking legacy self-trade
 -- behavior or crossing another pending unsealed taker.
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 o
   JOIN bitdx_v2_authority.ordinary_hold_intents_v1 i ON i.effect_id=o.reserve_effect_id
   WHERE o.release_ref=rel AND o.release_epoch=ep AND o.symbol=book AND o.state='OPEN' AND o.user_id=a.account_id AND o.side<>a.side
     AND ((a.side='LONG' AND a.limit_raw>=i.limit_raw) OR (a.side='SHORT' AND a.limit_raw<=i.limit_raw)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p
   WHERE p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book
    AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1 WHERE order_id=p.order_id))
 THEN RAISE EXCEPTION 'self-cross or unresolved pending owned placement' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.claim_ordinary_v2_identity_v3(book,rel,ep,a.account_id,a.client_order_id,order_key,d,writer,gen,token);
 INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
  policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
 VALUES(effect,rel,ep,book,a.account_id,order_key,'reserve',0,d,a.expires_at,a.approval_id,a.policy_id,
  a.qty_raw,a.limit_raw,a.ceiling_raw,a.leverage,a.side,a.max_leverage,a.maker_rate,a.taker_rate,a.reserve_rate,a.maintenance_rate);
 receipt:=bitdx_v2_authority.apply_ordinary_order_hold_v1(rel,ep,book,gen,writer,effect,command_bytes,token);
 INSERT INTO bitdx_v2_authority.ordinary_owned_place_admissions_v1 VALUES(order_key,approval,effect,d,rel,ep,book,
   a.checkpoint_ref,a.account_id,a.client_order_id,writer,gen,token);
 RETURN receipt;
END $admit$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.dispatch_ordinary_owned_v1(
 rel text,ep bigint,book text,gen bigint,writer text,lease_hash bytea,
 action text,approval text,account text,client_id_arg text,oid text,version_arg bigint,gate_hash bytea,payload bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
DECLARE reply jsonb; checkpoint text; sealed text; durable_digest bytea; durable_generation bigint;
 row record; settlement record; identity jsonb; checkpoint_arg text; expected_id text;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off' THEN
  RAISE EXCEPTION 'serializable private owned authority required' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
 CASE action
 WHEN 'admit' THEN
   IF approval IS NULL OR account IS NULL OR client_id_arg IS NULL OR oid IS NULL OR version_arg IS NOT NULL
      OR gate_hash IS NULL OR octet_length(gate_hash)<>32 OR payload IS NULL THEN
    RAISE EXCEPTION 'invalid private owned-admission scope' USING ERRCODE='P8703'; END IF;
   IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_approvals_v1 a
      WHERE a.approval_id=approval AND a.release_ref=rel AND a.release_epoch=ep AND a.symbol=book
       AND a.account_id=account AND a.client_order_id=client_id_arg AND a.gateway_ticket_digest=gate_hash)
      OR oid IS DISTINCT FROM convert_from(payload,'UTF8')::jsonb->>'orderId' THEN
    RAISE EXCEPTION 'independent gateway ticket ownership required' USING ERRCODE='P8701'; END IF;
   reply:=bitdx_v2_authority.admit_ordinary_owned_place_v1(rel,ep,book,gen,writer,lease_hash,gate_hash,approval,payload);
   -- Bind the transport to the immutable custody receipt, never the active
   -- caller generation or a digest merely echoed from this request.
   SELECT r.command_digest,r.generation INTO STRICT durable_digest,durable_generation
   FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p
   JOIN bitdx_v2_authority.ordinary_hold_receipts_v1 r ON r.effect_id=p.reserve_effect_id
      AND r.order_id=p.order_id AND r.user_id=p.account_id AND r.symbol=p.symbol
      AND r.release_ref=p.release_ref AND r.release_epoch=p.release_epoch
      AND r.command_digest=p.command_digest AND r.generation=p.generation
      AND r.writer_id=p.writer_id AND r.token_digest=p.token_digest
   WHERE p.order_id=oid AND p.approval_id=approval AND p.account_id=account AND p.client_order_id=client_id_arg
     AND p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book
     AND r.command_digest=sha256(payload) AND r.effect_id=reply->>'effectId'
     AND r.receipt=jsonb_set(reply,'{replayed}','false'::jsonb);
   RETURN jsonb_build_object('receipt',reply||jsonb_build_object(
      'commandDigest',encode(durable_digest,'hex'),'writerEpoch',durable_generation));
 WHEN 'seal' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR payload IS NOT NULL OR account IS NULL OR client_id_arg IS NULL
      OR oid IS NULL OR version_arg IS NULL OR version_arg<1 THEN
    RAISE EXCEPTION 'invalid private sealed placement scope' USING ERRCODE='P8703'; END IF;
   IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p
     WHERE p.order_id=oid AND p.account_id=account AND p.client_order_id=client_id_arg
      AND p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book) THEN
    RAISE EXCEPTION 'exact owned placement required' USING ERRCODE='P8701'; END IF;
   PERFORM bitdx_v2_authority.assert_ordinary_v2_identity_v3(book,rel,ep,account,client_id_arg,oid);
   sealed:=bitdx_v2_authority.seal_ordinary_owned_place_v1(rel,ep,book,gen,writer,lease_hash,oid,version_arg);
   RETURN jsonb_build_object('outcome',sealed,'orderId',oid,'version',version_arg);
 WHEN 'prepare' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR account IS NOT NULL OR client_id_arg IS NOT NULL
      OR oid IS NOT NULL OR version_arg IS NOT NULL OR payload IS NULL THEN
    RAISE EXCEPTION 'invalid private opening proof scope' USING ERRCODE='P8703'; END IF;
   checkpoint:=convert_from(payload,'UTF8')::jsonb->'Scope'->>'Checkpoint';
   reply:=bitdx_v2_authority.prepare_ordinary_owned_opening_v1(rel,ep,book,gen,writer,lease_hash,checkpoint,payload);
   RETURN jsonb_build_object('preparation',reply);
 WHEN 'assertCurrent' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR account IS NOT NULL OR client_id_arg IS NULL
      OR client_id_arg !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
      OR oid IS NOT NULL OR version_arg IS NOT NULL OR payload IS NOT NULL THEN
     RAISE EXCEPTION 'invalid exact current scope' USING ERRCODE='P8703'; END IF;
   PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,client_id_arg);
   PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
   RETURN jsonb_build_object('current',jsonb_build_object('checkpointRef',client_id_arg,'releaseRef',rel,
      'releaseEpoch',ep,'writerGeneration',gen));
 WHEN 'readOwnedOrder','readPlacement' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR account IS NULL OR client_id_arg IS NULL OR oid IS NULL
      OR account !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$' OR client_id_arg !~ '^[A-Za-z0-9._:-]{1,64}$'
      OR version_arg IS NOT NULL OR payload IS NULL OR octet_length(payload)>120 THEN
     RAISE EXCEPTION 'invalid exact owned read scope' USING ERRCODE='P8703'; END IF;
   checkpoint_arg:=convert_from(payload,'UTF8');
   IF checkpoint_arg !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$' THEN
     RAISE EXCEPTION 'invalid scoped checkpoint' USING ERRCODE='P8703'; END IF;
   expected_id:='v2-'||encode(sha256(convert_to('['||to_json(book)::text||','||to_json(rel)::text||','||
     to_json(account)::text||','||to_json(client_id_arg)::text||']','UTF8')),'hex');
   IF oid<>expected_id THEN RAISE EXCEPTION 'order identity is not owned' USING ERRCODE='P8701'; END IF;
   PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,checkpoint_arg);
   PERFORM bitdx_v2_authority.assert_ordinary_v2_identity_v3(book,rel,ep,account,client_id_arg,oid);
   identity:=jsonb_build_object('checkpointRef',checkpoint_arg,'orderId',oid,'account',account,'clientId',client_id_arg,
      'writerGeneration',gen);
   SELECT h.order_qty,h.filled_qty,h.created_at,h.version,h.state,h.risk_raw,h.fee_raw,h.opening_raw,i.side,i.limit_raw,
     i.leverage,o.order_version AS sealed_version,o.filled_raw AS sealed_filled,o.outcome AS sealed_status,
     o.generation AS sealed_generation
   INTO row FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 a
   JOIN bitdx_v2_authority.ordinary_order_holds_v1 h ON h.order_id=a.order_id AND h.reserve_effect_id=a.reserve_effect_id
      AND h.user_id=a.account_id AND (h.release_ref,h.release_epoch,h.symbol)=(a.release_ref,a.release_epoch,a.symbol)
   JOIN bitdx_v2_authority.ordinary_hold_intents_v1 i ON i.effect_id=a.reserve_effect_id AND i.action='reserve'
      AND i.order_id=h.order_id AND i.user_id=h.user_id AND i.policy_id=h.policy_id AND i.side=h.side AND i.qty_raw=h.order_qty
      AND (i.release_ref,i.release_epoch,i.symbol)=(h.release_ref,h.release_epoch,h.symbol) AND i.command_digest=a.command_digest
   LEFT JOIN bitdx_v2_authority.ordinary_owned_place_outcomes_v1 o ON o.order_id=a.order_id
      AND (o.release_ref,o.release_epoch,o.symbol)=(a.release_ref,a.release_epoch,a.symbol)
   WHERE a.order_id=oid AND a.account_id=account AND a.client_order_id=client_id_arg
      AND (a.release_ref,a.release_epoch,a.symbol)=(rel,ep,book);
   IF NOT FOUND THEN
     IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 h WHERE h.order_id=oid)
       OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 a WHERE a.order_id=oid)
     THEN RAISE EXCEPTION 'owned order lineage is unavailable' USING ERRCODE='P8701'; END IF;
     PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
     IF action='readPlacement' THEN
       RETURN jsonb_build_object('placement',identity||jsonb_build_object('present',false,'tradeIds','[]'::jsonb));
     END IF;
     RETURN jsonb_build_object('ownedOrder',identity||jsonb_build_object('present',false));
   END IF;
   IF action='readOwnedOrder' THEN
     sealed:=CASE
        WHEN row.state='CANCELED' THEN 'CANCELLED'
        WHEN row.state='FILLED' THEN 'FILLED'
        WHEN row.state='OPEN' AND row.sealed_status IS NULL AND row.filled_qty=0 THEN 'PENDING'
        WHEN row.state='OPEN' AND row.sealed_status IS NULL AND row.filled_qty>0 THEN 'PARTIALLY_FILLED'
        WHEN row.state='OPEN' AND row.sealed_status='RESTING' AND row.filled_qty=0 THEN 'OPEN'
        WHEN row.state='OPEN' AND row.sealed_status='RESTING' AND row.filled_qty>0 THEN 'PARTIALLY_FILLED'
     END;
     IF sealed IS NULL THEN RAISE EXCEPTION 'unverified owned order state' USING ERRCODE='P8701'; END IF;
     PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
     RETURN jsonb_build_object('ownedOrder',identity||jsonb_build_object('present',true,'side',row.side,'status',sealed,
       'priceRaw',row.limit_raw,'qtyRaw',row.order_qty,'filledRaw',row.filled_qty,
       'heldRaw',(row.risk_raw::numeric+row.fee_raw+row.opening_raw)::bigint,
       'createdNS',(extract(epoch FROM row.created_at)*1000000000)::bigint,
       'leverage',row.leverage,'version',row.version));
   END IF;
   -- Existing unsealed orders are ambiguous, not fresh. Only original
   -- committed fill versions through the immutable seal contribute to replay.
   IF row.sealed_status IS NULL OR row.sealed_version>row.version OR row.sealed_version>257 OR row.sealed_generation>gen
      OR row.sealed_filled>row.filled_qty OR row.sealed_filled<0
      OR (row.sealed_status='FILLED') IS DISTINCT FROM (row.sealed_filled=row.order_qty)
   THEN RAISE EXCEPTION 'owned placement lacks exact terminal seal' USING ERRCODE='P8701'; END IF;
   SELECT count(*) AS total,count(DISTINCT f.v) AS versions,coalesce(sum(f.qty_raw),0) AS filled,
      coalesce(jsonb_agg(f.trade_id ORDER BY f.v),'[]'::jsonb) AS trades
   INTO settlement FROM (
     SELECT r.trade_id,q.qty_raw,CASE WHEN q.buyer_order_id=oid THEN r.buyer_version ELSE r.seller_version END AS v
     FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 q
     JOIN bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r USING(effect_id)
     JOIN bitdx_v2_authority.owned_opening_settlement_audit_v1 b USING(effect_id)
     WHERE ((q.buyer_order_id=oid AND q.buyer_user_id=account) OR (q.seller_order_id=oid AND q.seller_user_id=account))
       AND (q.release_ref,q.release_epoch,q.symbol)=(rel,ep,book) AND r.generation<=row.sealed_generation
       AND (q.release_ref,q.release_epoch,q.symbol,q.trade_id,q.evidence_id,q.candidate_digest,q.command_digest,q.writer_id,q.writer_generation)
          =(r.release_ref,r.release_epoch,r.symbol,r.trade_id,r.evidence_id,r.candidate_digest,r.command_digest,r.writer_id,r.generation)
       AND (b.release_ref,b.release_epoch,b.symbol,b.command_digest,b.writer_id,b.generation,b.token_digest)
          =(r.release_ref,r.release_epoch,r.symbol,r.command_digest,r.writer_id,r.generation,r.token_digest)
       AND (CASE WHEN q.buyer_order_id=oid THEN r.buyer_version ELSE r.seller_version END) BETWEEN 2 AND row.sealed_version
   ) f;
   IF settlement.total<>row.sealed_version-1 OR settlement.versions<>settlement.total OR settlement.filled<>row.sealed_filled THEN
     RAISE EXCEPTION 'sealed original executions do not reconcile' USING ERRCODE='P8701'; END IF;
   sealed:=CASE WHEN row.sealed_status='FILLED' THEN 'FILLED'
       WHEN row.sealed_filled=0 THEN 'OPEN' ELSE 'PARTIALLY_FILLED' END;
   PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
   RETURN jsonb_build_object('placement',identity||jsonb_build_object('present',true,'status',sealed,'qtyRaw',row.order_qty,
      'filledRaw',row.sealed_filled,'tradeIds',settlement.trades,'version',row.sealed_version));
 WHEN 'confirmOpening' THEN
   IF approval IS NOT NULL OR gate_hash IS NOT NULL OR account IS NOT NULL OR client_id_arg IS NULL
      OR client_id_arg !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
      OR oid IS NULL OR oid !~ '^book-[a-f0-9]{64}$' OR version_arg IS NOT NULL OR payload IS NOT NULL THEN
     RAISE EXCEPTION 'invalid exact opening confirmation scope' USING ERRCODE='P8703'; END IF;
   PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,client_id_arg);
   SELECT jsonb_build_object('checkpointRef',client_id_arg,'effectId',r.effect_id,'evidenceId',r.evidence_id,
       'candidateDigest',encode(r.candidate_digest,'hex'),'tradeId',r.trade_id,'writerGeneration',r.generation)
   INTO reply
   FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r
   JOIN bitdx_v2_authority.ordinary_owned_opening_preparations_v1 p USING(effect_id)
   JOIN bitdx_v2_authority.ordinary_opening_fill_proofs_v1 q USING(effect_id)
   JOIN bitdx_v2_authority.owned_opening_settlement_audit_v1 a USING(effect_id)
   JOIN bitdx_v2_authority.ordinary_opening_fill_outbox_v1 o USING(effect_id)
   WHERE r.effect_id=oid AND r.release_ref=rel AND r.release_epoch=ep AND r.symbol=book AND r.writer_id=writer
    AND r.generation=gen AND r.token_digest=lease_hash
    AND r.evidence_id='own-fill-'||encode(r.candidate_digest,'hex')
    AND r.receipt->>'effectId'=oid AND r.receipt->>'evidenceId'=r.evidence_id AND r.receipt->>'status'='applied'
    AND r.receipt->>'kind'='execute' AND r.receipt->>'symbol'=book
    AND (p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,p.token_digest)
      IS NOT DISTINCT FROM (rel,ep,book,writer,gen,lease_hash)
    AND (a.release_ref,a.release_epoch,a.symbol,a.writer_id,a.generation,a.token_digest,a.command_digest)
      IS NOT DISTINCT FROM (rel,ep,book,writer,gen,lease_hash,r.command_digest)
    AND (q.release_ref,q.release_epoch,q.symbol,q.writer_id,q.writer_generation,q.trade_id,q.evidence_id,q.candidate_digest,q.command_digest,q.executed_at_rfc3339)
      IS NOT DISTINCT FROM (rel,ep,book,writer,gen,r.trade_id,r.evidence_id,r.candidate_digest,r.command_digest,r.executed_at_rfc3339)
    AND (o.release_ref,o.release_epoch,o.symbol,o.writer_id,o.generation,o.trade_id,o.evidence_id,o.candidate_digest,o.command_digest,o.executed_at_rfc3339,o.receipt)
      IS NOT DISTINCT FROM (rel,ep,book,writer,gen,r.trade_id,r.evidence_id,r.candidate_digest,r.command_digest,r.executed_at_rfc3339,r.receipt);
   IF NOT FOUND THEN RAISE EXCEPTION 'opening effect has no exact canonical receipt and durable outbox' USING ERRCODE='P8701'; END IF;
   PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
   RETURN jsonb_build_object('openingConfirmation',reply);
 ELSE
   RAISE EXCEPTION 'unsupported private owned operation' USING ERRCODE='P8703';
 END CASE;
END $dispatch$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_mode_plan_intake_v3,bitdx_v2_authority.ordinary_mode_identity_fence_v3 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.ordinary_mode_order_identity_v3(text,text,text,text),
 bitdx_v2_authority.check_mode_plan_intake_v3(),bitdx_v2_authority.check_mode_identity_lineage_v3(),
 bitdx_v2_authority.claim_ordinary_v2_identity_v3(text,text,bigint,text,text,text,bytea,text,bigint,bytea),
 bitdx_v2_authority.assert_ordinary_v2_identity_v3(text,text,bigint,text,text,text) FROM PUBLIC;
COMMIT;
