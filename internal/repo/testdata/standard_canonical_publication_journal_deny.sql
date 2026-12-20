BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$
DECLARE r jsonb; read_back jsonb; wire bytea; claim jsonb;
 c constant text:='canonical-fixture-release'; s constant text:='BTC-BI2XUSD';
 d bytea:=sha256('fixture-current-publication-token-v1'::bytea);
BEGIN
 IF has_table_privilege(current_user,'bitdx_v2_authority.ordinary_publication_attestations_v1','INSERT')
 OR has_table_privilege(current_user,'bitdx_v2_authority.ordinary_publication_cursor_v1','UPDATE')
 OR has_function_privilege(current_user,'bitdx_v2_authority.stage_ordinary_publication_v1(text,bigint,text,text,bytea)','EXECUTE')
 THEN RAISE EXCEPTION 'publisher has direct stage, attestation, or cursor powers'; END IF;
 BEGIN
  PERFORM bitdx_v2_authority.read_ordinary_publication_v1(c,11,s,1,sha256('incorrect-credential'::bytea));
  RAISE EXCEPTION 'wrong publisher token read';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 BEGIN
  PERFORM bitdx_v2_authority.read_ordinary_publication_v1(c,11,'ETH-BI2XUSD',1,d);
  RAISE EXCEPTION 'cross-market publication read';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 r:=bitdx_v2_authority.read_ordinary_publication_v1(c,11,s,1,d);
 read_back:=bitdx_v2_authority.read_ordinary_publication_v1(c,11,s,1,d);
 wire:=decode(r->>'eventHex','hex');
 claim:=convert_from(wire,'UTF8')::jsonb;
 IF r IS DISTINCT FROM read_back OR r->>'cursor'<>'0' OR r->>'dispatchNo'<>'1'
 OR (r->>'eventDigest') IS DISTINCT FROM encode(sha256(wire),'hex')
 OR (claim->>'tradeId') IS DISTINCT FROM 'owned-canonical-trade'
 OR (claim->>'effectId') IS DISTINCT FROM (r->>'effectId')
 OR (claim->>'walletWriterEpoch') IS DISTINCT FROM '14' THEN
  RAISE EXCEPTION 'invalid persistent publication envelope'; END IF;
 BEGIN
  PERFORM bitdx_v2_authority.ack_ordinary_publication_v1(c,11,s,1,d,1,r->>'effectId',sha256(wire),
    'fixture-destination-offset-17',sha256('fixture-verified-native-attestation'::bytea));
  RAISE EXCEPTION 'publisher invented its own destination receipt';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 RAISE NOTICE 'PASS: canonical immutable bytes re-read at same cursor; no self-attested delivery or unauthorized scope';
END $$;
COMMIT;
