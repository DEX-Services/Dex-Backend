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
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_treasury_caller,bitdx_futures_v2_settlement_caller;
GRANT SELECT ON bitdx_v2_authority.write_grants_v1 TO bitdx_futures_v2_treasury_caller,bitdx_futures_v2_settlement_caller;
GRANT SELECT ON bitdx_v2_authority.ordinary_treasury_receipts_v1 TO bitdx_futures_v2_treasury_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint) TO bitdx_futures_v2_treasury_caller;
RESET ROLE;

-- Separate proof-based settlement fixture; no actual production writer DDL.
SET ROLE bitdx_futures_v2_wallet_authority;
CREATE TABLE bitdx_v2_authority.fixture_writer_fences (
 release_ref text NOT NULL, symbol text PRIMARY KEY, release_epoch bigint NOT NULL, writer_generation bigint NOT NULL,
 writer_id text NOT NULL, approved_order_mode text NOT NULL, lease_token_sha256 bytea NOT NULL,active boolean NOT NULL,
 lease_issued_at timestamptz NOT NULL, lease_expires_at timestamptz NOT NULL);
INSERT INTO bitdx_v2_authority.fixture_writer_fences VALUES('fixture-release-write-v1','BTC-BI2XUSD',31,7,'wallet-fixture-writer-a',
 'LIMIT_GTC',sha256(convert_to('synthetic-wallet-lease-a-0123456789abcdef0123456789','UTF8')),true,
 clock_timestamp()-interval '1 minute',clock_timestamp()+interval '1 hour');
CREATE VIEW bitdx_v2_authority.settlement_writer_fences_v2 WITH (security_barrier=true) AS SELECT DISTINCT * FROM bitdx_v2_authority.fixture_writer_fences;
CREATE TABLE bitdx_v2_authority.fixture_settlement_wallet (
 owner text PRIMARY KEY, total_raw bigint NOT NULL CHECK(total_raw>=0));
INSERT INTO bitdx_v2_authority.fixture_settlement_wallet VALUES('fixture-payer',80000000),('fixture-payee',20000000);
-- Only this privately persisted proof specifies the pair and wallet amount;
-- neither the caller nor its command can select any wallet movement.
CREATE TABLE bitdx_v2_authority.fixture_settlement_proofs (
 effect_id text PRIMARY KEY, evidence_id text UNIQUE NOT NULL, symbol text NOT NULL, command_sha256 bytea NOT NULL,
 raw bigint NOT NULL CHECK(raw>0), payer text NOT NULL REFERENCES bitdx_v2_authority.fixture_settlement_wallet(owner),
 payee text NOT NULL REFERENCES bitdx_v2_authority.fixture_settlement_wallet(owner), CHECK(payer<>payee));
CREATE TABLE bitdx_v2_authority.fixture_settlement_effects (
 effect_id text PRIMARY KEY, release_ref text NOT NULL, symbol text NOT NULL, writer_id text NOT NULL,
 order_mode text NOT NULL, approval_ref text NOT NULL,release_epoch bigint NOT NULL,writer_generation bigint NOT NULL,
 command_sha256 bytea NOT NULL,receipt jsonb NOT NULL,sealed boolean NOT NULL);
CREATE TABLE bitdx_v2_authority.fixture_settlement_cash_audit (
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.fixture_settlement_effects(effect_id),
 payer_delta bigint NOT NULL, payee_delta bigint NOT NULL, CHECK(payer_delta<0), CHECK(payer_delta+payee_delta=0));
CREATE TRIGGER fixture_settlement_effect_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.fixture_settlement_effects
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fixture_audit_immutable();
CREATE TRIGGER fixture_settlement_cash_audit_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.fixture_settlement_cash_audit
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fixture_audit_immutable();
CREATE VIEW bitdx_v2_authority.settlement_effect_receipts_v2 WITH (security_barrier=true) AS
 SELECT e.*, (a.effect_id IS NOT NULL AND a.payer_delta<0 AND a.payee_delta=-a.payer_delta) authority_audited
 FROM bitdx_v2_authority.fixture_settlement_effects e LEFT JOIN bitdx_v2_authority.fixture_settlement_cash_audit a USING(effect_id);

CREATE OR REPLACE FUNCTION bitdx_v2_authority.fixture_check_settlement_commit()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $s$
BEGIN
 IF NEW.effect_id='fixture-commit-failure' OR NOT EXISTS (
   SELECT 1 FROM bitdx_v2_authority.fixture_writer_fences f
   WHERE f.symbol=NEW.symbol AND f.active AND f.release_epoch=NEW.release_epoch AND f.writer_generation=NEW.writer_generation
    AND f.writer_id=NEW.writer_id AND f.lease_expires_at>clock_timestamp()
 ) THEN RAISE EXCEPTION 'fixture requires current valid commit fence'; END IF;
 RETURN NEW;
END $s$;
CREATE CONSTRAINT TRIGGER fixture_check_settlement_commit AFTER INSERT ON bitdx_v2_authority.fixture_settlement_effects
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.fixture_check_settlement_commit();

CREATE OR REPLACE FUNCTION bitdx_v2_authority.apply_proven_settlement_v2(
 rel text,contract text,epoch bigint,generation bigint,writer text,mode text,id text,canonical bytea,lease_digest bytea)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $s$
DECLARE g bitdx_v2_authority.fixture_grants%ROWTYPE;
DECLARE proof bitdx_v2_authority.fixture_settlement_proofs%ROWTYPE;
DECLARE command jsonb:=convert_from(canonical,'UTF8')::jsonb;
DECLARE command_hash bytea:=sha256(canonical);
BEGIN
 SELECT * INTO g FROM bitdx_v2_authority.fixture_grants WHERE purpose='settlement' AND symbol=contract
  AND release_ref=rel AND release_epoch=epoch AND release_state='ACTIVE' AND authority_verified AND custody_verified
  AND cash_reconciled AND writer_fenced AND recovery_verified AND procedures_verified AND mode=ANY(approved_order_modes)
  AND approved_at<=clock_timestamp() AND expires_at>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture settlement release mismatch' USING ERRCODE='P8701'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.fixture_writer_fences f WHERE f.symbol=contract AND f.release_ref=rel
  AND f.release_epoch=epoch AND f.writer_generation=generation AND f.writer_id=writer AND f.approved_order_mode=mode
  AND f.lease_token_sha256=lease_digest AND f.active AND f.lease_expires_at>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture settlement lease mismatch' USING ERRCODE='P8701'; END IF;
 SELECT * INTO proof FROM bitdx_v2_authority.fixture_settlement_proofs WHERE effect_id=id AND symbol=contract FOR UPDATE;
 IF NOT FOUND OR proof.command_sha256<>command_hash OR command->>'effectId'<>id OR command->>'symbol'<>contract
  OR command->>'kind'<>'execute' OR command->>'evidenceId'<>proof.evidence_id
  OR (command->>'version')::integer<>2 THEN
   RAISE EXCEPTION 'fixture authoritative execution proof unavailable' USING ERRCODE='P8703';
 END IF;
 IF EXISTS (SELECT 1 FROM bitdx_v2_authority.fixture_settlement_effects WHERE effect_id=id) THEN
  RAISE EXCEPTION 'fixture duplicate settlement effect' USING ERRCODE='P8701';
 END IF;
 UPDATE bitdx_v2_authority.fixture_settlement_wallet SET total_raw=total_raw-proof.raw WHERE owner=proof.payer AND total_raw>=proof.raw;
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture settlement unfunded' USING ERRCODE='P8702'; END IF;
 UPDATE bitdx_v2_authority.fixture_settlement_wallet SET total_raw=total_raw+proof.raw WHERE owner=proof.payee;
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture settlement owner mismatch' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.fixture_settlement_effects VALUES(id,rel,contract,writer,mode,g.approval_ref,epoch,generation,command_hash,
  jsonb_build_object('effectId',id,'symbol',contract,'kind','execute','evidenceId',
   CASE WHEN id='fixture-malformed-receipt' THEN 'wrong-fixture-receipt-evidence' ELSE proof.evidence_id END,
   'version',1,'replayed',false,'status','applied','revenueRaw',0,'recoveredProfitRaw',0,'treasuryRaw',0,'unfundedRaw',0),true);
 INSERT INTO bitdx_v2_authority.fixture_settlement_cash_audit VALUES(id,-proof.raw,proof.raw);
 RETURN true;
END $s$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_proven_settlement_v2(text,text,bigint,bigint,text,text,text,bytea,bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.apply_proven_settlement_v2(text,text,bigint,bigint,text,text,text,bytea,bytea) TO bitdx_futures_v2_settlement_caller;
GRANT SELECT ON bitdx_v2_authority.settlement_writer_fences_v2,bitdx_v2_authority.settlement_effect_receipts_v2 TO bitdx_futures_v2_settlement_caller;
RESET ROLE;
