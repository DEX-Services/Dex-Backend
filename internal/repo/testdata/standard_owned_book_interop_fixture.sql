-- Only the owned native matcher integration fixture. No production installs.
CREATE TABLE public.user_balances(
 user_id text NOT NULL,market_type varchar(15) NOT NULL,
 "BI2XUSD" numeric(38,0) NOT NULL,"BI2XUSD_locked" numeric(38,0) NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now(),UNIQUE(user_id,market_type));
GRANT SELECT(user_id,market_type,"BI2XUSD","BI2XUSD_locked"),
 UPDATE("BI2XUSD_locked",updated_at),TRIGGER ON public.user_balances TO bitdx_futures_v2_wallet_authority;
INSERT INTO public.user_balances VALUES
 ('fixture-payer','FUTURES',80000000,0,now()),('fixture-payee','FUTURES',20000000,0,now());
