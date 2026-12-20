-- Synthetic independently approved escrow for the fee-bearing native phase.
-- Never read as live funding or approved real production configuration.
GRANT UPDATE("BI2XUSD") ON public.user_balances TO bitdx_futures_v2_wallet_authority;
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_opening_fee_escrows_v1
 (release_ref,release_epoch,symbol,asset,custody_ref,approval_ref,approved_until,active)
VALUES('fixture-release-write-v1',31,'BTC-BI2XUSD','BI2XUSD','fixture-native-fee-custody',
       'fixture-separately-approved-fee-escrow',clock_timestamp()+interval '1 hour',true);
RESET ROLE;
