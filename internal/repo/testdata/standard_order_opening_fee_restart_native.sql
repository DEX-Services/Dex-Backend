SET ROLE bitdx_futures_v2_wallet_authority;
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true((fixture.fee_effect()->>'replayed')::bool,'PostgreSQL restart replay returned original audited rounded fee receipt');
SELECT fixture.assert_true((fixture.fill('e')->>'replayed')::bool,'PostgreSQL restart replay returned original charged partial-fill receipt');
SELECT fixture.assert_true((fixture.effect('partial-fee-cancel')->>'replayed')::bool,'PostgreSQL restart returns original partial-cancel receipt');
COMMIT;
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1)=2
 AND (SELECT credited_raw FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1 WHERE symbol='BTC-BI2XUSD')=280002
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='fixture-fee-buyer' AND market_type='FUTURES' AND "BI2XUSD"=99899999)
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='fixture-fee-seller' AND market_type='FUTURES' AND "BI2XUSD"=99819999),
 'replay did not charge or escrow a second time');
