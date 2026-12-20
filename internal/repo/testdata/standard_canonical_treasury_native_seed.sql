SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
SELECT 'canonical-fixture-release',11,b,'wallet-fixture-writer',13,sha256('not-a-live-writer-token'::bytea),
 clock_timestamp()+interval '2 hours',clock_timestamp()+interval '30 minutes',false
FROM unnest(ARRAY['BTC-BI2XUSD','ETH-BI2XUSD','SOL-BI2XUSD']) b;

INSERT INTO bitdx_v2_authority.ordinary_treasury_release_grants_v1
 (release_ref,release_epoch,symbol,approval_ref,actor_ref,currency,source_reconciliation_ref,source_reconciled_raw,
  custody_user_id,custody_approval_ref,custody_kind,maximum_raw,approved_at,expires_at,clearing_expires_at,
  authority_verified,custody_verified,cash_reconciled,writer_fenced,recovery_verified,procedures_verified,active)
SELECT 'canonical-fixture-release',11,s,'approved-fixture-'||u,'admin','BI2XUSD','owned-fixture-custody-ledger-proof',70000000,
  'fixture-clearing-'||u,'owned-fixture-exclusive-'||u,'DEDICATED_SYSTEM',50000000,
  clock_timestamp()-interval '30 seconds',clock_timestamp()+interval '30 minutes',clock_timestamp()+interval '2 hours',
  true,true,true,true,true,true,true
FROM (VALUES ('BTC-BI2XUSD','btc'),('ETH-BI2XUSD','eth'),('SOL-BI2XUSD','sol')) books(s,u);

-- Fee escrow is a different physical/authorization path and cannot fund this
-- allocation or be read by this caller even though it shares the contract.
INSERT INTO bitdx_v2_authority.ordinary_opening_fee_escrows_v1
(release_ref,release_epoch,symbol,asset,custody_ref,approval_ref,approved_until,active)
VALUES('canonical-fixture-release',11,'BTC-BI2XUSD','BI2XUSD','fee-escrow-fixture-only',
 'fixture-fee-approval',clock_timestamp()+interval '30 minutes',true);
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_treasury_caller;
GRANT SELECT ON bitdx_v2_authority.write_grants_v1,bitdx_v2_authority.ordinary_treasury_receipts_v1
 TO bitdx_futures_v2_treasury_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint)
 TO bitdx_futures_v2_treasury_caller;
RESET ROLE;
