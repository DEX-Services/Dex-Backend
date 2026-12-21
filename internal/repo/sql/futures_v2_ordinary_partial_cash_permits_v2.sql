-- #4d: guarded BI2X slice cash transition, no V1 route or production authority.
-- The previously reviewed V1 custody function, triggers and tables are not
-- replaced. The V2 receipt and CAS seals stay hard-closed. No call from
-- public.user_balances or pool guards, roles, or writer/publisher mounts exists.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_partial_cash_authority_v2(
 effect_id text PRIMARY KEY CHECK(effect_id~'^partial-posted-[a-f0-9]{64}$'),
 preview_effect_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_partial_preview_audit_v2,
 release_ref text NOT NULL, release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 writer_id text NOT NULL, writer_generation bigint NOT NULL CHECK(writer_generation>0),
 token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 checkpoint_ref text NOT NULL, snapshot_digest bytea NOT NULL CHECK(octet_length(snapshot_digest)=32),
 independent_recovery_policy_ref text NOT NULL CHECK(independent_recovery_policy_ref<>''),
 independent_recovery_signer_ref text NOT NULL CHECK(independent_recovery_signer_ref<>''),
 independent_recovery_approval_digest bytea NOT NULL CHECK(octet_length(independent_recovery_approval_digest)=32),
 approval_ref text NOT NULL UNIQUE CHECK(approval_ref<>''),
 approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 request_digest bytea NOT NULL UNIQUE CHECK(octet_length(request_digest)=32),
 pool_allocation_approval_ref text NOT NULL CHECK(pool_allocation_approval_ref<>''),
 long_account text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 short_account text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 long_lot text NOT NULL, short_lot text NOT NULL,
 long_version bigint NOT NULL CHECK(long_version>0),
 short_version bigint NOT NULL CHECK(short_version>0),
 closed_qty bigint NOT NULL CHECK(closed_qty>0),
 exit_price bigint NOT NULL CHECK(exit_price>0),
 not_before timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 CHECK(expires_at>not_before AND expires_at<=not_before+interval '15 minutes'
   AND writer_id<>independent_recovery_signer_ref AND approval_ref<>independent_recovery_policy_ref
   AND long_account<>short_account AND long_lot<>short_lot)
);
CREATE TABLE bitdx_v2_authority.ordinary_partial_cash_revocations_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_partial_cash_authority_v2,
 independent_ref text NOT NULL CHECK(independent_ref<>''),
 revoked_at timestamptz NOT NULL
);
-- Revocation changes a physical version, not only an adjacent journal.
-- SERIALIZABLE posting against an older snapshot must fail if another
-- transaction changed this row; a plain FOR UPDATE on immutable approval
-- cannot provide that guarantee.
CREATE TABLE bitdx_v2_authority.ordinary_partial_cash_fence_state_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_partial_cash_authority_v2,
 revision smallint NOT NULL,
 revoked_at timestamptz,
 CHECK((revision=1 AND revoked_at IS NULL) OR (revision=2 AND revoked_at IS NOT NULL))
);
CREATE TABLE bitdx_v2_authority.ordinary_partial_cash_postings_v2(
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_partial_posted_close_v2,
 tx_id xid8 NOT NULL, account_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 kind text NOT NULL CHECK(kind IN('LONG','SHORT','CLEARING')),
 market text NOT NULL CHECK(market='FUTURES'), asset text NOT NULL CHECK(asset='BI2XUSD'),
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,
 locked_before numeric(38,0) NOT NULL,locked_after numeric(38,0) NOT NULL,
 PRIMARY KEY(effect_id,kind), UNIQUE(effect_id,account_id), UNIQUE(tx_id,account_id),
 CHECK(total_before>=locked_before AND total_after>=locked_after AND locked_before>=0 AND locked_after>=0)
);
CREATE TABLE bitdx_v2_authority.ordinary_partial_cash_permits_v2(
 effect_id text NOT NULL, kind text NOT NULL,
 tx_id xid8 NOT NULL, account_id text NOT NULL,
 market text NOT NULL CHECK(market='FUTURES'), asset text NOT NULL CHECK(asset='BI2XUSD'),
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,
 locked_before numeric(38,0) NOT NULL,locked_after numeric(38,0) NOT NULL,
 PRIMARY KEY(tx_id,account_id), UNIQUE(effect_id,kind),
 FOREIGN KEY(effect_id,kind) REFERENCES bitdx_v2_authority.ordinary_partial_cash_postings_v2(effect_id,kind)
);

-- Durable one-use witness; a deleted permit may never be re-issued in
-- the same transaction even if an unrelated path restores equal balances.
CREATE TABLE bitdx_v2_authority.ordinary_partial_permit_consumptions_v2(
 effect_id text NOT NULL, kind text NOT NULL, tx_id xid8 NOT NULL, account_id text NOT NULL,
 PRIMARY KEY(effect_id,kind), UNIQUE(tx_id,account_id),
 FOREIGN KEY(effect_id,kind) REFERENCES bitdx_v2_authority.ordinary_partial_cash_postings_v2(effect_id,kind)
);
CREATE TRIGGER partial_cash_consumption_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_permit_consumptions_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- Contract for the future physical CAS, not a replacement for it. A later
-- reviewed executor must derive this from the exact predecessor/successor
-- rows it actually locks and updates. Neither caller nor preview may mint
-- an attestation, and no physical residual table is introduced prematurely.
CREATE TABLE bitdx_v2_authority.ordinary_partial_native_cas_seals_v2(
 effect_id text NOT NULL, owner_side text NOT NULL,
 tx_id xid8 NOT NULL, lot_id text NOT NULL,
 version_before bigint NOT NULL, version_after bigint NOT NULL,
 predecessor_digest bytea NOT NULL CHECK(octet_length(predecessor_digest)=32),
 successor_digest bytea NOT NULL CHECK(octet_length(successor_digest)=32 AND successor_digest<>predecessor_digest),
 PRIMARY KEY(effect_id,owner_side), UNIQUE(lot_id,version_before),
 FOREIGN KEY(effect_id,owner_side) REFERENCES bitdx_v2_authority.ordinary_partial_posted_leg_v2(effect_id,owner_side),
 CHECK(version_before>0 AND version_after::numeric=version_before::numeric+1)
);

-- Both opening the authority and sealing the actual active residual require
-- jointly reviewed native CAS and recovery wiring. No role receives either.
CREATE TRIGGER partial_cash_authority_closed_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_cash_authority_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2();
CREATE TRIGGER partial_cash_residual_closed_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_native_cas_seals_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.reject_unmounted_partial_post_v2();
CREATE TRIGGER partial_cash_authority_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_cash_authority_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER partial_cash_revocations_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_cash_revocations_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER partial_cash_postings_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_cash_postings_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER partial_native_cas_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_partial_native_cas_seals_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER partial_cash_permit_no_rewrite_v2 BEFORE UPDATE ON bitdx_v2_authority.ordinary_partial_cash_permits_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.initialize_ordinary_partial_cash_fence_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $initial$
BEGIN
 INSERT INTO bitdx_v2_authority.ordinary_partial_cash_fence_state_v2(effect_id,revision)
 VALUES(NEW.effect_id,1);
 RETURN NULL;
END $initial$;
CREATE TRIGGER ordinary_partial_cash_fence_initial_v2 AFTER INSERT ON bitdx_v2_authority.ordinary_partial_cash_authority_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.initialize_ordinary_partial_cash_fence_v2();

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_partial_cash_fence_state_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $monotonic$
BEGIN
 IF TG_OP<>'UPDATE' OR NEW.effect_id IS DISTINCT FROM OLD.effect_id
 OR OLD.revision<>1 OR NEW.revision<>2 OR NEW.revoked_at IS NULL OR NEW.revoked_at>clock_timestamp() THEN
  RAISE EXCEPTION 'partial authority fence may only advance once to revoked' USING ERRCODE='P8743';
 END IF;
 RETURN NEW;
END $monotonic$;
CREATE TRIGGER ordinary_partial_cash_fence_state_monotonic_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_partial_cash_fence_state_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_partial_cash_fence_state_v2();

CREATE FUNCTION bitdx_v2_authority.require_ordinary_partial_cash_revocation_journal_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $journal$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_revocations_v2 r
    WHERE (r.effect_id,r.revoked_at)=(NEW.effect_id,NEW.revoked_at)) THEN
  RAISE EXCEPTION 'partial authority revocation missing independent journal entry' USING ERRCODE='P8743';
 END IF;
 RETURN NULL;
END $journal$;
CREATE CONSTRAINT TRIGGER ordinary_partial_cash_revocation_at_commit_v2 AFTER UPDATE
 ON bitdx_v2_authority.ordinary_partial_cash_fence_state_v2 DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_partial_cash_revocation_journal_v2();

CREATE FUNCTION bitdx_v2_authority.fence_ordinary_partial_cash_revocation_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $revoke$
BEGIN
 IF NEW.revoked_at IS NULL OR NEW.revoked_at>clock_timestamp() THEN
  RAISE EXCEPTION 'partial cash revocation timestamp invalid' USING ERRCODE='P8743';
 END IF;
 UPDATE bitdx_v2_authority.ordinary_partial_cash_fence_state_v2
 SET revision=2,revoked_at=NEW.revoked_at WHERE effect_id=NEW.effect_id AND revision=1 AND revoked_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'partial cash revocation has no current owned authority' USING ERRCODE='P8743'; END IF;
 RETURN NEW;
END $revoke$;
CREATE TRIGGER partial_cash_revocation_fence_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_cash_revocations_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fence_ordinary_partial_cash_revocation_v2();

-- Authority must still match at COMMIT, not merely at preflight or when the
-- permit was inserted. Locks serialize revocation and same-contract prefund.
CREATE FUNCTION bitdx_v2_authority.require_ordinary_partial_cash_fence_v2(
 r bitdx_v2_authority.ordinary_partial_posted_close_v2)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fence$
DECLARE a bitdx_v2_authority.ordinary_partial_cash_authority_v2%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR r.symbol IS DISTINCT FROM 'BI2X-BI2XUSD' THEN
  RAISE EXCEPTION 'partial cash requires exact held BI2X serializable authority' USING ERRCODE='P8743';
 END IF;
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_partial_cash_authority_v2 WHERE effect_id=r.effect_id;
 IF NOT FOUND
 OR (a.preview_effect_id,a.release_ref,a.release_epoch,a.symbol,a.writer_id,a.writer_generation,a.checkpoint_ref,
     a.snapshot_digest,a.approval_ref,a.approval_digest,a.request_digest,a.closed_qty,a.exit_price)
  IS DISTINCT FROM (r.preview_effect_id,r.release_ref,r.release_epoch,r.symbol,r.writer_id,r.writer_generation,r.checkpoint_ref,
     r.snapshot_digest,r.approval_ref,r.approval_digest,r.request_digest,r.closed_qty_raw,r.exit_price_raw)
 OR a.not_before>clock_timestamp() OR a.expires_at<=clock_timestamp()
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_revocations_v2 x WHERE x.effect_id=r.effect_id) THEN
  RAISE EXCEPTION 'partial cash receipt lacks independently fenced exact authority' USING ERRCODE='P8743';
 END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(a.release_ref,a.release_epoch,a.symbol,
   a.writer_generation,a.writer_id,a.token_digest);
 -- Lock the *versioned* fence after the writer lease. A concurrent
 -- revocation updates this row (rather than only inserting elsewhere).
 PERFORM 1 FROM bitdx_v2_authority.ordinary_partial_cash_fence_state_v2 state
 WHERE state.effect_id=r.effect_id AND state.revision=1 AND state.revoked_at IS NULL FOR UPDATE;
 IF NOT FOUND OR a.expires_at<=clock_timestamp()
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_revocations_v2 x WHERE x.effect_id=r.effect_id) THEN
  RAISE EXCEPTION 'partial cash authority changed at the commit fence' USING ERRCODE='P8743';
 END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_partial_preview_approvals_v2 p
 WHERE (p.effect_id,p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.generation,p.token_digest,p.checkpoint_ref,
        p.snapshot_digest,p.long_user_id,p.short_user_id,p.long_lot,p.short_lot,p.long_version,p.short_version,
        p.quantity_raw,p.price_raw)
 IS NOT DISTINCT FROM (a.preview_effect_id,a.release_ref,a.release_epoch,a.symbol,a.writer_id,a.writer_generation,
        a.token_digest,a.checkpoint_ref,a.snapshot_digest,a.long_account,a.short_account,a.long_lot,a.short_lot,
        a.long_version,a.short_version,a.closed_qty,a.exit_price)
 AND p.approved_at<=clock_timestamp() AND p.expires_at>clock_timestamp()
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_preview_revocations_v2 x WHERE x.effect_id=p.effect_id)
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'partial preview authority changed, expired or revoked' USING ERRCODE='P8743'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1 fp
 JOIN bitdx_v2_authority.ordinary_close_pools_v1 pool USING(release_ref,release_epoch,symbol)
 WHERE (fp.release_ref,fp.release_epoch,fp.symbol,fp.custody_user_id,fp.approval_ref,fp.asset)
   IS NOT DISTINCT FROM (r.release_ref,r.release_epoch,r.symbol,r.custody_user_id,a.pool_allocation_approval_ref,'BI2XUSD')
 AND pool.funded_raw=fp.funded_raw AND pool.custody_user_id=fp.custody_user_id
 AND fp.active AND fp.approved_until>clock_timestamp() FOR UPDATE OF fp,pool;
 IF NOT FOUND THEN RAISE EXCEPTION 'same-contract funding approval expired or absent' USING ERRCODE='P8743'; END IF;
END $fence$;

-- Expected audit rows are derived from immutable receipt/legs, never from
-- caller supplied economic instructions. Disallow cross-market/cohort use.
CREATE FUNCTION bitdx_v2_authority.match_ordinary_partial_posting_v2(
 p bitdx_v2_authority.ordinary_partial_cash_postings_v2)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $match$
 SELECT EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 r
  JOIN bitdx_v2_authority.ordinary_partial_cash_authority_v2 a USING(effect_id)
  JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 owner ON owner.user_id=p.account_id
   AND (owner.release_ref,owner.release_epoch)=(r.release_ref,r.release_epoch)
  LEFT JOIN bitdx_v2_authority.ordinary_partial_posted_leg_v2 l
   ON (l.effect_id,l.owner_side,l.account_id)=(r.effect_id,p.kind,p.account_id)
  LEFT JOIN bitdx_v2_authority.ordinary_opening_fill_receipts_v1 f ON f.effect_id=l.opening_effect_id
   AND (f.release_ref,f.release_epoch,f.symbol)=(r.release_ref,r.release_epoch,r.symbol)
  WHERE r.effect_id=p.effect_id AND p.market='FUTURES' AND p.asset='BI2XUSD'
   AND ((p.kind='CLEARING' AND owner.custody_kind='ORDINARY_CLEARING'
      AND (p.account_id,p.total_before,p.total_after,p.locked_before,p.locked_after)
      IS NOT DISTINCT FROM (r.custody_user_id,r.principal_before::numeric+r.surplus_before,
       r.principal_after::numeric+r.surplus_after,r.principal_before::numeric+r.surplus_before,
       r.principal_after::numeric+r.surplus_after))
    OR (p.kind IN('LONG','SHORT') AND owner.custody_kind='TRADER' AND f.effect_id IS NOT NULL
      AND (p.account_id,l.lot_id,l.version_before,l.pnl_raw) IS NOT DISTINCT FROM
       (CASE p.kind WHEN 'LONG' THEN a.long_account ELSE a.short_account END,
        CASE p.kind WHEN 'LONG' THEN a.long_lot ELSE a.short_lot END,
        CASE p.kind WHEN 'LONG' THEN a.long_version ELSE a.short_version END,
        CASE p.kind WHEN 'LONG' THEN r.long_pnl_raw ELSE r.short_pnl_raw END)
      AND (p.total_before,p.total_after,p.locked_before,p.locked_after,l.qty_closed)
          IS NOT DISTINCT FROM (l.total_before,l.total_after,l.locked_before,l.locked_after,r.closed_qty_raw)
      AND l.pnl_raw::numeric=CASE p.kind WHEN 'LONG' THEN r.exit_notional_raw::numeric-l.basis_closed
        ELSE l.basis_closed::numeric-r.exit_notional_raw END))
 );
$match$;

CREATE FUNCTION bitdx_v2_authority.fence_ordinary_partial_posting_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $posting$
DECLARE r bitdx_v2_authority.ordinary_partial_posted_close_v2%ROWTYPE;
BEGIN
 SELECT * INTO r FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 WHERE effect_id=NEW.effect_id;
 IF NOT FOUND OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id()
 OR NOT bitdx_v2_authority.match_ordinary_partial_posting_v2(NEW) THEN
  RAISE EXCEPTION 'partial posting does not exactly match the owned committed receipt' USING ERRCODE='P8743';
 END IF;
 PERFORM bitdx_v2_authority.require_ordinary_partial_cash_fence_v2(r);
 RETURN NEW;
END $posting$;

CREATE FUNCTION bitdx_v2_authority.fence_ordinary_partial_permit_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $permit$
DECLARE p bitdx_v2_authority.ordinary_partial_cash_postings_v2%ROWTYPE;
BEGIN
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_partial_cash_postings_v2
 WHERE (effect_id,kind)=(NEW.effect_id,NEW.kind);
 IF NOT FOUND OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id()
 OR (NEW.tx_id,NEW.account_id,NEW.market,NEW.asset,NEW.total_before,NEW.total_after,NEW.locked_before,NEW.locked_after)
 IS DISTINCT FROM (p.tx_id,p.account_id,p.market,p.asset,p.total_before,p.total_after,p.locked_before,p.locked_after)
 OR NOT bitdx_v2_authority.match_ordinary_partial_posting_v2(p)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_permit_consumptions_v2 z
   WHERE (z.effect_id,z.kind)=(NEW.effect_id,NEW.kind)) THEN
  RAISE EXCEPTION 'partial permit is not bound to an exact current transaction posting' USING ERRCODE='P8743';
 END IF;
 RETURN NEW;
END $permit$;
CREATE TRIGGER ordinary_partial_posting_fence_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_cash_postings_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fence_ordinary_partial_posting_v2();
CREATE TRIGGER ordinary_partial_permit_fence_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_partial_cash_permits_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fence_ordinary_partial_permit_v2();

-- Deliberately unattached to the existing wallet balance trigger. The combined
-- residual/CAS migration may call this only from its new vetted guard branch,
-- after preserving every existing v1 permit path. There is no INSERT API.
CREATE FUNCTION bitdx_v2_authority.consume_ordinary_partial_cash_permit_v2(
 who text,wallet_market text,wallet_asset text,old_total numeric,new_total numeric,old_hold numeric,new_hold numeric)
RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $consume$
DECLARE consumed bitdx_v2_authority.ordinary_partial_cash_permits_v2%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR wallet_market IS DISTINCT FROM 'FUTURES'
 OR wallet_asset IS DISTINCT FROM 'BI2XUSD' THEN RETURN false; END IF;
 DELETE FROM bitdx_v2_authority.ordinary_partial_cash_permits_v2 x USING bitdx_v2_authority.ordinary_partial_cash_postings_v2 p
 WHERE (x.effect_id,x.kind)=(p.effect_id,p.kind) AND x.tx_id=p.tx_id
 AND (x.tx_id,x.account_id,x.market,x.asset,x.total_before,x.total_after,x.locked_before,x.locked_after)
   =(pg_current_xact_id(),who,wallet_market,wallet_asset,old_total,new_total,old_hold,new_hold)
 AND bitdx_v2_authority.match_ordinary_partial_posting_v2(p)
 RETURNING x.* INTO consumed;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_partial_permit_consumptions_v2(effect_id,kind,tx_id,account_id)
 VALUES(consumed.effect_id,consumed.kind,consumed.tx_id,consumed.account_id);
 RETURN true;
END $consume$;

-- Common cash audit: unchanged v1 audit when there are no v2 receipts. With
-- v2, validate both historical v1 physical postings and all scoped v2 postings
-- against the canonical movement fold and current physical cash. The old
-- pool commit trigger remains an independent hard stop until its migration.
CREATE FUNCTION bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(rel text,ep bigint,book text)
RETURNS bitdx_v2_authority.ordinary_close_head_v2 LANGUAGE plpgsql STABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $common$
DECLARE pool bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE; h bitdx_v2_authority.ordinary_close_head_v2;
 moves bitdx_v2_authority.ordinary_close_move_v2[];
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 x
  WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book)) THEN
   RETURN bitdx_v2_authority.audit_ordinary_close_pool_v2(rel,ep,book);
 END IF;
 SELECT * INTO pool FROM bitdx_v2_authority.ordinary_close_pools_v1 x
 WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book);
 IF NOT FOUND OR book IS DISTINCT FROM 'BI2X-BI2XUSD' THEN
  RAISE EXCEPTION 'no independently owned partial clearing pool' USING ERRCODE='P8743';
 END IF;
 SELECT coalesce(array_agg(ROW(s.*)::bitdx_v2_authority.ordinary_close_move_v2 ORDER BY s.pool_version),
   '{}'::bitdx_v2_authority.ordinary_close_move_v2[]) INTO moves
 FROM (SELECT * FROM bitdx_v2_authority.ordinary_close_movements_v2 x
  WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book) LIMIT 2049) s;
 h:=bitdx_v2_authority.fold_ordinary_close_chain_v2(rel,ep,book,pool.custody_user_id,pool.funded_raw,moves);
 IF (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (pool.version,pool.principal_raw,pool.surplus_raw)
 OR NOT EXISTS(SELECT FROM public.user_balances b WHERE b.user_id=pool.custody_user_id AND b.market_type='FUTURES'
   AND b."BI2XUSD"=h.principal_raw::numeric+h.surplus_raw AND b."BI2XUSD_locked"=b."BI2XUSD")
 OR EXISTS(
   SELECT FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 r
   LEFT JOIN bitdx_v2_authority.ordinary_close_wallet_postings_v1 l ON l.effect_id=r.effect_id AND l.kind='LONG'
   LEFT JOIN bitdx_v2_authority.ordinary_close_wallet_postings_v1 s ON s.effect_id=r.effect_id AND s.kind='SHORT'
   LEFT JOIN bitdx_v2_authority.ordinary_close_wallet_postings_v1 c ON c.effect_id=r.effect_id AND c.kind='CLEARING'
   WHERE (r.release_ref,r.release_epoch,r.symbol)=(rel,ep,book) AND (
    (l.user_id,l.total_after-l.total_before,l.held_before-l.held_after)
      IS DISTINCT FROM (r.long_user_id,r.long_pnl_raw::numeric,r.long_position_hold_released::numeric)
    OR (s.user_id,s.total_after-s.total_before,s.held_before-s.held_after)
      IS DISTINCT FROM (r.short_user_id,r.short_pnl_raw::numeric,r.short_position_hold_released::numeric)
    OR (c.user_id,c.total_before,c.total_after,c.held_before,c.held_after) IS DISTINCT FROM
     (r.custody_user_id,r.principal_before::numeric+r.surplus_before,r.principal_after::numeric+r.surplus_after,
      r.principal_before::numeric+r.surplus_before,r.principal_after::numeric+r.surplus_after)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 r
   WHERE (r.release_ref,r.release_epoch,r.symbol)=(rel,ep,book) AND
    (SELECT count(*) FROM bitdx_v2_authority.ordinary_partial_cash_postings_v2 p
      JOIN bitdx_v2_authority.ordinary_partial_permit_consumptions_v2 m USING(effect_id,kind,tx_id,account_id)
      WHERE p.effect_id=r.effect_id AND bitdx_v2_authority.match_ordinary_partial_posting_v2(p))<>3) THEN
  RAISE EXCEPTION 'common clearing chain diverges from owned cash with immutable postings' USING ERRCODE='P8743';
 END IF;
 RETURN h;
END $common$;

CREATE FUNCTION bitdx_v2_authority.require_ordinary_partial_cash_commit_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.ordinary_partial_cash_postings_v2%ROWTYPE; n int; net numeric;
BEGIN
 PERFORM bitdx_v2_authority.require_ordinary_partial_cash_fence_v2(NEW);
 SELECT count(*),coalesce(sum(total_after-total_before),0) INTO n,net
 FROM bitdx_v2_authority.ordinary_partial_cash_postings_v2 WHERE effect_id=NEW.effect_id AND tx_id=pg_current_xact_id();
 IF n<>3 OR net<>0 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_permits_v2 WHERE effect_id=NEW.effect_id)
 OR (SELECT count(*) FROM bitdx_v2_authority.ordinary_partial_permit_consumptions_v2 c
      JOIN bitdx_v2_authority.ordinary_partial_cash_postings_v2 p USING(effect_id,kind,tx_id,account_id)
      WHERE c.effect_id=NEW.effect_id AND c.tx_id=pg_current_xact_id())<>3
 OR (SELECT count(*) FROM bitdx_v2_authority.ordinary_partial_native_cas_seals_v2 x
   JOIN bitdx_v2_authority.ordinary_partial_posted_leg_v2 l USING(effect_id,owner_side)
   WHERE x.effect_id=NEW.effect_id AND x.tx_id=pg_current_xact_id()
     AND (x.lot_id,x.version_before,x.version_after)=(l.lot_id,l.version_before,l.version_after))<>2 THEN
  RAISE EXCEPTION 'partial commit lacks two exact residual CAS seals and three consumed balanced postings' USING ERRCODE='P8743';
 END IF;
 FOR p IN SELECT * FROM bitdx_v2_authority.ordinary_partial_cash_postings_v2 WHERE effect_id=NEW.effect_id LOOP
  IF NOT bitdx_v2_authority.match_ordinary_partial_posting_v2(p) OR NOT EXISTS(
    SELECT FROM public.user_balances b WHERE b.user_id=p.account_id AND b.market_type=p.market AND p.asset='BI2XUSD'
     AND (b."BI2XUSD",b."BI2XUSD_locked")=(p.total_after,p.locked_after)) THEN
   RAISE EXCEPTION 'partial cash audit not reflected by the exact physical wallet state' USING ERRCODE='P8743';
  END IF;
 END LOOP;
 PERFORM bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(NEW.release_ref,NEW.release_epoch,NEW.symbol);
 RETURN NULL;
END $commit$;

CREATE FUNCTION bitdx_v2_authority.require_ordinary_partial_permit_consumption_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_permits_v2 x
  WHERE (x.tx_id,x.account_id)=(NEW.tx_id,NEW.account_id)) OR NOT EXISTS(
    SELECT FROM bitdx_v2_authority.ordinary_partial_permit_consumptions_v2 x
    WHERE (x.effect_id,x.kind,x.tx_id,x.account_id)=(NEW.effect_id,NEW.kind,NEW.tx_id,NEW.account_id))
 OR NOT EXISTS(
    SELECT FROM public.user_balances b WHERE b.user_id=NEW.account_id AND b.market_type=NEW.market AND NEW.asset='BI2XUSD'
      AND (b."BI2XUSD",b."BI2XUSD_locked")=(NEW.total_after,NEW.locked_after)) THEN
   RAISE EXCEPTION 'unconsumed partial permit or missing physical posting at COMMIT' USING ERRCODE='P8743';
 END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_partial_cash_receipt_at_commit_v2 AFTER INSERT ON bitdx_v2_authority.ordinary_partial_posted_close_v2
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_partial_cash_commit_v2();
CREATE CONSTRAINT TRIGGER ordinary_partial_cash_permit_at_commit_v2 AFTER INSERT ON bitdx_v2_authority.ordinary_partial_cash_permits_v2
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_partial_permit_consumption_v2();

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_partial_cash_authority_v2,bitdx_v2_authority.ordinary_partial_cash_revocations_v2,
 bitdx_v2_authority.ordinary_partial_cash_postings_v2,bitdx_v2_authority.ordinary_partial_cash_permits_v2,
 bitdx_v2_authority.ordinary_partial_native_cas_seals_v2,bitdx_v2_authority.ordinary_partial_permit_consumptions_v2,
 bitdx_v2_authority.ordinary_partial_cash_fence_state_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.fence_ordinary_partial_cash_revocation_v2(),
 bitdx_v2_authority.initialize_ordinary_partial_cash_fence_v2(),bitdx_v2_authority.guard_ordinary_partial_cash_fence_state_v2(),
 bitdx_v2_authority.require_ordinary_partial_cash_revocation_journal_v2(),
 bitdx_v2_authority.require_ordinary_partial_cash_fence_v2(bitdx_v2_authority.ordinary_partial_posted_close_v2),
 bitdx_v2_authority.match_ordinary_partial_posting_v2(bitdx_v2_authority.ordinary_partial_cash_postings_v2),
 bitdx_v2_authority.fence_ordinary_partial_posting_v2(),bitdx_v2_authority.fence_ordinary_partial_permit_v2(),
 bitdx_v2_authority.consume_ordinary_partial_cash_permit_v2(text,text,text,numeric,numeric,numeric,numeric),
 bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(text,bigint,text),
 bitdx_v2_authority.require_ordinary_partial_cash_commit_v2(),
 bitdx_v2_authority.require_ordinary_partial_permit_consumption_v2() FROM PUBLIC;
COMMIT;
