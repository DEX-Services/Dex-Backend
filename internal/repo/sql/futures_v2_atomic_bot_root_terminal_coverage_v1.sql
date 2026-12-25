-- Additive stock V3 root-wide native terminal coverage data reader.
-- No current owned root proof is inferred from a local child digest.
-- Unlike per-roster readers, count ALL actual native bot grants for the
-- admitted bot/owner/release/symbol, including other spec digests and any
-- unconsumed intake. Extra/omitted/unknown/overflow refuses. An older
-- release or legacy route still needs its separate external worker/fence
-- proof. This is not permission to stop a worker, move funds or erase data.
-- No role creation/grants, data population, executor change or mount.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
CREATE TABLE bitdx_v2_authority.atomic_v3_bot_root_terminal_read_approval(
 approval_ref text PRIMARY KEY CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 bot_id text NOT NULL CHECK(bot_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 account_id text NOT NULL CHECK(account_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 spec_digest bytea NOT NULL CHECK(octet_length(spec_digest)=32),root_digest bytea NOT NULL CHECK(octet_length(root_digest)=32),
 root_roster jsonb NOT NULL CHECK(jsonb_typeof(root_roster)='array' AND jsonb_array_length(root_roster) BETWEEN 1 AND 1024 AND octet_length(root_roster::text)<=1048576),
 root_roster_digest bytea NOT NULL CHECK(root_roster_digest=sha256(convert_to(root_roster::text,'UTF8'))),
 independently_verified_complete_root_approval_ref text NOT NULL CHECK(independently_verified_complete_root_approval_ref<>'' AND length(independently_verified_complete_root_approval_ref)<=120),
 expires_at timestamptz NOT NULL,active boolean NOT NULL,
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_v3_scope
);
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_v3_bot_root_terminal_read_approval FROM PUBLIC;
CREATE TRIGGER atomic_v3_bot_root_terminal_read_approval_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_bot_root_terminal_read_approval FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_v3_bot_roster_read_approval();

CREATE FUNCTION bitdx_v2_authority.read_atomic_v3_bot_root_terminal_coverage_v1(
 rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,
 approval text,bot text,own text,spec_hash bytea,root_hash bytea,root_roster_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 a bitdx_v2_authority.atomic_v3_bot_root_terminal_read_approval%ROWTYPE;
 p bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 pa bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE;
 og bitdx_v2_authority.atomic_v3_bot_grant_intake%ROWTYPE;
 oc bitdx_v2_authority.atomic_v3_bot_grant_consumption%ROWTYPE;
 gc bitdx_v2_authority.atomic_v3_bot_global_consumption%ROWTYPE;
 o bitdx_v2_authority.atomic_v3_outcomes%ROWTYPE;
 w bitdx_v2_authority.atomic_v3_witness%ROWTYPE;
 ord bitdx_v2_authority.atomic_v3_orders%ROWTYPE;
 xp bitdx_v2_authority.atomic_v3_exit_intake%ROWTYPE;
 xg bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake%ROWTYPE;
 xc bitdx_v2_authority.atomic_v3_bot_cancel_consumption%ROWTYPE;
 xo bitdx_v2_authority.atomic_v3_exit_receipts%ROWTYPE;
 xw bitdx_v2_authority.atomic_v3_exit_witness%ROWTYPE;
 item jsonb; i jsonb; original jsonb; gdoc jsonb; rows jsonb:='[]'::jsonb;
 seen_orders text[]:=ARRAY[]::text[]; seen_plan text[]:=ARRAY[]::text[];
 total_open bigint; total_cancel bigint; proved_open int:=0; proved_cancel int:=0;
 current_book bytea; current_source bytea; out_doc jsonb;
 cancel_tx_hash text;
BEGIN
 IF session_user<>'bitdx_futures_v2_atomic_bot_root_coverage_reader'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR book NOT IN('ADA-BI2XUSD','AVAX-BI2XUSD','BTC-BI2XUSD','DOGE-BI2XUSD','ETH-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','TAO-BI2XUSD','XRP-BI2XUSD')
 OR lease_hash IS NULL OR octet_length(lease_hash)<>32 OR spec_hash IS NULL OR octet_length(spec_hash)<>32
 OR root_hash IS NULL OR octet_length(root_hash)<>32 OR root_roster_hash IS NULL OR octet_length(root_roster_hash)<>32
 THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE
 (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp();
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=book AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(rel,ep))
 THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_v3_bot_root_terminal_read_approval z WHERE
 (z.approval_ref,z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.lease_digest,z.bot_id,z.account_id,z.spec_digest,z.root_digest,z.root_roster_digest)
 =(approval,rel,ep,book,writer,gen,lease_hash,bot,own,spec_hash,root_hash,root_roster_hash)
 AND z.active AND z.expires_at>clock_timestamp();
 IF a.root_roster_digest<>sha256(convert_to(a.root_roster::text,'UTF8')) THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
 -- FULL qualifying native intake counts scoped by bot AND account AND
 -- release/symbol -- deliberately NOT spec/root, status or consumption.
 -- Any earlier spec, unconsumed intake, unaccounted original or overflow
 -- blocks rather than silently shrinking the root coverage claim.
 SELECT count(*) INTO total_open FROM
  (SELECT 1 FROM bitdx_v2_authority.atomic_v3_bot_grant_intake g JOIN bitdx_v2_authority.ordinary_mode_plan_intake_v3 q USING(plan_ref)
   WHERE (g.bot_id,g.account_id,q.release_ref,q.release_epoch,q.symbol)=(bot,own,rel,ep,book) LIMIT 1025) seen;
 SELECT count(*) INTO total_cancel FROM
  (SELECT 1 FROM bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake g JOIN bitdx_v2_authority.atomic_v3_exit_intake q USING(action_ref)
   WHERE (g.bot_id,g.account_id,q.release_ref,q.release_epoch,q.symbol)=(bot,own,rel,ep,book) LIMIT 1025) seen;
 IF total_open<>jsonb_array_length(a.root_roster) OR total_open<1 OR total_open>1024 OR total_cancel>total_open
 THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
 -- Canonical stock image functions themselves refuse persistent V6 Cross
 -- release scope after its migration. No dependency on an optional table
 -- before that migration, and no historical/current-lane substitution.
 current_book:=bitdx_v2_authority.atomic_v3_book_image(rel,ep,book,s.book_seq);
 current_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(current_book));
 FOR item IN SELECT value FROM jsonb_array_elements(a.root_roster) WITH ORDINALITY AS z(value,idx) ORDER BY idx LOOP
  IF jsonb_typeof(item)<>'object' OR (SELECT count(*) FROM jsonb_object_keys(item))<>10
   OR NOT (item ?& ARRAY['orderId','clientId','childPlanId','cycleBindingSha256','planSha256','grantEvidenceSha256','originalOutcomeSha256','cancelPlanSha256','cancelGrantEvidenceSha256','cancelReceiptSha256'])
   OR EXISTS(SELECT FROM jsonb_each(item) kv WHERE jsonb_typeof(kv.value)<>'string')
   OR coalesce(item->>'orderId','') !~ '^v2-[0-9a-f]{64}$'
   OR coalesce(item->>'clientId','') !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
   OR EXISTS(SELECT FROM unnest(ARRAY['childPlanId','cycleBindingSha256','planSha256','grantEvidenceSha256','originalOutcomeSha256']) AS keys(key) WHERE coalesce(item->>keys.key,'') !~ '^[0-9a-f]{64}$')
   OR NOT ((item->>'cancelPlanSha256'='' AND item->>'cancelGrantEvidenceSha256'='' AND item->>'cancelReceiptSha256'='') OR
           (item->>'cancelPlanSha256' ~ '^[0-9a-f]{64}$' AND item->>'cancelGrantEvidenceSha256' ~ '^[0-9a-f]{64}$' AND item->>'cancelReceiptSha256' ~ '^[0-9a-f]{64}$'))
   OR (item->>'orderId')=ANY(seen_orders) OR (item->>'planSha256')=ANY(seen_plan)
  THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
  seen_orders:=array_append(seen_orders,item->>'orderId');seen_plan:=array_append(seen_plan,item->>'planSha256');proved_open:=proved_open+1;
  SELECT * INTO STRICT p FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_digest=decode(item->>'planSha256','hex');
  SELECT * INTO STRICT pa FROM bitdx_v2_authority.atomic_v3_plan_authority WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT og FROM bitdx_v2_authority.atomic_v3_bot_grant_intake WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT oc FROM bitdx_v2_authority.atomic_v3_bot_grant_consumption WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT gc FROM bitdx_v2_authority.atomic_v3_bot_global_consumption z WHERE
   (z.issuer_ref,z.nonce,z.grant_ref,z.grant_kind,z.action_key,z.plan_digest,z.evidence_digest)=(og.issuer_ref,og.nonce,og.grant_ref,'OPEN',p.plan_ref,p.plan_digest,og.evidence_digest);
  SELECT * INTO STRICT o FROM bitdx_v2_authority.atomic_v3_outcomes WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT w FROM bitdx_v2_authority.atomic_v3_witness WHERE plan_ref=p.plan_ref;
  SELECT * INTO STRICT ord FROM bitdx_v2_authority.atomic_v3_orders WHERE order_id=p.order_id;
  gdoc:=convert_from(og.grant_bytes,'UTF8')::jsonb;
  i:=convert_from(p.plan_bytes,'UTF8')::jsonb->'intent';
  original:=convert_from(o.outcome_bytes,'UTF8')::jsonb;
  IF (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.order_id,sha256(p.plan_bytes)) IS DISTINCT FROM
      (rel,ep,book,own,item->>'clientId',item->>'orderId',p.plan_digest)
   OR pa.actor_kind<>'BOT' OR pa.plan_digest<>p.plan_digest
   OR (og.bot_id,og.account_id,og.bot_spec_digest,og.local_bot_plan_digest,og.plan_digest,og.evidence_digest)
      IS DISTINCT FROM (bot,own,spec_hash,decode(item->>'childPlanId','hex'),p.plan_digest,decode(item->>'grantEvidenceSha256','hex'))
   OR (gdoc->>'botId',gdoc->>'ownerId',gdoc->>'botSpecSha256',gdoc->>'botPlanId',gdoc->>'clientId',gdoc->>'orderId')
      IS DISTINCT FROM (bot,own,encode(spec_hash,'hex'),item->>'childPlanId',p.client_order_id,p.order_id)
   OR og.evidence_digest<>sha256(convert_to('BITDX_FUTURES_V3_BOT_GRANT_V1'||chr(10),'UTF8')||og.grant_bytes||og.signature_bytes)
   OR (oc.issuer_ref,oc.nonce,oc.grant_ref,oc.plan_digest,oc.evidence_digest,oc.outcome_digest,oc.tx_id)
      IS DISTINCT FROM (og.issuer_ref,og.nonce,og.grant_ref,p.plan_digest,og.evidence_digest,gc.outcome_digest,gc.tx_id)
   OR (o.plan_digest,o.outcome_digest,o.tx_id,o.order_id,sha256(o.outcome_bytes),o.outcome)
      IS DISTINCT FROM (p.plan_digest,gc.outcome_digest,gc.tx_id,p.order_id,decode(item->>'originalOutcomeSha256','hex'),'COMMITTED')
   OR o.outcome_digest<>decode(item->>'originalOutcomeSha256','hex')
   OR (w.plan_digest,w.outcome_digest,w.tx_id,w.post_source_digest,w.post_book_digest)
      IS DISTINCT FROM (p.plan_digest,gc.outcome_digest,gc.tx_id,sha256(w.post_source_bytes),sha256(w.post_book_bytes))
   OR (ord.plan_ref,ord.release_ref,ord.release_epoch,ord.symbol,ord.owner_id,ord.client_id)
      IS DISTINCT FROM (p.plan_ref,rel,ep,book,own,p.client_order_id)
   OR (i->>'orderId',i->>'clientId',i->>'ownerId',i->>'side',i->>'timeInForce',i->>'qtyRaw',i->>'leverage',i->>'limitPriceRaw',i->>'maxPriceRaw')
      IS DISTINCT FROM (ord.order_id,ord.client_id,ord.owner_id,ord.side,ord.time_in_force,ord.qty_raw::text,ord.leverage::text,ord.limit_raw::text,ord.max_price_raw::text)
   OR (i->>'policyRef',i->>'policySha256') IS DISTINCT FROM (ord.policy_ref,encode(ord.policy_digest,'hex'))
   OR i->>'marginMode' IS DISTINCT FROM 'ISOLATED' OR i->>'reduceOnly' IS DISTINCT FROM 'false'
   OR ord.state NOT IN('FILLED','CANCELED') OR ord.remaining_raw<>0 OR ord.risk_raw<>0 OR ord.fee_raw<>0
   OR ord.filled_raw::numeric+ord.canceled_raw<>ord.qty_raw
   OR s.source_seq<w.post_source_seq OR s.book_seq<w.post_book_seq
  THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
  cancel_tx_hash:='';
  IF (i->>'orderType',i->>'timeInForce',i->>'postOnly') IS NOT DISTINCT FROM ('LIMIT','GTC','true') THEN
   IF (original->>'filledRaw',original->>'canceledRaw',original->>'restingRaw') IS DISTINCT FROM ('0','0',ord.qty_raw::text)
   THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
   IF ord.state='FILLED' THEN
    IF ord.filled_raw<>ord.qty_raw OR ord.canceled_raw<>0 OR (item->>'cancelPlanSha256',item->>'cancelGrantEvidenceSha256',item->>'cancelReceiptSha256') IS DISTINCT FROM ('','','')
     OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts z WHERE z.cancel_order_id=ord.order_id)
    THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
   ELSE
    SELECT * INTO STRICT xo FROM bitdx_v2_authority.atomic_v3_exit_receipts WHERE kind='CANCEL' AND cancel_order_id=ord.order_id;
    SELECT * INTO STRICT xp FROM bitdx_v2_authority.atomic_v3_exit_intake WHERE action_ref=xo.action_ref;
    SELECT * INTO STRICT xg FROM bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake WHERE action_ref=xp.action_ref;
    SELECT * INTO STRICT xc FROM bitdx_v2_authority.atomic_v3_bot_cancel_consumption WHERE action_ref=xp.action_ref;
    SELECT * INTO STRICT gc FROM bitdx_v2_authority.atomic_v3_bot_global_consumption z WHERE
      (z.issuer_ref,z.nonce,z.grant_ref,z.grant_kind,z.action_key,z.plan_digest,z.evidence_digest)=(xg.issuer_ref,xg.nonce,xg.grant_ref,'CANCEL',xp.action_ref,xp.plan_digest,xg.evidence_digest);
    SELECT * INTO STRICT xw FROM bitdx_v2_authority.atomic_v3_exit_witness WHERE action_ref=xp.action_ref;
    IF (xp.release_ref,xp.release_epoch,xp.symbol,xp.actor_kind,xp.kind,sha256(xp.plan_bytes)) IS DISTINCT FROM (rel,ep,book,'BOT_CANCEL','CANCEL',xp.plan_digest)
     OR (xp.plan_digest,xg.evidence_digest,xo.receipt_digest) IS DISTINCT FROM
        (decode(item->>'cancelPlanSha256','hex'),decode(item->>'cancelGrantEvidenceSha256','hex'),decode(item->>'cancelReceiptSha256','hex'))
     OR (xg.opening_plan_ref,xg.bot_id,xg.account_id,xg.bot_spec_digest,xg.local_bot_plan_digest,xg.plan_digest)
        IS DISTINCT FROM (p.plan_ref,bot,own,spec_hash,og.local_bot_plan_digest,xp.plan_digest)
     OR (xc.issuer_ref,xc.nonce,xc.grant_ref,xc.plan_digest,xc.evidence_digest,xc.receipt_digest,xc.tx_id)
        IS DISTINCT FROM (xg.issuer_ref,xg.nonce,xg.grant_ref,xp.plan_digest,xg.evidence_digest,gc.outcome_digest,gc.tx_id)
     OR (xo.plan_digest,xo.effect_id,xo.receipt_digest,xo.tx_id,xo.qty_raw,xo.cancel_version_before,xo.cancel_version_after,sha256(xo.receipt_bytes))
        IS DISTINCT FROM (xp.plan_digest,xp.effect_id,gc.outcome_digest,gc.tx_id,ord.canceled_raw,ord.version-1,ord.version,gc.outcome_digest)
     OR (xw.plan_digest,xw.outcome_digest,xw.tx_id,xw.post_source_digest,xw.post_book_digest)
        IS DISTINCT FROM (xp.plan_digest,gc.outcome_digest,gc.tx_id,sha256(xw.post_source_bytes),sha256(xw.post_book_bytes))
     OR xg.evidence_digest<>sha256(convert_to('BITDX_FUTURES_V3_BOT_CANCEL_GRANT_V1'||chr(10),'UTF8')||xg.grant_bytes||xg.signature_bytes)
     OR ord.canceled_raw<=0 OR xw.post_source_seq<=w.post_source_seq OR xw.post_source_seq>s.source_seq OR xw.post_book_seq>s.book_seq
    THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
    PERFORM bitdx_v2_authority.check_atomic_v3_bot_cancel_lineage(xp,xg);
    proved_cancel:=proved_cancel+1;cancel_tx_hash:=encode(sha256(convert_to(xo.tx_id::text,'UTF8')),'hex');
   END IF;
  ELSIF (i->>'orderType',i->>'timeInForce',i->>'postOnly') IS NOT DISTINCT FROM ('MARKET','IOC','false') THEN
   IF (original->>'filledRaw',original->>'canceledRaw',original->>'restingRaw') IS DISTINCT FROM (ord.filled_raw::text,ord.canceled_raw::text,'0')
    OR jsonb_typeof(original->'fills') IS DISTINCT FROM 'array' OR ord.version<>1::bigint+jsonb_array_length(original->'fills')+CASE WHEN ord.canceled_raw>0 THEN 1 ELSE 0 END
    OR (item->>'cancelPlanSha256',item->>'cancelGrantEvidenceSha256',item->>'cancelReceiptSha256') IS DISTINCT FROM ('','','')
    OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts z WHERE z.cancel_order_id=ord.order_id)
   THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
  ELSE RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
  rows:=rows||jsonb_build_array(jsonb_build_object('scope',item,'state',ord.state,'orderType',i->>'orderType','side',ord.side,'priceRaw',ord.limit_raw,
   'maxPriceRaw',ord.max_price_raw,'leverage',ord.leverage,'qtyRaw',ord.qty_raw,'filledRaw',ord.filled_raw,'remainingRaw',ord.remaining_raw,
   'canceledRaw',ord.canceled_raw,'orderVersion',ord.version,'originalTxSha256',encode(sha256(convert_to(o.tx_id::text,'UTF8')),'hex'),'cancelTxSha256',cancel_tx_hash));
 END LOOP;
 IF proved_open<>total_open OR proved_cancel<>total_cancel OR least(s.approved_until,s.lease_expires_at,a.expires_at)<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
 out_doc:=jsonb_build_object('version',1,'readerApprovalRef',approval,'botId',bot,'ownerId',own,'botSpecSha256',encode(spec_hash,'hex'),
 'rootSha256',encode(root_hash,'hex'),'rootRosterSha256',encode(root_roster_hash,'hex'),'releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,
 'writerGeneration',gen,'leaseSha256',encode(lease_hash,'hex'),'currentSourceSequence',s.source_seq,'currentBookSequence',s.book_seq,
 'currentSourceSha256',encode(sha256(current_source),'hex'),'currentBookSha256',encode(sha256(current_book),'hex'),
 'readExpiresUnix',floor(extract(epoch FROM least(s.approved_until,s.lease_expires_at,a.expires_at)))::bigint,
 'openingCount',total_open,'cancelCount',total_cancel,'orders',rows);
 IF octet_length(out_doc::text)>2097152 OR least(s.approved_until,s.lease_expires_at,a.expires_at)<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701'; END IF;
 RETURN out_doc;
EXCEPTION WHEN no_data_found OR too_many_rows THEN
 RAISE EXCEPTION 'dedicated bot root terminal coverage unavailable' USING ERRCODE='P8701';
END $read$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_atomic_v3_bot_root_terminal_coverage_v1(text,bigint,text,text,bigint,bytea,text,text,text,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
