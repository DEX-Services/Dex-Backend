-- Explicit independently signed current fee recipient preheads, separate
-- from immutable original fee terms. Source ONLY; hard stop remains.
BEGIN;
DO $review_stop$ BEGIN RAISE EXCEPTION 'fee current-recipient source requires complete peer recovery/native review' USING ERRCODE='P8701';END $review_stop$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
DO $prior$
BEGIN
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_credit(bitdx_v2_authority.atomic_fee_v1_leg_receipts,text,jsonb)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='dc3e174b9f20986dc5410100955c5a3dca0c755582aaf2a8d3ec96610673258a') THEN RAISE EXCEPTION 'exact current fee native predecessor missing' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_capture_recipient_heads(text)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='47a5dbf47dd2a26d6ac1a4b8afd6c3a24276d2313522247dac6b9208d29e5eaa') THEN RAISE EXCEPTION 'exact current fee native predecessor missing' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.atomic_fee_v1_conservation(text,bytea,xid8)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='95c66c75ae47cb0df788827e255412999d6f07bcd77a2a2f1d08b108e7e382b0') THEN RAISE EXCEPTION 'exact current fee native predecessor missing' USING ERRCODE='P8701';END IF;
 IF NOT EXISTS(SELECT FROM pg_catalog.pg_proc p WHERE p.oid=to_regprocedure('bitdx_v2_authority.execute_atomic_fee_owner_mode_v1(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea)') AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')='ec7f52e992c6b169623eb9bdfa0e17b5712aa2d7a6b69b9e8e9161ce5c3bd9c4') THEN RAISE EXCEPTION 'exact current fee native predecessor missing' USING ERRCODE='P8701';END IF;
END $prior$;
CREATE TABLE bitdx_v2_authority.atomic_fee_current_recipient_approval_v1(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_v1_plan,
 outer_digest bytea NOT NULL UNIQUE CHECK(octet_length(outer_digest)=32),
 proof_bytes bytea NOT NULL CHECK(octet_length(proof_bytes) BETWEEN 1 AND 262144),
 proof_digest bytea NOT NULL UNIQUE CHECK(proof_digest=sha256(proof_bytes)),
 signer_ref text NOT NULL CHECK(signer_ref<>''),signer_key_digest bytea NOT NULL CHECK(octet_length(signer_key_digest)=32),
 signature_bytes bytea NOT NULL CHECK(octet_length(signature_bytes)=64),
 independent_approval_ref text NOT NULL CHECK(independent_approval_ref<>''),approved_until timestamptz NOT NULL
);
CREATE TRIGGER atomic_fee_current_recipient_approval_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_current_recipient_approval_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1(
 plan_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_fee_current_recipient_approval_v1,
 outer_digest bytea NOT NULL CHECK(octet_length(outer_digest)=32),proof_digest bytea NOT NULL CHECK(octet_length(proof_digest)=32),
 tx_id xid8 NOT NULL UNIQUE
);
CREATE TRIGGER atomic_fee_current_recipient_consumption_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
REVOKE ALL ON bitdx_v2_authority.atomic_fee_current_recipient_approval_v1,bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 FROM PUBLIC;

-- Derive exact immutable original recipient identity/approval and full
-- original terms digest roster from stored plan bytes; ignore ONLY original
-- mutable recipient revision/digest in this independently current path.
CREATE FUNCTION bitdx_v2_authority.atomic_fee_current_recipient_roster_v1(p bitdx_v2_authority.atomic_fee_v1_plan)
RETURNS SETOF jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $roster$
 WITH outer_doc AS(SELECT convert_from(p.outer_bytes,'UTF8')::jsonb d),
 terms AS(SELECT d->>'takerTermsSha256' digest,convert_from(decode(d->>'takerTerms','base64'),'UTF8')::jsonb v FROM outer_doc
 UNION ALL SELECT f->>'makerTermsSha256',convert_from(decode(f->>'makerTerms','base64'),'UTF8')::jsonb FROM outer_doc CROSS JOIN LATERAL jsonb_array_elements(d->'fills') f),
 needed AS(SELECT digest,v->'treasury' r FROM terms UNION ALL SELECT digest,v->'referral' FROM terms WHERE v->'referral'<>'null'::jsonb),
 identity AS(SELECT digest,r-ARRAY['custodyVersion','custodySha256'] r FROM needed)
 SELECT r||jsonb_build_object('termsSha256s',jsonb_agg(DISTINCT digest ORDER BY digest)) FROM identity GROUP BY r ORDER BY r->>'recipientId'
$roster$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_fee_current_recipient_roster_v1(bitdx_v2_authority.atomic_fee_v1_plan) FROM PUBLIC;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_current_recipient_original_heads_v1(p bitdx_v2_authority.atomic_fee_v1_plan)
RETURNS TABLE(recipient_id text,revision bigint,digest text) LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $heads$
 WITH outer_doc AS(SELECT convert_from(p.outer_bytes,'UTF8')::jsonb d),
 terms AS(SELECT convert_from(decode(d->>'takerTerms','base64'),'UTF8')::jsonb v FROM outer_doc
 UNION ALL SELECT convert_from(decode(f->>'makerTerms','base64'),'UTF8')::jsonb FROM outer_doc CROSS JOIN LATERAL jsonb_array_elements(d->'fills') f),
 needed AS(SELECT v->'treasury' r FROM terms UNION ALL SELECT v->'referral' FROM terms WHERE v->'referral'<>'null'::jsonb)
 SELECT r->>'recipientId',(r->>'custodyVersion')::bigint,r->>'custodySha256' FROM needed
$heads$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_fee_current_recipient_original_heads_v1(bitdx_v2_authority.atomic_fee_v1_plan) FROM PUBLIC;
CREATE FUNCTION bitdx_v2_authority.atomic_fee_current_recipient_document_v1(plan_arg text,tx_arg xid8)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $doc$
 SELECT convert_from(a.proof_bytes,'UTF8')::jsonb FROM bitdx_v2_authority.atomic_fee_current_recipient_approval_v1 a
 JOIN bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 c ON (c.plan_ref,c.outer_digest,c.proof_digest)=(a.plan_ref,a.outer_digest,a.proof_digest)
 WHERE a.plan_ref=plan_arg AND c.tx_id=tx_arg
$doc$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_fee_current_recipient_document_v1(text,xid8) FROM PUBLIC;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_credit(rec bitdx_v2_authority.atomic_fee_v1_leg_receipts,kind_arg text,terms jsonb)
 RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $credit$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE; r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;
 expected jsonb;current_doc jsonb;current_recipient jsonb;amt bigint;pre_amount numeric;pre_revision bigint;after_amount numeric;after_revision bigint;original bytea;fact bytea;actual bitdx_v2_authority.atomic_fee_v1_leg_receipts%ROWTYPE;after_r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;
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
 current_doc:=bitdx_v2_authority.atomic_fee_current_recipient_document_v1(p.plan_ref,rec.tx_id);
 IF current_doc IS NOT NULL THEN
  SELECT q INTO STRICT current_recipient FROM jsonb_array_elements(current_doc->'recipients') q WHERE q->>'recipientId'=r.recipient_id;
  IF (current_recipient-ARRAY['custodyVersion','custodySha256','creditedRaw','termsSha256s']) IS DISTINCT FROM (expected-ARRAY['custodyVersion','custodySha256'])
  OR NOT (current_recipient->'termsSha256s' ? encode(rec.terms_digest,'hex'))
  OR pre_revision<(expected->>'custodyVersion')::bigint
  OR (pre_revision=(expected->>'custodyVersion')::bigint AND encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,pre_amount,pre_revision),'hex') IS DISTINCT FROM expected->>'custodySha256')
  OR (pre_revision::text,pre_amount::text,encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,pre_amount,pre_revision),'hex')) IS DISTINCT FROM
   (current_recipient->>'custodyVersion',current_recipient->>'creditedRaw',current_recipient->>'custodySha256')
  THEN RAISE EXCEPTION 'independent current fee recipient head/immutable original identity changed' USING ERRCODE='P8701';END IF;
 ELSIF pre_revision::text IS DISTINCT FROM expected->>'custodyVersion'
 OR encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,pre_amount,pre_revision),'hex') IS DISTINCT FROM expected->>'custodySha256'
 THEN RAISE EXCEPTION 'fee recipient independent prehead changed' USING ERRCODE='P8701'; END IF;
 after_amount:=r.credited_raw+amt;after_revision:=r.revision+CASE WHEN amt>0 THEN 1 ELSE 0 END;
 IF amt>0 THEN UPDATE bitdx_v2_authority.atomic_fee_v1_recipients a SET credited_raw=after_amount,revision=after_revision
 WHERE (a.release_ref,a.release_epoch,a.symbol,a.recipient_id)=(r.release_ref,r.release_epoch,r.symbol,r.recipient_id) RETURNING * INTO after_r;
 ELSE after_r:=r; END IF;
 IF after_r.credited_raw<>after_amount OR after_r.revision<>after_revision THEN RAISE EXCEPTION 'actual native fee recipient post-state mismatch' USING ERRCODE='P8701';END IF;
 original:=convert_to(jsonb_build_object('version',1,'lane','STOCK_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'effectId',rec.effect_id,'role',rec.role,'kind',kind_arg,
 'recipientId',r.recipient_id,'custodyRef',r.custody_ref,'approvalRef',r.approval_ref,'approvalSha256',encode(r.approval_digest,'hex'),
 'custodyVersionBefore',r.revision,'custodyVersionAfter',after_revision,'custodySha256Before',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(r,r.credited_raw,r.revision),'hex'),
 'custodySha256After',encode(bitdx_v2_authority.atomic_fee_v1_recipient_digest(after_r,after_r.credited_raw,after_r.revision),'hex'),
 'creditedBeforeRaw',r.credited_raw::text,'creditedAfterRaw',after_amount::text,'creditRaw',amt)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_postings VALUES(rec.effect_id,rec.role,kind_arg,r.release_ref,r.release_epoch,r.symbol,r.recipient_id,r.custody_ref,r.approval_digest,
 r.credited_raw,after_r.credited_raw,amt,r.revision,after_r.revision,original,sha256(original),rec.tx_id);
 fact:=convert_to(jsonb_build_object('originalSha256',encode(sha256(original),'hex'),'recipientBefore',bitdx_v2_authority.atomic_fee_v1_recipient_fact(r),'recipientAfter',bitdx_v2_authority.atomic_fee_v1_recipient_fact(after_r))::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_fee_v1_native_facts VALUES(rec.plan_ref,rec.effect_id,rec.role,kind_arg,sha256(original),fact,sha256(fact),rec.tx_id);
END $credit$;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_capture_recipient_heads(plan_arg text) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $heads$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;r bitdx_v2_authority.atomic_fee_v1_recipients%ROWTYPE;outer_doc jsonb;current_doc jsonb;expected jsonb;fact jsonb;needed_count bigint;unique_count bigint;raw bytea;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable' THEN RAISE EXCEPTION 'fixed native fee recipient head role required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=plan_arg AND approved_until>clock_timestamp();
 outer_doc:=convert_from(p.outer_bytes,'UTF8')::jsonb;
 current_doc:=bitdx_v2_authority.atomic_fee_current_recipient_document_v1(p.plan_ref,pg_current_xact_id());
 IF current_doc IS NOT NULL THEN
  SELECT count(*),count(DISTINCT q->>'recipientId') INTO needed_count,unique_count FROM bitdx_v2_authority.atomic_fee_current_recipient_roster_v1(p) q;
  IF needed_count<>unique_count OR jsonb_array_length(current_doc->'recipients')<>needed_count
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_roster_v1(p) expect WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(current_doc->'recipients') q WHERE q-ARRAY['custodyVersion','custodySha256','creditedRaw']=expect))
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_original_heads_v1(p) z GROUP BY z.recipient_id,z.revision HAVING count(DISTINCT z.digest)<>1 OR count(*) FILTER(WHERE z.digest IS NULL OR z.digest !~ '^[0-9a-f]{64}$' OR z.revision IS NULL OR z.revision<=0)>0)
  OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_current_recipient_original_heads_v1(p) z
   WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(current_doc->'recipients') q WHERE q->>'recipientId'=z.recipient_id
    AND ((q->>'custodyVersion')::bigint>z.revision OR ((q->>'custodyVersion')::bigint=z.revision AND q->>'custodySha256'=z.digest))))
  THEN RAISE EXCEPTION 'current recipient exact immutable original terms roster mismatch' USING ERRCODE='P8701';END IF;
  FOR expected IN SELECT q FROM jsonb_array_elements(current_doc->'recipients') q ORDER BY q->>'recipientId' LOOP
   SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_fee_v1_recipients z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id)=(p.release_ref,p.release_epoch,p.symbol,expected->>'recipientId')
   AND z.active AND z.approved_until>clock_timestamp() FOR UPDATE;
   fact:=bitdx_v2_authority.atomic_fee_v1_recipient_fact(r);
   IF (fact->'recipient',fact->>'creditedRaw') IS DISTINCT FROM (expected-ARRAY['creditedRaw','termsSha256s'],expected->>'creditedRaw')
   THEN RAISE EXCEPTION 'actual independent current fee recipient head changed' USING ERRCODE='P8701';END IF;
   raw:=convert_to(fact::text,'UTF8');
   INSERT INTO bitdx_v2_authority.atomic_fee_v1_recipient_witness VALUES(p.plan_ref,r.recipient_id,'HEAD',raw,sha256(raw),pg_current_xact_id());
  END LOOP;
  RETURN;
 END IF;
 FOR expected IN
 WITH terms AS (SELECT convert_from(decode(outer_doc->>'takerTerms','base64'),'UTF8')::jsonb v
 UNION ALL SELECT convert_from(decode(q->>'makerTerms','base64'),'UTF8')::jsonb FROM jsonb_array_elements(outer_doc->'fills') q),
 needed AS(SELECT v->'treasury' r FROM terms UNION SELECT v->'referral' FROM terms WHERE v->'referral'<>'null'::jsonb)
 SELECT need.r FROM needed need ORDER BY need.r->>'recipientId' LOOP
  SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_fee_v1_recipients z WHERE (z.release_ref,z.release_epoch,z.symbol,z.recipient_id)=(p.release_ref,p.release_epoch,p.symbol,expected->>'recipientId')
  AND z.active AND z.approved_until>clock_timestamp() FOR UPDATE;
  fact:=bitdx_v2_authority.atomic_fee_v1_recipient_fact(r);
  IF fact->'recipient' IS DISTINCT FROM expected THEN RAISE EXCEPTION 'fee independently approved recipient original prehead changed' USING ERRCODE='P8701'; END IF;
  raw:=convert_to(fact::text,'UTF8');
  INSERT INTO bitdx_v2_authority.atomic_fee_v1_recipient_witness VALUES(p.plan_ref,r.recipient_id,'HEAD',raw,sha256(raw),pg_current_xact_id());
 END LOOP;
END $heads$;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.atomic_fee_v1_conservation(plan_arg text,outcome_hash bytea,tx xid8) RETURNS bytea
 LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $conserve$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;d jsonb;order_facts jsonb;leg_facts jsonb;posting_facts jsonb;heads jsonb;tails jsonb;post_heads jsonb;post_tails jsonb;raw bytea;current_proof bitdx_v2_authority.atomic_fee_current_recipient_approval_v1%ROWTYPE;doc jsonb;
BEGIN
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=plan_arg;
 SELECT convert_from(z.plan_bytes,'UTF8')::jsonb INTO STRICT d FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 z WHERE z.plan_ref=plan_arg AND z.plan_digest=p.inner_digest;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_outcomes z WHERE (z.plan_ref,z.outer_digest,z.outcome_digest,z.tx_id)=(p.plan_ref,p.outer_digest,outcome_hash,tx))
 THEN RAISE EXCEPTION 'fee conservation requires exact stored original outcome' USING ERRCODE='P8701';END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_native_facts f WHERE f.plan_ref=plan_arg AND f.tx_id<>tx)
 THEN RAISE EXCEPTION 'fee native fact belongs to different transaction' USING ERRCODE='P8701';END IF;
 SELECT coalesce(jsonb_agg(convert_from(f.fact_bytes,'UTF8')::jsonb ORDER BY CASE f.kind WHEN 'reserve' THEN 1 ELSE 2 END),'[]'::jsonb)
 INTO order_facts FROM bitdx_v2_authority.atomic_fee_v1_native_facts f JOIN bitdx_v2_authority.atomic_fee_v1_order_receipts r ON (r.effect_id,r.plan_ref,r.kind,r.original_digest,r.tx_id)=(f.effect_id,f.plan_ref,f.kind,f.original_digest,f.tx_id)
 WHERE f.plan_ref=plan_arg AND f.tx_id=tx AND f.role='' AND f.kind IN('reserve','cancel');
 SELECT coalesce(jsonb_agg(convert_from(f.fact_bytes,'UTF8')::jsonb ORDER BY x.n,CASE f.role WHEN 'MAKER' THEN 1 ELSE 2 END),'[]'::jsonb)
 INTO leg_facts FROM jsonb_array_elements(d->'fills') WITH ORDINALITY x(v,n)
 JOIN bitdx_v2_authority.atomic_fee_v1_native_facts f ON f.effect_id=x.v->'effect'->>'effectId'
 JOIN bitdx_v2_authority.atomic_fee_v1_leg_receipts r ON (r.effect_id,r.plan_ref,r.role,r.original_digest,r.tx_id)=(f.effect_id,f.plan_ref,f.role,f.original_digest,f.tx_id)
 WHERE f.plan_ref=plan_arg AND f.tx_id=tx AND f.kind='execute';
 WITH q AS(
  SELECT x.n,CASE f.role WHEN 'MAKER' THEN 1 ELSE 2 END role_order,CASE f.kind WHEN 'REFERRAL' THEN 1 ELSE 2 END kind_order,
   convert_from(f.fact_bytes,'UTF8')::jsonb AS doc
  FROM jsonb_array_elements(d->'fills') WITH ORDINALITY x(v,n)
  JOIN bitdx_v2_authority.atomic_fee_v1_native_facts f ON f.effect_id=x.v->'effect'->>'effectId'
  JOIN bitdx_v2_authority.atomic_fee_v1_postings z ON (z.effect_id,z.role,z.kind,z.original_digest,z.tx_id)=(f.effect_id,f.role,f.kind,f.original_digest,f.tx_id)
  WHERE f.plan_ref=plan_arg AND f.tx_id=tx AND f.kind IN('REFERRAL','TREASURY')
 ), firsts AS(SELECT DISTINCT ON(doc->'recipientBefore'->'recipient'->>'recipientId') doc->'recipientBefore' AS fact FROM q
 ORDER BY doc->'recipientBefore'->'recipient'->>'recipientId',n,role_order,kind_order),
 lasts AS(SELECT DISTINCT ON(doc->'recipientAfter'->'recipient'->>'recipientId') doc->'recipientAfter' AS fact FROM q
 ORDER BY doc->'recipientAfter'->'recipient'->>'recipientId',n DESC,role_order DESC,kind_order DESC)
 SELECT (SELECT coalesce(jsonb_agg(jsonb_build_object('originalSha256',doc->>'originalSha256') ORDER BY n,role_order,kind_order),'[]'::jsonb) FROM q),
 (SELECT coalesce(jsonb_agg(fact ORDER BY fact->'recipient'->>'recipientId'),'[]'::jsonb) FROM firsts),
 (SELECT coalesce(jsonb_agg(fact ORDER BY fact->'recipient'->>'recipientId'),'[]'::jsonb) FROM lasts)
 INTO posting_facts,post_heads,post_tails;
 SELECT coalesce(jsonb_agg(convert_from(z.fact_bytes,'UTF8')::jsonb ORDER BY z.recipient_id),'[]'::jsonb) INTO heads
 FROM bitdx_v2_authority.atomic_fee_v1_recipient_witness z WHERE z.plan_ref=plan_arg AND z.direction='HEAD' AND z.tx_id=tx;
 SELECT coalesce(jsonb_agg(convert_from(z.fact_bytes,'UTF8')::jsonb ORDER BY z.recipient_id),'[]'::jsonb) INTO tails
 FROM bitdx_v2_authority.atomic_fee_v1_recipient_witness z WHERE z.plan_ref=plan_arg AND z.direction='TAIL' AND z.tx_id=tx;
 IF jsonb_array_length(heads)<>jsonb_array_length(tails)
 OR EXISTS(SELECT FROM jsonb_array_elements(heads) h WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(tails) t WHERE t->'recipient'->>'recipientId'=h->'recipient'->>'recipientId'))
 OR EXISTS(SELECT FROM jsonb_array_elements(post_heads) h WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(heads) z WHERE z=h))
 OR EXISTS(SELECT FROM jsonb_array_elements(post_tails) h WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(tails) z WHERE z=h))
 OR EXISTS(SELECT FROM jsonb_array_elements(heads) h WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(post_heads) z WHERE z->'recipient'->>'recipientId'=h->'recipient'->>'recipientId')
 AND NOT EXISTS(SELECT FROM jsonb_array_elements(tails) z WHERE z=h))
 THEN RAISE EXCEPTION 'actual independent fee recipient head/tail evidence chain mismatch' USING ERRCODE='P8701'; END IF;
 IF jsonb_array_length(order_facts)<>(SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_order_receipts r WHERE r.plan_ref=plan_arg AND r.tx_id=tx)
 OR jsonb_array_length(leg_facts)<>(SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_leg_receipts r WHERE r.plan_ref=plan_arg AND r.tx_id=tx)
 OR jsonb_array_length(posting_facts)<>(SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_postings z JOIN bitdx_v2_authority.atomic_fee_v1_leg_receipts r USING(effect_id,role) WHERE r.plan_ref=plan_arg AND r.tx_id=tx AND z.tx_id=tx)
 OR jsonb_array_length(order_facts)+jsonb_array_length(leg_facts)+jsonb_array_length(posting_facts)<>(SELECT count(*) FROM bitdx_v2_authority.atomic_fee_v1_native_facts f WHERE f.plan_ref=plan_arg AND f.tx_id=tx)
 THEN RAISE EXCEPTION 'bounded complete native conservation fact roster required' USING ERRCODE='P8701';END IF;
 raw:=convert_to(jsonb_build_object('version',5,'lane','STOCK_FEE_V1','outerPlanSha256',encode(p.outer_digest,'hex'),'outcomeSha256',encode(outcome_hash,'hex'),
 'orderEffects',order_facts,'legs',leg_facts,'postings',posting_facts,'recipientHeads',heads,'recipientTails',tails)::text,'UTF8');
 SELECT a.* INTO current_proof FROM bitdx_v2_authority.atomic_fee_current_recipient_approval_v1 a
 JOIN bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 c ON (c.plan_ref,c.outer_digest,c.proof_digest)=(a.plan_ref,a.outer_digest,a.proof_digest)
 WHERE (a.plan_ref,a.outer_digest,c.tx_id)=(p.plan_ref,p.outer_digest,tx);
 IF FOUND THEN
  doc:=convert_from(raw,'UTF8')::jsonb||jsonb_build_object('currentRecipientProofVersion',1,'currentRecipientProofBytes',replace(encode(current_proof.proof_bytes,'base64'),chr(10),''),
  'currentRecipientProofSha256',encode(current_proof.proof_digest,'hex'),'currentRecipientSignerRef',current_proof.signer_ref,
  'currentRecipientSignerKeySha256',encode(current_proof.signer_key_digest,'hex'),'currentRecipientSignature',replace(encode(current_proof.signature_bytes,'base64'),chr(10),''));
  raw:=convert_to(doc::text,'UTF8');
 END IF;
 IF octet_length(raw)>2097152 THEN RAISE EXCEPTION 'fee conservation proof exceeds exact native bound' USING ERRCODE='P8701';END IF;RETURN raw;
END $conserve$;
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

CREATE FUNCTION bitdx_v2_authority.guard_atomic_fee_current_recipient_approval_v1() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;
BEGIN
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE plan_ref=NEW.plan_ref AND outer_digest=NEW.outer_digest FOR SHARE;
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope z WHERE (z.release_ref,z.release_epoch)=(p.release_ref,p.release_epoch) ORDER BY z.symbol FOR UPDATE;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_outcomes z WHERE z.plan_ref=p.plan_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 z WHERE z.order_id=p.order_id)
 THEN RAISE EXCEPTION 'current recipient proof cannot reclassify prior economic history' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_fee_current_recipient_approval_fresh BEFORE INSERT ON bitdx_v2_authority.atomic_fee_current_recipient_approval_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_fee_current_recipient_approval_v1();
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_atomic_fee_current_recipient_approval_v1() FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.execute_atomic_fee_owner_mode_current_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,raw_plan bytea,
 owner_signer text,policy_signer text,owner_key bytea,policy_key bytea,owner_signature_hash bytea,policy_signature_hash bytea,
 maker_proofs_raw bytea,checkpoint_signer text,checkpoint_key bytea,checkpoint_manifest_hash bytea,checkpoint_signature_hash bytea,
 raw_fee bytea,outer_owner_signature_hash bytea,outer_policy_signature_hash bytea,taker_terms_signature_hash bytea,fee_maker_proofs_raw bytea,
 raw_current bytea,current_signer text,current_key bytea,current_signature bytea)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;ip bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 a bitdx_v2_authority.atomic_fee_current_recipient_approval_v1%ROWTYPE;c bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1%ROWTYPE;
 d jsonb;q jsonb;result bytea;curr_exp bigint;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
 OR coalesce(octet_length(raw_fee),0) NOT BETWEEN 1 AND 1048576 OR coalesce(octet_length(raw_plan),0) NOT BETWEEN 1 AND 131072
 OR coalesce(octet_length(raw_current),0) NOT BETWEEN 1 AND 262144 OR octet_length(current_key) IS DISTINCT FROM 32 OR octet_length(current_signature) IS DISTINCT FROM 64
 OR octet_length(lease_hash) IS DISTINCT FROM 32 OR octet_length(owner_key) IS DISTINCT FROM 32 OR octet_length(policy_key) IS DISTINCT FROM 32 OR octet_length(checkpoint_key) IS DISTINCT FROM 32
 OR current_signer IS NULL OR current_signer IN(owner_signer,policy_signer,checkpoint_signer) OR current_key IN(owner_key,policy_key,checkpoint_key)
 THEN RAISE EXCEPTION 'fixed independent current fee recipient proof required' USING ERRCODE='P8703';END IF;
 -- Shared physical release lock also serializes pre-admission and the
 -- native actual head capture in the existing underlying transaction.
 PERFORM 1 FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep) ORDER BY x.symbol FOR UPDATE;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash) AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book) AND x.active AND x.approved_until>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope y WHERE (y.release_ref,y.release_epoch,y.symbol)=(x.release_ref,x.release_epoch,x.symbol) AND y.active AND y.approved_until>clock_timestamp()))
 THEN RAISE EXCEPTION 'current exact exclusive fee writer unavailable' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan z WHERE (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.lease_digest,z.outer_digest,z.inner_digest)=(rel,ep,book,writer,gen,lease_hash,sha256(raw_fee),sha256(raw_plan))
 AND z.outer_bytes=raw_fee AND z.approved_until>clock_timestamp() FOR SHARE;
 SELECT * INTO STRICT ip FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 z WHERE (z.plan_ref,z.plan_digest,z.plan_bytes)=(p.plan_ref,p.inner_digest,raw_plan);
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_fee_current_recipient_approval_v1 z WHERE (z.plan_ref,z.outer_digest,z.proof_bytes,z.proof_digest,z.signer_ref,z.signer_key_digest,z.signature_bytes)=(p.plan_ref,p.outer_digest,raw_current,sha256(raw_current),current_signer,current_key,current_signature)
 AND z.approved_until>clock_timestamp() FOR SHARE;
 d:=convert_from(raw_plan,'UTF8')::jsonb;q:=convert_from(a.proof_bytes,'UTF8')::jsonb;
 IF (p.outer_owner_key_digest,p.outer_policy_key_digest,sha256(p.outer_owner_signature),sha256(p.outer_policy_signature)) IS DISTINCT FROM (owner_key,policy_key,outer_owner_signature_hash,outer_policy_signature_hash)
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_plan_authority z WHERE (z.plan_ref,z.plan_digest,z.owner_signer_ref,z.policy_signer_ref,z.owner_key_digest,z.policy_key_digest,sha256(z.owner_signature),sha256(z.policy_signature))=(p.plan_ref,p.inner_digest,owner_signer,policy_signer,owner_key,policy_key,owner_signature_hash,policy_signature_hash))
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_checkpoint z WHERE (z.checkpoint_ref,z.release_ref,z.release_epoch,z.symbol,z.independent_signer_ref,z.signer_public_key_digest,z.signed_manifest_digest,sha256(z.signature_bytes))=(ip.checkpoint_ref,rel,ep,book,checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash))
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_terms z WHERE z.terms_digest=decode((convert_from(p.outer_bytes,'UTF8')::jsonb)->>'takerTermsSha256','hex') AND sha256(z.signature)=taker_terms_signature_hash)
 THEN RAISE EXCEPTION 'exact original independently admitted owner/policy/checkpoint proof mismatch' USING ERRCODE='P8701';END IF;
 IF (q->>'version',q->>'lane',q->>'signerRef',q->>'outerPlanSha256',q->>'innerPlanSha256',q->>'releaseRef',q->>'releaseEpoch',q->>'symbol',q->>'writerId',q->>'writerGeneration',q->>'leaseSha256',
 q->>'checkpointRef',q->>'sourceSequence',q->>'bookSequence',q->>'sourceSha256',q->>'bookSha256')
 IS DISTINCT FROM ('1','STOCK_FEE_V1',a.signer_ref,encode(p.outer_digest,'hex'),encode(p.inner_digest,'hex'),rel,ep::text,book,writer,gen::text,encode(lease_hash,'hex'),d->>'checkpointRef',d->>'checkpointSequence',d->>'bookSequence',d->>'sourceHeadSha256',d->>'bookHeadSha256')
 OR jsonb_typeof(q->'recipients') IS DISTINCT FROM 'array' OR jsonb_array_length(q->'recipients') NOT BETWEEN 1 AND 130
 OR coalesce(q->>'observedUnix','') !~ '^[1-9][0-9]{0,11}$' OR coalesce(q->>'expiresUnix','') !~ '^[1-9][0-9]{0,11}$'
 OR current_key IN(p.outer_owner_key_digest,p.outer_policy_key_digest)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_legs l WHERE l.plan_ref=p.plan_ref AND l.maker_key_digest=current_key)
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_approvals l WHERE l.plan_ref=p.plan_ref AND (l.maker_key_digest=current_key OR l.maker_signer_ref=current_signer))
 THEN RAISE EXCEPTION 'current recipient proof differs from actual independently admitted plan/role' USING ERRCODE='P8701';END IF;
 curr_exp:=(q->>'expiresUnix')::bigint;
 IF (q->>'observedUnix')::bigint<(d->>'observedUnix')::bigint OR (q->>'observedUnix')::bigint>extract(epoch FROM clock_timestamp())
 OR curr_exp<=extract(epoch FROM clock_timestamp()) OR curr_exp>(d->>'expiresUnix')::bigint OR curr_exp>extract(epoch FROM a.approved_until)
 THEN RAISE EXCEPTION 'current recipient proof expired or outside actual plan' USING ERRCODE='P8701';END IF;
 SELECT * INTO c FROM bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 z WHERE z.plan_ref=p.plan_ref;
 IF FOUND THEN
  IF (c.outer_digest,c.proof_digest) IS DISTINCT FROM (a.outer_digest,a.proof_digest) THEN RAISE EXCEPTION 'original current recipient proof conflict' USING ERRCODE='P8701';END IF;
  SELECT o.outcome_bytes INTO STRICT result FROM bitdx_v2_authority.atomic_fee_v1_outcomes o JOIN bitdx_v2_authority.atomic_fee_v1_witness w USING(plan_ref)
  WHERE (o.plan_ref,o.outer_digest,o.tx_id)=(p.plan_ref,p.outer_digest,c.tx_id)
  AND (w.outer_digest,w.outcome_digest,w.tx_id)=(o.outer_digest,o.outcome_digest,o.tx_id)
  AND o.outcome_digest=sha256(o.outcome_bytes) AND w.conservation_digest=sha256(w.conservation_bytes)
  AND (convert_from(w.conservation_bytes,'UTF8')::jsonb)->>'currentRecipientProofSha256'=encode(a.proof_digest,'hex');
  RETURN result;
 END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_outcomes z WHERE z.plan_ref=p.plan_ref)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_mode_identity_fence_v3 z WHERE z.order_id=p.order_id)
 THEN RAISE EXCEPTION 'existing native economic identity cannot acquire new current recipient proof' USING ERRCODE='P8701';END IF;
 INSERT INTO bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 VALUES(p.plan_ref,p.outer_digest,a.proof_digest,pg_current_xact_id());
 result:=bitdx_v2_authority.execute_atomic_fee_owner_mode_v1(rel,ep,book,writer,gen,lease_hash,raw_plan,owner_signer,policy_signer,owner_key,policy_key,owner_signature_hash,policy_signature_hash,
 maker_proofs_raw,checkpoint_signer,checkpoint_key,checkpoint_manifest_hash,checkpoint_signature_hash,raw_fee,outer_owner_signature_hash,outer_policy_signature_hash,taker_terms_signature_hash,fee_maker_proofs_raw);
 RETURN result;
END $execute$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.execute_atomic_fee_owner_mode_current_v1(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.check_atomic_fee_current_recipient_commit_v1() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE a bitdx_v2_authority.atomic_fee_current_recipient_approval_v1%ROWTYPE;p bitdx_v2_authority.atomic_fee_v1_plan%ROWTYPE;
 q jsonb;w bitdx_v2_authority.atomic_fee_v1_witness%ROWTYPE;doc jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v3_fee_atomic_executor' OR NEW.tx_id<>pg_current_xact_id() THEN RAISE EXCEPTION 'current recipient proof transaction mismatch' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_fee_current_recipient_approval_v1 WHERE (plan_ref,outer_digest,proof_digest)=(NEW.plan_ref,NEW.outer_digest,NEW.proof_digest) AND approved_until>clock_timestamp();
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_fee_v1_plan WHERE (plan_ref,outer_digest)=(a.plan_ref,a.outer_digest) AND approved_until>clock_timestamp();
 q:=convert_from(a.proof_bytes,'UTF8')::jsonb;
 SELECT z.* INTO STRICT w FROM bitdx_v2_authority.atomic_fee_v1_witness z JOIN bitdx_v2_authority.atomic_fee_v1_outcomes o USING(plan_ref)
 WHERE (z.plan_ref,z.outer_digest,z.tx_id)=(p.plan_ref,p.outer_digest,NEW.tx_id) AND (z.outer_digest,z.outcome_digest,z.tx_id)=(o.outer_digest,o.outcome_digest,o.tx_id);
 doc:=convert_from(w.conservation_bytes,'UTF8')::jsonb;
 IF (q->>'expiresUnix')::bigint<=extract(epoch FROM clock_timestamp()) OR
 (doc->>'currentRecipientProofVersion',decode(doc->>'currentRecipientProofBytes','base64'),doc->>'currentRecipientProofSha256',doc->>'currentRecipientSignerRef',doc->>'currentRecipientSignerKeySha256',decode(doc->>'currentRecipientSignature','base64'))
 IS DISTINCT FROM ('1',a.proof_bytes,encode(a.proof_digest,'hex'),a.signer_ref,encode(a.signer_key_digest,'hex'),a.signature_bytes)
 OR doc->'recipientHeads' IS DISTINCT FROM (SELECT coalesce(jsonb_agg(jsonb_build_object('recipient',r-ARRAY['creditedRaw','termsSha256s'],'creditedRaw',r->>'creditedRaw') ORDER BY r->>'recipientId'),'[]'::jsonb) FROM jsonb_array_elements(q->'recipients') r)
 THEN RAISE EXCEPTION 'current recipient authority/actual original witness no longer exact' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $commit$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_atomic_fee_current_recipient_commit_v1() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER atomic_fee_current_recipient_commit AFTER INSERT ON bitdx_v2_authority.atomic_fee_current_recipient_consumption_v1 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_atomic_fee_current_recipient_commit_v1();
COMMIT;
