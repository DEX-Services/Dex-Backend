-- Optional wallet-owner read contract only. Depends on canonical ordinary
-- holds, opening and paired closes. Never auto-installed or granted at boot.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- Wallet locks alone do not prove an accepted/resting order. The separate
-- independently authorized placement producer must seal the exact ClientID
-- and owned reserve first. Missing records block recovery, not omit orders.
CREATE TABLE bitdx_v2_authority.ordinary_recovery_placements_v1 (
 order_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_order_holds_v1,
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL,
 account_id text NOT NULL, client_id text NOT NULL CHECK(client_id ~ '^[A-Za-z0-9._:-]{1,64}$'),
 reserve_effect_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_hold_receipts_v1,
 placement_evidence_ref text NOT NULL CHECK(placement_evidence_ref<>''),
 UNIQUE(release_ref,release_epoch,symbol,account_id,client_id),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_recovery_resolved_v1 (
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL, effect_id text NOT NULL,
 resolution_evidence_ref text NOT NULL CHECK(resolution_evidence_ref<>''),
 PRIMARY KEY(release_ref,release_epoch,symbol,effect_id),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_recovery_checkpoints_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL, symbol text NOT NULL, seq bigint NOT NULL CHECK(seq>0),
 checkpoint_ref text NOT NULL UNIQUE CHECK(checkpoint_ref<>''),
 signed_manifest bytea NOT NULL CHECK(octet_length(signed_manifest) BETWEEN 1 AND 8192),
 signature bytea NOT NULL CHECK(octet_length(signature)=64),
 PRIMARY KEY(release_ref,release_epoch,symbol,seq),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TRIGGER ordinary_recovery_placement_immutable_v1 BEFORE UPDATE OR DELETE
ON bitdx_v2_authority.ordinary_recovery_placements_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_recovery_resolution_immutable_v1 BEFORE UPDATE OR DELETE
ON bitdx_v2_authority.ordinary_recovery_resolved_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_recovery_checkpoint_immutable_v1 BEFORE UPDATE OR DELETE
ON bitdx_v2_authority.ordinary_recovery_checkpoints_v1 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Owner-only snapshot used by the independent signer and fenced reader. No
-- raw balances, proof refs, wallet IDs outside the requested market or tokens
-- are returned. Failure never substitutes an empty book.
CREATE FUNCTION bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(rel text,ep bigint,book text)
RETURNS text LANGUAGE plpgsql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $snapshot$
DECLARE orders jsonb; lots jsonb; effects jsonb; event_refs jsonb; unresolved bigint;
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 o
   LEFT JOIN bitdx_v2_authority.ordinary_recovery_placements_v1 p ON p.order_id=o.order_id
    AND p.release_ref=o.release_ref AND p.release_epoch=o.release_epoch AND p.symbol=o.symbol
    AND p.account_id=o.user_id AND p.reserve_effect_id=o.reserve_effect_id
   LEFT JOIN bitdx_v2_authority.ordinary_hold_intents_v1 i ON i.effect_id=o.reserve_effect_id
    AND i.release_ref=o.release_ref AND i.release_epoch=o.release_epoch AND i.symbol=o.symbol
    AND i.order_id=o.order_id AND i.user_id=o.user_id AND i.action='reserve'
    AND i.qty_raw=o.order_qty AND i.policy_id=o.policy_id AND i.side=o.side
   LEFT JOIN bitdx_v2_authority.ordinary_hold_receipts_v1 r ON r.effect_id=o.reserve_effect_id
    AND r.release_ref=o.release_ref AND r.release_epoch=o.release_epoch AND r.symbol=o.symbol
    AND r.user_id=o.user_id AND r.order_id=o.order_id AND r.command_digest=i.command_digest
   WHERE o.release_ref=rel AND o.release_epoch=ep AND o.symbol=book AND o.state='OPEN'
    AND (p.order_id IS NULL OR i.effect_id IS NULL OR r.effect_id IS NULL)) THEN
  RAISE EXCEPTION 'unsealed canonical resting order' USING ERRCODE='P8701';
 END IF;
 IF EXISTS(
  WITH owned_users AS (
   SELECT user_id FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE release_ref=rel AND release_epoch=ep AND symbol=book AND state='OPEN'
   UNION SELECT user_id FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE release_ref=rel AND release_epoch=ep AND symbol=book
  )
  SELECT FROM owned_users u
  LEFT JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 c ON c.user_id=u.user_id
   AND c.release_ref=rel AND c.release_epoch=ep AND c.custody_kind='TRADER'
  LEFT JOIN public.user_balances b ON b.user_id=u.user_id AND b.market_type='FUTURES'
  WHERE c.user_id IS NULL OR b.user_id IS NULL OR b."BI2XUSD"<b."BI2XUSD_locked"
    OR b."BI2XUSD_locked" <>
      (SELECT coalesce(sum(risk_raw::numeric+fee_raw+opening_raw),0) FROM bitdx_v2_authority.ordinary_order_holds_v1
       WHERE user_id=u.user_id AND state='OPEN')
      +(SELECT coalesce(sum(position_locked_raw),0) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id=u.user_id)
 ) THEN RAISE EXCEPTION 'active owned custody does not reconcile' USING ERRCODE='P8701'; END IF;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_position_holds_v1 l
   LEFT JOIN bitdx_v2_authority.ordinary_order_holds_v1 o ON o.order_id=l.origin_order_id
     AND o.user_id=l.user_id AND o.symbol=l.symbol AND o.release_ref=l.release_ref AND o.release_epoch=l.release_epoch
   LEFT JOIN bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r ON r.evidence_id=l.fill_evidence_id
     AND r.symbol=l.symbol AND r.release_ref=l.release_ref AND r.release_epoch=l.release_epoch
   WHERE l.release_ref=rel AND l.release_epoch=ep AND l.symbol=book AND (o.order_id IS NULL OR r.effect_id IS NULL))
 THEN RAISE EXCEPTION 'unreconciled owned position provenance' USING ERRCODE='P8701'; END IF;

 SELECT coalesce(jsonb_agg(x.row ORDER BY x.opened,x.id),'[]'::jsonb) INTO orders FROM (
  SELECT o.created_at opened,o.order_id id,jsonb_build_object('id',o.order_id,'account',o.user_id,'clientId',p.client_id,
    'side',o.side,'priceRaw',i.limit_raw,'qtyRaw',o.order_qty,'filledRaw',o.filled_qty,'leverage',i.leverage,
    'heldRaw',o.risk_raw::numeric+o.fee_raw+o.opening_raw,'createdNS',(extract(epoch FROM o.created_at)*1000000000)::bigint,
    'version',o.version) row
  FROM bitdx_v2_authority.ordinary_order_holds_v1 o
  JOIN bitdx_v2_authority.ordinary_recovery_placements_v1 p ON p.order_id=o.order_id
  JOIN bitdx_v2_authority.ordinary_hold_intents_v1 i ON i.effect_id=o.reserve_effect_id
  WHERE o.release_ref=rel AND o.release_epoch=ep AND o.symbol=book AND o.state='OPEN'
  ORDER BY o.created_at,o.order_id LIMIT 513) x;
 SELECT coalesce(jsonb_agg(x.row ORDER BY x.id),'[]'::jsonb) INTO lots FROM (
  SELECT l.lot_id id,jsonb_build_object('id',l.lot_id,'account',l.user_id,'side',o.side,'qtyRaw',l.qty_raw,
   'entryPriceRaw',l.entry_price_raw,'riskRaw',l.position_risk_raw,'feeRaw',l.position_fee_raw,'version',l.lot_version) row
  FROM bitdx_v2_authority.ordinary_position_holds_v1 l
   JOIN bitdx_v2_authority.ordinary_order_holds_v1 o ON o.order_id=l.origin_order_id
  WHERE l.release_ref=rel AND l.release_epoch=ep AND l.symbol=book ORDER BY l.lot_id LIMIT 1025) x;
 WITH committed AS (
  SELECT effect_id,receipt->>'kind' kind,command_digest FROM bitdx_v2_authority.ordinary_hold_receipts_v1
    WHERE release_ref=rel AND release_epoch=ep AND symbol=book
  UNION ALL SELECT effect_id,'opening',command_digest FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1
    WHERE release_ref=rel AND release_epoch=ep AND symbol=book
  UNION ALL SELECT effect_id,'closing',command_digest FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1
    WHERE release_ref=rel AND release_epoch=ep AND symbol=book
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',effect_id,'kind',kind,'digest',encode(command_digest,'hex')) ORDER BY effect_id),'[]'::jsonb)
 INTO effects FROM (SELECT * FROM committed ORDER BY effect_id LIMIT 2049) z;
 WITH attempted AS (
  SELECT effect_id FROM bitdx_v2_authority.ordinary_hold_intents_v1 WHERE release_ref=rel AND release_epoch=ep AND symbol=book
  UNION ALL SELECT effect_id FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 WHERE release_ref=rel AND release_epoch=ep AND symbol=book
  UNION ALL SELECT effect_id FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 WHERE release_ref=rel AND release_epoch=ep AND symbol=book
 )
 SELECT count(*) INTO unresolved FROM attempted t
 WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(effects) r WHERE r->>'id'=t.effect_id)
  AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_recovery_resolved_v1
   WHERE release_ref=rel AND release_epoch=ep AND symbol=book AND effect_id=t.effect_id);
 WITH events AS (
  SELECT effect_id,trade_id,candidate_digest FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1
    WHERE release_ref=rel AND release_epoch=ep AND symbol=book
  UNION ALL SELECT effect_id,trade_id,candidate_digest FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1
    WHERE release_ref=rel AND release_epoch=ep AND symbol=book
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('effectId',effect_id,'tradeId',trade_id,
   'candidateDigest',encode(candidate_digest,'hex')) ORDER BY effect_id),'[]'::jsonb)
 INTO event_refs FROM (SELECT * FROM events ORDER BY effect_id LIMIT 2049) z;
 IF jsonb_array_length(orders)>512 OR jsonb_array_length(lots)>1024 OR jsonb_array_length(effects)>2048
    OR jsonb_array_length(event_refs)>2048 OR unresolved<>0 THEN
  RAISE EXCEPTION 'bounded recovery or effect reconciliation not ready' USING ERRCODE='P8701';
 END IF;
 RETURN jsonb_build_object('symbol',book,'releaseRef',rel,'releaseEpoch',ep,'orders',orders,'positions',lots,'effects',effects,
  'outbox',event_refs,'custodyReconciled',true,'unresolvedEffects',unresolved)::text;
END $snapshot$;

CREATE FUNCTION bitdx_v2_authority.read_ordinary_recovery_snapshot_v1(
 rel text,ep bigint,book text,writer text,gen bigint,token_hash bytea,min_seq bigint,wanted text)
RETURNS TABLE(snapshot text,manifest bytea,signature bytea,sequence_no bigint, observed_at timestamptz, lease_until timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE permit bitdx_v2_authority.ordinary_hold_leases_v1%ROWTYPE;
 cp bitdx_v2_authority.ordinary_recovery_checkpoints_v1%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
    OR token_hash IS NULL OR octet_length(token_hash)<>32 OR min_seq IS NULL OR min_seq<1 THEN
   RAISE EXCEPTION 'invalid recovery request' USING ERRCODE='P8703'; END IF;
 SELECT * INTO permit FROM bitdx_v2_authority.ordinary_hold_leases_v1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book AND writer_id=writer AND generation=gen
   AND active AND token_digest=token_hash AND least(lease_expires_at,approved_until)>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'unverified current recovery fence' USING ERRCODE='P8701'; END IF;
 SELECT * INTO cp FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book ORDER BY seq DESC LIMIT 1;
 IF NOT FOUND OR cp.seq<min_seq OR cp.checkpoint_ref IS DISTINCT FROM wanted THEN
   RAISE EXCEPTION 'noncurrent recovery checkpoint' USING ERRCODE='P8701'; END IF;
 snapshot:=bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(rel,ep,book);
 observed_at:=clock_timestamp();
 lease_until:=least(permit.lease_expires_at,permit.approved_until);
 IF lease_until<=observed_at OR octet_length(snapshot)>1048576 THEN
   RAISE EXCEPTION 'expired or oversized recovery snapshot' USING ERRCODE='P8701'; END IF;
 manifest:=cp.signed_manifest;signature:=cp.signature;sequence_no:=cp.seq;
 RETURN NEXT;
END $read$;
REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_recovery_placements_v1,bitdx_v2_authority.ordinary_recovery_resolved_v1,
 bitdx_v2_authority.ordinary_recovery_checkpoints_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(text,bigint,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_ordinary_recovery_snapshot_v1(text,bigint,text,text,bigint,bytea,bigint,text) FROM PUBLIC;
COMMIT;
