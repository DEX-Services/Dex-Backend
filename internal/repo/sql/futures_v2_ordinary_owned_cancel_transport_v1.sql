-- Optional explicit owned cancel approval + read-only proof + wallet execute.
-- Wallet-owner install only. No login/grant, producer, approval, market or
-- fund is created. An independently approved consent ingest must separately
-- provision the durable approval AND exact ordinary hold intent.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_owned_cancel_approvals_v1(
 intent_id text PRIMARY KEY CHECK(intent_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 consent_digest bytea NOT NULL UNIQUE CHECK(octet_length(consent_digest)=32),
 effect_id text UNIQUE NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_intents_v1(effect_id),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 order_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_owned_place_admissions_v1(order_id),
 account_id text NOT NULL,expected_version bigint NOT NULL CHECK(expected_version BETWEEN 1 AND 9223372036854775806),
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 consent_authority_ref text NOT NULL CHECK(consent_authority_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 consent_evidence_ref text NOT NULL CHECK(consent_evidence_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 approved_at timestamptz NOT NULL,expires_at timestamptz NOT NULL CHECK(expires_at>approved_at AND expires_at<=approved_at+interval '2 minutes'),
 revoked_at timestamptz,
 UNIQUE(release_ref,release_epoch,symbol,order_id,expected_version),
 FOREIGN KEY(release_ref,release_epoch,symbol)
   REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_owned_cancel_audit_v1(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_hold_receipts_v1(effect_id),
 intent_id text UNIQUE NOT NULL REFERENCES bitdx_v2_authority.ordinary_owned_cancel_approvals_v1,
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL,token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 qty_raw bigint NOT NULL,filled_raw bigint NOT NULL,
 open_hold_raw bigint NOT NULL CHECK(open_hold_raw>0),position_hold_raw bigint NOT NULL CHECK(position_hold_raw>=0),
 wallet_total_raw bigint NOT NULL CHECK(wallet_total_raw>=open_hold_raw AND wallet_total_raw-open_hold_raw>=position_hold_raw),
 CHECK(qty_raw>0 AND filled_raw>=0 AND filled_raw<qty_raw)
);
CREATE FUNCTION bitdx_v2_authority.guard_ordinary_owned_cancel_approval_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL OR NEW.revoked_at>clock_timestamp()
 OR NEW.revoked_at<OLD.approved_at OR (to_jsonb(OLD)-'revoked_at') IS DISTINCT FROM (to_jsonb(NEW)-'revoked_at')
 THEN RAISE EXCEPTION 'immutable owned cancel approval except terminal revocation' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER ordinary_owned_cancel_approval_guard_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_owned_cancel_approvals_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_owned_cancel_approval_v1();
CREATE TRIGGER ordinary_owned_cancel_audit_guard_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_owned_cancel_audit_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.check_ordinary_owned_cancel_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $check$
BEGIN
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(NEW.release_ref,NEW.release_epoch,NEW.symbol,
   NEW.generation,NEW.writer_id,NEW.token_digest);
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_cancel_approvals_v1 a
   JOIN bitdx_v2_authority.ordinary_hold_intents_v1 h ON h.effect_id=a.effect_id
   JOIN bitdx_v2_authority.ordinary_hold_receipts_v1 r ON r.effect_id=a.effect_id
   WHERE a.intent_id=NEW.intent_id AND a.effect_id=NEW.effect_id AND a.release_ref=NEW.release_ref
   AND a.release_epoch=NEW.release_epoch AND a.symbol=NEW.symbol AND a.revoked_at IS NULL
   AND a.approved_at<=clock_timestamp() AND least(a.expires_at,h.expires_at)>clock_timestamp()
   AND r.writer_id=NEW.writer_id AND r.generation=NEW.generation AND r.token_digest=NEW.token_digest
   AND r.order_id=a.order_id AND r.user_id=a.account_id AND r.command_digest=a.command_digest
   AND r.wallet_total=NEW.wallet_total_raw AND r.locked_before-r.locked_after=NEW.open_hold_raw)
 THEN RAISE EXCEPTION 'owned cancel authority expired or custody proof inconsistent at commit' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $check$;
CREATE CONSTRAINT TRIGGER ordinary_owned_cancel_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_owned_cancel_audit_v1
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_owned_cancel_commit_v1();

CREATE FUNCTION bitdx_v2_authority.ordinary_owned_cancel_v1(
 rel text,ep bigint,book text,gen bigint,writer text,lease_hash bytea,intent text,consent_hash bytea,payload bytea,apply boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $cancel$
DECLARE
 a bitdx_v2_authority.ordinary_owned_cancel_approvals_v1%ROWTYPE;
 d bitdx_v2_authority.ordinary_owned_cancel_audit_v1%ROWTYPE;
 h bitdx_v2_authority.ordinary_hold_intents_v1%ROWTYPE;
 r bitdx_v2_authority.ordinary_hold_receipts_v1%ROWTYPE;
 o bitdx_v2_authority.ordinary_order_holds_v1%ROWTYPE;
 canonical jsonb; digest bytea; note jsonb;
 room bigint; pos bigint; total bigint; new_pos bigint; new_total bigint; opened_after bigint;
 effect text; order_version bigint; owned_qty bigint; done_qty bigint;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR apply IS NULL
 OR (apply AND current_setting('transaction_read_only')<>'off') OR (NOT apply AND current_setting('transaction_read_only')<>'on')
 OR lease_hash IS NULL OR octet_length(lease_hash)<>32 OR consent_hash IS NULL OR octet_length(consent_hash)<>32
 OR payload IS NULL OR octet_length(payload) NOT BETWEEN 1 AND 4096 THEN
  RAISE EXCEPTION 'invalid exact owned cancel request' USING ERRCODE='P8703';
 END IF;
 IF apply THEN
   PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
 ELSIF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 l
                WHERE l.release_ref=rel AND l.release_epoch=ep AND l.symbol=book AND l.active AND l.generation=gen
                  AND l.writer_id=writer AND l.token_digest=lease_hash AND least(l.lease_expires_at,l.approved_until)>clock_timestamp())
 THEN RAISE EXCEPTION 'exact active owned cancel writer required' USING ERRCODE='P8701';
 END IF;
 digest:=sha256(payload);
 IF apply THEN
  SELECT * INTO a FROM bitdx_v2_authority.ordinary_owned_cancel_approvals_v1 p
  WHERE p.intent_id=intent AND p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book
   AND p.consent_digest=consent_hash AND p.command_digest=digest FOR SHARE;
 ELSE
  SELECT * INTO a FROM bitdx_v2_authority.ordinary_owned_cancel_approvals_v1 p
  WHERE p.intent_id=intent AND p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book
   AND p.consent_digest=consent_hash AND p.command_digest=digest;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'no independently staged exact owned cancel authorization' USING ERRCODE='P8701'; END IF;
 effect:='cancel-v2-'||encode(sha256(convert_to('["futures-v2-cancel-v1",'||to_json(rel)::text||','||ep::text||','||
   to_json(book)::text||','||to_json(a.account_id)::text||','||to_json(a.order_id)::text||','||a.expected_version::text||','||
   to_json(intent)::text||','||to_json(encode(consent_hash,'hex'))::text||']','UTF8')),'hex');
 canonical:=convert_from(payload,'UTF8')::jsonb;
 IF a.effect_id<>effect OR canonical IS DISTINCT FROM jsonb_build_object('version',2,'kind','cancel','effectId',effect,
    'symbol',book,'orderId',a.order_id,'userId',a.account_id,'expectedVersion',a.expected_version)
 THEN RAISE EXCEPTION 'owned cancel command differs from independent authority' USING ERRCODE='P8703'; END IF;
 SELECT * INTO h FROM bitdx_v2_authority.ordinary_hold_intents_v1 v
 WHERE v.effect_id=effect AND v.action='cancel' AND v.release_ref=rel AND v.release_epoch=ep AND v.symbol=book
    AND v.user_id=a.account_id AND v.order_id=a.order_id AND v.expected_version=a.expected_version AND v.command_digest=digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact independently approved wallet intent missing' USING ERRCODE='P8701'; END IF;
 SELECT * INTO o FROM bitdx_v2_authority.ordinary_order_holds_v1 q
 WHERE q.order_id=a.order_id AND q.user_id=a.account_id AND q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book
 AND EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p
    JOIN bitdx_v2_authority.ordinary_owned_place_outcomes_v1 s USING(order_id)
    WHERE p.order_id=q.order_id AND p.account_id=q.user_id AND p.reserve_effect_id=q.reserve_effect_id
      AND p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book AND s.outcome='RESTING'
      AND s.release_ref=rel AND s.release_epoch=ep AND s.symbol=book);
 IF NOT FOUND THEN RAISE EXCEPTION 'owned resting order lineage missing' USING ERRCODE='P8701'; END IF;
 SELECT * INTO r FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id=effect;
 IF FOUND THEN
   SELECT * INTO d FROM bitdx_v2_authority.ordinary_owned_cancel_audit_v1 WHERE effect_id=effect AND intent_id=intent;
   IF NOT FOUND OR d.release_ref<>rel OR d.release_epoch<>ep OR d.symbol<>book
     OR r.release_ref<>rel OR r.release_epoch<>ep OR r.symbol<>book OR r.order_id<>a.order_id OR r.user_id<>a.account_id
     OR r.command_digest<>digest OR r.generation>gen OR (r.generation=gen AND r.writer_id<>writer)
     OR d.generation<>r.generation OR d.writer_id<>r.writer_id OR d.token_digest<>r.token_digest
     OR r.wallet_total<>d.wallet_total_raw OR r.locked_before-r.locked_after<>d.open_hold_raw
     OR o.state<>'CANCELED' OR o.version<>a.expected_version+1 OR o.remaining_qty<>0 OR o.order_qty<>d.qty_raw OR o.filled_qty<>d.filled_raw
     OR r.receipt->>'kind' IS DISTINCT FROM 'cancel'
   THEN RAISE EXCEPTION 'terminal owned cancel evidence inconsistent' USING ERRCODE='P8701'; END IF;
   RETURN jsonb_build_object('releaseRef',rel,'releaseEpoch',ep,'account',a.account_id,'orderId',a.order_id,
    'intentId',intent,'consentDigest',encode(consent_hash,'hex'),'commandDigest',encode(digest,'hex'),'writerGeneration',r.generation,
    'receipt',jsonb_set(r.receipt,'{replayed}','true'::jsonb),'qtyRaw',d.qty_raw,'filledBeforeRaw',d.filled_raw,'filledAfterRaw',d.filled_raw,
    'openHoldBeforeRaw',d.open_hold_raw,'openHoldAfterRaw',0,'releasedRaw',d.open_hold_raw,
    'positionHoldBeforeRaw',d.position_hold_raw,'positionHoldAfterRaw',d.position_hold_raw,
    'walletTotalBeforeRaw',d.wallet_total_raw,'walletTotalAfterRaw',d.wallet_total_raw);
 END IF;
 IF a.revoked_at IS NOT NULL OR a.approved_at>clock_timestamp() OR least(a.expires_at,h.expires_at)<=clock_timestamp()
   OR o.state<>'OPEN' OR o.version<>a.expected_version
 THEN RAISE EXCEPTION 'owned cancel approval expired, revoked or stale version' USING ERRCODE='P8701'; END IF;
 room:=o.risk_raw+o.fee_raw+o.opening_raw;
 IF room<=0 THEN RAISE EXCEPTION 'open remainder has no attributable hold' USING ERRCODE='P8701'; END IF;
 SELECT coalesce(sum(p.position_locked_raw),0)::bigint INTO pos FROM bitdx_v2_authority.ordinary_position_holds_v1 p WHERE p.user_id=a.account_id;
 SELECT "BI2XUSD"::bigint INTO STRICT total FROM public.user_balances WHERE user_id=a.account_id AND market_type='FUTURES';
 IF total<room OR total-room<pos THEN RAISE EXCEPTION 'unreconciled owned cancellation amount' USING ERRCODE='P8701'; END IF;
 IF apply THEN
  note:=bitdx_v2_authority.apply_ordinary_order_hold_v1(rel,ep,book,gen,writer,effect,payload,lease_hash);
  SELECT * INTO STRICT r FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id=effect;
  SELECT version,order_qty,filled_qty,risk_raw+fee_raw+opening_raw INTO STRICT order_version,owned_qty,done_qty,opened_after
   FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id=a.order_id AND user_id=a.account_id AND state='CANCELED' AND remaining_qty=0;
  SELECT coalesce(sum(position_locked_raw),0)::bigint INTO new_pos FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id=a.account_id;
  SELECT "BI2XUSD"::bigint INTO STRICT new_total FROM public.user_balances WHERE user_id=a.account_id AND market_type='FUTURES';
  IF r.release_ref<>rel OR r.release_epoch<>ep OR r.symbol<>book OR r.order_id<>a.order_id OR r.user_id<>a.account_id OR r.command_digest<>digest
    OR r.generation<>gen OR r.writer_id<>writer OR r.token_digest<>lease_hash OR r.receipt IS DISTINCT FROM note
    OR r.wallet_total<>total OR r.locked_before-r.locked_after<>room OR order_version<>a.expected_version+1 OR owned_qty<>o.order_qty
    OR done_qty<>o.filled_qty OR opened_after<>0 OR pos<>new_pos OR total<>new_total
    OR (note->>'replayed')::boolean IS DISTINCT FROM false OR note->>'kind' IS DISTINCT FROM 'cancel'
  THEN RAISE EXCEPTION 'owned cancel did not reconcile the exact isolated refund' USING ERRCODE='P8701'; END IF;
  INSERT INTO bitdx_v2_authority.ordinary_owned_cancel_audit_v1 VALUES(effect,intent,rel,ep,book,writer,gen,lease_hash,o.order_qty,o.filled_qty,room,pos,total);
 ELSE
  note:='{"effectId":"","kind":"","symbol":"","version":0,"replayed":false,"status":"","revenueRaw":0,"recoveredProfitRaw":0,"treasuryRaw":0,"unfundedRaw":0}'::jsonb;
 END IF;
 RETURN jsonb_build_object('releaseRef',rel,'releaseEpoch',ep,'account',a.account_id,'orderId',a.order_id,
  'intentId',intent,'consentDigest',encode(consent_hash,'hex'),'commandDigest',encode(digest,'hex'),'writerGeneration',gen,
  'receipt',note,'qtyRaw',o.order_qty,'filledBeforeRaw',o.filled_qty,'filledAfterRaw',o.filled_qty,
  'openHoldBeforeRaw',room,'openHoldAfterRaw',CASE WHEN apply THEN 0 ELSE room END,'releasedRaw',CASE WHEN apply THEN room ELSE 0 END,
  'positionHoldBeforeRaw',pos,'positionHoldAfterRaw',pos,'walletTotalBeforeRaw',total,'walletTotalAfterRaw',total);
END $cancel$;

CREATE FUNCTION bitdx_v2_authority.resolve_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp
 AS 'SELECT bitdx_v2_authority.ordinary_owned_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,false)';
CREATE FUNCTION bitdx_v2_authority.execute_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp
 AS 'SELECT bitdx_v2_authority.ordinary_owned_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,true)';

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_owned_cancel_approvals_v1,bitdx_v2_authority.ordinary_owned_cancel_audit_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_owned_cancel_approval_v1(),bitdx_v2_authority.check_ordinary_owned_cancel_commit_v1(),
 bitdx_v2_authority.ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,boolean),
 bitdx_v2_authority.resolve_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea),
 bitdx_v2_authority.execute_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea) FROM PUBLIC;
COMMIT;
