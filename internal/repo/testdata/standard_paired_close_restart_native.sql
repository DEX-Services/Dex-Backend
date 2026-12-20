SET ROLE bitdx_futures_v2_wallet_authority;
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture.assert_true((fixture.pc_close(1)->>'replayed')::bool,'PostgreSQL restart returns original funded-close receipt');
SELECT fixture.assert_true((fixture.pc_close(2)->>'replayed')::bool,'PostgreSQL restart returns original surplus-close receipt');
SELECT fixture.assert_true((fixture.pc_close(3)->>'replayed')::bool,'PostgreSQL restart returns original surplus-first payout receipt');
DO $$
DECLARE r record;
BEGIN
 SELECT * INTO r FROM fixture.inputs WHERE id='close-'||encode(sha256(convert_to('pc-close-1','UTF8')),'hex');
 BEGIN
   PERFORM bitdx_v2_authority.apply_ordinary_paired_close_v1('local-release',11,'BTC-BI2XUSD',7,'fixture-writer',r.id,
    r.wire||convert_to(' ','UTF8'),r.token);
   RAISE EXCEPTION 'changed close replay accepted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: changed exact close payload rejected after restart'; END;
END $$;
COMMIT;
SELECT fixture.assert_true(
 (SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1)=3
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_close_wallet_postings_v1)=9
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='pc-clear-btc' AND "BI2XUSD"=38000000 AND "BI2XUSD_locked"=38000000)
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='pc-clear-eth' AND "BI2XUSD"=100000000 AND "BI2XUSD_locked"=100000000),
 'replay did not pay twice or move another contract');
