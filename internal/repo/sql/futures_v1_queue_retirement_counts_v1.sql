-- Optional count-only view function for the exact colocated native queues.
-- No grants, schema install at startup, job changes or retirement signature.
BEGIN;
SET LOCAL ROLE bitdx_v1_queue_retirement_owner;
SET LOCAL search_path=pg_catalog,bitdx_v1_queue_retirement,pg_temp;
CREATE FUNCTION bitdx_v1_queue_retirement.observe_queue_counts_v1()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v1_queue_retirement,pg_temp AS $observe$
DECLARE result jsonb;
BEGIN
 IF session_user<>'bitdx_v1_queue_retirement_reader' OR current_setting('transaction_read_only')<>'on'
 OR current_setting('transaction_isolation')<>'serializable' OR
 (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND c.relname IN('engine_state_meta','settlement_journal','attachment_outbox',
   'event_outbox','pending_backend_sync','engine_backfill_failures') AND c.relkind='r'
  AND NOT c.relrowsecurity AND NOT c.relforcerowsecurity AND has_table_privilege(current_user,c.oid,'SELECT')
  AND NOT has_table_privilege(current_user,c.oid,'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER,REFERENCES'))<>6
 OR (SELECT count(*) FROM public.engine_state_meta)<>1
 THEN RAISE EXCEPTION 'complete read-only colocated native queue scope required' USING ERRCODE='P8701'; END IF;

 WITH markets(symbol) AS (VALUES ('ADA-BI2XUSD'),('AVAX-BI2XUSD'),('BI2X-BI2XUSD'),('BTC-BI2XUSD'),('DOGE-BI2XUSD'),
 ('ETH-BI2XUSD'),('LINK-BI2XUSD'),('SOL-BI2XUSD'),('TAO-BI2XUSD'),('XRP-BI2XUSD')),
 events AS MATERIALIZED (
  SELECT e.created_at,CASE
   WHEN jsonb_typeof(e.payload)='object' AND jsonb_typeof(e.payload->'sequenceNumber')='number' AND
    e.payload->>'sequenceNumber' ~ '^[1-9][0-9]{0,19}$' AND e.payload->>'type' IN
      ('ORDER_ACCEPTED','ORDER_OPEN','ORDER_AMENDED','ORDER_FILLED','ORDER_PARTIALLY_FILLED','ORDER_CANCELLED','ORDER_REJECTED',
       'ORDER_EXPIRED','TRADE','TRADE_SETTLEMENT_FAILED','BOOK_DELTA','LIQUIDATION','FUNDING','MARGIN_CALL_ALERT','REALIZED_PNL')
    AND (e.payload->>'market') IN('FUTURES','SPOT','OPTIONS')
    AND coalesce(e.payload->>'symbol','')<>'' THEN (e.payload->>'market') END AS market,
   e.payload->>'symbol' AS symbol,e.payload->>'type' AS kind
  FROM public.event_outbox e
 ), protection AS MATERIALIZED (
  SELECT q.created_at,q.state,q.symbol, CASE
   WHEN jsonb_typeof(q.body)='object' AND q.body->>'market' IN ('FUTURES','SPOT','OPTIONS') AND q.body->>'symbol'=q.symbol
    AND q.body->>'id'=q.id AND q.body->>'account'=q.account_id AND q.symbol<>'' THEN q.body->>'market' END AS market,
   q.state='pending' AND j.state='applied' AND EXISTS(
    SELECT FROM jsonb_array_elements(CASE WHEN jsonb_typeof(x.val->'protection')='array' THEN x.val->'protection' ELSE '[]'::jsonb END) z(entry)
    WHERE z.entry=q.body) AS parent_ready
  FROM public.attachment_outbox q LEFT JOIN public.settlement_journal j ON j.effect_id=q.effect_id
  CROSS JOIN LATERAL (SELECT CASE WHEN octet_length(j.payload)<=1048576 AND pg_input_is_valid(j.payload,'jsonb') THEN j.payload::jsonb END val) x
 ), rows AS (
  SELECT m.symbol,
    (SELECT count(*) FROM events e WHERE e.market='FUTURES' AND e.symbol=m.symbol) AS local_outbox,
    (SELECT count(*) FROM events e WHERE e.market='FUTURES' AND e.symbol=m.symbol AND e.kind='TRADE_SETTLEMENT_FAILED') AS failed_event,
    (SELECT count(*) FROM protection p WHERE p.market='FUTURES' AND p.symbol=m.symbol AND p.state='pending' AND p.parent_ready) AS ready,
    (SELECT count(*) FROM protection p WHERE p.market='FUTURES' AND p.symbol=m.symbol AND p.state='pending' AND p.parent_ready IS DISTINCT FROM true) AS waiting,
    (SELECT count(*) FROM protection p WHERE p.market='FUTURES' AND p.symbol=m.symbol AND p.state='installing') AS installing,
    (SELECT count(*) FROM protection p WHERE p.market='FUTURES' AND p.symbol=m.symbol AND p.state='blocked') AS blocked
  FROM markets m
 ), journal AS (
  SELECT count(*) FILTER(WHERE state='pending') AS pending,count(*) FILTER(WHERE state='blocked') AS blocked,
  count(*) FILTER(WHERE state='applied') AS applied,count(*) FILTER(WHERE state='aborted') AS aborted,
  count(*) FILTER(WHERE state IS NULL OR state NOT IN('pending','blocked','applied','aborted')) AS unknown FROM public.settlement_journal
 ), sync AS (
  SELECT count(*) FILTER(WHERE market='FUTURES') AS futures,
   count(*) FILTER(WHERE market='FUTURES' AND attempts>0) AS futures_retried,
   count(*) FILTER(WHERE market IN ('SPOT','OPTIONS')) AS other,
   count(*) FILTER(WHERE market IS NULL OR market NOT IN('FUTURES','SPOT','OPTIONS')) AS unknown
   FROM public.pending_backend_sync
 ), backfill AS (
  SELECT count(*) FILTER(WHERE market_type='FUTURES') AS futures,
   count(*) FILTER(WHERE market_type IN ('SPOT','OPTIONS')) AS other,
   count(*) FILTER(WHERE market_type IS NULL OR market_type NOT IN('FUTURES','SPOT','OPTIONS')) AS unknown
   FROM public.engine_backfill_failures
 ), watermark AS (
  SELECT greatest((SELECT max(created_at) FROM events),(SELECT max(created_at) FROM protection),
    (SELECT max(greatest(created_at,updated_at)) FROM public.settlement_journal),
    (SELECT max(created_at) FROM public.pending_backend_sync),
    (SELECT max(greatest(first_seen_at,last_seen_at)) FROM public.engine_backfill_failures)) AS observed
 )
 SELECT jsonb_build_object(
  'generation',meta.generation,'trackingSinceUS',(extract(epoch FROM meta.tracking_since)*1000000)::bigint,
  'lastFlushUS',(extract(epoch FROM meta.last_flush_at)*1000000)::bigint,
  'lastQueueRowTimeUS',coalesce((extract(epoch FROM w.observed)*1000000)::bigint,0),
  'rows',(SELECT jsonb_agg(jsonb_build_object('symbol',r.symbol,'localOutboxPending',r.local_outbox,
    'localOutboxSettlementFailedEvents',r.failed_event,'protectionReady',r.ready,'protectionAwaitingParentOrProof',r.waiting,
    'protectionInstalling',r.installing,'protectionBlocked',r.blocked) ORDER BY r.symbol COLLATE "C") FROM rows r),
  'localOutboxNonFutures',(SELECT count(*) FROM events e WHERE e.market IN('SPOT','OPTIONS')),
  'localOutboxUnknown',(SELECT count(*) FROM events e WHERE e.market IS NULL OR
    (e.market='FUTURES' AND NOT EXISTS(SELECT FROM markets m WHERE m.symbol=e.symbol))),
  'protectionOtherMarketActive',(SELECT count(*) FROM protection p WHERE p.market IN('SPOT','OPTIONS') AND p.state IN('pending','installing','blocked')),
  'protectionUnknownActive',(SELECT count(*) FROM protection p WHERE (p.market IS NULL OR
    (p.market='FUTURES' AND NOT EXISTS(SELECT FROM markets m WHERE m.symbol=p.symbol))) AND p.state IN('pending','installing','blocked')),
  'protectionUnknownState',(SELECT count(*) FROM protection p WHERE p.state IS NULL OR p.state NOT IN('pending','installing','blocked','done')),
  'protectionHistoricalDone',(SELECT count(*) FROM protection p WHERE p.state='done'),
  'unattributedSettlementPending',j.pending,'unattributedSettlementBlocked',j.blocked,'unknownSettlementState',j.unknown,
  'historicalSettlementApplied',j.applied,'historicalSettlementAborted',j.aborted,
  'unattributedFuturesBackendSync',s.futures,'unattributedFuturesBackendSyncRetried',s.futures_retried,
  'otherMarketBackendSync',s.other,'unknownMarketBackendSync',s.unknown,
  'unattributedFuturesBackendBackfill',b.futures,'otherMarketBackendBackfill',b.other,'unknownMarketBackendBackfill',b.unknown)
 INTO STRICT result FROM public.engine_state_meta meta CROSS JOIN journal j CROSS JOIN sync s CROSS JOIN backfill b
 CROSS JOIN watermark w WHERE meta.id=1;
 RETURN result;
END $observe$;
REVOKE ALL ON FUNCTION bitdx_v1_queue_retirement.observe_queue_counts_v1() FROM PUBLIC;
COMMIT;
