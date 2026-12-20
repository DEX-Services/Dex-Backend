CREATE ROLE bitdx_fixture_publication_caller LOGIN PASSWORD :'publisher_password';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_fixture_publication_caller;
GRANT EXECUTE ON FUNCTION
 bitdx_v2_authority.read_ordinary_publication_v1(text,bigint,text,bigint,bytea),
 bitdx_v2_authority.ack_ordinary_publication_v1(text,bigint,text,bigint,bytea,bigint,text,bytea,text,bytea)
 TO bitdx_fixture_publication_caller;
SET ROLE bitdx_futures_v2_wallet_authority;
BEGIN ISOLATION LEVEL SERIALIZABLE;
INSERT INTO bitdx_v2_authority.ordinary_publication_grants_v1
 VALUES('canonical-fixture-release',11,'BTC-BI2XUSD','fixture-destination-reconciler',
  'bitdx_fixture_publication_caller',1,sha256('fixture-current-publication-token-v1'::bytea),
  'fixture-only-independently-approved-publisher-1',clock_timestamp()+interval '5 minutes',true);
DO $$ DECLARE r bitdx_v2_authority.ordinary_opening_fill_receipts_v1%ROWTYPE; offset_no bigint;
BEGIN
 -- These isolated runners must contribute exactly one committed opening;
 -- use its real identity, never substitute the old SQL fixture trade ID.
 SELECT * INTO STRICT r FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1
  WHERE release_ref='canonical-fixture-release' AND release_epoch=11 AND symbol='BTC-BI2XUSD';
 BEGIN
  PERFORM bitdx_v2_authority.stage_ordinary_publication_v1(r.release_ref,r.release_epoch,'ETH-BI2XUSD',r.effect_id,r.command_digest);
  RAISE EXCEPTION 'wrong market staged';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 BEGIN
  PERFORM bitdx_v2_authority.stage_ordinary_publication_v1(r.release_ref,r.release_epoch,r.symbol,r.effect_id,sha256('not-wallet'::bytea));
  RAISE EXCEPTION 'wrong wallet digest staged';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 offset_no:=bitdx_v2_authority.stage_ordinary_publication_v1(r.release_ref,r.release_epoch,r.symbol,r.effect_id,r.command_digest);
 IF offset_no<>1 OR bitdx_v2_authority.stage_ordinary_publication_v1(r.release_ref,r.release_epoch,r.symbol,r.effect_id,r.command_digest)<>offset_no
  THEN RAISE EXCEPTION 'same canonical effect did not retain cursor'; END IF;
 RAISE NOTICE 'PASS: exact canonical opening receipt staged once; wrong market and wallet digest denied';
END $$;
COMMIT;
