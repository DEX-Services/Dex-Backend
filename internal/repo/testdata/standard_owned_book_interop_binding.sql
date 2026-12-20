-- Private fixture composition of wallet-owner SQL and the standard endpoint
-- interface; the ownership/hold/fill functions are not rewritten in the test.
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
SELECT release_ref,release_epoch,symbol,writer_id,writer_generation,lease_token_sha256,
 lease_expires_at,lease_expires_at,active FROM bitdx_v2_authority.fixture_writer_fences;
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-payer','fixture-release-write-v1',31,'fixture-reconciled-payer');
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1('fixture-payee','fixture-release-write-v1',31,'fixture-reconciled-payee');
CREATE TABLE bitdx_v2_authority.fixture_owned_dispatch(
 order_id text PRIMARY KEY,user_id text NOT NULL,
 place jsonb NOT NULL,created_ns bigint NOT NULL,
 sealed jsonb);
CREATE OR REPLACE VIEW bitdx_v2_authority.settlement_effect_receipts_v2 WITH (security_barrier=true) AS
 SELECT effect_id,release_ref,symbol,writer_id,'LIMIT_GTC'::text AS order_mode,
 'settlement-fixture-approved-a'::text AS approval_ref,release_epoch,generation AS writer_generation,
 command_digest AS command_sha256,receipt,true AS sealed,true AS authority_audited
 FROM bitdx_v2_authority.ordinary_hold_receipts_v1
 UNION ALL
 SELECT effect_id,release_ref,symbol,writer_id,'LIMIT_GTC'::text,
 'settlement-fixture-approved-a'::text,release_epoch,generation,
 command_digest,receipt,true,true
 FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.apply_proven_settlement_v2(
 rel text,contract text,epoch bigint,generation bigint,writer text,mode text,id text,canonical bytea,lease_digest bytea)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $p$
BEGIN
 IF mode<>'LIMIT_GTC' THEN RAISE EXCEPTION 'unsupported fixture mode' USING ERRCODE='P8701'; END IF;
 IF convert_from(canonical,'UTF8')::jsonb->>'kind'='execute' THEN
   PERFORM bitdx_v2_authority.apply_ordinary_opening_fill_v1(rel,epoch,contract,generation,writer,id,canonical,lease_digest);
 ELSE
   PERFORM bitdx_v2_authority.apply_ordinary_order_hold_v1(rel,epoch,contract,generation,writer,id,canonical,lease_digest);
 END IF;
 RETURN true;
END $p$;
RESET ROLE;
