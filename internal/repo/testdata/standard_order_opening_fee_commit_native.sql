SET ROLE bitdx_futures_v2_wallet_authority;
SELECT fixture.check_fee_clean();
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true((fixture.fee_effect()->>'revenueRaw')::bigint=140002,'gross two-leg charge is 0.140002 BI2XUSD');
COMMIT;
SELECT fixture.assert_true(buyer_fee_raw=50001 AND seller_fee_raw=90001
 AND buyer_total_before=100000000 AND buyer_total_after=99949999
 AND seller_total_before=100000000 AND seller_total_after=99909999
 AND escrow_before=0 AND escrow_after=140002,'maker and taker independently rounded up to atom; exact wallet debits equal escrow credit')
FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1 WHERE effect_id='book-'||repeat('f',64);
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1
 WHERE fill_evidence_id='proof-native-escrow-fees' AND position_locked_raw=24000002)=2
 AND (SELECT sum("BI2XUSD") FROM public.user_balances WHERE user_id IN('fixture-fee-buyer','fixture-fee-seller')
   AND market_type='FUTURES')+(SELECT credited_raw FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1
   WHERE symbol='BTC-BI2XUSD')=200000000,'both position collaterals remain and exact total custody is conserved');
DO $$
BEGIN
 BEGIN
  UPDATE bitdx_v2_authority.ordinary_opening_fee_escrows_v1 SET credited_raw=0 WHERE symbol='BTC-BI2XUSD';
  RAISE EXCEPTION 'fee escrow debit unexpectedly permitted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: held fees cannot be drawn as ordinary clearing or Treasury'; END;
END $$;
RESET ROLE;
SELECT fixture.assert_true((SELECT available_raw FROM public.platform_treasury_balances WHERE asset='BI2XUSD')=777777
 AND (SELECT available_raw FROM public.fixture_ordinary_clearing_custody WHERE symbol='BTC-BI2XUSD')=555555,
 'fee settlement made no ordinary clearing or general Treasury credit/debit');
