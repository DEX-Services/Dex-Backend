-- Additive Phase #4 native P&L proof preview, not an execution migration.
-- The only write is an append-only PROJECTION_ONLY audit. It is not a
-- settlement receipt, recovery effect, fund movement, outbox or V2 route.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_partial_preview_approvals_v2(
 effect_id text PRIMARY KEY CHECK(effect_id~'^partial-preview-[a-f0-9]{64}$'),
 release_ref text NOT NULL, release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 writer_id text NOT NULL CHECK(writer_id<>''), generation bigint NOT NULL CHECK(generation>0),
 token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 checkpoint_ref text NOT NULL CHECK(checkpoint_ref<>''), checkpoint_seq bigint NOT NULL CHECK(checkpoint_seq>0),
 manifest_digest bytea NOT NULL CHECK(octet_length(manifest_digest)=32),
 snapshot_digest bytea NOT NULL CHECK(octet_length(snapshot_digest)=32),
 runtime_digest bytea NOT NULL CHECK(octet_length(runtime_digest)=32),
 fee_policy_ref text NOT NULL CHECK(fee_policy_ref<>''),
 scope_signer_digest bytea NOT NULL CHECK(octet_length(scope_signer_digest)=32),
 command_digest bytea NOT NULL UNIQUE CHECK(octet_length(command_digest)=32),
 long_consent_ref text NOT NULL UNIQUE CHECK(long_consent_ref<>''),
 short_consent_ref text NOT NULL UNIQUE CHECK(short_consent_ref<>''),
 long_consent_digest bytea NOT NULL CHECK(octet_length(long_consent_digest)=32),
 short_consent_digest bytea NOT NULL CHECK(octet_length(short_consent_digest)=32),
 long_user_id text NOT NULL CHECK(long_user_id<>''), short_user_id text NOT NULL CHECK(short_user_id<>''),
 long_lot text NOT NULL CHECK(long_lot<>''), short_lot text NOT NULL CHECK(short_lot<>''),
 long_version bigint NOT NULL CHECK(long_version>0), short_version bigint NOT NULL CHECK(short_version>0),
 quantity_raw bigint NOT NULL CHECK(quantity_raw>0),
 long_limit_raw bigint NOT NULL CHECK(long_limit_raw>0), short_limit_raw bigint NOT NULL CHECK(short_limit_raw>0),
 price_raw bigint NOT NULL CHECK(price_raw>0), maker_side text NOT NULL CHECK(maker_side IN('LONG','SHORT')),
 approved_at timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 CHECK(expires_at>approved_at AND expires_at-approved_at<=interval '15 minutes'),
 CHECK(long_consent_ref<>short_consent_ref AND long_consent_digest<>short_consent_digest),
 CHECK(long_user_id<>short_user_id AND long_lot<>short_lot AND long_limit_raw<=price_raw AND price_raw<=short_limit_raw),
 CHECK(price_raw=CASE WHEN maker_side='LONG' THEN long_limit_raw ELSE short_limit_raw END),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
COMMENT ON TABLE bitdx_v2_authority.ordinary_partial_preview_approvals_v2 IS
 'Owner-only intake of separately verified signed consents and quote/runtime evidence; this migration includes no verifier for consent signatures, role grants or authority to execute.';
CREATE TABLE bitdx_v2_authority.ordinary_partial_preview_revocations_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_partial_preview_approvals_v2,
 revocation_ref text NOT NULL UNIQUE CHECK(revocation_ref<>''), observed_at timestamptz NOT NULL
);
CREATE TABLE bitdx_v2_authority.ordinary_partial_preview_audit_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_partial_preview_approvals_v2,
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 projected_at timestamptz NOT NULL,
 projection jsonb NOT NULL CHECK(projection->>'status'='PROJECTION_ONLY' AND projection->>'nativeEffect'='none')
);
CREATE TRIGGER partial_preview_approval_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_preview_approvals_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
-- Taking the exact approval lock closes the preview/revocation window.
CREATE FUNCTION bitdx_v2_authority.guard_ordinary_partial_preview_revocation_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $revoke$
BEGIN
 PERFORM 1 FROM bitdx_v2_authority.ordinary_partial_preview_approvals_v2 WHERE effect_id=NEW.effect_id FOR UPDATE;
 IF NOT FOUND OR NEW.observed_at>clock_timestamp() THEN
  RAISE EXCEPTION 'invalid partial preview revocation' USING ERRCODE='P8730';
 END IF;
 RETURN NEW;
END $revoke$;
CREATE TRIGGER partial_preview_revocation_fence_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_preview_revocations_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_partial_preview_revocation_v2();
CREATE TRIGGER partial_preview_revocation_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_preview_revocations_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER partial_preview_audit_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_preview_audit_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.exact_partial_value_v2(a numeric,b numeric,c numeric)
RETURNS bigint LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $exact$
DECLARE q numeric;
BEGIN
 IF a IS NULL OR b IS NULL OR c IS NULL OR a<0 OR b<0 OR c<=0
    OR trunc(a)<>a OR trunc(b)<>b OR trunc(c)<>c OR mod(a*b,c)<>0 THEN
  RAISE EXCEPTION 'partial preview requires exact atom arithmetic' USING ERRCODE='P8731';
 END IF;
 q:=div(a*b,c);
 IF q>9223372036854775807 THEN RAISE EXCEPTION 'partial preview atom overflow' USING ERRCODE='P8731'; END IF;
 RETURN q::bigint;
END $exact$;

CREATE FUNCTION bitdx_v2_authority.preview_ordinary_partial_leg_v2(
 lot bitdx_v2_authority.ordinary_position_holds_v1, owner_side text, q bigint, exit_notional bigint,
 total numeric, held numeric)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
DECLARE full_basis bigint; released_basis bigint; remaining_basis bigint; risk bigint; fee bigint; pnl numeric;
 remaining_risk bigint; remaining_fee bigint; next_total numeric; next_held numeric;
BEGIN
 IF owner_side IS NULL OR owner_side NOT IN('LONG','SHORT') OR q IS NULL OR q<=0 OR q>=lot.qty_raw OR exit_notional IS NULL OR exit_notional<=0 OR lot.lot_version>=9223372036854775807
    OR total<held OR held<lot.position_locked_raw THEN
  RAISE EXCEPTION 'partial preview needs a funded exact residual lot' USING ERRCODE='P8731'; END IF;
 full_basis:=bitdx_v2_authority.exact_partial_value_v2(lot.qty_raw,lot.entry_price_raw,10000000000);
 released_basis:=bitdx_v2_authority.exact_partial_value_v2(full_basis,q,lot.qty_raw);
 remaining_basis:=bitdx_v2_authority.exact_partial_value_v2(lot.qty_raw-q,lot.entry_price_raw,10000000000);
 risk:=bitdx_v2_authority.exact_partial_value_v2(lot.position_risk_raw,q,lot.qty_raw);
 fee:=bitdx_v2_authority.exact_partial_value_v2(lot.position_fee_raw,q,lot.qty_raw);
 remaining_risk:=lot.position_risk_raw-risk; remaining_fee:=lot.position_fee_raw-fee;
 IF full_basis<>lot.entry_notional_raw OR full_basis<>released_basis::numeric+remaining_basis OR released_basis<=0
    OR remaining_basis<=0 OR risk<=0 OR remaining_risk<=0 OR remaining_fee<0
    OR lot.position_locked_raw<>lot.position_risk_raw::numeric+lot.position_fee_raw THEN
  RAISE EXCEPTION 'partial preview basis or collateral does not reconcile' USING ERRCODE='P8731'; END IF;
 pnl:=CASE WHEN owner_side='LONG' THEN exit_notional::numeric-released_basis ELSE released_basis::numeric-exit_notional END;
 next_total:=total+pnl; next_held:=held-risk-fee;
 IF -pnl>risk OR next_held<0 OR next_total<next_held THEN
  RAISE EXCEPTION 'partial preview loss outside the released risk' USING ERRCODE='P8732'; END IF;
 RETURN jsonb_build_object(
  'lotId',lot.lot_id,'owner',lot.user_id,'entryPriceRaw',lot.entry_price_raw,
  'quantityBefore',lot.qty_raw,'quantityAfter',lot.qty_raw-q,'versionBefore',lot.lot_version,'versionAfter',lot.lot_version+1,
  'basisBefore',full_basis,'basisReleased',released_basis,'basisAfter',remaining_basis,
  'riskBefore',lot.position_risk_raw,'riskReleased',risk,'riskAfter',remaining_risk,
  'feeReserveBefore',lot.position_fee_raw,'feeReserveReleased',fee,'feeReserveAfter',remaining_fee,
  'pnl',pnl,'walletBefore',total,'walletAfter',next_total,'holdBefore',held,'holdAfter',next_held);
END $leg$;

CREATE FUNCTION bitdx_v2_authority.propose_ordinary_partial_projection_v2(
 effect text, rel text, ep bigint, book text, gen bigint, writer text, token bytea, command bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $plan$
DECLARE
 a bitdx_v2_authority.ordinary_partial_preview_approvals_v2%ROWTYPE;
 old bitdx_v2_authority.ordinary_partial_preview_audit_v2%ROWTYPE;
 cp bitdx_v2_authority.ordinary_recovery_checkpoints_v1%ROWTYPE;
 alloc bitdx_v2_authority.ordinary_close_allocation_proofs_v1%ROWTYPE;
 pool bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE;
 l bitdx_v2_authority.ordinary_position_holds_v1%ROWTYPE; s bitdx_v2_authority.ordinary_position_holds_v1%ROWTYPE;
 l_cash numeric; l_locked numeric; s_cash numeric; s_locked numeric; c_cash numeric; c_locked numeric;
 hold_sum numeric; receipt_principal numeric; receipt_surplus numeric; receipt_version bigint;
 notional bigint; lp jsonb; sp jsonb; projection jsonb; net numeric; new_principal numeric; new_surplus numeric; new_cash numeric;
 now_at timestamptz;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable'
  OR session_user<>'bitdx_futures_v2_bi2x_partial_previewer'
  OR book IS DISTINCT FROM 'BI2X-BI2XUSD' OR token IS NULL OR octet_length(token)<>32
  OR command IS NULL OR octet_length(command) NOT BETWEEN 1 AND 16384
 THEN RAISE EXCEPTION 'exact scoped partial preview required' USING ERRCODE='P8730'; END IF;
 -- Serialize on the existing exact lane without adding the new preview role
 -- to the mutation grants of either legacy or dedicated BI2X operations.
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_leases_v1 t
 WHERE (t.release_ref,t.release_epoch,t.symbol,t.generation,t.writer_id,t.token_digest)=(rel,ep,book,gen,writer,token)
  AND t.active AND least(t.lease_expires_at,t.approved_until)>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'partial preview writer fence is absent or stale' USING ERRCODE='P8730'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_partial_preview_approvals_v2 t
 WHERE t.effect_id=effect AND (t.release_ref,t.release_epoch,t.symbol,t.generation,t.writer_id,t.token_digest)=(rel,ep,book,gen,writer,token)
  AND t.command_digest=sha256(command) AND t.approved_at<=clock_timestamp() AND t.expires_at>clock_timestamp()
  AND NOT EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_partial_preview_revocations_v2 x WHERE x.effect_id=t.effect_id) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'partial preview has no independently staged exact approval' USING ERRCODE='P8730'; END IF;
 IF convert_from(command,'UTF8')::jsonb IS DISTINCT FROM jsonb_build_object(
  'kind','paired-partial-preview-v2','effectId',a.effect_id,'symbol',a.symbol,'scope','VOLUNTARY_ISOLATED_LIMIT_GTC_ZERO_EXACT',
  'longLot',a.long_lot,'longVersion',a.long_version,'shortLot',a.short_lot,'shortVersion',a.short_version,'quantityRaw',a.quantity_raw,'priceRaw',a.price_raw)
 THEN RAISE EXCEPTION 'partial preview bytes do not describe their approved pair' USING ERRCODE='P8730'; END IF;
 SELECT * INTO cp FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 k
 WHERE (k.release_ref,k.release_epoch,k.symbol)=(rel,ep,book) ORDER BY k.seq DESC LIMIT 1 FOR SHARE;
 IF NOT FOUND OR (cp.checkpoint_ref,cp.seq,sha256(cp.signed_manifest)) IS DISTINCT FROM
   (a.checkpoint_ref,a.checkpoint_seq,a.manifest_digest)
 THEN RAISE EXCEPTION 'partial preview checkpoint is not current' USING ERRCODE='P8730'; END IF;
 -- Approval intake must independently verify the stored signed manifest.
 -- Require equality to the digest inside those exact bytes and to the
 -- current ledger snapshot; the preview itself is not a signature issuer.
 IF (convert_from(cp.signed_manifest,'UTF8')::jsonb->>'snapshotSHA256') IS DISTINCT FROM encode(a.snapshot_digest,'hex')
 OR sha256(convert_to(bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(rel,ep,book),'UTF8')) IS DISTINCT FROM a.snapshot_digest THEN
  RAISE EXCEPTION 'partial preview snapshot changed' USING ERRCODE='P8730'; END IF;
 IF NOT EXISTS(
   SELECT 1 FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 h
   JOIN bitdx_v2_authority.ordinary_bi2x_held_close_policies_v1 z USING(release_ref,release_epoch,generation)
   JOIN bitdx_v2_authority.ordinary_close_allocation_proofs_v1 f USING(release_ref,release_epoch,symbol)
   WHERE (h.release_ref,h.release_epoch,h.symbol,h.generation,h.writer_id,h.writer_token_digest,h.runtime_digest)=
     (rel,ep,book,gen,writer,token,a.runtime_digest)
    AND NOT h.revoked AND h.expires_at>clock_timestamp() AND h.approved_at<=clock_timestamp()
    AND NOT z.revoked AND z.zero_close_fee_only AND z.approved_at<=clock_timestamp() AND z.expires_at>clock_timestamp()
    AND z.fee_policy_ref=a.fee_policy_ref AND z.signer_key_digest=a.scope_signer_digest
    AND z.signer_key_digest<>h.checkpoint_pubkey_digest
    AND (h.custody_user_id,h.custody_approval_ref,h.funding_receipt_ref)=(f.custody_user_id,f.approval_ref,f.funding_receipt_ref)
 ) THEN RAISE EXCEPTION 'dedicated BI2X partial preview authority missing' USING ERRCODE='P8730'; END IF;
 SELECT * INTO old FROM bitdx_v2_authority.ordinary_partial_preview_audit_v2 t WHERE t.effect_id=effect;
 IF FOUND THEN
  IF old.command_digest<>a.command_digest THEN RAISE EXCEPTION 'partial preview retry changed' USING ERRCODE='P8730'; END IF;
  RETURN old.projection;
 END IF;
 IF EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_order_holds_v1 o WHERE o.symbol=book AND o.state='OPEN')
 OR EXISTS(SELECT 1 FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 f
    WHERE (f.release_ref,f.release_epoch,f.symbol)=(rel,ep,book)
     AND (f.long_lot_id IN(a.long_lot,a.short_lot) OR f.short_lot_id IN(a.long_lot,a.short_lot)))
 THEN RAISE EXCEPTION 'partial preview is incompatible with open orders or full-close authority' USING ERRCODE='P8730'; END IF;
 SELECT * INTO alloc FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1 f
 WHERE (f.release_ref,f.release_epoch,f.symbol)=(rel,ep,book) AND f.asset='BI2XUSD' AND f.active
  AND f.approved_until>clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'partial preview own clearing is unapproved' USING ERRCODE='P8730'; END IF;
 SELECT * INTO pool FROM bitdx_v2_authority.ordinary_close_pools_v1 f WHERE
  (f.release_ref,f.release_epoch,f.symbol,f.custody_user_id,f.funded_raw)=(rel,ep,book,alloc.custody_user_id,alloc.funded_raw) FOR SHARE;
 IF NOT FOUND OR pool.custody_user_id IN(a.long_user_id,a.short_user_id) OR pool.version>=9223372036854775807
 THEN RAISE EXCEPTION 'partial preview clearing is not separately held' USING ERRCODE='P8730'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1 u
 WHERE (u.release_ref,u.release_epoch)=(rel,ep) AND
 ((u.custody_kind='TRADER' AND u.user_id IN(a.long_user_id,a.short_user_id)) OR
  (u.custody_kind='ORDINARY_CLEARING' AND u.user_id=pool.custody_user_id)) ORDER BY u.user_id FOR SHARE;
 IF (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_cohort_v1 u WHERE
    (u.release_ref,u.release_epoch)=(rel,ep) AND
    ((u.custody_kind='TRADER' AND u.user_id IN(a.long_user_id,a.short_user_id)) OR
     (u.custody_kind='ORDINARY_CLEARING' AND u.user_id=pool.custody_user_id)))<>3
 THEN RAISE EXCEPTION 'partial preview needs separately owned custody' USING ERRCODE='P8730'; END IF;
 SELECT p.* INTO l FROM bitdx_v2_authority.ordinary_position_holds_v1 p
 JOIN bitdx_v2_authority.ordinary_order_holds_v1 o ON (o.order_id,o.release_ref,o.release_epoch,o.symbol,o.user_id)=(p.origin_order_id,rel,ep,book,p.user_id)
 JOIN bitdx_v2_authority.ordinary_hold_intents_v1 t ON t.effect_id=o.reserve_effect_id AND t.policy_id=o.policy_id
 WHERE (p.lot_id,p.user_id,p.release_ref,p.release_epoch,p.symbol,p.lot_version)=(a.long_lot,a.long_user_id,rel,ep,book,a.long_version)
  AND o.side='LONG' AND p.qty_raw>a.quantity_raw AND (CASE WHEN a.maker_side='LONG' THEN t.maker_rate ELSE t.taker_rate END)=0 FOR SHARE OF p;
 IF NOT FOUND THEN RAISE EXCEPTION 'partial preview exact long residual or zero fee missing' USING ERRCODE='P8730'; END IF;
 SELECT p.* INTO s FROM bitdx_v2_authority.ordinary_position_holds_v1 p
 JOIN bitdx_v2_authority.ordinary_order_holds_v1 o ON (o.order_id,o.release_ref,o.release_epoch,o.symbol,o.user_id)=(p.origin_order_id,rel,ep,book,p.user_id)
 JOIN bitdx_v2_authority.ordinary_hold_intents_v1 t ON t.effect_id=o.reserve_effect_id AND t.policy_id=o.policy_id
 WHERE (p.lot_id,p.user_id,p.release_ref,p.release_epoch,p.symbol,p.lot_version)=(a.short_lot,a.short_user_id,rel,ep,book,a.short_version)
  AND o.side='SHORT' AND p.qty_raw>a.quantity_raw AND (CASE WHEN a.maker_side='SHORT' THEN t.maker_rate ELSE t.taker_rate END)=0 FOR SHARE OF p;
 IF NOT FOUND THEN RAISE EXCEPTION 'partial preview exact short residual or zero fee missing' USING ERRCODE='P8730'; END IF;
 SELECT b."BI2XUSD",b."BI2XUSD_locked" INTO STRICT l_cash,l_locked FROM public.user_balances b
  WHERE b.user_id=a.long_user_id AND b.market_type='FUTURES' FOR SHARE;
 SELECT b."BI2XUSD",b."BI2XUSD_locked" INTO STRICT s_cash,s_locked FROM public.user_balances b
  WHERE b.user_id=a.short_user_id AND b.market_type='FUTURES' FOR SHARE;
 SELECT b."BI2XUSD",b."BI2XUSD_locked" INTO STRICT c_cash,c_locked FROM public.user_balances b
  WHERE b.user_id=pool.custody_user_id AND b.market_type='FUTURES' FOR SHARE;
 SELECT coalesce(sum(o.risk_raw::numeric+o.fee_raw+o.opening_raw),0)+
  (SELECT coalesce(sum(p.position_locked_raw),0) FROM bitdx_v2_authority.ordinary_position_holds_v1 p WHERE p.user_id=a.long_user_id) INTO hold_sum
  FROM bitdx_v2_authority.ordinary_order_holds_v1 o WHERE o.user_id=a.long_user_id AND o.state='OPEN';
 IF hold_sum<>l_locked THEN RAISE EXCEPTION 'partial preview long global hold mismatch' USING ERRCODE='P8732'; END IF;
 SELECT coalesce(sum(o.risk_raw::numeric+o.fee_raw+o.opening_raw),0)+
  (SELECT coalesce(sum(p.position_locked_raw),0) FROM bitdx_v2_authority.ordinary_position_holds_v1 p WHERE p.user_id=a.short_user_id) INTO hold_sum
  FROM bitdx_v2_authority.ordinary_order_holds_v1 o WHERE o.user_id=a.short_user_id AND o.state='OPEN';
 IF hold_sum<>s_locked THEN RAISE EXCEPTION 'partial preview short global hold mismatch' USING ERRCODE='P8732'; END IF;
 -- Only posted v1 receipts contribute currently. This preview is
 -- deliberately excluded from money-moving pool reconciliation.
 SELECT pool.funded_raw+coalesce(sum(r.principal_after::numeric-r.principal_before),0),
  coalesce(sum(r.surplus_after::numeric-r.surplus_before),0),1+count(*)
 INTO receipt_principal,receipt_surplus,receipt_version FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 r
 WHERE (r.release_ref,r.release_epoch,r.symbol)=(rel,ep,book);
 IF (receipt_principal,receipt_surplus,receipt_version) IS DISTINCT FROM (pool.principal_raw::numeric,pool.surplus_raw::numeric,pool.version)
 OR c_cash<>c_locked OR c_locked<>pool.principal_raw::numeric+pool.surplus_raw THEN
  RAISE EXCEPTION 'partial preview own clearing is not reconciled' USING ERRCODE='P8732'; END IF;
 notional:=bitdx_v2_authority.exact_partial_value_v2(a.quantity_raw,a.price_raw,10000000000);
 lp:=bitdx_v2_authority.preview_ordinary_partial_leg_v2(l,'LONG',a.quantity_raw,notional,l_cash,l_locked);
 sp:=bitdx_v2_authority.preview_ordinary_partial_leg_v2(s,'SHORT',a.quantity_raw,notional,s_cash,s_locked);
 net:=(lp->>'pnl')::numeric+(sp->>'pnl')::numeric;
 IF net>c_locked THEN RAISE EXCEPTION 'partial preview same-contract clearing shortfall' USING ERRCODE='P8732'; END IF;
 IF net>=0 THEN
  new_surplus:=greatest(0,pool.surplus_raw-net);
  new_principal:=pool.principal_raw-greatest(0,net-pool.surplus_raw);
 ELSE
  new_principal:=least(pool.funded_raw,pool.principal_raw-net);
  new_surplus:=pool.surplus_raw+(-net-(new_principal-pool.principal_raw));
 END IF;
 new_cash:=new_principal+new_surplus;
 IF new_cash<0 OR new_cash>9223372036854775807 OR (lp->>'walletAfter')::numeric+(sp->>'walletAfter')::numeric+new_cash<>l_cash+s_cash+c_cash THEN
  RAISE EXCEPTION 'partial preview does not conserve exact cash' USING ERRCODE='P8732'; END IF;
 now_at:=clock_timestamp();
 IF a.expires_at<=now_at OR alloc.approved_until<=now_at THEN
  RAISE EXCEPTION 'partial preview authority expired' USING ERRCODE='P8730'; END IF;
 projection:=jsonb_build_object('status','PROJECTION_ONLY','nativeEffect','none','effectId',effect,'symbol',book,
  'checkpoint',cp.checkpoint_ref,'generation',gen,'exitNotional',notional,'long',lp,'short',sp,
  'pool',jsonb_build_object('funded',pool.funded_raw,'priorPrincipal',pool.principal_raw,'priorSurplus',pool.surplus_raw,
    'projectedPrincipal',new_principal,'projectedSurplus',new_surplus,'priorCash',c_cash,'projectedCash',new_cash,
    'priorVersion',pool.version,'projectedVersion',pool.version+1));
 BEGIN
  INSERT INTO bitdx_v2_authority.ordinary_partial_preview_audit_v2 VALUES(a.effect_id,a.command_digest,now_at,projection);
 EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'concurrent projection; retry identical request' USING ERRCODE='40001';
 END;
 RETURN projection;
END $plan$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_partial_preview_approvals_v2,
 bitdx_v2_authority.ordinary_partial_preview_revocations_v2,bitdx_v2_authority.ordinary_partial_preview_audit_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_partial_preview_revocation_v2() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.exact_partial_value_v2(numeric,numeric,numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.preview_ordinary_partial_leg_v2(bitdx_v2_authority.ordinary_position_holds_v1,text,bigint,bigint,numeric,numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.propose_ordinary_partial_projection_v2(text,text,bigint,text,bigint,text,bytea,bytea) FROM PUBLIC;
COMMIT;

