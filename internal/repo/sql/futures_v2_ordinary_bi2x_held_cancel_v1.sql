-- Optional owner-installed, held-only BI2X cancellation composition.
-- Install after shared held BI2X and canonical owned cancellation. Does not
-- issue approvals, role grants, mount routes, alter funds or switch trading.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.require_ordinary_bi2x_held_v1(
 rel text,ep bigint,book text,gen bigint,writer text,token bytea,checkpoint text,runtime bytea,checkpoint_key bytea,read_mode boolean)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $require$
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' OR read_mode IS NULL OR
  (read_mode AND session_user NOT IN('bitdx_futures_v2_bi2x_held_recovery','bitdx_futures_v2_bi2x_cancel_resolver')) OR
  (NOT read_mode AND session_user NOT IN('bitdx_futures_v2_bi2x_held_writer','bitdx_futures_v2_bi2x_cancel_executor'))
 THEN RAISE EXCEPTION 'explicit BI2X-only held role required' USING ERRCODE='P8701'; END IF;
 -- A revocation transaction must serialize with any held financial write.
 -- Recheck by database clock again below and on each deferred receipt guard.
 IF NOT read_mode THEN
   PERFORM 1 FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 q
    WHERE (q.release_ref,q.release_epoch,q.symbol,q.generation)=(rel,ep,book,gen)
      AND NOT q.revoked AND q.expires_at>clock_timestamp()
   FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'held BI2X consent expired or revoked' USING ERRCODE='P8701'; END IF;
 END IF;
 IF NOT EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
   JOIN bitdx_v2_authority.ordinary_close_allocation_proofs_v1 p USING(release_ref,release_epoch,symbol)
   JOIN bitdx_v2_authority.ordinary_close_pools_v1 c USING(release_ref,release_epoch,symbol)
   JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 u ON u.user_id=c.custody_user_id
      AND (u.release_ref,u.release_epoch)=(b.release_ref,b.release_epoch) AND u.custody_kind='ORDINARY_CLEARING'
   JOIN public.user_balances cash ON cash.user_id=c.custody_user_id AND cash.market_type='FUTURES'
   JOIN bitdx_v2_authority.ordinary_recovery_checkpoints_v1 anchor ON
    (anchor.release_ref,anchor.release_epoch,anchor.symbol,anchor.checkpoint_ref)=(b.release_ref,b.release_epoch,b.symbol,b.checkpoint_ref)
   CROSS JOIN LATERAL(SELECT k.checkpoint_ref,k.seq FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 k
    WHERE (k.release_ref,k.release_epoch,k.symbol)=(b.release_ref,b.release_epoch,b.symbol) ORDER BY k.seq DESC LIMIT 1) k
  WHERE (b.release_ref,b.release_epoch,b.symbol,b.generation,b.writer_id,b.writer_token_digest)=(rel,ep,book,gen,writer,token)
   AND NOT b.revoked AND b.approved_at<=clock_timestamp() AND b.expires_at>clock_timestamp()
   AND k.seq>=anchor.seq AND (checkpoint IS NULL OR checkpoint=k.checkpoint_ref)
   AND (runtime IS NULL OR runtime=b.runtime_digest) AND (checkpoint_key IS NULL OR checkpoint_key=b.checkpoint_pubkey_digest)
   AND p.active AND p.approved_until>clock_timestamp() AND (p.custody_user_id,p.approval_ref,p.funding_receipt_ref)=(b.custody_user_id,b.custody_approval_ref,b.funding_receipt_ref)
   AND (p.custody_user_id,p.funded_raw)=(c.custody_user_id,c.funded_raw) AND p.asset='BI2XUSD'
   AND cash."BI2XUSD"=c.principal_raw::numeric+c.surplus_raw AND cash."BI2XUSD_locked"=cash."BI2XUSD")
 THEN RAISE EXCEPTION 'current independent BI2X checkpoint, runtime or dedicated custody not verified' USING ERRCODE='P8701'; END IF;
END $require$;
-- Preserve the original held opening and recovery operation roles even if an
-- operator misgrants a function. Cancellation is a separate native entry.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1(
 rel text,ep bigint,book text,gen bigint,writer text,token bytea,checkpoint text,runtime bytea,
 op text,approval text,account text,client text,oid text,version_arg bigint,gate bytea,payload bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
DECLARE result jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v2_bi2x_held_writer'
 THEN RAISE EXCEPTION 'explicit BI2X held opening role required' USING ERRCODE='P8701'; END IF;
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
  OR runtime IS NULL OR octet_length(runtime)<>32 OR checkpoint IS NULL OR op IS NULL
 THEN RAISE EXCEPTION 'invalid explicitly held BI2X command' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,ep,book,gen,writer,token,checkpoint,runtime,NULL,false);
 IF op IN('admit','seal','prepare') THEN
  RETURN bitdx_v2_authority.dispatch_ordinary_owned_v1(rel,ep,book,gen,writer,token,op,approval,account,client,oid,version_arg,gate,payload);
 END IF;
 IF op NOT IN('execute','confirmOpening') OR approval IS NOT NULL OR account IS NOT NULL OR client IS NOT NULL
  OR version_arg IS NOT NULL OR gate IS NOT NULL OR oid IS NULL OR oid !~ '^book-[a-f0-9]{64}$'
  OR (op='execute') IS DISTINCT FROM (payload IS NOT NULL)
 THEN RAISE EXCEPTION 'unsupported BI2X held operation' USING ERRCODE='P8703'; END IF;
 IF op='execute' THEN
  PERFORM bitdx_v2_authority.apply_owned_opening_settlement_v1(rel,book,ep,gen,writer,'LIMIT_GTC',oid,payload,token);
 END IF;
 result:=bitdx_v2_authority.dispatch_ordinary_owned_v1(rel,ep,book,gen,writer,token,
  'confirmOpening',NULL,NULL,checkpoint,oid,NULL,NULL,NULL);
 RETURN result;
END $dispatch$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.read_ordinary_bi2x_held_v1(
 rel text,ep bigint,book text,writer text,gen bigint,token bytea,min_seq bigint,checkpoint text,runtime bytea,checkpoint_key bytea)
RETURNS TABLE(snapshot text,manifest bytea,signature bytea,sequence_no bigint,observed_at timestamptz,lease_until timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
BEGIN
 IF session_user<>'bitdx_futures_v2_bi2x_held_recovery'
 THEN RAISE EXCEPTION 'explicit BI2X held recovery role required' USING ERRCODE='P8701'; END IF;
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
  OR runtime IS NULL OR octet_length(runtime)<>32 OR checkpoint_key IS NULL OR octet_length(checkpoint_key)<>32
  OR checkpoint IS NULL THEN RAISE EXCEPTION 'held BI2X read needs independently verified pins' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,ep,book,gen,writer,token,checkpoint,runtime,checkpoint_key,true);
 RETURN QUERY SELECT * FROM bitdx_v2_authority.read_ordinary_recovery_snapshot_v1(rel,ep,book,writer,gen,token,min_seq,checkpoint);
END $read$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.ordinary_owned_cancel_v1(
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
 IF book='BI2X-BI2XUSD' AND
    ((apply AND session_user<>'bitdx_futures_v2_bi2x_cancel_executor') OR
    (NOT apply AND session_user<>'bitdx_futures_v2_bi2x_cancel_resolver'))
 THEN RAISE EXCEPTION 'BI2X cancel requires exact held-only authority' USING ERRCODE='P8701'; END IF;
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

CREATE FUNCTION bitdx_v2_authority.resolve_ordinary_bi2x_owned_cancel_v1(
 rel text,ep bigint,book text,gen bigint,writer text,lease_hash bytea,intent text,consent_hash bytea,payload bytea,
 checkpoint text,runtime bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $held$
BEGIN
 IF session_user<>'bitdx_futures_v2_bi2x_cancel_resolver' OR book IS DISTINCT FROM 'BI2X-BI2XUSD'
 THEN RAISE EXCEPTION 'only the scoped BI2X cancellation role is accepted' USING ERRCODE='P8701'; END IF;
 IF checkpoint IS NULL OR runtime IS NULL OR octet_length(runtime)<>32
 THEN RAISE EXCEPTION 'exact held BI2X checkpoint and runtime required' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,ep,book,gen,writer,lease_hash,checkpoint,runtime,NULL,true);
 RETURN bitdx_v2_authority.ordinary_owned_cancel_v1(rel,ep,book,gen,writer,lease_hash,intent,consent_hash,payload,false);
END $held$;

CREATE FUNCTION bitdx_v2_authority.execute_ordinary_bi2x_owned_cancel_v1(
 rel text,ep bigint,book text,gen bigint,writer text,lease_hash bytea,intent text,consent_hash bytea,payload bytea,
 checkpoint text,runtime bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $held$
BEGIN
 IF session_user<>'bitdx_futures_v2_bi2x_cancel_executor' OR book IS DISTINCT FROM 'BI2X-BI2XUSD'
 THEN RAISE EXCEPTION 'only the scoped BI2X cancellation role is accepted' USING ERRCODE='P8701'; END IF;
 IF checkpoint IS NULL OR runtime IS NULL OR octet_length(runtime)<>32
 THEN RAISE EXCEPTION 'exact held BI2X checkpoint and runtime required' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,ep,book,gen,writer,lease_hash,checkpoint,runtime,NULL,false);
 RETURN bitdx_v2_authority.ordinary_owned_cancel_v1(rel,ep,book,gen,writer,lease_hash,intent,consent_hash,payload,true);
END $held$;
REVOKE ALL ON FUNCTION
 bitdx_v2_authority.resolve_ordinary_bi2x_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,text,bytea),
 bitdx_v2_authority.execute_ordinary_bi2x_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,text,bytea) FROM PUBLIC;
COMMIT;
