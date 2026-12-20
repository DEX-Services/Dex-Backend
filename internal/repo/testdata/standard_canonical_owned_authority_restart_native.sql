SET ROLE bitdx_futures_v2_wallet_authority;
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture_owned.assert_true((fixture_owned.admit('approve-taker')->>'replayed')::bool,'cold restart replay returns original owned reserve');
SELECT fixture_owned.assert_true(fixture_owned.seal('approve-taker',2)='FILLED','cold restart returns exact sealed outcome');
SELECT fixture_owned.assert_true((fixture_owned.prepare(candidate)->>'replayed')::bool,'cold restart returns original proof and effect identity')
FROM fixture_owned.fills WHERE tag='primary';
COMMIT;
SELECT fixture_owned.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1)=3
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1)=1
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1)=1,
 'restart retries produced no duplicate hold, opening receipt, or publish reference');
