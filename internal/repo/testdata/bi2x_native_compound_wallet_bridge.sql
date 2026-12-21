-- Disposable-only opt-in bridge, never a release migration.
-- Keep all original V1 permit cases. Add only an exact V2 fallback if every
-- legacy path refused the write. Scope the pool's alternate commit audit to
-- BI2X with a real V2 receipt, retaining all legacy inventory paths.
BEGIN;
DO $owned_fixture$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
   OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'native compound wallet bridge requires owned local disposable fixture' USING ERRCODE='P8746';
 END IF;
END $owned_fixture$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

DO $bridge$
DECLARE wallet_oid oid:='bitdx_v2_authority.guard_ordinary_hold_custody_v1()'::regprocedure;
 pool_oid oid:='bitdx_v2_authority.verify_ordinary_close_pool_commit_v1()'::regprocedure;
 partial_oid oid:='bitdx_v2_authority.require_ordinary_partial_cash_commit_v2()'::regprocedure;
 body text; original text; old text; patched text; fallback text; body_hash text;
BEGIN
 SELECT p.prosrc INTO STRICT original FROM pg_proc p WHERE p.oid=wallet_oid;
 body_hash:=encode(sha256(convert_to(original,'UTF8')),'hex');
 IF body_hash<>'832943e173c7dfc08bc2eebe4ff7cc6823a257366bac6f1c604c38f542213c93' THEN
  RAISE EXCEPTION 'canonical V1 wallet guard fingerprint differs (fixture only)' USING ERRCODE='P8746'; END IF;
 old:=$needle$ IF NOT FOUND THEN RAISE EXCEPTION 'custody write not wallet authorized' USING ERRCODE='P8701'; END IF;$needle$;
 fallback:=$branch$ IF NOT FOUND THEN
  IF bitdx_v2_authority.consume_ordinary_compound_native_wallet_permit_v2(
      OLD.user_id,OLD.market_type,'BI2XUSD',OLD."BI2XUSD",NEW."BI2XUSD",OLD."BI2XUSD_locked",NEW."BI2XUSD_locked") THEN
   RETURN NEW;
  END IF;
  RAISE EXCEPTION 'custody write not wallet authorized' USING ERRCODE='P8701';
 END IF;$branch$;
 body:=pg_get_functiondef(wallet_oid);
 IF (length(body)-length(replace(body,old,'')))<>length(old) THEN
  RAISE EXCEPTION 'canonical V1 wallet fallback anchor differs' USING ERRCODE='P8746'; END IF;
 patched:=replace(body,old,fallback);
 EXECUTE patched;
 IF replace((SELECT p.prosrc FROM pg_proc p WHERE p.oid=wallet_oid),fallback,old) IS DISTINCT FROM original THEN
  RAISE EXCEPTION 'V1 physical custody body changed outside exact V2 fallback' USING ERRCODE='P8746'; END IF;

 SELECT p.prosrc INTO STRICT original FROM pg_proc p WHERE p.oid=pool_oid;
 body_hash:=encode(sha256(convert_to(original,'UTF8')),'hex');
 IF body_hash<>'5c008ef6472f55011ad709303a8feef94cbab6af741047f38e945b2da963a8f5' THEN
  RAISE EXCEPTION 'canonical V1 pool guard fingerprint differs (fixture only)' USING ERRCODE='P8746'; END IF;
 old:=$needle$ SELECT cur.funded_raw+coalesce(sum(principal_after::numeric-principal_before),0),$needle$;
 fallback:=$branch$ IF cur.symbol='BI2X-BI2XUSD' AND (
  EXISTS(SELECT FROM bitdx_v2_authority.ordinary_partial_posted_close_v2 s
    WHERE (s.release_ref,s.release_epoch,s.symbol)=(cur.release_ref,cur.release_epoch,cur.symbol))
  OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2 t
    WHERE (t.release_ref,t.release_epoch,t.symbol)=(cur.release_ref,cur.release_epoch,cur.symbol))) THEN
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1 a
    WHERE (a.release_ref,a.release_epoch,a.symbol,a.funded_raw,a.custody_user_id)
     =(cur.release_ref,cur.release_epoch,cur.symbol,cur.funded_raw,cur.custody_user_id)
     AND a.active AND a.approved_until>clock_timestamp()) THEN
   RAISE EXCEPTION 'owned BI2X clearing proof unavailable at compound COMMIT' USING ERRCODE='P8746';
  END IF;
  PERFORM bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(cur.release_ref,cur.release_epoch,cur.symbol);
  RETURN NULL;
 END IF;
 SELECT cur.funded_raw+coalesce(sum(principal_after::numeric-principal_before),0),$branch$;
 body:=pg_get_functiondef(pool_oid);
 IF (length(body)-length(replace(body,old,'')))<>length(old) THEN
  RAISE EXCEPTION 'canonical V1 pool bridge anchor differs' USING ERRCODE='P8746'; END IF;
 EXECUTE replace(body,old,fallback);
 IF replace((SELECT p.prosrc FROM pg_proc p WHERE p.oid=pool_oid),fallback,old) IS DISTINCT FROM original THEN
  RAISE EXCEPTION 'V1 pool body changed outside exact compound branch' USING ERRCODE='P8746'; END IF;

 -- This is an existing V2-only guard, not a legacy path. Its reviewed
 -- authorization and permit checks remain; the last physical audit now
 -- accepts only a complete typed V1/slice/terminal chain.
 old:=' PERFORM bitdx_v2_authority.audit_ordinary_close_cash_transition_v2(NEW.release_ref,NEW.release_epoch,NEW.symbol);';
 fallback:=' PERFORM bitdx_v2_authority.audit_ordinary_native_terminal_pool_v2(NEW.release_ref,NEW.release_epoch,NEW.symbol);';
 SELECT p.prosrc INTO STRICT original FROM pg_proc p WHERE p.oid=partial_oid;
 body:=pg_get_functiondef(partial_oid);
 IF (length(body)-length(replace(body,old,'')))<>length(old) THEN
  RAISE EXCEPTION 'reviewed V2 slice cash audit anchor differs' USING ERRCODE='P8746'; END IF;
 EXECUTE replace(body,old,fallback);
 IF replace((SELECT p.prosrc FROM pg_proc p WHERE p.oid=partial_oid),fallback,old) IS DISTINCT FROM original THEN
  RAISE EXCEPTION 'V2 slice guard changed outside exact shared audit call' USING ERRCODE='P8746'; END IF;
END
$bridge$;
COMMIT;
