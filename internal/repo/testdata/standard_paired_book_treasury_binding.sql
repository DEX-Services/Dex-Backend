-- Read-only union of reviewed canonical Treasury grant shape and synthetic
-- contract settlement approval. No direct table access for either caller.
SET ROLE bitdx_futures_v2_wallet_authority;
CREATE OR REPLACE VIEW bitdx_v2_authority.write_grants_v1 WITH(security_barrier=true) AS
 SELECT DISTINCT * FROM bitdx_v2_authority.ordinary_treasury_grants_v1
 UNION ALL
 SELECT DISTINCT * FROM bitdx_v2_authority.fixture_grants WHERE purpose='settlement';

INSERT INTO bitdx_v2_authority.ordinary_treasury_release_grants_v1
(release_ref,release_epoch,symbol,approval_ref,actor_ref,currency,source_reconciliation_ref,source_reconciled_raw,
 custody_user_id,custody_approval_ref,custody_kind,maximum_raw,approved_at,expires_at,clearing_expires_at,
 authority_verified,custody_verified,cash_reconciled,writer_fenced,recovery_verified,procedures_verified,active)
VALUES('fixture-release-write-v1',31,'BTC-BI2XUSD','paired-fixture-treasury-approval','admin','BI2XUSD',
 'paired-fixture-independently-reconciled-treasury',70000000,'pc-clear-btc','paired-fixture-exclusive-BTC-custody','DEDICATED_SYSTEM',50000000,
 clock_timestamp()-interval '1 minute',clock_timestamp()+interval '30 minutes',clock_timestamp()+interval '1 hour',
 true,true,true,true,true,true,true);
GRANT SELECT ON bitdx_v2_authority.write_grants_v1 TO bitdx_futures_v2_settlement_caller,bitdx_futures_v2_treasury_caller;
GRANT SELECT ON bitdx_v2_authority.ordinary_treasury_receipts_v1 TO bitdx_futures_v2_treasury_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint) TO bitdx_futures_v2_treasury_caller;
RESET ROLE;
