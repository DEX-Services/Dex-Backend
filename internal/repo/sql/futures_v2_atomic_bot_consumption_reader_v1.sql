-- Additive read-only native bot consumption proof. After the actual
-- e5ac6063 opening and 5f5ce3e3 OPEN/CANCEL global namespace migrations.
-- No role creation, grants, data population, executor changes or mounting.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
-- Separate independently admitted reader scope. Lease rotation or a different
-- local bot plan requires a new protected approval, not an inferred grant.
CREATE TABLE bitdx_v2_authority.atomic_v3_bot_consumption_read_approval(
 approval_ref text PRIMARY KEY CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 bot_id text NOT NULL CHECK(bot_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 account_id text NOT NULL CHECK(account_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 spec_digest bytea NOT NULL CHECK(octet_length(spec_digest)=32),local_plan_digest bytea NOT NULL CHECK(octet_length(local_plan_digest)=32),
 independent_read_approval_ref text NOT NULL CHECK(independent_read_approval_ref<>'' AND length(independent_read_approval_ref)<=120),
 expires_at timestamptz NOT NULL,active boolean NOT NULL,
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_v3_scope
);
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_v3_bot_consumption_read_approval FROM PUBLIC;

-- A scoped native read returns only a positive actual consumed lineage.
-- Any absence/mismatch is one refusal, never a negative "no effect" proof.
-- No raw lease token, private key, grant bytes or signatures leave this reader.
CREATE FUNCTION bitdx_v2_authority.read_atomic_v3_bot_consumption_v1(
 rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,
 approval text,bot text,own text,spec_hash bytea,local_hash bytea,
 operation text,issuer text,native_nonce text,native_grant text,plan_hash bytea,grant_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 a bitdx_v2_authority.atomic_v3_bot_consumption_read_approval%ROWTYPE;
 g bitdx_v2_authority.atomic_v3_bot_global_grant%ROWTYPE;
 gc bitdx_v2_authority.atomic_v3_bot_global_consumption%ROWTYPE;
 p bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 pa bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE;
 og bitdx_v2_authority.atomic_v3_bot_grant_intake%ROWTYPE;
 oc bitdx_v2_authority.atomic_v3_bot_grant_consumption%ROWTYPE;
 o bitdx_v2_authority.atomic_v3_outcomes%ROWTYPE;
 w bitdx_v2_authority.atomic_v3_witness%ROWTYPE;
 xp bitdx_v2_authority.atomic_v3_exit_intake%ROWTYPE;
 xg bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake%ROWTYPE;
 xc bitdx_v2_authority.atomic_v3_bot_cancel_consumption%ROWTYPE;
 xo bitdx_v2_authority.atomic_v3_exit_receipts%ROWTYPE;
 xw bitdx_v2_authority.atomic_v3_exit_witness%ROWTYPE;
 original_grant jsonb; key_ref text; key_digest bytea;
 open_plan text:='';open_grant text:='';open_outcome text:='';
 out_hash bytea; tx xid8; pre_s bigint;pre_b bigint;post_s bigint;post_b bigint;
 pre_sd bytea;pre_bd bytea;post_sd bytea;post_bd bytea;
 current_book bytea;current_source bytea;
BEGIN
 IF session_user<>'bitdx_futures_v2_atomic_bot_consumption_reader'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR operation IS NULL OR operation NOT IN('OPEN','CANCEL')
 OR lease_hash IS NULL OR octet_length(lease_hash)<>32
 OR spec_hash IS NULL OR octet_length(spec_hash)<>32 OR local_hash IS NULL OR octet_length(local_hash)<>32
 OR plan_hash IS NULL OR octet_length(plan_hash)<>32 OR grant_hash IS NULL OR octet_length(grant_hash)<>32
 OR approval IS NULL OR approval !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 OR bot IS NULL OR bot !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 OR own IS NULL OR own !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 OR issuer IS NULL OR issuer !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 OR native_nonce IS NULL OR native_nonce !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 OR native_grant IS NULL OR native_grant !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
 THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO s FROM bitdx_v2_authority.atomic_v3_scope z WHERE
 (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp();
 IF NOT FOUND OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=book AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.atomic_v3_bot_consumption_read_approval z WHERE
 (z.approval_ref,z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.lease_digest,z.bot_id,z.account_id,z.spec_digest,z.local_plan_digest)
 =(approval,rel,ep,book,writer,gen,lease_hash,bot,own,spec_hash,local_hash)
 AND z.active AND z.expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO g FROM bitdx_v2_authority.atomic_v3_bot_global_grant z WHERE
 (z.issuer_ref,z.nonce,z.grant_ref,z.grant_kind,z.plan_digest,z.evidence_digest)=(issuer,native_nonce,native_grant,operation,plan_hash,grant_hash);
 IF NOT FOUND THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO gc FROM bitdx_v2_authority.atomic_v3_bot_global_consumption z WHERE
 (z.issuer_ref,z.nonce,z.grant_ref,z.grant_kind,z.action_key,z.plan_digest,z.evidence_digest)=(g.issuer_ref,g.nonce,g.grant_ref,g.grant_kind,g.action_key,g.plan_digest,g.evidence_digest);
 IF NOT FOUND THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
 IF operation='OPEN' THEN
  SELECT * INTO STRICT p FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_ref=g.action_key;
  SELECT * INTO STRICT pa FROM bitdx_v2_authority.atomic_v3_plan_authority WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT og FROM bitdx_v2_authority.atomic_v3_bot_grant_intake WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT oc FROM bitdx_v2_authority.atomic_v3_bot_grant_consumption WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_v3_outcomes WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_v3_witness WHERE plan_ref=p.plan_ref;
  IF (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.plan_digest,sha256(p.plan_bytes))
      IS DISTINCT FROM (rel,ep,book,own,plan_hash,plan_hash)
   OR pa.actor_kind<>'BOT' OR pa.plan_digest<>plan_hash
   OR (og.issuer_ref,og.nonce,og.grant_ref,og.plan_digest,og.evidence_digest,og.bot_id,og.account_id,og.bot_spec_digest,og.local_bot_plan_digest)
      IS DISTINCT FROM (issuer,native_nonce,native_grant,plan_hash,grant_hash,bot,own,spec_hash,local_hash)
   OR (oc.issuer_ref,oc.nonce,oc.grant_ref,oc.plan_digest,oc.evidence_digest,oc.outcome_digest,oc.tx_id)
      IS DISTINCT FROM (issuer,native_nonce,native_grant,plan_hash,grant_hash,gc.outcome_digest,gc.tx_id)
   OR (o.plan_digest,o.outcome_digest,o.tx_id,o.order_id,sha256(o.outcome_bytes))
      IS DISTINCT FROM (plan_hash,gc.outcome_digest,gc.tx_id,p.order_id,gc.outcome_digest)
   OR (w.plan_digest,w.outcome_digest,w.tx_id,w.post_source_digest,w.post_book_digest)
      IS DISTINCT FROM (plan_hash,gc.outcome_digest,gc.tx_id,sha256(w.post_source_bytes),sha256(w.post_book_bytes))
   OR og.evidence_digest<>sha256(convert_to('BITDX_FUTURES_V3_BOT_GRANT_V1'||chr(10),'UTF8')||og.grant_bytes||og.signature_bytes)
   THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
  original_grant:=convert_from(og.grant_bytes,'UTF8')::jsonb;
  key_ref:=og.issuer_key_ref;key_digest:=og.issuer_key_digest;
  out_hash:=o.outcome_digest;tx:=o.tx_id;pre_s:=w.pre_source_seq;pre_b:=w.pre_book_seq;
  post_s:=w.post_source_seq;post_b:=w.post_book_seq;pre_sd:=w.pre_source_digest;pre_bd:=w.pre_book_digest;
  post_sd:=w.post_source_digest;post_bd:=w.post_book_digest;
 ELSE
  SELECT * INTO STRICT xp FROM bitdx_v2_authority.atomic_v3_exit_intake WHERE action_ref=g.action_key;
  SELECT * INTO STRICT xg FROM bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake WHERE action_ref=xp.action_ref;
  SELECT * INTO STRICT xc FROM bitdx_v2_authority.atomic_v3_bot_cancel_consumption WHERE action_ref=xp.action_ref;
  SELECT * INTO STRICT xo FROM bitdx_v2_authority.atomic_v3_exit_receipts WHERE action_ref=xp.action_ref;
  SELECT * INTO STRICT xw FROM bitdx_v2_authority.atomic_v3_exit_witness WHERE action_ref=xp.action_ref;
  SELECT * INTO STRICT p FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_ref=xg.opening_plan_ref;
  IF (xp.release_ref,xp.release_epoch,xp.symbol,xp.plan_digest,sha256(xp.plan_bytes),xp.actor_kind,xp.kind)
      IS DISTINCT FROM (rel,ep,book,plan_hash,plan_hash,'BOT_CANCEL','CANCEL')
   OR (xg.issuer_ref,xg.nonce,xg.grant_ref,xg.plan_digest,xg.evidence_digest,xg.bot_id,xg.account_id,xg.bot_spec_digest,xg.local_bot_plan_digest)
      IS DISTINCT FROM (issuer,native_nonce,native_grant,plan_hash,grant_hash,bot,own,spec_hash,local_hash)
   OR (xc.issuer_ref,xc.nonce,xc.grant_ref,xc.plan_digest,xc.evidence_digest,xc.receipt_digest,xc.tx_id)
      IS DISTINCT FROM (issuer,native_nonce,native_grant,plan_hash,grant_hash,gc.outcome_digest,gc.tx_id)
   OR (xo.plan_digest,xo.receipt_digest,xo.tx_id,xo.kind,xo.effect_id,xo.cancel_order_id,sha256(xo.receipt_bytes))
      IS DISTINCT FROM (plan_hash,gc.outcome_digest,gc.tx_id,'CANCEL',xp.effect_id,p.order_id,gc.outcome_digest)
   OR (xw.plan_digest,xw.outcome_digest,xw.tx_id,xw.post_source_digest,xw.post_book_digest)
      IS DISTINCT FROM (plan_hash,gc.outcome_digest,gc.tx_id,sha256(xw.post_source_bytes),sha256(xw.post_book_bytes))
   OR xg.evidence_digest<>sha256(convert_to('BITDX_FUTURES_V3_BOT_CANCEL_GRANT_V1'||chr(10),'UTF8')||xg.grant_bytes||xg.signature_bytes)
   THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
  -- Existing exact protected original consumed opening lineage checker.
  PERFORM bitdx_v2_authority.check_atomic_v3_bot_cancel_lineage(xp,xg);
  original_grant:=convert_from(xg.grant_bytes,'UTF8')::jsonb;
  open_plan:=original_grant->>'openingPlanSha256';open_grant:=original_grant->>'openingGrantSha256';open_outcome:=original_grant->>'openingOutcomeSha256';
  key_ref:=xg.issuer_key_ref;key_digest:=xg.issuer_key_digest;
  out_hash:=xo.receipt_digest;tx:=xo.tx_id;pre_s:=xw.pre_source_seq;pre_b:=xw.pre_book_seq;
  post_s:=xw.post_source_seq;post_b:=xw.post_book_seq;pre_sd:=xw.pre_source_digest;pre_bd:=xw.pre_book_digest;
  post_sd:=xw.post_source_digest;post_bd:=xw.post_book_digest;
 END IF;
 IF (original_grant->>'botId',original_grant->>'ownerId',original_grant->>'botSpecSha256',original_grant->>'botPlanId',
     original_grant->>'issuerRef',original_grant->>'issuerKeyRef',original_grant->>'grantRef',original_grant->>'nonce',
     original_grant->>'clientId',original_grant->>'orderId',original_grant->>'symbol',original_grant->>'releaseRef',original_grant->>'releaseEpoch')
 IS DISTINCT FROM (bot,own,encode(spec_hash,'hex'),encode(local_hash,'hex'),issuer,key_ref,native_grant,native_nonce,
     p.client_order_id,p.order_id,book,rel,ep::text)
 OR s.source_seq<post_s OR s.book_seq<post_b OR post_s<>pre_s+1 OR post_b NOT BETWEEN pre_b AND pre_b+1
 THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
 current_book:=bitdx_v2_authority.atomic_v3_book_image(rel,ep,book,s.book_seq);
 current_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(current_book));
 IF least(s.approved_until,s.lease_expires_at,a.expires_at)<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701'; END IF;
 RETURN jsonb_build_object('version',1,'grantKind',operation,'readerApprovalRef',approval,
 'releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,'leaseSha256',encode(lease_hash,'hex'),
 'botId',bot,'ownerId',own,'botSpecSha256',encode(spec_hash,'hex'),'botPlanId',encode(local_hash,'hex'),
 'clientId',p.client_order_id,'orderId',p.order_id,'actionKey',g.action_key,'issuerRef',issuer,'issuerKeyRef',key_ref,'issuerKeySha256',encode(key_digest,'hex'),
 'grantRef',native_grant,'nonce',native_nonce,'grantEvidenceSha256',encode(grant_hash,'hex'),'planSha256',encode(plan_hash,'hex'),
 'outcomeSha256',encode(out_hash,'hex'),'nativeTxSha256',encode(sha256(convert_to(tx::text,'UTF8')),'hex'),
 'openingPlanSha256',open_plan,'openingGrantSha256',open_grant,'openingOutcomeSha256',open_outcome,
 'preSourceSequence',pre_s,'preBookSequence',pre_b,'preSourceSha256',encode(pre_sd,'hex'),'preBookSha256',encode(pre_bd,'hex'),
 'postSourceSequence',post_s,'postBookSequence',post_b,'postSourceSha256',encode(post_sd,'hex'),'postBookSha256',encode(post_bd,'hex'),
 'currentSourceSequence',s.source_seq,'currentBookSequence',s.book_seq,'currentSourceSha256',encode(sha256(current_source),'hex'),'currentBookSha256',encode(sha256(current_book),'hex'));
EXCEPTION WHEN no_data_found OR too_many_rows THEN
 RAISE EXCEPTION 'dedicated bot consumption recovery unavailable' USING ERRCODE='P8701';
END $read$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_atomic_v3_bot_consumption_v1(text,bigint,text,text,bigint,bytea,text,text,text,bytea,bytea,text,text,text,text,bytea,bytea) FROM PUBLIC;
COMMIT;
