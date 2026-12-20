-- Fresh PostgreSQL process and session; unchanged canonical payloads replay.
SET ROLE bitdx_futures_v2_wallet_authority;
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true((fixture.effect('reserve-pass')->>'replayed')::bool,'native restart returns original reserve receipt');
SELECT fixture.assert_true((fixture.effect('cancel-pass')->>'replayed')::bool,'native restart returns original cancel receipt');
SELECT fixture.assert_true((fixture.fill('1')->>'replayed')::bool,'native restart returns original joint opening fill receipt');
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1)=1
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1)=2,
 'opening replay did not republish or multiply owned position holds');
DO $$
DECLARE p bytea; tok bytea;
BEGIN
 SELECT wire,token INTO p,tok FROM fixture.inputs WHERE id='cancel-pass';
 BEGIN
 PERFORM bitdx_v2_authority.apply_ordinary_order_hold_v1('local-release',11,'BTC-BI2XUSD',7,'fixture-writer','cancel-pass',
   p||convert_to(' ','UTF8'),tok);
 RAISE EXCEPTION 'modified replay byte string accepted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: changed exact replay bytes denied'; END;
END $$;
COMMIT;
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE user_id='fixture-alice')=2
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='fixture-alice' AND market_type='FUTURES'
   AND "BI2XUSD"=100000000 AND "BI2XUSD_locked"=24000000),
 'replay preserved matching cash total, remaining position hold and receipt count');
