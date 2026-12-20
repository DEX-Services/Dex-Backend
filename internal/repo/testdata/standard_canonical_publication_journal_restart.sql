BEGIN ISOLATION LEVEL SERIALIZABLE;
SET LOCAL fixture.publication_effect = :'event_id';
SET LOCAL fixture.publication_digest = :'event_digest';
DO $$
DECLARE r jsonb; a jsonb;
 c constant text:='canonical-fixture-release'; s constant text:='BTC-BI2XUSD';
 d bytea:=sha256('fixture-current-publication-token-v4'::bytea);
BEGIN
 r:=bitdx_v2_authority.read_ordinary_publication_v1(c,11,s,4,d);
 IF r->>'cursor'<>'1' OR r?'dispatchNo' THEN RAISE EXCEPTION 'cold restart lost prior ack'; END IF;
 a:=bitdx_v2_authority.ack_ordinary_publication_v1(c,11,s,4,d,1,current_setting('fixture.publication_effect'),decode(current_setting('fixture.publication_digest'),'hex'),
 'fixture-destination-offset-17',sha256('fixture-verified-native-attestation'::bytea));
 IF a->>'dispatchNo'<>'1' OR a->>'grantEpoch'<>'3' OR a->>'replayed'<>'true' THEN
  RAISE EXCEPTION 'cold restart or grant rotation altered original acknowledgment'; END IF;
 RAISE NOTICE 'PASS: cold PostgreSQL restart and publication grant rollover preserved original acknowledgement';
END $$;
COMMIT;
