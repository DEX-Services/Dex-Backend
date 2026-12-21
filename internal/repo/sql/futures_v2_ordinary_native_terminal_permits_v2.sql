-- Private fixture-only terminal receipt -> actual wallet permit/COMMIT path.
-- Existing V1 triggers retain their exact definitions. No signed grant importer,
-- terminal head writer, wallet-trigger fallback or production runtime is mounted
-- by this migration. The compound receipt/authority hard stops remain in force.
BEGIN;
DO $isolated$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
   OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'terminal wallet permits limited to the owned disposable fixture' USING ERRCODE='P8746';
 END IF;
END $isolated$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_terminal_cash_legs_v2(
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2,
 side text NOT NULL CHECK(side IN('LONG','SHORT')),
 tx_id xid8 NOT NULL,
 lot_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_residual_origins_v2,
 account_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 version_before bigint NOT NULL CHECK(version_before>=2),
 predecessor_sha256 bytea NOT NULL CHECK(octet_length(predecessor_sha256)=32),
 qty bigint NOT NULL CHECK(qty>0),basis bigint NOT NULL CHECK(basis>0),
 risk bigint NOT NULL CHECK(risk>0),fee bigint NOT NULL CHECK(fee>=0),
 pnl bigint NOT NULL CHECK(-pnl::numeric<=risk),
 PRIMARY KEY(effect_id,side), UNIQUE(effect_id,lot_id), UNIQUE(effect_id,account_id),
 UNIQUE(lot_id,version_before)
);
CREATE TABLE bitdx_v2_authority.ordinary_terminal_wallet_postings_v2(
 effect_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2,
 lane text NOT NULL CHECK(lane IN('LONG','SHORT','CLEARING')),tx_id xid8 NOT NULL,
 account_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1,
 market text NOT NULL CHECK(market='FUTURES'),asset text NOT NULL CHECK(asset='BI2XUSD'),
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,
 locked_before numeric(38,0) NOT NULL,locked_after numeric(38,0) NOT NULL,
 PRIMARY KEY(effect_id,lane),UNIQUE(effect_id,account_id),UNIQUE(tx_id,account_id),
 CHECK(total_before>=locked_before AND total_after>=locked_after AND locked_before>=0 AND locked_after>=0)
);
CREATE TABLE bitdx_v2_authority.ordinary_terminal_wallet_permits_v2(
 effect_id text NOT NULL,lane text NOT NULL,tx_id xid8 NOT NULL,
 account_id text NOT NULL,market text NOT NULL CHECK(market='FUTURES'),asset text NOT NULL CHECK(asset='BI2XUSD'),
 total_before numeric(38,0) NOT NULL,total_after numeric(38,0) NOT NULL,
 locked_before numeric(38,0) NOT NULL,locked_after numeric(38,0) NOT NULL,
 PRIMARY KEY(tx_id,account_id),UNIQUE(effect_id,lane),
 FOREIGN KEY(effect_id,lane) REFERENCES bitdx_v2_authority.ordinary_terminal_wallet_postings_v2
);
CREATE TABLE bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2(
 effect_id text NOT NULL,lane text NOT NULL,tx_id xid8 NOT NULL,account_id text NOT NULL,
 PRIMARY KEY(effect_id,lane),UNIQUE(tx_id,account_id),
 FOREIGN KEY(effect_id,lane) REFERENCES bitdx_v2_authority.ordinary_terminal_wallet_postings_v2
);

CREATE TRIGGER ordinary_terminal_cash_leg_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_terminal_cash_legs_v2 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_terminal_wallet_posting_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_terminal_wallet_postings_v2 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_terminal_wallet_permit_no_rewrite_v2 BEFORE UPDATE
 ON bitdx_v2_authority.ordinary_terminal_wallet_permits_v2 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_terminal_consumption_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.match_ordinary_terminal_cash_leg_v2(l bitdx_v2_authority.ordinary_terminal_cash_legs_v2)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $match$
 SELECT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 c
  JOIN bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 r ON r.effect_id=c.effect_id
  JOIN bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 g ON g.grant_ref=c.grant_ref
  JOIN bitdx_v2_authority.ordinary_native_residual_origins_v2 o ON o.lot_id=l.lot_id
  JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 x ON x.user_id=l.account_id AND x.custody_kind='TRADER'
  WHERE r.effect_id=l.effect_id AND c.tx_id=l.tx_id
  AND (r.release_ref,r.release_epoch,r.symbol,r.effect_id,r.approval_ref,r.approval_sha256)
    =(g.release_ref,g.release_epoch,g.symbol,g.terminal_effect_id,g.terminal_approval_ref,g.terminal_approval_sha256)
  AND (x.release_ref,x.release_epoch,(o.origin).release_ref,(o.origin).release_epoch,(o.origin).symbol,
       (o.origin).account_id,(o.origin).side,l.qty)
    =(r.release_ref,r.release_epoch,r.release_ref,r.release_epoch,r.symbol,l.account_id,l.side,r.closed_qty)
  AND l.basis::numeric*10000000000=l.qty::numeric*(o.origin).entry_price_raw
  AND ((l.side='LONG' AND (l.account_id,l.lot_id,l.version_before,l.predecessor_sha256,l.pnl)
           =(g.long_account,r.long_lot,r.long_version,r.long_predecessor_sha256,c.long_pnl)
        AND l.pnl::numeric=r.exit_notional::numeric-l.basis)
    OR (l.side='SHORT' AND (l.account_id,l.lot_id,l.version_before,l.predecessor_sha256,l.pnl)
           =(g.short_account,r.short_lot,r.short_version,r.short_predecessor_sha256,c.short_pnl)
        AND l.pnl::numeric=l.basis::numeric-r.exit_notional)));
$match$;
CREATE FUNCTION bitdx_v2_authority.guard_ordinary_terminal_cash_leg_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $leg$
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
 OR NOT bitdx_v2_authority.match_ordinary_terminal_cash_leg_v2(NEW) OR NOT EXISTS(
   SELECT FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
   WHERE (h.lot_id,h.state,h.version,h.chain_sha256,h.qty_raw,h.basis_raw,h.risk_raw,h.fee_raw)
   =(NEW.lot_id,'ACTIVE',NEW.version_before,NEW.predecessor_sha256,NEW.qty,NEW.basis,NEW.risk,NEW.fee)) THEN
  RAISE EXCEPTION 'terminal cash leg must match the exact current owned residual' USING ERRCODE='P8746'; END IF;
 RETURN NEW;
END $leg$;
CREATE TRIGGER ordinary_terminal_cash_leg_fence_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_terminal_cash_legs_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_terminal_cash_leg_v2();

CREATE FUNCTION bitdx_v2_authority.match_ordinary_terminal_posting_v2(p bitdx_v2_authority.ordinary_terminal_wallet_postings_v2)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $match$
 SELECT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 c
  JOIN bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 r ON r.effect_id=c.effect_id
  JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 owner ON owner.user_id=p.account_id
    AND (owner.release_ref,owner.release_epoch)=(r.release_ref,r.release_epoch)
  LEFT JOIN bitdx_v2_authority.ordinary_terminal_cash_legs_v2 l
   ON (l.effect_id,l.side,l.account_id,l.tx_id)=(p.effect_id,p.lane,p.account_id,p.tx_id)
  WHERE c.effect_id=p.effect_id AND c.tx_id=p.tx_id AND p.market='FUTURES' AND p.asset='BI2XUSD'
   AND ((p.lane='CLEARING' AND owner.custody_kind='ORDINARY_CLEARING'
      AND (p.account_id,p.total_before,p.total_after,p.locked_before,p.locked_after)
      =(c.custody_account,c.principal_before::numeric+c.surplus_before,c.principal_after::numeric+c.surplus_after,
        c.principal_before::numeric+c.surplus_before,c.principal_after::numeric+c.surplus_after))
    OR (p.lane IN('LONG','SHORT') AND owner.custody_kind='TRADER'
      AND bitdx_v2_authority.match_ordinary_terminal_cash_leg_v2(l)
      AND p.total_after-p.total_before=l.pnl AND p.locked_before-p.locked_after=l.risk::numeric+l.fee)));
$match$;

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_terminal_wallet_posting_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $posting$
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
 OR NOT bitdx_v2_authority.match_ordinary_terminal_posting_v2(NEW) THEN
  RAISE EXCEPTION 'terminal posting has no exact same-transaction receipt, owner and delta' USING ERRCODE='P8746'; END IF;
 RETURN NEW;
END $posting$;
CREATE FUNCTION bitdx_v2_authority.guard_ordinary_terminal_wallet_permit_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $permit$
DECLARE p bitdx_v2_authority.ordinary_terminal_wallet_postings_v2%ROWTYPE;
BEGIN
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_terminal_wallet_postings_v2
 WHERE (effect_id,lane)=(NEW.effect_id,NEW.lane);
 IF NOT FOUND OR current_setting('transaction_isolation')<>'serializable'
 OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
 OR (NEW.tx_id,NEW.account_id,NEW.market,NEW.asset,NEW.total_before,NEW.total_after,NEW.locked_before,NEW.locked_after)
    IS DISTINCT FROM (p.tx_id,p.account_id,p.market,p.asset,p.total_before,p.total_after,p.locked_before,p.locked_after)
 OR NOT bitdx_v2_authority.match_ordinary_terminal_posting_v2(p)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2 x
   WHERE (x.effect_id,x.lane)=(NEW.effect_id,NEW.lane)) THEN
  RAISE EXCEPTION 'terminal permit is not exactly bound or was already consumed' USING ERRCODE='P8746'; END IF;
 RETURN NEW;
END $permit$;
CREATE TRIGGER ordinary_terminal_wallet_posting_fence_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_terminal_wallet_postings_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_terminal_wallet_posting_v2();
CREATE TRIGGER ordinary_terminal_wallet_permit_fence_v2 BEFORE INSERT ON bitdx_v2_authority.ordinary_terminal_wallet_permits_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_terminal_wallet_permit_v2();

-- Exact one-use consumption, callable only by an owner-mounted wallet guard
-- after the legacy permit cases. The default V1 guard is not replaced here.
CREATE FUNCTION bitdx_v2_authority.consume_ordinary_terminal_wallet_permit_v2(
 who text,wallet_market text,wallet_asset text,old_total numeric,new_total numeric,old_hold numeric,new_hold numeric)
RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $consume$
DECLARE spent bitdx_v2_authority.ordinary_terminal_wallet_permits_v2%ROWTYPE;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR wallet_market IS DISTINCT FROM 'FUTURES' OR wallet_asset IS DISTINCT FROM 'BI2XUSD' THEN RETURN false; END IF;
 DELETE FROM bitdx_v2_authority.ordinary_terminal_wallet_permits_v2 x
 USING bitdx_v2_authority.ordinary_terminal_wallet_postings_v2 p
 WHERE (x.effect_id,x.lane,x.tx_id,x.account_id)=(p.effect_id,p.lane,p.tx_id,p.account_id)
 AND (x.tx_id,x.account_id,x.market,x.asset,x.total_before,x.total_after,x.locked_before,x.locked_after)
    =(pg_current_xact_id_if_assigned(),who,wallet_market,wallet_asset,old_total,new_total,old_hold,new_hold)
 AND bitdx_v2_authority.match_ordinary_terminal_posting_v2(p) RETURNING x.* INTO spent;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2(effect_id,lane,tx_id,account_id)
 VALUES(spent.effect_id,spent.lane,spent.tx_id,spent.account_id);
 RETURN true;
END $consume$;

-- This private helper is for a future scoped wallet guard fallback only.
-- It is explicitly called after, not instead of, all existing legacy cases.
CREATE FUNCTION bitdx_v2_authority.consume_ordinary_compound_native_wallet_permit_v2(
 who text,wallet_market text,wallet_asset text,old_total numeric,new_total numeric,old_hold numeric,new_hold numeric)
RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $consume$
DECLARE tx xid8:=pg_current_xact_id_if_assigned(); has_slice boolean; has_terminal boolean;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR tx IS NULL OR wallet_market IS DISTINCT FROM 'FUTURES' OR wallet_asset IS DISTINCT FROM 'BI2XUSD' THEN RETURN false; END IF;
 SELECT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_cash_permits_v2 x WHERE (x.tx_id,x.account_id)=(tx,who)),
        EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_wallet_permits_v2 x WHERE (x.tx_id,x.account_id)=(tx,who))
 INTO has_slice,has_terminal;
 IF has_slice AND has_terminal THEN RAISE EXCEPTION 'ambiguous compound wallet permit for one owner and transaction' USING ERRCODE='P8746'; END IF;
 IF has_terminal THEN
  RETURN bitdx_v2_authority.consume_ordinary_terminal_wallet_permit_v2(who,wallet_market,wallet_asset,old_total,new_total,old_hold,new_hold);
 END IF;
 IF has_slice THEN
  RETURN bitdx_v2_authority.consume_ordinary_partial_cash_permit_v2(who,wallet_market,wallet_asset,old_total,new_total,old_hold,new_hold);
 END IF;
 RETURN false;
END $consume$;

-- Common native commit audit. If no terminal exists, reuse every reviewed
-- v1/slice check unchanged. Otherwise audit the exact typed mixed history,
-- including original three-party V1 cash, v2 consumption witnesses, and
-- the current physical same-contract pool. No bare sum or fallback.
CREATE FUNCTION bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(rel text,ep bigint,book text)
RETURNS bitdx_v2_authority.ordinary_close_head_v2 LANGUAGE plpgsql STABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $audit$
DECLARE pool bitdx_v2_authority.ordinary_close_pools_v1%ROWTYPE; h bitdx_v2_authority.ordinary_close_head_v2;
 moves bitdx_v2_authority.ordinary_close_move_v2[];
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 r
   WHERE (r.release_ref,r.release_epoch,r.symbol)=(rel,ep,book)) THEN
  RETURN bitdx_v2_authority.audit_ordinary_native_compound_pool_v2(rel,ep,book);
 END IF;
 SELECT * INTO STRICT pool FROM bitdx_v2_authority.ordinary_close_pools_v1 p
 WHERE (p.release_ref,p.release_epoch,p.symbol)=(rel,ep,book);
 SELECT coalesce(array_agg(ROW(x.*)::bitdx_v2_authority.ordinary_close_move_v2 ORDER BY x.pool_version),
   '{}'::bitdx_v2_authority.ordinary_close_move_v2[]) INTO moves
 FROM (SELECT * FROM bitdx_v2_authority.ordinary_native_compound_close_movements_v2 m
       WHERE (m.release_ref,m.release_epoch,m.symbol)=(rel,ep,book) LIMIT 2049) x;
 h:=bitdx_v2_authority.fold_ordinary_native_compound_close_v2(rel,ep,book,pool.custody_user_id,pool.funded_raw,moves);
 IF (h.version,h.principal_raw,h.surplus_raw) IS DISTINCT FROM (pool.version,pool.principal_raw,pool.surplus_raw)
 OR NOT EXISTS(SELECT FROM public.user_balances b WHERE b.user_id=pool.custody_user_id AND b.market_type='FUTURES'
    AND b."BI2XUSD"=h.principal_raw::numeric+h.surplus_raw AND b."BI2XUSD_locked"=b."BI2XUSD")
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 r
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
      JOIN bitdx_v2_authority.ordinary_partial_permit_consumptions_v2 c USING(effect_id,kind,tx_id,account_id)
      WHERE p.effect_id=r.effect_id AND bitdx_v2_authority.match_ordinary_partial_posting_v2(p))<>3)
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 r
   WHERE (r.release_ref,r.release_epoch,r.symbol)=(rel,ep,book) AND
    (SELECT count(*) FROM bitdx_v2_authority.ordinary_terminal_wallet_postings_v2 p
      JOIN bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2 c USING(effect_id,lane,tx_id,account_id)
      WHERE p.effect_id=r.effect_id AND bitdx_v2_authority.match_ordinary_terminal_posting_v2(p))<>3) THEN
  RAISE EXCEPTION 'terminal mixed ledger differs from typed receipts, consumed permits or physical clearing wallet' USING ERRCODE='P8746';
 END IF;
 RETURN h;
END $audit$;

-- The independently signed terminal receipt and the cash envelope must both
-- have been staged in this transaction, while the authorized pair still
-- exists as active residuals. This derives the exact three economic intents;
-- the caller cannot submit arbitrary accounts or balance deltas.
CREATE FUNCTION bitdx_v2_authority.plan_ordinary_native_terminal_postings_v2(e text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $plan$
DECLARE r bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2%ROWTYPE;
 c bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 h bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE;
 targets record; old_total numeric; old_hold numeric; known_hold numeric; next_total numeric; next_hold numeric; n int:=0;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'terminal physical planning restricted to synthetic serializable fixture' USING ERRCODE='P8746'; END IF;
 SELECT * INTO c FROM bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 WHERE effect_id=e;
 IF NOT FOUND OR c.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned() THEN
  RAISE EXCEPTION 'terminal cash lacks a committed-authority receipt in this transaction' USING ERRCODE='P8746'; END IF;
 SELECT * INTO STRICT r FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 WHERE effect_id=e;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=c.grant_ref;
 PERFORM bitdx_v2_authority.require_ordinary_native_compound_demo_v2(c.grant_ref,'TERMINAL_RESIDUAL_CLOSE',
   r.effect_id,r.release_ref,r.release_epoch,r.symbol,r.writer_id,r.writer_generation,g.token_sha256,
   r.approval_sha256,g.long_account,g.short_account,r.long_lot,r.short_lot,r.long_version,r.short_version);
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1 q
   WHERE q.user_id IN(g.long_account,g.short_account,c.custody_account) AND (q.release_ref,q.release_epoch)=(r.release_ref,r.release_epoch)
   ORDER BY q.user_id FOR UPDATE;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>3 THEN RAISE EXCEPTION 'terminal requires two exact owners and separate clearing custody' USING ERRCODE='P8746'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id IN(r.long_lot,r.short_lot) ORDER BY lot_id FOR UPDATE;
 FOR targets IN SELECT * FROM (VALUES('LONG',g.long_account,r.long_lot,c.long_pnl),
        ('SHORT',g.short_account,r.short_lot,c.short_pnl),('CLEARING',c.custody_account,NULL::text,NULL::bigint))
    x(lane,who,lot,pnl) ORDER BY who LOOP
   SELECT b."BI2XUSD",b."BI2XUSD_locked" INTO STRICT old_total,old_hold FROM public.user_balances b
     WHERE b.user_id=targets.who AND b.market_type='FUTURES' FOR UPDATE;
   IF targets.lane='CLEARING' THEN
     IF (old_total,old_hold) IS DISTINCT FROM
       (c.principal_before::numeric+c.surplus_before,c.principal_before::numeric+c.surplus_before) THEN
      RAISE EXCEPTION 'terminal custody wallet differs from exact owned pool' USING ERRCODE='P8746'; END IF;
     next_total:=c.principal_after::numeric+c.surplus_after;
     next_hold:=next_total;
   ELSE
    SELECT * INTO STRICT h FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=targets.lot;
    SELECT coalesce(sum(q.risk_raw::numeric+q.fee_raw+q.opening_raw),0)+(SELECT coalesce(sum(p.position_locked_raw),0)
      FROM bitdx_v2_authority.ordinary_owned_active_positions_v2 p WHERE p.user_id=targets.who)
      INTO known_hold FROM bitdx_v2_authority.ordinary_order_holds_v1 q WHERE q.user_id=targets.who AND q.state='OPEN';
    IF old_hold IS DISTINCT FROM known_hold THEN
     RAISE EXCEPTION 'terminal owner collateral does not reconcile' USING ERRCODE='P8746'; END IF;
    INSERT INTO bitdx_v2_authority.ordinary_terminal_cash_legs_v2
     VALUES(e,targets.lane,c.tx_id,targets.lot,targets.who,h.version,h.chain_sha256,h.qty_raw,h.basis_raw,h.risk_raw,h.fee_raw,targets.pnl);
    next_total:=old_total+targets.pnl; next_hold:=old_hold-h.risk_raw::numeric-h.fee_raw;
   END IF;
   INSERT INTO bitdx_v2_authority.ordinary_terminal_wallet_postings_v2
    VALUES(e,targets.lane,c.tx_id,targets.who,'FUTURES','BI2XUSD',old_total,next_total,old_hold,next_hold);
 END LOOP;
END $plan$;

-- Real physical UPDATE body. It still cannot move money while the terminal
-- head CAS or the reviewed wallet/pool bridge is absent; any failure aborts
-- the same transaction. No permission or public entry point is registered.
CREATE FUNCTION bitdx_v2_authority.apply_ordinary_native_terminal_cash_v2(e text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $apply$
DECLARE c bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2%ROWTYPE;
 r bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2%ROWTYPE;
 p bitdx_v2_authority.ordinary_terminal_wallet_postings_v2%ROWTYPE; n int:=0;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'terminal settlement restricted to synthetic serializable fixture' USING ERRCODE='P8746'; END IF;
 SELECT * INTO c FROM bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 WHERE effect_id=e;
 IF NOT FOUND OR c.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned() THEN
  RAISE EXCEPTION 'terminal cash receipt unavailable in current transaction' USING ERRCODE='P8746'; END IF;
 SELECT * INTO STRICT r FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 WHERE effect_id=e;
 IF (SELECT count(*) FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
   JOIN bitdx_v2_authority.ordinary_terminal_cash_legs_v2 l ON l.lot_id=h.lot_id AND l.effect_id=e
   WHERE h.state='TERMINAL' AND h.last_effect_id=e AND h.transition_tx=c.tx_id AND h.version=l.version_before+1
     AND h.qty_raw=0 AND h.basis_raw=0 AND h.risk_raw=0 AND h.fee_raw=0)<>2 THEN
  RAISE EXCEPTION 'both physical terminal residual CAS results are required before payout' USING ERRCODE='P8746'; END IF;
 FOR p IN SELECT * FROM bitdx_v2_authority.ordinary_terminal_wallet_postings_v2
    WHERE effect_id=e AND tx_id=c.tx_id ORDER BY account_id LOOP
  IF NOT bitdx_v2_authority.match_ordinary_terminal_posting_v2(p) THEN
   RAISE EXCEPTION 'terminal physical posting differs from immutable intent' USING ERRCODE='P8746'; END IF;
  INSERT INTO bitdx_v2_authority.ordinary_terminal_wallet_permits_v2
   VALUES(e,p.lane,p.tx_id,p.account_id,p.market,p.asset,p.total_before,p.total_after,p.locked_before,p.locked_after);
  UPDATE public.user_balances b SET "BI2XUSD"=p.total_after,"BI2XUSD_locked"=p.locked_after,updated_at=clock_timestamp()
   WHERE b.user_id=p.account_id AND b.market_type=p.market
    AND (b."BI2XUSD",b."BI2XUSD_locked")=(p.total_before,p.locked_before);
  IF NOT FOUND THEN RAISE EXCEPTION 'terminal physical wallet CAS predecessor changed' USING ERRCODE='P8746'; END IF;
  n:=n+1;
 END LOOP;
 IF n<>3 THEN RAISE EXCEPTION 'terminal wallet needs exactly three authorized postings' USING ERRCODE='P8746'; END IF;
 UPDATE bitdx_v2_authority.ordinary_close_pools_v1 AS owned_pool
 SET principal_raw=c.principal_after,surplus_raw=c.surplus_after,version=c.pool_version
 WHERE (owned_pool.release_ref,owned_pool.release_epoch,owned_pool.symbol,owned_pool.custody_user_id,
        owned_pool.version::numeric+1,owned_pool.principal_raw,owned_pool.surplus_raw)
 =(r.release_ref,r.release_epoch,r.symbol,c.custody_account,c.pool_version::numeric,c.principal_before,c.surplus_before);
 IF NOT FOUND THEN RAISE EXCEPTION 'terminal physical clearing CAS predecessor changed' USING ERRCODE='P8746'; END IF;
 PERFORM bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(r.release_ref,r.release_epoch,r.symbol);
END $apply$;

CREATE FUNCTION bitdx_v2_authority.require_ordinary_terminal_permit_consumption_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_wallet_permits_v2 x
   WHERE (x.tx_id,x.account_id)=(NEW.tx_id,NEW.account_id))
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2 x
   WHERE (x.effect_id,x.lane,x.tx_id,x.account_id)=(NEW.effect_id,NEW.lane,NEW.tx_id,NEW.account_id))
 OR NOT EXISTS(SELECT FROM public.user_balances b WHERE (b.user_id,b.market_type,b."BI2XUSD",b."BI2XUSD_locked")
    =(NEW.account_id,NEW.market,NEW.total_after,NEW.locked_after) AND NEW.asset='BI2XUSD') THEN
  RAISE EXCEPTION 'unconsumed terminal permit or missing exact physical balance at COMMIT' USING ERRCODE='P8746';
 END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_terminal_permit_at_commit_v2 AFTER INSERT ON bitdx_v2_authority.ordinary_terminal_wallet_permits_v2
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_terminal_permit_consumption_v2();

CREATE FUNCTION bitdx_v2_authority.require_ordinary_terminal_cash_commit_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE r bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 n integer; net numeric; p bitdx_v2_authority.ordinary_terminal_wallet_postings_v2%ROWTYPE;
BEGIN
 SELECT * INTO STRICT r FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 WHERE effect_id=NEW.effect_id;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=NEW.grant_ref FOR UPDATE;
 IF current_setting('transaction_isolation')<>'serializable' OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
 OR g.expires_at<=clock_timestamp() OR g.not_before>clock_timestamp()
 OR (r.release_ref,r.release_epoch,r.symbol,r.writer_id,r.writer_generation,r.approval_ref,r.approval_sha256)
   IS DISTINCT FROM (g.release_ref,g.release_epoch,g.symbol,g.writer_id,g.writer_generation,g.terminal_approval_ref,g.terminal_approval_sha256)
 OR NEW.predecessor_slice_effect_id IS DISTINCT FROM g.slice_effect_id THEN
  RAISE EXCEPTION 'terminal commit has stale or different exact independently authorized demo scope' USING ERRCODE='P8746'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(g.release_ref,g.release_epoch,g.symbol,g.writer_generation,g.writer_id,g.token_sha256);
 PERFORM 1 FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1 a
 WHERE (a.release_ref,a.release_epoch,a.symbol,a.custody_user_id,a.approval_ref,a.asset)
  =(r.release_ref,r.release_epoch,r.symbol,NEW.custody_account,g.custody_approval_ref,'BI2XUSD')
 AND a.active AND a.approved_until>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'terminal same-contract funding authority missing at COMMIT' USING ERRCODE='P8746'; END IF;
 IF (SELECT count(*) FROM bitdx_v2_authority.ordinary_terminal_cash_legs_v2 l
    JOIN bitdx_v2_authority.ordinary_native_residual_heads_v2 h ON h.lot_id=l.lot_id
    JOIN bitdx_v2_authority.ordinary_native_residual_history_v2 j
      ON (j.lot_id,j.version_from,j.version_to,j.tx_id,j.terminal_effect_id)
        =(l.lot_id,l.version_before,h.version,NEW.tx_id,NEW.effect_id)
    WHERE l.effect_id=NEW.effect_id AND l.tx_id=NEW.tx_id AND h.state='TERMINAL'
     AND h.transition_tx=NEW.tx_id AND h.last_effect_id=NEW.effect_id AND h.version=l.version_before+1
     AND (j.step).previous_head_sha256=l.predecessor_sha256
     AND (h.qty_raw,h.basis_raw,h.risk_raw,h.fee_raw)=(0,0,0,0)
     AND bitdx_v2_authority.match_ordinary_terminal_cash_leg_v2(l))<>2 THEN
  RAISE EXCEPTION 'terminal commit missing both exact durable zero residuals and immutable histories' USING ERRCODE='P8746'; END IF;
 SELECT count(*),coalesce(sum(q.total_after-q.total_before),0) INTO n,net
 FROM bitdx_v2_authority.ordinary_terminal_wallet_postings_v2 q
 JOIN bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2 w USING(effect_id,lane,tx_id,account_id)
 WHERE q.effect_id=NEW.effect_id AND q.tx_id=NEW.tx_id;
 IF n<>3 OR net<>0 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_terminal_wallet_permits_v2 x WHERE x.effect_id=NEW.effect_id) THEN
  RAISE EXCEPTION 'terminal commit lacks exact three consumed balanced permits' USING ERRCODE='P8746'; END IF;
 FOR p IN SELECT * FROM bitdx_v2_authority.ordinary_terminal_wallet_postings_v2 WHERE effect_id=NEW.effect_id LOOP
  IF NOT bitdx_v2_authority.match_ordinary_terminal_posting_v2(p) OR NOT EXISTS(
   SELECT FROM public.user_balances b WHERE (b.user_id,b.market_type,b."BI2XUSD",b."BI2XUSD_locked")
    =(p.account_id,p.market,p.total_after,p.locked_after) AND p.asset='BI2XUSD') THEN
   RAISE EXCEPTION 'terminal committed physical cash differs from exact owner intent' USING ERRCODE='P8746'; END IF;
 END LOOP;
 PERFORM bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(r.release_ref,r.release_epoch,r.symbol);
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER ordinary_terminal_cash_at_commit_v2 AFTER INSERT
 ON bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.require_ordinary_terminal_cash_commit_v2();

-- Terminal history is derived from the same physical ledger and exact
-- posting as the wallet permit. Terminal receipt values are never reused as
-- a silent "full-lot v1" request.
CREATE FUNCTION bitdx_v2_authority.read_ordinary_native_terminal_step_v2(e text,lot text)
RETURNS bitdx_v2_authority.ordinary_residual_step_v2 LANGUAGE plpgsql STABLE
SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $step$
DECLARE s bitdx_v2_authority.ordinary_residual_step_v2;
BEGIN
 SELECT 'TERMINAL_RESIDUAL_CLOSE'::text,r.effect_id,r.trade_id,r.release_ref,r.release_epoch,r.symbol,
 l.lot_id,l.account_id,l.side,o.opening_effect_id,l.version_before,l.version_before+1,
 l.predecessor_sha256,r.candidate_sha256,r.command_sha256,r.approval_sha256,
 l.qty,l.basis,l.risk,l.fee,r.exit_notional,l.pnl,r.closing_fee INTO s
 FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 r
 JOIN bitdx_v2_authority.ordinary_terminal_cash_legs_v2 l ON l.effect_id=r.effect_id AND l.lot_id=lot
 JOIN bitdx_v2_authority.ordinary_native_residual_origins_v2 o ON o.lot_id=l.lot_id
 JOIN bitdx_v2_authority.ordinary_terminal_wallet_postings_v2 p ON p.effect_id=r.effect_id AND p.lane=l.side
   AND p.account_id=l.account_id AND p.tx_id=l.tx_id AND p.tx_id=pg_current_xact_id_if_assigned()
 WHERE r.effect_id=e AND bitdx_v2_authority.match_ordinary_terminal_posting_v2(p);
 IF NOT FOUND THEN RAISE EXCEPTION 'no same-transaction approved terminal receipt and owner posting' USING ERRCODE='P8746'; END IF;
 RETURN s;
END $step$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.guard_ordinary_native_residual_history_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $history$
DECLARE h bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE; s bitdx_v2_authority.ordinary_residual_step_v2;
BEGIN
 IF NEW.terminal_effect_id IS NOT NULL THEN
  IF current_setting('transaction_isolation')<>'serializable' OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
   OR NEW.slice_effect_id IS NOT NULL THEN
    RAISE EXCEPTION 'terminal residual history must be same-transaction and exclusive' USING ERRCODE='P8746'; END IF;
  SELECT * INTO h FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=NEW.lot_id FOR UPDATE;
  IF NOT FOUND OR h.state<>'ACTIVE' OR h.version IS DISTINCT FROM NEW.version_from THEN
    RAISE EXCEPTION 'terminal history has stale active predecessor' USING ERRCODE='P8746'; END IF;
  s:=bitdx_v2_authority.read_ordinary_native_terminal_step_v2(NEW.terminal_effect_id,NEW.lot_id);
  IF s IS DISTINCT FROM NEW.step OR s.previous_head_sha256 IS DISTINCT FROM h.chain_sha256 THEN
    RAISE EXCEPTION 'terminal history differs from physical receipt/permit evidence' USING ERRCODE='P8746'; END IF;
  RETURN NEW;
 END IF;
 IF current_setting('transaction_isolation')<>'serializable' OR NEW.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
 OR NEW.slice_effect_id IS NULL OR NEW.terminal_effect_id IS NOT NULL THEN
  RAISE EXCEPTION 'terminal native cash lane not composed, or residual step is not transaction-bound' USING ERRCODE='P8744'; END IF;
 SELECT * INTO h FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=NEW.lot_id FOR UPDATE;
 IF NOT FOUND OR h.state NOT IN('STAGED','ACTIVE') OR h.version IS DISTINCT FROM NEW.version_from THEN
  RAISE EXCEPTION 'stale or noncurrent native lot revision' USING ERRCODE='P8744'; END IF;
 s:=bitdx_v2_authority.read_ordinary_native_slice_step_v2(NEW.slice_effect_id,NEW.lot_id);
 IF s IS DISTINCT FROM NEW.step OR s.previous_head_sha256 IS DISTINCT FROM h.chain_sha256 THEN
  RAISE EXCEPTION 'native residual step differs from independently bound exact receipt' USING ERRCODE='P8744'; END IF;
 RETURN NEW;
END $history$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.guard_ordinary_native_residual_head_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $head$
DECLARE a bitdx_v2_authority.ordinary_residual_origin_v2; result bitdx_v2_authority.ordinary_residual_head_v2;
 steps bitdx_v2_authority.ordinary_residual_step_v2[]; lane text;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'native residual heads cannot be removed' USING ERRCODE='P8744'; END IF;
 IF current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'serializable physical residual operation required' USING ERRCODE='P8744'; END IF;
 SELECT (o.origin).* INTO a FROM bitdx_v2_authority.ordinary_native_residual_origins_v2 o WHERE o.lot_id=NEW.lot_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'physical head has no owned anchor' USING ERRCODE='P8744'; END IF;
 IF TG_OP='INSERT' THEN
  IF NEW.version IS DISTINCT FROM 1 OR NEW.state IS DISTINCT FROM 'STAGED' OR NEW.transition_tx IS NOT NULL THEN
   RAISE EXCEPTION 'only a native version-1 staging head can be created directly' USING ERRCODE='P8744'; END IF;
  steps:='{}';
  lane:='STAGED';
 ELSE
  IF NEW.lot_id IS DISTINCT FROM OLD.lot_id OR NEW.version::numeric IS DISTINCT FROM OLD.version::numeric+1
    OR OLD.state NOT IN('STAGED','ACTIVE') OR NEW.transition_tx IS DISTINCT FROM pg_current_xact_id_if_assigned()
    OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_history_v2 j
    WHERE (j.lot_id,j.version_from,j.version_to,j.tx_id)= (OLD.lot_id,OLD.version,NEW.version,NEW.transition_tx)
      AND (j.step).previous_head_sha256=OLD.chain_sha256) THEN
   RAISE EXCEPTION 'physical residual CAS has no exact current native posting step' USING ERRCODE='P8744'; END IF;
  SELECT array_agg(j.step ORDER BY j.version_from) INTO steps
  FROM (SELECT step,version_from FROM bitdx_v2_authority.ordinary_native_residual_history_v2
        WHERE lot_id=OLD.lot_id ORDER BY version_from LIMIT 2049) j;
  lane:='ACTIVE';
 END IF;
 result:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,steps);
 IF TG_OP='UPDATE' AND NOT result.active THEN lane:='TERMINAL'; END IF;
 IF (NEW.state,NEW.version,NEW.qty_raw,NEW.basis_raw,NEW.risk_raw,NEW.fee_raw,NEW.last_effect_id,NEW.chain_sha256)
 IS DISTINCT FROM (lane,result.version,result.qty_raw,result.basis_raw,result.risk_raw,result.fee_raw,result.last_effect_id,result.chain_sha256) THEN
   RAISE EXCEPTION 'physical residual head diverges from exact immutable lineage' USING ERRCODE='P8744'; END IF;
 RETURN NEW;
END $head$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.require_ordinary_native_residual_history_commit_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
BEGIN
 IF NEW.terminal_effect_id IS NOT NULL THEN
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
    JOIN bitdx_v2_authority.ordinary_terminal_cash_legs_v2 l ON l.effect_id=NEW.terminal_effect_id AND l.lot_id=h.lot_id
    JOIN bitdx_v2_authority.ordinary_terminal_wallet_postings_v2 p
      ON (p.effect_id,p.lane,p.tx_id,p.account_id)=(l.effect_id,l.side,l.tx_id,l.account_id)
    JOIN bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2 c
      ON (c.effect_id,c.lane,c.tx_id,c.account_id)=(p.effect_id,p.lane,p.tx_id,p.account_id)
    WHERE (h.lot_id,h.version,h.transition_tx,h.last_effect_id,h.state,h.qty_raw,h.basis_raw,h.risk_raw,h.fee_raw)
        =(NEW.lot_id,NEW.version_to,NEW.tx_id,NEW.terminal_effect_id,'TERMINAL',0,0,0,0)
      AND (l.version_before,l.predecessor_sha256)=(NEW.version_from,(NEW.step).previous_head_sha256)
      AND bitdx_v2_authority.match_ordinary_terminal_posting_v2(p)) THEN
    RAISE EXCEPTION 'terminal history failed to commit physical zero head with consumed owner cash permit' USING ERRCODE='P8746'; END IF;
  RETURN NULL;
 END IF;
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
    JOIN bitdx_v2_authority.ordinary_partial_native_cas_seals_v2 c ON c.lot_id=h.lot_id AND c.successor_digest=h.chain_sha256
    WHERE (h.lot_id,h.version,h.transition_tx,h.last_effect_id,h.state)
    =(NEW.lot_id,NEW.version_to,NEW.tx_id,NEW.slice_effect_id,'ACTIVE')
    AND (c.effect_id,c.owner_side,c.tx_id,c.version_before,c.version_after,c.predecessor_digest)
    =(NEW.slice_effect_id,(NEW.step).side,NEW.tx_id,NEW.version_from,NEW.version_to,(NEW.step).previous_head_sha256)) THEN
  RAISE EXCEPTION 'native residual history did not commit the exact physical head and cash CAS seal' USING ERRCODE='P8744';
 END IF;
 RETURN NULL;
END $commit$;

CREATE FUNCTION bitdx_v2_authority.apply_ordinary_native_terminal_heads_v2(e text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $apply$
DECLARE cash bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2%ROWTYPE;
 l bitdx_v2_authority.ordinary_terminal_cash_legs_v2%ROWTYPE;
 old bitdx_v2_authority.ordinary_native_residual_heads_v2%ROWTYPE;
 a bitdx_v2_authority.ordinary_residual_origin_v2;
 s bitdx_v2_authority.ordinary_residual_step_v2;
 result bitdx_v2_authority.ordinary_residual_head_v2;
 steps bitdx_v2_authority.ordinary_residual_step_v2[];
 n int:=0;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'native terminal CAS restricted to the owned serializable fixture' USING ERRCODE='P8746'; END IF;
 SELECT * INTO cash FROM bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 WHERE effect_id=e;
 IF NOT FOUND OR cash.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned() THEN
  RAISE EXCEPTION 'terminal CAS has no exact same-transaction cash receipt' USING ERRCODE='P8746'; END IF;
 FOR l IN SELECT * FROM bitdx_v2_authority.ordinary_terminal_cash_legs_v2 WHERE effect_id=e ORDER BY lot_id LOOP
  SELECT * INTO STRICT old FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=l.lot_id FOR UPDATE;
  IF (old.state,old.version,old.chain_sha256,old.qty_raw,old.basis_raw,old.risk_raw,old.fee_raw,old.last_effect_id)
    IS DISTINCT FROM ('ACTIVE'::text,l.version_before,l.predecessor_sha256,l.qty,l.basis,l.risk,l.fee,cash.predecessor_slice_effect_id) THEN
   RAISE EXCEPTION 'terminal native physical residual predecessor changed' USING ERRCODE='P8746'; END IF;
  s:=bitdx_v2_authority.read_ordinary_native_terminal_step_v2(e,l.lot_id);
  INSERT INTO bitdx_v2_authority.ordinary_native_residual_history_v2
   VALUES(l.lot_id,l.version_before,l.version_before+1,NULL,e,s,cash.tx_id);
  SELECT (o.origin).* INTO STRICT a FROM bitdx_v2_authority.ordinary_native_residual_origins_v2 o WHERE o.lot_id=l.lot_id;
  SELECT array_agg(h.step ORDER BY h.version_from) INTO steps
   FROM (SELECT step,version_from FROM bitdx_v2_authority.ordinary_native_residual_history_v2
        WHERE lot_id=l.lot_id ORDER BY version_from LIMIT 2049) h;
  result:=bitdx_v2_authority.fold_ordinary_residual_lineage_v2(a,steps);
  IF (result.active,result.qty_raw,result.basis_raw,result.risk_raw,result.fee_raw,result.version)
     IS DISTINCT FROM (false,0::bigint,0::bigint,0::bigint,0::bigint,l.version_before+1) THEN
   RAISE EXCEPTION 'terminal closure did not consume the full exact residual and lock' USING ERRCODE='P8746'; END IF;
  UPDATE bitdx_v2_authority.ordinary_native_residual_heads_v2
   SET state='TERMINAL',version=result.version,qty_raw=0,basis_raw=0,risk_raw=0,fee_raw=0,
       last_effect_id=e,chain_sha256=result.chain_sha256,transition_tx=cash.tx_id
   WHERE lot_id=l.lot_id AND state='ACTIVE' AND version=old.version AND chain_sha256=old.chain_sha256;
  IF NOT FOUND THEN RAISE EXCEPTION 'terminal physical residual CAS failed' USING ERRCODE='P8746'; END IF;
  n:=n+1;
 END LOOP;
 IF n<>2 THEN RAISE EXCEPTION 'terminal physical CAS requires both exact residuals' USING ERRCODE='P8746'; END IF;
END $apply$;

-- Private staged-receipt transaction driver. The caller may only reply
-- after COMMIT. For a cold exact replay, return the already committed outcome
-- instead of reapplying any terminal permit or wallet write.
CREATE FUNCTION bitdx_v2_authority.execute_ordinary_native_terminal_v2(
 e text,grant_arg text,command_sha bytea,writer text,gen bigint,token bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $execute$
DECLARE r bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2%ROWTYPE;
 c bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 replay boolean;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR octet_length(command_sha) IS DISTINCT FROM 32 OR octet_length(token) IS DISTINCT FROM 32 THEN
  RAISE EXCEPTION 'terminal execution limited to the exact disposable scope' USING ERRCODE='P8746'; END IF;
 SELECT * INTO c FROM bitdx_v2_authority.ordinary_native_compound_terminal_cash_v2 WHERE effect_id=e;
 IF NOT FOUND OR c.grant_ref IS DISTINCT FROM grant_arg THEN
  RAISE EXCEPTION 'terminal receipt or authenticated grant not staged' USING ERRCODE='P8746'; END IF;
 SELECT * INTO STRICT r FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 WHERE effect_id=e;
 SELECT * INTO STRICT g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=grant_arg;
 IF (r.command_sha256,r.writer_id,r.writer_generation,g.token_sha256) IS DISTINCT FROM (command_sha,writer,gen,token)
 OR (r.effect_id,r.release_ref,r.release_epoch,r.symbol,r.approval_ref,r.approval_sha256)
    IS DISTINCT FROM (g.terminal_effect_id,g.release_ref,g.release_epoch,g.symbol,g.terminal_approval_ref,g.terminal_approval_sha256) THEN
  RAISE EXCEPTION 'changed terminal command, writer fence or owner scope' USING ERRCODE='P8746'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(r.release_ref,r.release_epoch,r.symbol,gen,writer,token);
 replay:=c.tx_id IS DISTINCT FROM pg_current_xact_id_if_assigned();
 IF replay THEN
  IF (SELECT count(*) FROM bitdx_v2_authority.ordinary_terminal_wallet_postings_v2 p
   JOIN bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2 x USING(effect_id,lane,tx_id,account_id)
   WHERE p.effect_id=e AND p.tx_id=c.tx_id AND bitdx_v2_authority.match_ordinary_terminal_posting_v2(p))<>3 THEN
   RAISE EXCEPTION 'old terminal receipt lacks exact durable permit consumption' USING ERRCODE='P8746'; END IF;
  PERFORM bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(r.release_ref,r.release_epoch,r.symbol);
 ELSE
  PERFORM bitdx_v2_authority.plan_ordinary_native_terminal_postings_v2(e);
  PERFORM bitdx_v2_authority.apply_ordinary_native_terminal_heads_v2(e);
  PERFORM bitdx_v2_authority.apply_ordinary_native_terminal_cash_v2(e);
 END IF;
 RETURN jsonb_build_object('version',2,'kind','TERMINAL_RESIDUAL_CLOSE','effectId',r.effect_id,'tradeId',r.trade_id,
   'symbol',r.symbol,'commandSha256',encode(r.command_sha256,'hex'),'longPnlRaw',c.long_pnl,'shortPnlRaw',c.short_pnl,
   'poolVersion',c.pool_version,'replayed',replay);
END $execute$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_terminal_cash_legs_v2,bitdx_v2_authority.ordinary_terminal_wallet_postings_v2,
 bitdx_v2_authority.ordinary_terminal_wallet_permits_v2,bitdx_v2_authority.ordinary_terminal_permit_consumptions_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.match_ordinary_terminal_cash_leg_v2(bitdx_v2_authority.ordinary_terminal_cash_legs_v2),
 bitdx_v2_authority.guard_ordinary_terminal_cash_leg_v2(),
 bitdx_v2_authority.match_ordinary_terminal_posting_v2(bitdx_v2_authority.ordinary_terminal_wallet_postings_v2),
 bitdx_v2_authority.guard_ordinary_terminal_wallet_posting_v2(),bitdx_v2_authority.guard_ordinary_terminal_wallet_permit_v2(),
 bitdx_v2_authority.consume_ordinary_terminal_wallet_permit_v2(text,text,text,numeric,numeric,numeric,numeric),
 bitdx_v2_authority.consume_ordinary_compound_native_wallet_permit_v2(text,text,text,numeric,numeric,numeric,numeric),
 bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(text,bigint,text),
 bitdx_v2_authority.plan_ordinary_native_terminal_postings_v2(text),bitdx_v2_authority.apply_ordinary_native_terminal_cash_v2(text),
 bitdx_v2_authority.require_ordinary_terminal_permit_consumption_v2(),bitdx_v2_authority.require_ordinary_terminal_cash_commit_v2(),
 bitdx_v2_authority.read_ordinary_native_terminal_step_v2(text,text),bitdx_v2_authority.apply_ordinary_native_terminal_heads_v2(text),
 bitdx_v2_authority.execute_ordinary_native_terminal_v2(text,text,bytea,text,bigint,bytea) FROM PUBLIC;
COMMIT;
