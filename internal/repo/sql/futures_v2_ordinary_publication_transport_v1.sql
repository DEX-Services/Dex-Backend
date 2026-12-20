-- Optional least-privilege private journal transport. No startup migration,
-- role creation, or grants. Install after ordinary_publication_journal_v1.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE FUNCTION bitdx_v2_authority.dispatch_ordinary_publication_v1(
 rel text,ep bigint,book text,expected_destination text,grant_gen bigint,token_hash bytea,action text,
 dispatch_arg bigint,effect text,event_hash bytea,receipt_ref text,attestation_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
BEGIN
 IF expected_destination IS NULL OR
   bitdx_v2_authority.require_ordinary_publication_grant_v1(rel,ep,book,grant_gen,token_hash,session_user)
      IS DISTINCT FROM expected_destination THEN
  RAISE EXCEPTION 'exact scoped publication destination required' USING ERRCODE='P8701';
 END IF;
 CASE action
 WHEN 'read' THEN
  IF dispatch_arg IS NOT NULL OR effect IS NOT NULL OR event_hash IS NOT NULL OR receipt_ref IS NOT NULL OR attestation_hash IS NOT NULL THEN
   RAISE EXCEPTION 'acknowledgment fields not permitted on publication read' USING ERRCODE='P8703'; END IF;
  RETURN bitdx_v2_authority.read_ordinary_publication_v1(rel,ep,book,grant_gen,token_hash);
 WHEN 'ack' THEN
  RETURN bitdx_v2_authority.ack_ordinary_publication_v1(rel,ep,book,grant_gen,token_hash,dispatch_arg,effect,event_hash,receipt_ref,attestation_hash);
 ELSE
  RAISE EXCEPTION 'unsupported publication operation' USING ERRCODE='P8703';
 END CASE;
END $dispatch$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.dispatch_ordinary_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea) FROM PUBLIC;
COMMIT;
