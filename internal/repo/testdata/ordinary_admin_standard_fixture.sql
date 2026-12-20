-- Strictly test-only; never load this fixture into a real database.
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
CREATE ROLE bitdx_futures_v2_wallet_authority NOLOGIN;
CREATE ROLE bitdx_futures_v2_ordinary_admin_reader LOGIN PASSWORD :'readpass';
GRANT USAGE ON SCHEMA public TO bitdx_futures_v2_wallet_authority,bitdx_futures_v2_ordinary_admin_reader;
CREATE TABLE public.synthetic_standard_ordinary_projection (
 symbol text NOT NULL, release_ref text NOT NULL, contract_version integer NOT NULL, ledger_mode text NOT NULL, currency text NOT NULL,
 healthy boolean NOT NULL, configured boolean NOT NULL, prefunded_raw numeric, remaining_raw numeric, surplus_raw numeric,
 total_advanced_raw numeric, total_repaid_raw numeric, last_activity_at timestamptz);
INSERT INTO public.synthetic_standard_ordinary_projection VALUES
 ('BTC-BI2XUSD','fixture-approved-standard-v1',1,'standard-wallet-v2','BI2XUSD',true,true,40000001,40000001,10000001,9223372036854775808,9223372036854775808,'2026-12-20T12:00:00Z'),
 ('ETH-BI2XUSD','fixture-approved-standard-v1',1,'standard-wallet-v2','BI2XUSD',true,false,NULL,NULL,NULL,NULL,NULL,NULL),
 ('TAO-BI2XUSD','unapproved-other-release',1,'standard-wallet-v2','BI2XUSD',true,false,NULL,NULL,NULL,NULL,NULL,NULL),
 ('AVAX-BI2XUSD','fixture-approved-standard-v1',1,'standard-wallet-v2','BI2XUSD',false,true,40,40,0,0,0,NULL),
 ('SOL-BI2XUSD','fixture-approved-standard-v1',1,'standard-wallet-v2','BI2XUSD',true,true,40,20,0,10,0,NULL),
 ('LINK-BI2XUSD','fixture-approved-standard-v1',1,'standard-wallet-v2','BI2XUSD',true,true,40,40,0,0,0,NULL),
 ('LINK-BI2XUSD','fixture-approved-standard-v1',1,'standard-wallet-v2','BI2XUSD',true,false,NULL,NULL,NULL,NULL,NULL,NULL),
 ('XRP-BI2XUSD','fixture-approved-standard-v1',1,'standard-wallet-v2','BI2XUSDB',true,false,NULL,NULL,NULL,NULL,NULL,NULL),
 ('ADA-BI2XUSD','fixture-approved-standard-v1',1,'isolated-wallet-lab','BI2XUSD',true,false,NULL,NULL,NULL,NULL,NULL,NULL);
ALTER TABLE public.synthetic_standard_ordinary_projection OWNER TO bitdx_futures_v2_wallet_authority;
CREATE VIEW public.bitdx_futures_v2_ordinary_admin_v1 WITH (security_barrier=true) AS SELECT DISTINCT * FROM public.synthetic_standard_ordinary_projection;
ALTER VIEW public.bitdx_futures_v2_ordinary_admin_v1 OWNER TO bitdx_futures_v2_wallet_authority;
GRANT SELECT ON public.bitdx_futures_v2_ordinary_admin_v1 TO bitdx_futures_v2_ordinary_admin_reader;
CREATE TABLE public.admin_profiles(login_id text PRIMARY KEY,name text NOT NULL,email text NOT NULL,phone text NOT NULL,role text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.admin_profiles(login_id,name,email,phone,role) VALUES('admin','Synthetic standard reader','','','Super Admin');
