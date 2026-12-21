-- Exact full-lot voluntary zero-fee paired-close scope, after canonical
-- paired close and recovery. Only separately trusted approval ingest may
-- stage the two consents and exact signed-pair digests. This migration creates
-- no actor/account/permission/approval/funds. No public order or partial close.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
CREATE TABLE bitdx_v2_authority.ordinary_voluntary_close_consents_v1(
 consent_ref text PRIMARY KEY, pair_approval_ref text NOT NULL, peer_consent_ref text NOT NULL,
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 account_id text NOT NULL, lot_id text NOT NULL, lot_version bigint NOT NULL CHECK(lot_version=1),
 close_order_id text UNIQUE NOT NULL, position_side text NOT NULL CHECK(position_side IN('LONG','SHORT')),
 qty_raw bigint NOT NULL CHECK(qty_raw>0), limit_raw bigint NOT NULL CHECK(limit_raw>0), fee_policy_ref text NOT NULL,
 independently_verified_ref text UNIQUE NOT NULL CHECK(independently_verified_ref<>''),
 approved_at timestamptz NOT NULL, expires_at timestamptz NOT NULL CHECK(expires_at>approved_at), revoked_at timestamptz,
 CHECK(consent_ref<>'' AND pair_approval_ref<>'' AND peer_consent_ref<>consent_ref),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_approved_close_pairs_v1(
 approval_ref text NOT NULL, release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 checkpoint_ref text NOT NULL, fee_policy_ref text NOT NULL,
 long_consent_ref text UNIQUE NOT NULL REFERENCES bitdx_v2_authority.ordinary_voluntary_close_consents_v1,
 short_consent_ref text UNIQUE NOT NULL REFERENCES bitdx_v2_authority.ordinary_voluntary_close_consents_v1,
 approval_digest bytea UNIQUE NOT NULL CHECK(octet_length(approval_digest)=32),
 signature_digest bytea UNIQUE NOT NULL CHECK(octet_length(signature_digest)=32),
 approved_until timestamptz NOT NULL, active boolean NOT NULL DEFAULT false,
 PRIMARY KEY(approval_ref,release_ref,release_epoch,symbol,approval_digest),
 CHECK(long_consent_ref<>short_consent_ref),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_approved_close_preparations_v1(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_paired_close_proofs_v1(effect_id),
 approval_ref text NOT NULL, release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 approval_digest bytea NOT NULL, signature_digest bytea NOT NULL,
 writer_id text NOT NULL, generation bigint NOT NULL, token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 executed_at_canonical text NOT NULL,
 FOREIGN KEY(approval_ref,release_ref,release_epoch,symbol,approval_digest)
 REFERENCES bitdx_v2_authority.ordinary_approved_close_pairs_v1(approval_ref,release_ref,release_epoch,symbol,approval_digest)
);
CREATE TABLE bitdx_v2_authority.ordinary_approved_close_audit_v1(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_paired_close_receipts_v1(effect_id),
 preparation_id text UNIQUE NOT NULL REFERENCES bitdx_v2_authority.ordinary_approved_close_preparations_v1(effect_id),
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL, writer_id text NOT NULL,
 generation bigint NOT NULL, token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 CHECK(effect_id=preparation_id)
);
CREATE FUNCTION bitdx_v2_authority.guard_voluntary_close_consent_v1() RETURNS trigger LANGUAGE plpgsql
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL OR NEW.revoked_at<OLD.approved_at
 OR NEW.revoked_at>clock_timestamp() OR (to_jsonb(OLD)-'revoked_at') IS DISTINCT FROM (to_jsonb(NEW)-'revoked_at')
 THEN RAISE EXCEPTION 'paired-close consents allow only terminal revocation' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER ordinary_voluntary_close_consent_guard_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_voluntary_close_consents_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_voluntary_close_consent_v1();
CREATE FUNCTION bitdx_v2_authority.guard_approved_close_pair_v1() RETURNS trigger LANGUAGE plpgsql
 SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR (to_jsonb(OLD)-'active') IS DISTINCT FROM (to_jsonb(NEW)-'active') OR (NEW.active AND NOT OLD.active)
 THEN RAISE EXCEPTION 'immutable paired-close evidence, only active approval may be revoked' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER ordinary_approved_close_pair_guard_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_approved_close_pairs_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_approved_close_pair_v1();
CREATE TRIGGER ordinary_approved_close_preparation_guard_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_approved_close_preparations_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_approved_close_audit_guard_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_approved_close_audit_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.check_approved_close_pair_now_v1(
 a bitdx_v2_authority.ordinary_approved_close_pairs_v1, lock_scope boolean)
RETURNS timestamptz LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pair$
DECLARE l bitdx_v2_authority.ordinary_voluntary_close_consents_v1%ROWTYPE; s bitdx_v2_authority.ordinary_voluntary_close_consents_v1%ROWTYPE;
BEGIN
 IF lock_scope THEN
  PERFORM 1 FROM bitdx_v2_authority.ordinary_approved_close_pairs_v1 p WHERE p.approval_ref=a.approval_ref AND p.release_ref=a.release_ref
   AND p.release_epoch=a.release_epoch AND p.symbol=a.symbol AND p.approval_digest=a.approval_digest FOR SHARE;
  PERFORM 1 FROM bitdx_v2_authority.ordinary_voluntary_close_consents_v1 c
   WHERE c.consent_ref IN(a.long_consent_ref,a.short_consent_ref) ORDER BY c.consent_ref FOR SHARE;
 END IF;
 SELECT * INTO STRICT l FROM bitdx_v2_authority.ordinary_voluntary_close_consents_v1 WHERE consent_ref=a.long_consent_ref;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.ordinary_voluntary_close_consents_v1 WHERE consent_ref=a.short_consent_ref;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_approved_close_pairs_v1 p WHERE p.approval_digest=a.approval_digest
      AND p.signature_digest=a.signature_digest AND p.active AND p.approved_until>clock_timestamp())
  OR l.revoked_at IS NOT NULL OR s.revoked_at IS NOT NULL OR greatest(l.approved_at,s.approved_at)>clock_timestamp()
  OR least(l.expires_at,s.expires_at)<=clock_timestamp() OR l.consent_ref<>s.peer_consent_ref OR s.consent_ref<>l.peer_consent_ref
  OR (l.release_ref,l.release_epoch,l.symbol,l.pair_approval_ref,l.fee_policy_ref,l.position_side) IS DISTINCT FROM
    (a.release_ref,a.release_epoch,a.symbol,a.approval_ref,a.fee_policy_ref,'LONG'::text)
  OR (s.release_ref,s.release_epoch,s.symbol,s.pair_approval_ref,s.fee_policy_ref,s.position_side) IS DISTINCT FROM
    (a.release_ref,a.release_epoch,a.symbol,a.approval_ref,a.fee_policy_ref,'SHORT'::text)
  OR l.account_id=s.account_id OR l.lot_id=s.lot_id OR l.qty_raw<>s.qty_raw OR l.limit_raw>s.limit_raw
  OR a.checkpoint_ref IS DISTINCT FROM (SELECT k.checkpoint_ref FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 k
  WHERE k.release_ref=a.release_ref AND k.release_epoch=a.release_epoch AND k.symbol=a.symbol ORDER BY k.seq DESC LIMIT 1)
 THEN RAISE EXCEPTION 'two exact current paired-close consents and latest checkpoint required' USING ERRCODE='P8701'; END IF;
 RETURN least(a.approved_until,l.expires_at,s.expires_at);
END $pair$;

CREATE FUNCTION bitdx_v2_authority.check_approved_close_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE a bitdx_v2_authority.ordinary_approved_close_pairs_v1%ROWTYPE;
BEGIN
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.generation,NEW.writer_id,NEW.token_digest);
 SELECT p.* INTO a FROM bitdx_v2_authority.ordinary_approved_close_pairs_v1 p
 JOIN bitdx_v2_authority.ordinary_approved_close_preparations_v1 q USING(approval_ref,release_ref,release_epoch,symbol)
 JOIN bitdx_v2_authority.ordinary_paired_close_proofs_v1 v ON v.effect_id=q.effect_id
   AND v.release_ref=q.release_ref AND v.release_epoch=q.release_epoch AND v.symbol=q.symbol
   AND v.writer_id=q.writer_id AND v.generation=q.generation
 WHERE q.effect_id=NEW.effect_id AND q.approval_digest=p.approval_digest AND q.signature_digest=p.signature_digest
 AND q.writer_id=NEW.writer_id AND q.generation=NEW.generation AND q.token_digest=NEW.token_digest
 AND v.expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'paired-close proof expired or was not current at commit' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.check_approved_close_pair_now_v1(a,true);
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_approved_close_prepare_commit_v1 AFTER INSERT
 ON bitdx_v2_authority.ordinary_approved_close_preparations_v1 DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_approved_close_commit_v1();
CREATE CONSTRAINT TRIGGER ordinary_approved_close_audit_commit_v1 AFTER INSERT
 ON bitdx_v2_authority.ordinary_approved_close_audit_v1 DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_approved_close_commit_v1();

CREATE FUNCTION bitdx_v2_authority.approved_close_lots_current_v1(
 rel text,ep bigint,book text,l bitdx_v2_authority.ordinary_voluntary_close_consents_v1,s bitdx_v2_authority.ordinary_voluntary_close_consents_v1,
 maker text,effect text)
RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $lots$
DECLARE n int;
BEGIN
 IF maker IS NULL OR maker NOT IN('LONG','SHORT') OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1
   WHERE symbol=book AND state='OPEN')
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 q WHERE q.effect_id<>effect
   AND q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book
   AND (q.long_lot_id IN(l.lot_id,s.lot_id) OR q.short_lot_id IN(l.lot_id,s.lot_id)))
 THEN RETURN false; END IF;
 SELECT count(*) INTO n FROM bitdx_v2_authority.ordinary_position_holds_v1 p
 JOIN bitdx_v2_authority.ordinary_order_holds_v1 o ON o.order_id=p.origin_order_id AND o.user_id=p.user_id AND o.symbol=p.symbol
  AND o.release_ref=p.release_ref AND o.release_epoch=p.release_epoch
 JOIN bitdx_v2_authority.ordinary_hold_intents_v1 t ON t.effect_id=o.reserve_effect_id AND t.policy_id=o.policy_id
 JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 c ON c.user_id=p.user_id AND c.release_ref=p.release_ref AND c.release_epoch=p.release_epoch
 WHERE p.symbol=book AND p.release_ref=rel AND p.release_epoch=ep AND p.qty_raw=l.qty_raw AND c.custody_kind='TRADER'
  AND ((p.lot_id=l.lot_id AND p.user_id=l.account_id AND p.lot_version=l.lot_version AND o.side='LONG')
    OR (p.lot_id=s.lot_id AND p.user_id=s.account_id AND p.lot_version=s.lot_version AND o.side='SHORT'))
  AND CASE WHEN o.side=maker THEN t.maker_rate ELSE t.taker_rate END=0;
 RETURN n=2;
END $lots$;

CREATE FUNCTION bitdx_v2_authority.dispatch_ordinary_approved_close_v1(
 rel text,ep bigint,book text,gen bigint,writer text,lease_hash bytea,op text,
 effect_arg text,approval_bytes bytea,approval_sig bytea,candidate_bytes bytea,command_bytes bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
DECLARE
 a bitdx_v2_authority.ordinary_approved_close_pairs_v1%ROWTYPE;
 x bitdx_v2_authority.ordinary_approved_close_preparations_v1%ROWTYPE;
 p bitdx_v2_authority.ordinary_paired_close_proofs_v1%ROWTYPE;
 r bitdx_v2_authority.ordinary_paired_close_receipts_v1%ROWTYPE;
 l bitdx_v2_authority.ordinary_voluntary_close_consents_v1%ROWTYPE; s bitdx_v2_authority.ordinary_voluntary_close_consents_v1%ROWTYPE;
 approved jsonb; pair jsonb; expected_pair jsonb; cand jsonb; raw bytea; ah bytea; sh bytea; d bytea;
 effect text; proof text; trade text; executed text; maker text; price bigint; until_ts timestamptz; until_approval bigint; signed_generation bigint; note jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR lease_hash IS NULL OR octet_length(lease_hash)<>32
 OR op IS NULL OR op NOT IN('prepare','confirm','execute')
 OR ((op='confirm')<>(current_setting('transaction_read_only')='on')) THEN
  RAISE EXCEPTION 'invalid paired close operation' USING ERRCODE='P8703'; END IF;
 IF op='confirm' THEN
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 y
     WHERE y.release_ref=rel AND y.release_epoch=ep AND y.symbol=book AND y.active AND y.generation=gen
       AND y.writer_id=writer AND y.token_digest=lease_hash AND least(y.lease_expires_at,y.approved_until)>clock_timestamp())
  THEN RAISE EXCEPTION 'invalid current paired close writer' USING ERRCODE='P8701'; END IF;
 ELSE
  PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,lease_hash);
 END IF;
 IF op='execute' THEN
  IF approval_bytes IS NOT NULL OR approval_sig IS NOT NULL OR candidate_bytes IS NOT NULL OR command_bytes IS NULL
   OR octet_length(command_bytes) NOT BETWEEN 1 AND 4096 OR effect_arg IS NULL OR effect_arg !~ '^close-[a-f0-9]{64}$'
  THEN RAISE EXCEPTION 'invalid exact paired close command' USING ERRCODE='P8703'; END IF;
  effect:=effect_arg;
  SELECT * INTO x FROM bitdx_v2_authority.ordinary_approved_close_preparations_v1 q WHERE q.effect_id=effect
    AND q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book;
  IF NOT FOUND THEN RAISE EXCEPTION 'canonical approved close preparation missing' USING ERRCODE='P8701'; END IF;
  SELECT * INTO STRICT p FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 q WHERE q.effect_id=effect;
  IF p.command_digest<>sha256(command_bytes) THEN RAISE EXCEPTION 'changed paired-close command' USING ERRCODE='P8701'; END IF;
 ELSE
  IF approval_bytes IS NULL OR octet_length(approval_bytes) NOT BETWEEN 1 AND 8192 OR approval_sig IS NULL
   OR octet_length(approval_sig)<>64 OR command_bytes IS NOT NULL
   OR (op='prepare' AND (effect_arg IS NOT NULL OR candidate_bytes IS NULL OR octet_length(candidate_bytes) NOT BETWEEN 1 AND 8192))
   OR (op='confirm' AND (candidate_bytes IS NOT NULL OR effect_arg IS NULL))
  THEN RAISE EXCEPTION 'invalid independently signed pair envelope' USING ERRCODE='P8703'; END IF;
  ah:=sha256(approval_bytes);sh:=sha256(approval_sig);
  approved:=convert_from(approval_bytes,'UTF8')::jsonb;
  SELECT * INTO a FROM bitdx_v2_authority.ordinary_approved_close_pairs_v1 q
   WHERE q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book AND q.approval_digest=ah AND q.signature_digest=sh;
  IF NOT FOUND THEN RAISE EXCEPTION 'independently staged exact paired approval missing' USING ERRCODE='P8701'; END IF;
  SELECT * INTO STRICT l FROM bitdx_v2_authority.ordinary_voluntary_close_consents_v1 WHERE consent_ref=a.long_consent_ref;
  SELECT * INTO STRICT s FROM bitdx_v2_authority.ordinary_voluntary_close_consents_v1 WHERE consent_ref=a.short_consent_ref;
  pair:=approved->'Pair';
  IF coalesce(pair->'Scope'->>'Epoch','') !~ '^[1-9][0-9]{0,17}$'
  THEN RAISE EXCEPTION 'signed writer generation required' USING ERRCODE='P8703'; END IF;
  signed_generation:=(pair->'Scope'->>'Epoch')::bigint;
  IF signed_generation>gen OR (op='prepare' AND signed_generation<>gen)
  THEN RAISE EXCEPTION 'signed close writer generation is not current' USING ERRCODE='P8701'; END IF;
  maker:=CASE WHEN pair->'LongMaker'='true'::jsonb THEN 'LONG' WHEN pair->'LongMaker'='false'::jsonb THEN 'SHORT' END;
  IF maker IS NULL THEN RAISE EXCEPTION 'signed maker direction required' USING ERRCODE='P8703'; END IF;
  expected_pair:=jsonb_build_object('Scope',jsonb_build_object('Symbol',book,'Release',rel,'Writer',writer,'Checkpoint',a.checkpoint_ref,'Epoch',signed_generation,'DrainOnly',false),
    'Long',jsonb_build_object('LotID',l.lot_id,'Account',l.account_id,'OrderID',l.close_order_id,'Version',l.lot_version,'LimitRaw',l.limit_raw),
    'Short',jsonb_build_object('LotID',s.lot_id,'Account',s.account_id,'OrderID',s.close_order_id,'Version',s.lot_version,'LimitRaw',s.limit_raw),
    'QtyRaw',l.qty_raw,'LongMaker',maker='LONG');
  IF pair IS DISTINCT FROM expected_pair OR approved IS DISTINCT FROM jsonb_build_object('Version',1,'Pair',expected_pair,'ReleaseEpoch',ep,
    'ApprovalRef',a.approval_ref,'FeePolicyRef',a.fee_policy_ref,'LongConsentRef',l.consent_ref,'ShortConsentRef',s.consent_ref,
    'OrderType','LIMIT','MarginMode','ISOLATED','TIF','GTC','Voluntary',true,'FullLot',true,'ReduceOnly',true,
    'MakerClosingFee',0,'TakerClosingFee',0,'NotBefore',approved->'NotBefore','Expires',approved->'Expires')
   OR coalesce(approved->>'NotBefore','') !~ '^[1-9][0-9]{0,11}$' OR coalesce(approved->>'Expires','') !~ '^[1-9][0-9]{0,11}$'
  THEN RAISE EXCEPTION 'signed close does not match exact independent paired intent' USING ERRCODE='P8701'; END IF;
  raw:=convert_to('{"Version":1,"Release":'||to_json(rel)::text||',"Contract":'||to_json(book)::text||
   ',"LongLot":'||to_json(l.lot_id)::text||',"ShortLot":'||to_json(s.lot_id)::text||
   ',"LongVersion":'||l.lot_version::text||',"ShortVersion":'||s.lot_version::text||'}','UTF8');
  effect:='close-'||encode(sha256(raw),'hex');
  IF op='confirm' AND effect<>effect_arg THEN RAISE EXCEPTION 'changed paired close identity' USING ERRCODE='P8701'; END IF;
  SELECT * INTO x FROM bitdx_v2_authority.ordinary_approved_close_preparations_v1 q WHERE q.effect_id=effect;
  IF FOUND AND (x.approval_ref<>a.approval_ref OR x.approval_digest<>ah OR x.signature_digest<>sh OR
     x.release_ref<>rel OR x.release_epoch<>ep OR x.symbol<>book)
  THEN RAISE EXCEPTION 'paired close previously prepared under another approved scope' USING ERRCODE='P8701'; END IF;
  SELECT * INTO p FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 q WHERE q.effect_id=effect;
  IF FOUND AND x.effect_id IS NULL THEN RAISE EXCEPTION 'unbound existing paired close proof; reconcile' USING ERRCODE='P8701'; END IF;
 END IF;

 SELECT * INTO r FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 c WHERE c.effect_id=effect;
 IF FOUND THEN
  IF x.effect_id IS NULL OR p.effect_id IS NULL OR r.generation>gen OR (r.generation=gen AND r.writer_id<>writer)
   OR r.release_ref<>rel OR r.release_epoch<>ep OR r.symbol<>book OR r.writer_id<>x.writer_id OR r.generation<>x.generation
   OR r.token_digest<>x.token_digest OR r.command_digest<>p.command_digest OR r.candidate_digest<>p.candidate_digest
   OR r.trade_id<>p.trade_id OR r.evidence_id<>p.evidence_id OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_approved_close_audit_v1 z
    WHERE z.effect_id=r.effect_id AND z.release_ref=rel AND z.release_epoch=ep AND z.symbol=book AND z.writer_id=r.writer_id
    AND z.generation=r.generation AND z.token_digest=r.token_digest)
  THEN RAISE EXCEPTION 'terminal paired-close evidence does not reconcile' USING ERRCODE='P8701'; END IF;
  IF op='execute' THEN
   RETURN jsonb_build_object('receipt',jsonb_set(r.receipt,'{replayed}','true'::jsonb),
    'commandDigest',encode(r.command_digest,'hex'),'writerEpoch',r.generation);
  ELSIF op='confirm' THEN
   RETURN jsonb_build_object('state','committed','effectId',r.effect_id,'evidenceId',r.evidence_id,
    'candidateDigest',encode(r.candidate_digest,'hex'),'tradeId',r.trade_id,'priceRaw',r.execution_price_raw,
    'qtyRaw',r.qty_raw,'executedAt',x.executed_at_canonical,'writerGeneration',r.generation);
  ELSE RAISE EXCEPTION 'already committed paired close; reconcile original effect' USING ERRCODE='P8701'; END IF;
 END IF;

 IF op='execute' THEN
  IF x.generation<>gen OR x.writer_id<>writer OR x.token_digest<>lease_hash OR p.expires_at<=clock_timestamp()
  THEN RAISE EXCEPTION 'older or expired prepared paired close; reconcile' USING ERRCODE='P8701'; END IF;
  SELECT * INTO STRICT a FROM bitdx_v2_authority.ordinary_approved_close_pairs_v1 q
   WHERE q.approval_ref=x.approval_ref AND q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book
   AND q.approval_digest=x.approval_digest AND q.signature_digest=x.signature_digest;
  PERFORM bitdx_v2_authority.check_approved_close_pair_now_v1(a,true);
  -- Still require the same owned/recovered empty lane before the actual cash path.
  SELECT * INTO STRICT l FROM bitdx_v2_authority.ordinary_voluntary_close_consents_v1 WHERE consent_ref=a.long_consent_ref;
  SELECT * INTO STRICT s FROM bitdx_v2_authority.ordinary_voluntary_close_consents_v1 WHERE consent_ref=a.short_consent_ref;
  IF NOT bitdx_v2_authority.approved_close_lots_current_v1(rel,ep,book,l,s,p.maker_position_side,effect)
  THEN RAISE EXCEPTION 'paired close no longer exact eligible full lots' USING ERRCODE='P8701'; END IF;
  note:=bitdx_v2_authority.apply_ordinary_paired_close_v1(rel,ep,book,gen,writer,effect,command_bytes,lease_hash);
  INSERT INTO bitdx_v2_authority.ordinary_approved_close_audit_v1
   SELECT q.effect_id,q.effect_id,rel,ep,book,writer,gen,lease_hash FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 q
    WHERE q.effect_id=effect AND q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book AND q.writer_id=writer AND q.generation=gen
    AND q.token_digest=lease_hash AND q.command_digest=p.command_digest AND q.candidate_digest=p.candidate_digest AND q.receipt=note;
  IF NOT FOUND THEN RAISE EXCEPTION 'missing exact committed canonical close audit' USING ERRCODE='P8701'; END IF;
  RETURN jsonb_build_object('receipt',note,'commandDigest',encode(p.command_digest,'hex'),'writerEpoch',gen);
 END IF;

 until_approval:=(approved->>'Expires')::bigint;
 IF until_approval<=extract(epoch FROM clock_timestamp()) OR (approved->>'NotBefore')::bigint>extract(epoch FROM clock_timestamp())
   OR until_approval-(approved->>'NotBefore')::bigint>120
 THEN RAISE EXCEPTION 'signed paired approval not current' USING ERRCODE='P8701'; END IF;
 until_ts:=least(to_timestamp(until_approval),bitdx_v2_authority.check_approved_close_pair_now_v1(a,op='prepare'));
 IF NOT bitdx_v2_authority.approved_close_lots_current_v1(rel,ep,book,l,s,maker,effect)
 THEN RAISE EXCEPTION 'requires empty recovered native book and exact two owned full zero-fee lots' USING ERRCODE='P8701'; END IF;
 IF op='confirm' THEN
  IF signed_generation<>gen THEN RAISE EXCEPTION 'older signed writer may only confirm committed effect' USING ERRCODE='P8701'; END IF;
  IF x.effect_id IS NOT NULL THEN RAISE EXCEPTION 'prepared paired close unresolved; do not rematch' USING ERRCODE='P8701'; END IF;
  RETURN jsonb_build_object('state','absent','effectId',effect,'evidenceId','','candidateDigest','','tradeId','','priceRaw',0,'qtyRaw',0,'executedAt','','writerGeneration',gen);
 END IF;

 cand:=convert_from(candidate_bytes,'UTF8')::jsonb;
 d:=sha256(candidate_bytes);
 trade:=cand->>'TradeID';
 executed:=cand->>'ExecutedAt';
 price:=CASE WHEN maker='LONG' THEN l.limit_raw ELSE s.limit_raw END;
 proof:='approved-close-'||encode(d,'hex');
 IF trade IS NULL OR trade !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 OR executed IS NULL OR executed !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z$'
 OR executed::timestamptz>clock_timestamp() OR executed::timestamptz<clock_timestamp()-interval '30 seconds'
 OR cand IS DISTINCT FROM jsonb_build_object('Pair',expected_pair,'TradeID',trade,'ExecutedAt',executed,'PriceRaw',price,'QuantityRaw',l.qty_raw)
 THEN RAISE EXCEPTION 'candidate differs from actual owned full-lot paired quote' USING ERRCODE='P8701'; END IF;
 IF x.effect_id IS NOT NULL THEN
  IF x.generation<>gen OR x.writer_id<>writer OR x.token_digest<>lease_hash OR p.expires_at<=clock_timestamp()
    OR p.candidate_digest<>d OR p.trade_id<>trade OR p.evidence_id<>proof
  THEN RAISE EXCEPTION 'older or changed pending close proof; reconcile' USING ERRCODE='P8701'; END IF;
 ELSE
  raw:=convert_to('{"version":2,"kind":"execute","effectId":'||to_json(effect)::text||',"symbol":'||to_json(book)::text||
   ',"evidenceId":'||to_json(proof)::text||'}','UTF8');
  INSERT INTO bitdx_v2_authority.ordinary_paired_close_proofs_v1(evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,generation,
   command_digest,candidate_digest,trade_id,long_lot_id,long_user_id,long_lot_version,short_lot_id,short_user_id,short_lot_version,
   long_close_order_ref,short_close_order_ref,long_limit_raw,short_limit_raw,maker_position_side,qty_raw,price_raw,executed_at,expires_at,source_ref)
  VALUES(proof,effect,rel,ep,book,writer,gen,sha256(raw),d,trade,l.lot_id,l.account_id,l.lot_version,s.lot_id,s.account_id,s.lot_version,
   l.close_order_id,s.close_order_id,l.limit_raw,s.limit_raw,maker,l.qty_raw,price,executed::timestamptz,least(until_ts,clock_timestamp()+interval '30 seconds'),a.approval_ref);
  INSERT INTO bitdx_v2_authority.ordinary_approved_close_preparations_v1 VALUES(effect,a.approval_ref,rel,ep,book,ah,sh,writer,gen,lease_hash,executed);
 END IF;
 RETURN jsonb_build_object('effectId',effect,'evidenceId',proof,'candidateDigest',encode(d,'hex'),'tradeId',trade);
END $dispatch$;

CREATE FUNCTION bitdx_v2_authority.prepare_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,bytea,bytea,bytea)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp
 AS 'SELECT bitdx_v2_authority.dispatch_ordinary_approved_close_v1($1,$2,$3,$4,$5,$6,''prepare'',NULL,$7,$8,$9,NULL)';
CREATE FUNCTION bitdx_v2_authority.confirm_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp
 AS 'SELECT bitdx_v2_authority.dispatch_ordinary_approved_close_v1($1,$2,$3,$4,$5,$6,''confirm'',$7,$8,$9,NULL,NULL)';
CREATE FUNCTION bitdx_v2_authority.execute_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,bytea)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp
 AS 'SELECT bitdx_v2_authority.dispatch_ordinary_approved_close_v1($1,$2,$3,$4,$5,$6,''execute'',$7,NULL,NULL,NULL,$8)';
REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_voluntary_close_consents_v1,bitdx_v2_authority.ordinary_approved_close_pairs_v1,
 bitdx_v2_authority.ordinary_approved_close_preparations_v1,bitdx_v2_authority.ordinary_approved_close_audit_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_voluntary_close_consent_v1(), bitdx_v2_authority.guard_approved_close_pair_v1(),
 bitdx_v2_authority.check_approved_close_pair_now_v1(bitdx_v2_authority.ordinary_approved_close_pairs_v1,boolean),
 bitdx_v2_authority.check_approved_close_commit_v1(),
 bitdx_v2_authority.approved_close_lots_current_v1(text,bigint,text,bitdx_v2_authority.ordinary_voluntary_close_consents_v1,bitdx_v2_authority.ordinary_voluntary_close_consents_v1,text,text),
 bitdx_v2_authority.dispatch_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,text,bytea,bytea,bytea,bytea),
 bitdx_v2_authority.prepare_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,bytea,bytea,bytea),
 bitdx_v2_authority.confirm_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea),
 bitdx_v2_authority.execute_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,bytea) FROM PUBLIC;
COMMIT;
