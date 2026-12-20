-- Synthetic test-only wallet authority; never execute against production.
REVOKE TEMPORARY ON DATABASE bitdx_standard_read_fixture FROM PUBLIC;
CREATE ROLE bitdx_futures_v2_treasury_caller LOGIN PASSWORD :'treasurypass';
CREATE ROLE bitdx_futures_v2_settlement_caller LOGIN PASSWORD :'settlementpass';
CREATE SCHEMA bitdx_v2_authority AUTHORIZATION bitdx_futures_v2_wallet_authority;
SET ROLE bitdx_futures_v2_wallet_authority;
CREATE TABLE bitdx_v2_authority.fixture_grants(
 purpose text NOT NULL, symbol text NOT NULL, release_ref text NOT NULL, release_epoch bigint NOT NULL,
 contract_version integer NOT NULL, ledger_mode text NOT NULL, currency text NOT NULL, release_state text NOT NULL,
 approved_at timestamptz NOT NULL, expires_at timestamptz NOT NULL, authority_verified bool NOT NULL,
 custody_verified bool NOT NULL, cash_reconciled bool NOT NULL, writer_fenced bool NOT NULL, recovery_verified bool NOT NULL,
 procedures_verified bool NOT NULL, approval_ref text NOT NULL, maximum_raw bigint NOT NULL, approved_order_modes text[] NOT NULL,
 PRIMARY KEY(purpose,symbol));
INSERT INTO bitdx_v2_authority.fixture_grants
 SELECT 'ordinary-treasury',s,'fixture-release-write-v1',31,1,'standard-wallet-v2','BI2XUSD','ACTIVE',
 clock_timestamp()-interval '2 minutes',clock_timestamp()+interval '1 hour',true,true,true,true,true,true,'wallet-fixture-approved-a',60000000,'{}'
 FROM unnest(ARRAY['BTC-BI2XUSD','ETH-BI2XUSD','XRP-BI2XUSD','AVAX-BI2XUSD','LINK-BI2XUSD','TAO-BI2XUSD','SOL-BI2XUSD','ADA-BI2XUSD']) s;
UPDATE bitdx_v2_authority.fixture_grants SET expires_at=clock_timestamp()-interval '1 minute' WHERE symbol='TAO-BI2XUSD';
UPDATE bitdx_v2_authority.fixture_grants SET writer_fenced=false WHERE symbol='SOL-BI2XUSD';
UPDATE bitdx_v2_authority.fixture_grants SET currency='BI2XUSDB' WHERE symbol='ADA-BI2XUSD';
INSERT INTO bitdx_v2_authority.fixture_grants VALUES('settlement','BTC-BI2XUSD','fixture-release-write-v1',31,1,'standard-wallet-v2','BI2XUSD','ACTIVE',
 clock_timestamp()-interval '2 minutes',clock_timestamp()+interval '1 hour',true,true,true,true,true,true,'settlement-fixture-approved-a',0,ARRAY['LIMIT_GTC']);
CREATE VIEW bitdx_v2_authority.write_grants_v1 WITH (security_barrier=true) AS SELECT DISTINCT * FROM bitdx_v2_authority.fixture_grants;

CREATE TABLE bitdx_v2_authority.fixture_treasury(singleton boolean PRIMARY KEY CHECK(singleton),remaining bigint NOT NULL CHECK(remaining>=0));
INSERT INTO bitdx_v2_authority.fixture_treasury VALUES (true,50000001);
CREATE TABLE bitdx_v2_authority.fixture_pockets(symbol text PRIMARY KEY,total bigint NOT NULL CHECK(total>0),held bigint NOT NULL CHECK(total=held));
CREATE TABLE bitdx_v2_authority.fixture_audit(
 request_id uuid PRIMARY KEY, release_ref text NOT NULL, actor_ref text NOT NULL, symbol text NOT NULL UNIQUE,
 approval_ref text NOT NULL, currency text NOT NULL, transfer_kind text NOT NULL, release_epoch bigint NOT NULL,
 amount_raw bigint NOT NULL, source_total_delta_raw bigint NOT NULL, source_locked_delta_raw bigint NOT NULL,
 custody_total_delta_raw bigint NOT NULL,custody_locked_delta_raw bigint NOT NULL,sealed bool NOT NULL);
CREATE OR REPLACE FUNCTION bitdx_v2_authority.fixture_audit_immutable()
RETURNS trigger LANGUAGE plpgsql AS $b$ BEGIN RAISE EXCEPTION 'fixture audit is immutable'; END $b$;
CREATE TRIGGER fixture_audit_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.fixture_audit
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fixture_audit_immutable();
CREATE VIEW bitdx_v2_authority.ordinary_treasury_receipts_v1 WITH (security_barrier=true) AS
 SELECT DISTINCT * FROM bitdx_v2_authority.fixture_audit;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.fixture_commit_failure()
RETURNS trigger LANGUAGE plpgsql AS $b$ BEGIN
 IF NEW.symbol='LINK-BI2XUSD' THEN RAISE EXCEPTION 'fixture purposely refuses at commit'; END IF;
 RETURN NEW;
END $b$;
CREATE CONSTRAINT TRIGGER fixture_commit_failure AFTER INSERT ON bitdx_v2_authority.fixture_audit
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fixture_commit_failure();

-- This procedure is a disposable test double of an externally owned real
-- authority. It is not an installable migration or a production wallet.
CREATE OR REPLACE FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(rid uuid, actor text, contract text, rel text, epoch bigint, raw bigint)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $f$
DECLARE g bitdx_v2_authority.fixture_grants%ROWTYPE;
BEGIN
 SELECT * INTO g FROM bitdx_v2_authority.fixture_grants WHERE purpose='ordinary-treasury' AND symbol=contract
 AND release_ref=rel AND release_epoch=epoch AND release_state='ACTIVE' AND authority_verified AND custody_verified AND cash_reconciled AND writer_fenced AND recovery_verified AND procedures_verified AND currency='BI2XUSD'
 AND approved_at<=clock_timestamp() AND expires_at>clock_timestamp() FOR UPDATE;
 IF NOT FOUND OR actor <> 'admin' OR raw<=0 OR raw>g.maximum_raw THEN RAISE EXCEPTION 'fixture scope denied' USING ERRCODE='P8701'; END IF;
 IF EXISTS (SELECT 1 FROM bitdx_v2_authority.fixture_audit WHERE request_id=rid OR symbol=contract) THEN
    RAISE EXCEPTION 'fixture duplicate' USING ERRCODE='P8701';
 END IF;
 UPDATE bitdx_v2_authority.fixture_treasury SET remaining=remaining-raw WHERE singleton AND remaining>=raw;
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture unfunded' USING ERRCODE='P8702'; END IF;
 INSERT INTO bitdx_v2_authority.fixture_pockets VALUES(contract,raw,raw);
 -- AVAX intentionally demonstrates wrong authority output rolling the
 -- real debit, credit and audit back. LINK uses the deferred commit test.
 INSERT INTO bitdx_v2_authority.fixture_audit VALUES(rid,rel,actor,contract,g.approval_ref,'BI2XUSD','first-ordinary-treasury-allocation',epoch,
 raw,-raw,0,raw,CASE WHEN contract='AVAX-BI2XUSD' THEN raw-1 ELSE raw END,true);
 RETURN true;
END $f$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint) FROM PUBLIC;
CREATE OR REPLACE FUNCTION bitdx_v2_authority.apply_proven_settlement_v1(text,text,bigint,bigint,text,text)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS 'SELECT false';
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_proven_settlement_v1(text,text,bigint,bigint,text,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_treasury_caller,bitdx_futures_v2_settlement_caller;
GRANT SELECT ON bitdx_v2_authority.write_grants_v1 TO bitdx_futures_v2_treasury_caller,bitdx_futures_v2_settlement_caller;
GRANT SELECT ON bitdx_v2_authority.ordinary_treasury_receipts_v1 TO bitdx_futures_v2_treasury_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint) TO bitdx_futures_v2_treasury_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.apply_proven_settlement_v1(text,text,bigint,bigint,text,text) TO bitdx_futures_v2_settlement_caller;
RESET ROLE;
