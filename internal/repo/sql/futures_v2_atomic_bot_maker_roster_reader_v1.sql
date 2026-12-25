-- Source-only proposal: native positive closed stock V3 bot order roster.
-- Apply only after original OPEN/CANCEL global-consumption migrations and
-- after reviewing exact currently applied stock image/receipt schema.
-- No role creation, grant, population, executor change or mounting.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
CREATE TABLE bitdx_v2_authority.atomic_v3_bot_maker_roster_read_approval(
 approval_ref text PRIMARY KEY CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),
 lease_digest bytea NOT NULL CHECK(octet_length(lease_digest)=32),
 bot_id text NOT NULL CHECK(bot_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 account_id text NOT NULL CHECK(account_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 spec_digest bytea NOT NULL CHECK(octet_length(spec_digest)=32),
 root_digest bytea NOT NULL CHECK(octet_length(root_digest)=32),
 roster jsonb NOT NULL CHECK(jsonb_typeof(roster)='array' AND jsonb_array_length(roster) BETWEEN 1 AND 64 AND octet_length(roster::text)<=65536),
 roster_digest bytea NOT NULL CHECK(roster_digest=sha256(convert_to(roster::text,'UTF8'))),
 independent_read_approval_ref text NOT NULL CHECK(independent_read_approval_ref<>'' AND length(independent_read_approval_ref)<=120),
 expires_at timestamptz NOT NULL,active boolean NOT NULL,
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.atomic_v3_scope
);
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_v3_bot_maker_roster_read_approval FROM PUBLIC;
CREATE FUNCTION bitdx_v2_authority.guard_atomic_v3_bot_roster_read_approval()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR (to_jsonb(NEW)-'active') IS DISTINCT FROM (to_jsonb(OLD)-'active') OR (NEW.active AND NOT OLD.active)
 THEN RAISE EXCEPTION 'dedicated bot roster approval immutable except revocation' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER atomic_v3_bot_maker_roster_read_approval_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_v3_bot_maker_roster_read_approval FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_atomic_v3_bot_roster_read_approval();
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_atomic_v3_bot_roster_read_approval() FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.read_atomic_v3_bot_maker_roster_v1(
 rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea,
 approval text,bot text,own text,spec_hash bytea,root_hash bytea,roster_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE
 s bitdx_v2_authority.atomic_v3_scope%ROWTYPE;
 a bitdx_v2_authority.atomic_v3_bot_maker_roster_read_approval%ROWTYPE;
 p bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 pa bitdx_v2_authority.atomic_v3_plan_authority%ROWTYPE;
 og bitdx_v2_authority.atomic_v3_bot_grant_intake%ROWTYPE;
 oc bitdx_v2_authority.atomic_v3_bot_grant_consumption%ROWTYPE;
 gc bitdx_v2_authority.atomic_v3_bot_global_consumption%ROWTYPE;
 o bitdx_v2_authority.atomic_v3_outcomes%ROWTYPE;
 w bitdx_v2_authority.atomic_v3_witness%ROWTYPE;
 ord bitdx_v2_authority.atomic_v3_orders%ROWTYPE;
 tp bitdx_v2_authority.ordinary_mode_plan_intake_v3%ROWTYPE;
 t_o bitdx_v2_authority.atomic_v3_outcomes%ROWTYPE;
 tw bitdx_v2_authority.atomic_v3_witness%ROWTYPE;
 rec bitdx_v2_authority.atomic_v3_receipts%ROWTYPE;
 ex bitdx_v2_authority.atomic_v3_effect_approvals%ROWTYPE;
 xp bitdx_v2_authority.atomic_v3_exit_intake%ROWTYPE;
 xg bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake%ROWTYPE;
 xc bitdx_v2_authority.atomic_v3_bot_cancel_consumption%ROWTYPE;
 xo bitdx_v2_authority.atomic_v3_exit_receipts%ROWTYPE;
 xw bitdx_v2_authority.atomic_v3_exit_witness%ROWTYPE;
 item jsonb; d jsonb; i jsonb; original jsonb; gdoc jsonb;
 f jsonb; f_index bigint; fill_out jsonb; terminal jsonb; proof_rows jsonb:='[]'::jsonb;
 maker_rows jsonb; seen_orders text[]:=ARRAY[]::text[];
 effects_seen text[]:=ARRAY[]::text[]; trades_seen text[]:=ARRAY[]::text[];
 rem bigint; ver bigint; last_post_source bigint; last_post_book bigint; fcount integer; n integer:=0; total_fills integer:=0;
 current_book bytea; current_source bytea; out_doc jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v2_atomic_bot_maker_roster_reader'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR lease_hash IS NULL OR octet_length(lease_hash)<>32 OR spec_hash IS NULL OR octet_length(spec_hash)<>32
 OR root_hash IS NULL OR octet_length(root_hash)<>32 OR roster_hash IS NULL OR octet_length(roster_hash)<>32
 THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope z WHERE
 (z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp();
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 z WHERE z.symbol=book AND z.active AND least(z.approved_until,z.lease_expires_at)>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope z WHERE (z.release_ref,z.release_epoch)=(rel,ep))
 THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT a FROM bitdx_v2_authority.atomic_v3_bot_maker_roster_read_approval z WHERE
 (z.approval_ref,z.release_ref,z.release_epoch,z.symbol,z.writer_id,z.generation,z.lease_digest,z.bot_id,z.account_id,z.spec_digest,z.root_digest,z.roster_digest)
 =(approval,rel,ep,book,writer,gen,lease_hash,bot,own,spec_hash,root_hash,roster_hash)
 AND z.active AND z.expires_at>clock_timestamp();
 IF a.roster_digest<>sha256(convert_to(a.roster::text,'UTF8')) THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
 -- Build the real bounded current native source before enumerating receipts.
 current_book:=bitdx_v2_authority.atomic_v3_book_image(rel,ep,book,s.book_seq);
 current_source:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(current_book));
 FOR item IN SELECT value FROM jsonb_array_elements(a.roster) WITH ORDINALITY AS x(value,idx) ORDER BY idx LOOP
  n:=n+1;
  IF jsonb_typeof(item)<>'object' OR (SELECT count(*) FROM jsonb_object_keys(item))<>6
   OR NOT (item ?& ARRAY['orderId','clientId','childPlanId','cycleBindingSha256','planSha256','grantEvidenceSha256'])
   OR EXISTS(SELECT FROM jsonb_each(item) kv WHERE jsonb_typeof(kv.value)<>'string')
   OR coalesce(item->>'orderId','') !~ '^v2-[0-9a-f]{64}$'
   OR coalesce(item->>'clientId','') !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
   OR coalesce(item->>'childPlanId','') !~ '^[0-9a-f]{64}$'
   OR coalesce(item->>'cycleBindingSha256','') !~ '^[0-9a-f]{64}$'
   OR coalesce(item->>'planSha256','') !~ '^[0-9a-f]{64}$'
   OR coalesce(item->>'grantEvidenceSha256','') !~ '^[0-9a-f]{64}$'
   OR (item->>'orderId')=ANY(seen_orders)
  THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
  seen_orders:=array_append(seen_orders,item->>'orderId');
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
  d:=convert_from(p.plan_bytes,'UTF8')::jsonb;i:=d->'intent';
  original:=convert_from(o.outcome_bytes,'UTF8')::jsonb;
  IF (p.release_ref,p.release_epoch,p.symbol,p.account_id,p.client_order_id,p.order_id,sha256(p.plan_bytes))
    IS DISTINCT FROM (rel,ep,book,own,item->>'clientId',item->>'orderId',p.plan_digest)
   OR pa.actor_kind<>'BOT' OR pa.plan_digest<>p.plan_digest
   OR (og.bot_id,og.account_id,og.bot_spec_digest,og.local_bot_plan_digest,og.plan_digest,og.evidence_digest)
      IS DISTINCT FROM (bot,own,spec_hash,decode(item->>'childPlanId','hex'),p.plan_digest,decode(item->>'grantEvidenceSha256','hex'))
   OR (gdoc->>'botId',gdoc->>'ownerId',gdoc->>'botSpecSha256',gdoc->>'botPlanId',gdoc->>'clientId',gdoc->>'orderId') IS DISTINCT FROM
      (bot,own,encode(spec_hash,'hex'),item->>'childPlanId',p.client_order_id,p.order_id)
   OR og.evidence_digest<>sha256(convert_to('BITDX_FUTURES_V3_BOT_GRANT_V1'||chr(10),'UTF8')||og.grant_bytes||og.signature_bytes)
   OR (oc.issuer_ref,oc.nonce,oc.grant_ref,oc.plan_digest,oc.evidence_digest,oc.outcome_digest,oc.tx_id)
      IS DISTINCT FROM (og.issuer_ref,og.nonce,og.grant_ref,p.plan_digest,og.evidence_digest,gc.outcome_digest,gc.tx_id)
   OR (o.plan_digest,o.outcome_digest,o.tx_id,o.order_id,sha256(o.outcome_bytes),o.outcome)
      IS DISTINCT FROM (p.plan_digest,gc.outcome_digest,gc.tx_id,p.order_id,gc.outcome_digest,'COMMITTED')
   OR (w.plan_digest,w.outcome_digest,w.tx_id,w.post_source_digest,w.post_book_digest)
      IS DISTINCT FROM (p.plan_digest,gc.outcome_digest,gc.tx_id,sha256(w.post_source_bytes),sha256(w.post_book_bytes))
   OR (ord.plan_ref,ord.release_ref,ord.release_epoch,ord.symbol,ord.owner_id,ord.client_id) IS DISTINCT FROM
      (p.plan_ref,rel,ep,book,own,p.client_order_id)
   OR (i->>'orderId',i->>'clientId',i->>'ownerId',i->>'side',i->>'timeInForce',i->>'qtyRaw',i->>'leverage',i->>'limitPriceRaw',i->>'maxPriceRaw')
      IS DISTINCT FROM (ord.order_id,ord.client_id,ord.owner_id,ord.side,ord.time_in_force,ord.qty_raw::text,ord.leverage::text,ord.limit_raw::text,ord.max_price_raw::text)
   OR (i->>'policyRef',i->>'policySha256') IS DISTINCT FROM (ord.policy_ref,encode(ord.policy_digest,'hex'))
   OR i->>'marginMode' IS DISTINCT FROM 'ISOLATED' OR i->>'reduceOnly' IS DISTINCT FROM 'false'
   OR s.source_seq<w.post_source_seq OR s.book_seq<w.post_book_seq
  THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
  maker_rows:='[]'::jsonb;terminal:=jsonb_build_object('kind','NONE');rem:=ord.qty_raw;ver:=1;fcount:=0;last_post_source:=w.post_source_seq;last_post_book:=w.post_book_seq;
  IF (i->>'orderType',i->>'timeInForce',i->>'postOnly') IS NOT DISTINCT FROM ('LIMIT','GTC','true') THEN
   IF (original->>'filledRaw',original->>'canceledRaw',original->>'restingRaw') IS DISTINCT FROM ('0','0',ord.qty_raw::text)
   THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
   -- Only actual immutable committed receipt effects, never unconsumed approvals.
   -- Consecutive version and exact remaining quantity prove no missing maker
   -- effect within the original durable order's entire native lineage.
   FOR ex IN SELECT e.* FROM bitdx_v2_authority.atomic_v3_effect_approvals e
     JOIN bitdx_v2_authority.atomic_v3_receipts r USING(effect_id)
     WHERE e.maker_order_id=ord.order_id AND e.kind='execute' ORDER BY e.maker_version,e.effect_id LOOP
    fcount:=fcount+1;total_fills:=total_fills+1;
    IF fcount>64 OR total_fills>1024 OR rem<=0 OR ver=9223372036854775807
     OR (ex.maker_owner_id,ex.maker_version,ex.price_raw) IS DISTINCT FROM (own,ver,ord.limit_raw)
     OR ex.qty_raw<=0 OR ex.qty_raw>rem OR ex.effect_id=ANY(effects_seen) OR ex.trade_id=ANY(trades_seen)
    THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
    effects_seen:=array_append(effects_seen,ex.effect_id);trades_seen:=array_append(trades_seen,ex.trade_id);
    SELECT * INTO STRICT rec FROM bitdx_v2_authority.atomic_v3_receipts WHERE effect_id=ex.effect_id;
    SELECT * INTO STRICT tp FROM bitdx_v2_authority.ordinary_mode_plan_intake_v3 WHERE plan_ref=ex.plan_ref;
    SELECT * INTO STRICT t_o FROM bitdx_v2_authority.atomic_v3_outcomes WHERE plan_ref=tp.plan_ref;
    SELECT * INTO STRICT tw FROM bitdx_v2_authority.atomic_v3_witness WHERE plan_ref=tp.plan_ref;
    SELECT z.value,z.idx INTO STRICT f,f_index FROM jsonb_array_elements(convert_from(tp.plan_bytes,'UTF8')::jsonb->'fills')
      WITH ORDINALITY AS z(value,idx) WHERE z.value->'effect'->>'effectId'=ex.effect_id;
    fill_out:=convert_from(t_o.outcome_bytes,'UTF8')::jsonb->'fills'->(f_index::integer-1);
    IF (tp.release_ref,tp.release_epoch,tp.symbol,sha256(tp.plan_bytes)) IS DISTINCT FROM (rel,ep,book,tp.plan_digest)
     OR tp.order_id=ord.order_id OR t_o.outcome<>'COMMITTED'
     OR (rec.plan_ref,rec.plan_digest,rec.command_digest,rec.command_bytes,rec.receipt_digest,rec.tx_id,rec.writer_generation)
        IS DISTINCT FROM (tp.plan_ref,tp.plan_digest,ex.command_digest,ex.command_bytes,sha256(rec.receipt_bytes),t_o.tx_id,tp.generation)
     OR (t_o.plan_digest,t_o.order_id,t_o.outcome_digest,tw.plan_digest,tw.outcome_digest,tw.tx_id,tw.post_source_digest,tw.post_book_digest)
        IS DISTINCT FROM (tp.plan_digest,tp.order_id,sha256(t_o.outcome_bytes),tp.plan_digest,t_o.outcome_digest,t_o.tx_id,sha256(tw.post_source_bytes),sha256(tw.post_book_bytes))
     OR (f->>'makerOrderId',f->>'makerOwnerId',f->>'makerOrderVersion',f->>'makerAvailableQtyRaw',f->>'makerSide',f->>'priceRaw',f->>'qtyRaw',
         f->>'tradeId',f->>'evidenceId',f->'effect'->>'commandSha256')
        IS DISTINCT FROM (ord.order_id,own,ver::text,rem::text,ord.side,ord.limit_raw::text,ex.qty_raw::text,ex.trade_id,ex.evidence_id,encode(ex.command_digest,'hex'))
     OR (fill_out->'effect'->>'effectId',fill_out->'effect'->>'commandSha256',fill_out->>'receiptSha256',fill_out->>'qtyRaw')
        IS DISTINCT FROM (ex.effect_id,encode(ex.command_digest,'hex'),encode(rec.receipt_digest,'hex'),ex.qty_raw::text)
     OR decode(fill_out->>'receiptBytes','base64') IS DISTINCT FROM rec.receipt_bytes
     OR tw.post_source_seq<=last_post_source OR tw.post_book_seq<=last_post_book OR tw.post_source_seq>s.source_seq OR tw.post_book_seq>s.book_seq
    THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
    maker_rows:=maker_rows||jsonb_build_array(jsonb_build_object('planSha256',encode(tp.plan_digest,'hex'),
      'outcomeSha256',encode(t_o.outcome_digest,'hex'),'effectId',ex.effect_id,'tradeId',ex.trade_id,
      'receiptSha256',encode(rec.receipt_digest,'hex'),'nativeTxSha256',encode(sha256(convert_to(rec.tx_id::text,'UTF8')),'hex'),
      'versionBefore',ver,'versionAfter',ver+1,'availableQtyRaw',rem,'qtyRaw',ex.qty_raw,'priceRaw',ex.price_raw,
      'postSourceSequence',tw.post_source_seq,'postBookSequence',tw.post_book_seq,
      'postSourceSha256',encode(tw.post_source_digest,'hex'),'postBookSha256',encode(tw.post_book_digest,'hex')));
    rem:=rem-ex.qty_raw;ver:=ver+1;last_post_source:=tw.post_source_seq;last_post_book:=tw.post_book_seq;
   END LOOP;
   IF ord.filled_raw<>ord.qty_raw-rem THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
   IF ord.state='OPEN' THEN
    IF rem<=0 OR (ord.remaining_raw,ord.canceled_raw,ord.version) IS DISTINCT FROM (rem,0::bigint,ver)
    THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
   ELSIF ord.state='FILLED' THEN
    IF rem<>0 OR (ord.remaining_raw,ord.canceled_raw,ord.version) IS DISTINCT FROM (0::bigint,0::bigint,ver)
    THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
   ELSIF ord.state='CANCELED' THEN
    -- Exact actual separately authorized BOT_CANCEL only; an ordinary
    -- cancellation or absent receipt is never inferred to be bot terminal.
    SELECT * INTO STRICT xo FROM bitdx_v2_authority.atomic_v3_exit_receipts WHERE kind='CANCEL' AND cancel_order_id=ord.order_id;
    SELECT * INTO STRICT xp FROM bitdx_v2_authority.atomic_v3_exit_intake WHERE action_ref=xo.action_ref;
    SELECT * INTO STRICT xg FROM bitdx_v2_authority.atomic_v3_bot_cancel_grant_intake WHERE action_ref=xp.action_ref;
    SELECT * INTO STRICT xc FROM bitdx_v2_authority.atomic_v3_bot_cancel_consumption WHERE action_ref=xp.action_ref;
    SELECT * INTO STRICT gc FROM bitdx_v2_authority.atomic_v3_bot_global_consumption z WHERE
     (z.issuer_ref,z.nonce,z.grant_ref,z.grant_kind,z.action_key,z.plan_digest,z.evidence_digest)=(xg.issuer_ref,xg.nonce,xg.grant_ref,'CANCEL',xp.action_ref,xp.plan_digest,xg.evidence_digest);
    SELECT * INTO STRICT xw FROM bitdx_v2_authority.atomic_v3_exit_witness WHERE action_ref=xp.action_ref;
    IF rem<=0 OR ver=9223372036854775807 OR (ord.remaining_raw,ord.canceled_raw,ord.version) IS DISTINCT FROM (0::bigint,rem,ver+1)
     OR (xp.release_ref,xp.release_epoch,xp.symbol,xp.actor_kind,xp.kind,sha256(xp.plan_bytes)) IS DISTINCT FROM (rel,ep,book,'BOT_CANCEL','CANCEL',xp.plan_digest)
     OR (xg.opening_plan_ref,xg.bot_id,xg.account_id,xg.bot_spec_digest,xg.local_bot_plan_digest,xg.plan_digest)
        IS DISTINCT FROM (p.plan_ref,bot,own,spec_hash,og.local_bot_plan_digest,xp.plan_digest)
     OR (xc.issuer_ref,xc.nonce,xc.grant_ref,xc.plan_digest,xc.evidence_digest,xc.receipt_digest,xc.tx_id)
        IS DISTINCT FROM (xg.issuer_ref,xg.nonce,xg.grant_ref,xp.plan_digest,xg.evidence_digest,gc.outcome_digest,gc.tx_id)
     OR (xo.plan_digest,xo.effect_id,xo.receipt_digest,xo.tx_id,xo.qty_raw,xo.cancel_version_before,xo.cancel_version_after,sha256(xo.receipt_bytes))
        IS DISTINCT FROM (xp.plan_digest,xp.effect_id,gc.outcome_digest,gc.tx_id,rem,ver,ver+1,gc.outcome_digest)
     OR (xw.plan_digest,xw.outcome_digest,xw.tx_id,xw.post_source_digest,xw.post_book_digest)
        IS DISTINCT FROM (xp.plan_digest,gc.outcome_digest,gc.tx_id,sha256(xw.post_source_bytes),sha256(xw.post_book_bytes))
     OR xg.evidence_digest<>sha256(convert_to('BITDX_FUTURES_V3_BOT_CANCEL_GRANT_V1'||chr(10),'UTF8')||xg.grant_bytes||xg.signature_bytes)
     OR xw.post_source_seq<=last_post_source OR xw.post_book_seq<=last_post_book OR xw.post_source_seq>s.source_seq OR xw.post_book_seq>s.book_seq
    THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
    PERFORM bitdx_v2_authority.check_atomic_v3_bot_cancel_lineage(xp,xg);
    terminal:=jsonb_build_object('kind','BOT_CANCEL','planSha256',encode(xp.plan_digest,'hex'),'receiptSha256',encode(xo.receipt_digest,'hex'),
      'effectId',xo.effect_id,'nativeTxSha256',encode(sha256(convert_to(xo.tx_id::text,'UTF8')),'hex'),
      'grantEvidenceSha256',encode(xg.evidence_digest,'hex'),'versionBefore',ver,'versionAfter',ver+1,'qtyRaw',rem,
      'postSourceSequence',xw.post_source_seq,'postBookSequence',xw.post_book_seq,
      'postSourceSha256',encode(xw.post_source_digest,'hex'),'postBookSha256',encode(xw.post_book_digest,'hex'));
   ELSE RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
  ELSIF (i->>'orderType',i->>'timeInForce',i->>'postOnly') IS NOT DISTINCT FROM ('MARKET','IOC','false') THEN
   -- Immediate terminal is the actual original outcome only, never a
   -- later maker-fill inference. Full native original proof is required
   -- by downstream verifier before this record can authorize a transition.
   IF ord.state NOT IN('FILLED','CANCELED') OR ord.remaining_raw<>0 OR
     (original->>'filledRaw',original->>'canceledRaw',original->>'restingRaw') IS DISTINCT FROM (ord.filled_raw::text,ord.canceled_raw::text,'0')
     OR jsonb_typeof(original->'fills') IS DISTINCT FROM 'array'
     OR ord.version<>1::bigint+jsonb_array_length(original->'fills')+CASE WHEN ord.canceled_raw>0 THEN 1 ELSE 0 END
     OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_effect_approvals e JOIN bitdx_v2_authority.atomic_v3_receipts r USING(effect_id) WHERE e.maker_order_id=ord.order_id AND e.kind='execute')
     OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_exit_receipts x WHERE x.cancel_order_id=ord.order_id)
   THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
   terminal:=jsonb_build_object('kind','ORIGINAL_IOC','planSha256',encode(p.plan_digest,'hex'),'outcomeSha256',encode(o.outcome_digest,'hex'));
  ELSE RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
  proof_rows:=proof_rows||jsonb_build_array(jsonb_build_object('scope',item,'state',ord.state,'orderType',i->>'orderType','side',ord.side,'priceRaw',ord.limit_raw,
    'maxPriceRaw',ord.max_price_raw,'leverage',ord.leverage,'qtyRaw',ord.qty_raw,'filledRaw',ord.filled_raw,'remainingRaw',ord.remaining_raw,
    'canceledRaw',ord.canceled_raw,'orderVersion',ord.version,'originalOutcomeSha256',encode(o.outcome_digest,'hex'),
    'originalTxSha256',encode(sha256(convert_to(o.tx_id::text,'UTF8')),'hex'),'originalPostSourceSequence',w.post_source_seq,
    'originalPostBookSequence',w.post_book_seq,'originalPostSourceSha256',encode(w.post_source_digest,'hex'),'originalPostBookSha256',encode(w.post_book_digest,'hex'),
    'makerFills',maker_rows,'terminal',terminal));
 END LOOP;
 IF n<>jsonb_array_length(a.roster) OR least(s.approved_until,s.lease_expires_at,a.expires_at)<=clock_timestamp()
 THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
 out_doc:=jsonb_build_object('version',1,'readerApprovalRef',approval,'botId',bot,'ownerId',own,'botSpecSha256',encode(spec_hash,'hex'),
 'rootSha256',encode(root_hash,'hex'),'rosterSha256',encode(roster_hash,'hex'),'releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,
 'writerGeneration',gen,'leaseSha256',encode(lease_hash,'hex'),'currentSourceSequence',s.source_seq,'currentBookSequence',s.book_seq,
 'currentSourceSha256',encode(sha256(current_source),'hex'),'currentBookSha256',encode(sha256(current_book),'hex'),
 'readExpiresUnix',floor(extract(epoch FROM least(s.approved_until,s.lease_expires_at,a.expires_at)))::bigint,'orders',proof_rows);
 IF octet_length(out_doc::text)>1048576 THEN RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701'; END IF;
 RETURN out_doc;
EXCEPTION WHEN no_data_found OR too_many_rows THEN
 RAISE EXCEPTION 'dedicated bot roster unavailable' USING ERRCODE='P8701';
END $read$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_atomic_v3_bot_maker_roster_v1(text,bigint,text,text,bigint,bytea,text,text,text,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
