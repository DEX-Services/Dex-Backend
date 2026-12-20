BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$
DECLARE r jsonb; a jsonb; z jsonb; v bigint:=3; digest bytea; event text;
 c constant text:='canonical-fixture-release'; s constant text:='BTC-BI2XUSD';
 d bytea:=sha256('fixture-current-publication-token-v3'::bytea);
 att bytea:=sha256('fixture-verified-native-attestation'::bytea);
 ref constant text:='fixture-destination-offset-17';
BEGIN
 BEGIN
  PERFORM bitdx_v2_authority.read_ordinary_publication_v1(c,11,s,1,sha256('fixture-current-publication-token-v1'::bytea));
  RAISE EXCEPTION 'old publisher authorized';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 r:=bitdx_v2_authority.read_ordinary_publication_v1(c,11,s,v,d);
 IF r->>'cursor'<>'0' OR r->>'dispatchNo'<>'1' THEN RAISE EXCEPTION 'expired prior transaction committed cursor'; END IF;
 event:=r->>'effectId'; digest:=decode(r->>'eventDigest','hex');
 BEGIN
  PERFORM bitdx_v2_authority.ack_ordinary_publication_v1(c,11,s,v,d,2,event,digest,ref,att);
  RAISE EXCEPTION 'journal skipped cursor';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 BEGIN
  PERFORM bitdx_v2_authority.ack_ordinary_publication_v1(c,11,s,v,d,1,event,digest,'fixture-changed-ref',att);
  RAISE EXCEPTION 'changed external proof accepted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 BEGIN
  PERFORM bitdx_v2_authority.ack_ordinary_publication_v1(c,11,s,v,d,1,event,sha256('changed-event'::bytea),ref,att);
  RAISE EXCEPTION 'changed event bytes digest accepted';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN NULL; END;
 a:=bitdx_v2_authority.ack_ordinary_publication_v1(c,11,s,v,d,1,event,digest,ref,att);
 IF (a->>'status') IS DISTINCT FROM 'attestation-recorded' OR (a->>'replayed') IS DISTINCT FROM 'false'
 THEN RAISE EXCEPTION 'first exact attestation not acknowledged'; END IF;
 z:=bitdx_v2_authority.read_ordinary_publication_v1(c,11,s,v,d);
 IF z->>'cursor'<>'1' OR z?'dispatchNo' THEN RAISE EXCEPTION 'ack did not advance exactly one item'; END IF;
 RAISE NOTICE 'PASS: exact independently attested acknowledgement advances one dispatch index; skips and mutations denied';
END $$;
COMMIT;
