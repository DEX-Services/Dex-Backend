-- Opt-in read-only projection for the independently secured admin route.
-- Install after the canonical first allocation candidate, never on startup.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
CREATE VIEW bitdx_v2_authority.ordinary_treasury_capabilities_v1 WITH (security_barrier=true) AS
SELECT DISTINCT g.symbol,g.release_ref,g.release_epoch,g.approval_ref,g.maximum_raw,
 least(g.maximum_raw,s.available_raw)::bigint AS funded_limit_raw
FROM bitdx_v2_authority.ordinary_treasury_release_grants_v1 g
JOIN public.platform_treasury_balances s ON s.asset=g.currency
JOIN public.user_balances b ON b.user_id=g.custody_user_id AND b.market_type='FUTURES'
WHERE g.actor_ref='admin' AND g.currency='BI2XUSD' AND g.custody_kind='DEDICATED_SYSTEM'
 AND g.active AND g.authority_verified AND g.custody_verified AND g.cash_reconciled
 AND g.writer_fenced AND g.recovery_verified AND g.procedures_verified
 AND g.approved_at<=clock_timestamp() AND least(g.expires_at,g.clearing_expires_at)>clock_timestamp()
 AND s.available_raw>0 AND s.available_raw<=g.source_reconciled_raw
 AND b."BI2XUSD"=0 AND b."BI2XUSD_locked"=0
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_cohort_v1 WHERE user_id=g.custody_user_id)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol=g.symbol OR custody_user_id=g.custody_user_id)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_treasury_first_transfers_v1 WHERE symbol=g.symbol);
REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_treasury_capabilities_v1 FROM PUBLIC;
COMMIT;
