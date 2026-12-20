-- Optional canonical issuance from separately verified account/custody policy.
-- This installs no role, grant, login path, automatic approval, or funding.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_gateway_issuer_grants_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 issuer_role name NOT NULL,
 issuer_ref text NOT NULL CHECK(issuer_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 key_ref text NOT NULL CHECK(key_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 consent_verifier_ref text NOT NULL CHECK(consent_verifier_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 approval_ref text NOT NULL CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 grant_epoch bigint NOT NULL CHECK(grant_epoch>0),
 maximum_notional_raw bigint NOT NULL CHECK(maximum_notional_raw>0),
 active boolean NOT NULL, expires_at timestamptz NOT NULL,
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
-- Only the independent consent ingestion owner may stage one of these. The
-- issuer caller cannot stage/modify it, supply P&L/fees, or trust a login token.
CREATE TABLE bitdx_v2_authority.ordinary_gateway_verified_intents_v1(
 intent_id text PRIMARY KEY CHECK(intent_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 checkpoint_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_recovery_checkpoints_v1(checkpoint_ref),
 account_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1 CHECK(account_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 client_order_id text NOT NULL CHECK(client_order_id ~ '^[A-Za-z0-9._:-]{1,64}$'),
 consent_digest bytea NOT NULL UNIQUE CHECK(octet_length(consent_digest)=32),
 consent_verifier_ref text NOT NULL CHECK(consent_verifier_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 account_auth_evidence text NOT NULL CHECK(account_auth_evidence ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 policy_evidence text NOT NULL CHECK(policy_evidence ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 policy_id text NOT NULL CHECK(policy_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 order_mode text NOT NULL CHECK(order_mode='LIMIT_GTC'),
 margin_mode text NOT NULL CHECK(margin_mode='ISOLATED'),
 side text NOT NULL CHECK(side IN('LONG','SHORT')),
 qty_raw bigint NOT NULL CHECK(qty_raw>0),limit_raw bigint NOT NULL CHECK(limit_raw>0),
 ceiling_raw bigint NOT NULL CHECK(ceiling_raw>=limit_raw AND (side='SHORT' OR ceiling_raw=limit_raw)),
 leverage bigint NOT NULL CHECK(leverage BETWEEN 1 AND 100),
 max_leverage bigint NOT NULL CHECK(max_leverage BETWEEN leverage AND 100),
 maker_rate bigint NOT NULL CHECK(maker_rate BETWEEN 0 AND 100000000),
 taker_rate bigint NOT NULL CHECK(taker_rate BETWEEN 0 AND 100000000),
 reserve_rate bigint NOT NULL CHECK(reserve_rate BETWEEN 0 AND 100000000),
 maintenance_rate bigint NOT NULL CHECK(maintenance_rate BETWEEN 1 AND (99999999/leverage)),
 verified_at timestamptz NOT NULL, consent_expires_at timestamptz NOT NULL
   CHECK(consent_expires_at>verified_at AND consent_expires_at<=verified_at+interval '2 minutes'),
 revoked_at timestamptz, revoke_ref text CHECK(revoke_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 CHECK((revoked_at IS NULL)=(revoke_ref IS NULL)),
 UNIQUE(release_ref,release_epoch,symbol,account_id,client_order_id),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_gateway_issuer_grants_v1
);
CREATE TABLE bitdx_v2_authority.ordinary_gateway_issues_v1(
 intent_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_gateway_verified_intents_v1,
 approval_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_owned_place_approvals_v1,
 issuer_role name NOT NULL, issuer_generation bigint NOT NULL, issuer_ref text NOT NULL, key_ref text NOT NULL,
 order_id text NOT NULL, ticket_digest bytea NOT NULL UNIQUE CHECK(octet_length(ticket_digest)=32),
 command bytea NOT NULL CHECK(octet_length(command) BETWEEN 1 AND 4096),
 command_digest bytea NOT NULL CHECK(command_digest=sha256(command)),
 issued_at timestamptz NOT NULL, expires_at timestamptz NOT NULL
 CHECK(expires_at>issued_at AND expires_at<=issued_at+interval '45 seconds')
);
-- The approval itself is immutable; one terminal revocation changes the very
-- row issuance/admission locks, so an older serializable snapshot cannot use it.
CREATE FUNCTION bitdx_v2_authority.fence_ordinary_gateway_consent_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $consent$
BEGIN
 IF TG_OP='DELETE' OR OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL OR NEW.revoke_ref IS NULL
 OR NEW.revoked_at>clock_timestamp() OR NEW.revoked_at<OLD.verified_at
 OR (to_jsonb(OLD)-ARRAY['revoked_at','revoke_ref']) IS DISTINCT FROM (to_jsonb(NEW)-ARRAY['revoked_at','revoke_ref']) THEN
  RAISE EXCEPTION 'gateway account consent is immutable except terminal revocation' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $consent$;
CREATE TRIGGER ordinary_gateway_consent_fence_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_gateway_verified_intents_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fence_ordinary_gateway_consent_v1();
CREATE TRIGGER ordinary_gateway_issue_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_gateway_issues_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_gateway_issuer_grant_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR (NEW.release_ref,NEW.release_epoch,NEW.symbol) IS DISTINCT FROM (OLD.release_ref,OLD.release_epoch,OLD.symbol)
 OR NEW.grant_epoch<OLD.grant_epoch
 OR (NEW.grant_epoch=OLD.grant_epoch AND
  ((NEW.issuer_role,NEW.issuer_ref,NEW.key_ref,NEW.consent_verifier_ref,NEW.approval_ref,NEW.maximum_notional_raw,NEW.expires_at)
   IS DISTINCT FROM (OLD.issuer_role,OLD.issuer_ref,OLD.key_ref,OLD.consent_verifier_ref,OLD.approval_ref,OLD.maximum_notional_raw,OLD.expires_at)
   OR (NEW.active AND NOT OLD.active))) THEN
  RAISE EXCEPTION 'nonmonotonic gateway issuer grant' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER ordinary_gateway_issuer_grant_transition_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_gateway_issuer_grants_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_gateway_issuer_grant_v1();

CREATE FUNCTION bitdx_v2_authority.require_ordinary_gateway_issue_grant_v1(
 rel text,ep bigint,book text,issuer text,key_id text,gen bigint,actor name)
RETURNS bitdx_v2_authority.ordinary_gateway_issuer_grants_v1
LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $grant$
DECLARE g bitdx_v2_authority.ordinary_gateway_issuer_grants_v1%ROWTYPE;
BEGIN
 SELECT a.* INTO g FROM bitdx_v2_authority.ordinary_gateway_issuer_grants_v1 a
 JOIN bitdx_v2_authority.ordinary_hold_leases_v1 w USING(release_ref,release_epoch,symbol)
 WHERE a.release_ref=rel AND a.release_epoch=ep AND a.symbol=book AND a.issuer_role=actor
   AND a.issuer_ref=issuer AND a.key_ref=key_id AND a.grant_epoch=gen AND a.active AND a.expires_at>clock_timestamp()
   AND w.active AND w.approved_until>clock_timestamp() AND w.lease_expires_at>clock_timestamp()
 FOR SHARE OF a,w;
 IF NOT FOUND THEN RAISE EXCEPTION 'no active independently approved gateway issuer' USING ERRCODE='P8701'; END IF;
 RETURN g;
END $grant$;

CREATE FUNCTION bitdx_v2_authority.verify_ordinary_gateway_issue_v1(issue bitdx_v2_authority.ordinary_gateway_issues_v1)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $verify$
DECLARE i bitdx_v2_authority.ordinary_gateway_verified_intents_v1%ROWTYPE;
 g bitdx_v2_authority.ordinary_gateway_issuer_grants_v1%ROWTYPE;
BEGIN
 SELECT * INTO STRICT i FROM bitdx_v2_authority.ordinary_gateway_verified_intents_v1 v WHERE v.intent_id=issue.intent_id FOR UPDATE;
 g:=bitdx_v2_authority.require_ordinary_gateway_issue_grant_v1(i.release_ref,i.release_epoch,i.symbol,
  issue.issuer_ref,issue.key_ref,issue.issuer_generation,issue.issuer_role);
 PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(i.release_ref,i.release_epoch,i.symbol,i.checkpoint_ref);
 IF issue.expires_at<=clock_timestamp() OR i.consent_expires_at<=clock_timestamp()
 OR i.revoked_at IS NOT NULL OR i.consent_verifier_ref<>g.consent_verifier_ref THEN
  RAISE EXCEPTION 'issued gateway approval expired or revoked' USING ERRCODE='P8701'; END IF;
END $verify$;
CREATE FUNCTION bitdx_v2_authority.check_ordinary_gateway_issued_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 PERFORM bitdx_v2_authority.verify_ordinary_gateway_issue_v1(NEW);
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_gateway_issue_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_gateway_issues_v1
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_gateway_issued_commit_v1();

CREATE FUNCTION bitdx_v2_authority.check_ordinary_gateway_admit_issue_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $admit$
DECLARE a bitdx_v2_authority.ordinary_gateway_issues_v1%ROWTYPE;
BEGIN
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_gateway_issues_v1 r WHERE r.approval_id=NEW.approval_id;
 IF FOUND THEN
  IF (a.order_id,a.command_digest) IS DISTINCT FROM (NEW.order_id,NEW.command_digest) THEN
   RAISE EXCEPTION 'gateway issuance mismatch' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.verify_ordinary_gateway_issue_v1(a);
 END IF;
 RETURN NULL;
END $admit$;
CREATE CONSTRAINT TRIGGER ordinary_gateway_issued_admission_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_owned_place_admissions_v1
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_gateway_admit_issue_v1();

CREATE FUNCTION bitdx_v2_authority.issue_ordinary_gateway_ticket_v1(rel text,ep bigint,book text,issuer text,key_id text,gen bigint,
 intent text,account text,client text,consent_hash bytea,ticket_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $issue$
DECLARE i bitdx_v2_authority.ordinary_gateway_verified_intents_v1%ROWTYPE;
 g bitdx_v2_authority.ordinary_gateway_issuer_grants_v1%ROWTYPE;
 r bitdx_v2_authority.ordinary_gateway_issues_v1%ROWTYPE;
 n numeric; risk numeric; reserve numeric; opening numeric; at_issue timestamptz; until_issue timestamptz;
 oid text; approval text; wire bytea; digest bytea; replayed boolean:=false;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR intent IS NULL OR account IS NULL OR client IS NULL OR consent_hash IS NULL OR ticket_hash IS NULL
 OR octet_length(consent_hash)<>32 OR octet_length(ticket_hash)<>32 THEN
  RAISE EXCEPTION 'invalid exact consent or issuer request' USING ERRCODE='P8703'; END IF;
 g:=bitdx_v2_authority.require_ordinary_gateway_issue_grant_v1(rel,ep,book,issuer,key_id,gen,session_user);
 SELECT * INTO i FROM bitdx_v2_authority.ordinary_gateway_verified_intents_v1 v
 WHERE v.intent_id=intent AND v.release_ref=rel AND v.release_epoch=ep AND v.symbol=book
  AND v.account_id=account AND v.client_order_id=client AND v.consent_digest=consent_hash
  AND v.verified_at<=clock_timestamp() AND v.consent_expires_at>clock_timestamp() FOR UPDATE;
 IF NOT FOUND OR i.revoked_at IS NOT NULL OR i.consent_verifier_ref<>g.consent_verifier_ref THEN
  RAISE EXCEPTION 'independent exact account consent not current' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,i.checkpoint_ref);
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1 h WHERE h.user_id=account AND h.release_ref=rel AND h.release_epoch=ep
  AND h.custody_kind='TRADER' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact account not enrolled in this release' USING ERRCODE='P8701'; END IF;
 SELECT * INTO r FROM bitdx_v2_authority.ordinary_gateway_issues_v1 a WHERE a.intent_id=intent;
 IF FOUND THEN
  IF (r.ticket_digest,r.issuer_role,r.issuer_generation,r.issuer_ref,r.key_ref)
   IS DISTINCT FROM (ticket_hash,session_user,gen,issuer,key_id) THEN
   RAISE EXCEPTION 'changed or superseded gateway issuance replay' USING ERRCODE='P8701'; END IF;
  PERFORM bitdx_v2_authority.verify_ordinary_gateway_issue_v1(r);
  replayed:=true;
 ELSE
  n:=div(i.qty_raw::numeric*i.ceiling_raw+9999999999,10000000000);
  risk:=div(n+i.leverage-1,i.leverage);
  reserve:=div(n*i.reserve_rate+99999999,100000000);
  opening:=div(n*greatest(i.maker_rate,i.taker_rate)+99999999,100000000);
  IF n<=0 OR n>g.maximum_notional_raw OR risk+reserve+opening>9223372036854775807 THEN
   RAISE EXCEPTION 'canonical order outside approved issuer limit' USING ERRCODE='P8701'; END IF;
  oid:='v2-'||encode(sha256(convert_to('['||to_json(book)::text||','||to_json(rel)::text||','||
       to_json(account)::text||','||to_json(client)::text||']','UTF8')),'hex');
  approval:='gwi-'||encode(sha256(convert_to('['||to_json(rel)::text||','||ep::text||','||to_json(book)::text||','||
       to_json(intent)::text||','||to_json(account)::text||','||to_json(client)::text||']','UTF8')),'hex');
  -- Exact futuresv2wire.Command JSON field order and omitted zero atoms.
  wire:=convert_to('{"version":2,"kind":"reserve","effectId":'||to_json('reserve-'||oid)::text||
   ',"symbol":'||to_json(book)::text||',"policyId":'||to_json(i.policy_id)::text||',"orderId":'||to_json(oid)::text||
   ',"userId":'||to_json(account)::text||',"riskRaw":'||risk::text||
   CASE WHEN reserve>0 THEN ',"feeRaw":'||reserve::text ELSE '' END||
   CASE WHEN opening>0 THEN ',"openingRaw":'||opening::text ELSE '' END||
   ',"qtyRaw":'||i.qty_raw::text||',"limitPriceRaw":'||i.limit_raw::text||',"maxPriceRaw":'||i.ceiling_raw::text||
   ',"leverage":'||i.leverage::text||',"side":'||to_json(i.side)::text||',"timeInForce":"GTC"}','UTF8');
  digest:=sha256(wire);
  at_issue:=clock_timestamp();
  until_issue:=least(at_issue+interval '45 seconds',g.expires_at,i.consent_expires_at);
  IF until_issue<=at_issue THEN RAISE EXCEPTION 'gateway proof expired during issuance' USING ERRCODE='P8701'; END IF;
  INSERT INTO bitdx_v2_authority.ordinary_owned_place_approvals_v1
   (approval_id,release_ref,release_epoch,symbol,checkpoint_ref,account_id,client_order_id,gateway_ticket_digest,
    gateway_actor_ref,account_auth_evidence,policy_evidence,expected_command_digest,policy_id,side,qty_raw,limit_raw,ceiling_raw,
    leverage,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate,issued_at,expires_at)
  VALUES(approval,rel,ep,book,i.checkpoint_ref,account,client,ticket_hash,issuer,i.account_auth_evidence,i.policy_evidence,digest,
   i.policy_id,i.side,i.qty_raw,i.limit_raw,i.ceiling_raw,i.leverage,i.max_leverage,i.maker_rate,i.taker_rate,i.reserve_rate,
   i.maintenance_rate,at_issue,until_issue);
  INSERT INTO bitdx_v2_authority.ordinary_gateway_issues_v1 VALUES(intent,approval,session_user,gen,issuer,key_id,oid,ticket_hash,wire,digest,
   at_issue,until_issue) RETURNING * INTO r;
 END IF;
 RETURN jsonb_build_object('approvalId',r.approval_id,'orderId',r.order_id,'commandHex',encode(r.command,'hex'),
  'commandDigest',encode(r.command_digest,'hex'),'expiresAt',r.expires_at,'issuerEpoch',r.issuer_generation,'replayed',replayed);
END $issue$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_gateway_issuer_grants_v1,bitdx_v2_authority.ordinary_gateway_verified_intents_v1,
 bitdx_v2_authority.ordinary_gateway_issues_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_gateway_issuer_grant_v1(),
 bitdx_v2_authority.fence_ordinary_gateway_consent_v1(),
 bitdx_v2_authority.require_ordinary_gateway_issue_grant_v1(text,bigint,text,text,text,bigint,name),
 bitdx_v2_authority.verify_ordinary_gateway_issue_v1(bitdx_v2_authority.ordinary_gateway_issues_v1),
 bitdx_v2_authority.check_ordinary_gateway_issued_commit_v1(),bitdx_v2_authority.check_ordinary_gateway_admit_issue_v1(),
 bitdx_v2_authority.issue_ordinary_gateway_ticket_v1(text,bigint,text,text,text,bigint,text,text,text,bytea,bytea) FROM PUBLIC;
COMMIT;
