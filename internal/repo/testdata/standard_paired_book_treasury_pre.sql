-- Same-disposable-DB interop fixture setup: no production privileges or rows.
CREATE TABLE public.platform_treasury_balances(asset text PRIMARY KEY,available_raw numeric(38,0) NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT(asset,available_raw,updated_at),UPDATE(available_raw,updated_at)
 ON public.platform_treasury_balances TO bitdx_futures_v2_wallet_authority;
INSERT INTO public.platform_treasury_balances(asset,available_raw) VALUES('BI2XUSD',70000000),('USDT',300000000);
-- Remove only testdata mock projections/procedures before actual migration
-- preflight. The real application cannot and does not replace live catalogs.
DROP VIEW bitdx_v2_authority.write_grants_v1;
DROP VIEW bitdx_v2_authority.ordinary_treasury_receipts_v1;
DROP FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint);
