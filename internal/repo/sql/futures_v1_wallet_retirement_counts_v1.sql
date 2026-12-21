-- Optional source-only audit function. No application startup migration,
-- grants, new writer, inventory signatures, ledger mutation, or activation.
-- A database owner provisions a dedicated NOLOGIN count owner in this schema
-- with SELECT on the two exact source tables, and a separate aggregate-only
-- reader. Neither may be a backend or wallet writer.
BEGIN;
SET LOCAL ROLE bitdx_v1_wallet_retirement_owner;
SET LOCAL search_path=pg_catalog,bitdx_v1_wallet_retirement,pg_temp;

CREATE FUNCTION bitdx_v1_wallet_retirement.observe_wallet_counts_v1()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v1_wallet_retirement,pg_temp AS $observe$
DECLARE data jsonb;
BEGIN
 IF session_user<>'bitdx_v1_wallet_retirement_reader' OR current_setting('transaction_read_only')<>'on'
  OR current_setting('transaction_isolation')<>'serializable'
  OR (SELECT count(*) FROM pg_class c JOIN pg_namespace s ON s.oid=c.relnamespace
    WHERE s.nspname='public' AND c.relname IN('user_balances','internal_idempotency_keys') AND c.relkind='r'
      AND NOT c.relrowsecurity AND NOT c.relforcerowsecurity
      AND has_table_privilege(current_user,c.oid,'SELECT')
      AND NOT has_table_privilege(current_user,c.oid,'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER,REFERENCES'))<>2
  OR (SELECT count(*) FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid
    JOIN pg_namespace s ON s.oid=c.relnamespace
   WHERE NOT a.attisdropped AND a.attnum>0 AND s.nspname='public' AND c.relname='user_balances'
    AND a.attname IN('BI2X','BI2X_locked','BI2XUSD','BI2XUSD_locked','BTC','BTC_locked','USDC','USDC_locked','USDT','USDT_locked')
    AND a.attnotnull AND a.atttypid='numeric'::regtype AND format_type(a.atttypid,a.atttypmod)='numeric(38,0)')<>10
 THEN RAISE EXCEPTION 'explicit read-only authoritative wallet source scope required' USING ERRCODE='P8701'; END IF;

 WITH futures AS MATERIALIZED (
  SELECT updated_at,"BI2X","BI2X_locked","BI2XUSD","BI2XUSD_locked","BTC","BTC_locked","USDC","USDC_locked","USDT","USDT_locked"
   FROM public.user_balances WHERE market_type='FUTURES'
 ), cells AS (
  SELECT s.asset,s.cash,s.locked FROM futures f CROSS JOIN LATERAL (VALUES
   ('BI2X',f."BI2X",f."BI2X_locked"),('BI2XUSD',f."BI2XUSD",f."BI2XUSD_locked"),('BTC',f."BTC",f."BTC_locked"),
   ('USDC',f."USDC",f."USDC_locked"),('USDT',f."USDT",f."USDT_locked")) s(asset,cash,locked)
 ), asset_counts AS (
  SELECT a.asset,count(c.cash) FILTER(WHERE c.cash<>0) AS cash_cells,
    count(c.locked) FILTER(WHERE c.locked>0) AS locked_cells,
    count(c.cash) FILTER(WHERE c.cash<0 OR c.locked<0 OR c.cash<c.locked) AS invalid_cells,
    CASE WHEN count(c.cash) FILTER(WHERE c.cash<0 OR c.locked<0 OR c.cash<c.locked)=0
         THEN coalesce(sum(c.locked),0)::text END AS observed_locked
  FROM (VALUES ('BI2X'),('BI2XUSD'),('BTC'),('USDC'),('USDT')) a(asset)
  LEFT JOIN cells c ON c.asset=a.asset GROUP BY a.asset
 ), posting AS (
  SELECT count(*) FILTER(WHERE endpoint='/internal/settlement/fill') AS fills,
   count(*) FILTER(WHERE endpoint='/internal/balance/lock') AS locks,
   count(*) FILTER(WHERE endpoint='/internal/balance/unlock') AS unlocks,
   count(*) FILTER(WHERE endpoint='/internal/settlement/fill' AND request !~ '^[0-9a-f]{64}$') AS unknown,
   coalesce((extract(epoch FROM max(created_at))*1000000)::bigint,0) AS last_us
  FROM public.internal_idempotency_keys
  WHERE endpoint IN('/internal/settlement/fill','/internal/balance/lock','/internal/balance/unlock')
 )
 SELECT jsonb_build_object(
  'futuresWalletRows',(SELECT count(*) FROM futures),
  'unknownMarketTypeWalletRows',(SELECT count(*) FROM public.user_balances
    WHERE market_type IS NULL OR market_type NOT IN ('SPOT','FUTURES','OPTIONS')),
  'lastWalletBalanceUpdateUS',(SELECT coalesce((extract(epoch FROM max(updated_at))*1000000)::bigint,0) FROM futures),
  'missingFuturesWalletUpdateRows',(SELECT count(*) FROM futures WHERE updated_at IS NULL),
  'assets',(SELECT jsonb_agg(jsonb_build_object('asset',asset,'nonzeroCashCells',cash_cells,
    'positiveLockedCells',locked_cells,'invalidCashOrLockCells',invalid_cells,'observedLockedRaw',observed_locked) ORDER BY asset COLLATE "C") FROM asset_counts),
  'historicalUnattributedFillCompletionReceipts',p.fills,'historicalUnattributedLockCompletionReceipts',p.locks,
  'historicalUnattributedUnlockCompletionReceipts',p.unlocks,'unknownFillCompletionFingerprintRows',p.unknown,
  'lastScopedCompletionReceiptUS',p.last_us)
  INTO STRICT data FROM posting p;
 RETURN data;
END $observe$;

REVOKE ALL ON FUNCTION bitdx_v1_wallet_retirement.observe_wallet_counts_v1() FROM PUBLIC;
COMMIT;
