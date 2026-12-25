-- SOURCE REVIEW ONLY. Apply only to exact complete V3/V4/V5 candidate after
-- independent review, explicit protected native role provisioning and gates.
-- No public EXECUTE, no arbitrary query; no role grants are supplied here.
-- Deliberate installation gate: this artifact is not executable as delivered.
BEGIN;
DO $review_stop$ BEGIN RAISE EXCEPTION 'native prestate review only'; END $review_stop$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE FUNCTION bitdx_v2_authority.read_atomic_v3_prestate_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; b bytea; src bytea;
BEGIN
 IF session_user<>'bitdx_futures_v3_prestate_reader' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'on' OR octet_length(lease_hash) IS DISTINCT FROM 32
 OR book IS NULL OR book NOT IN ('BTC-BI2XUSD','ETH-BI2XUSD','AVAX-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','DOGE-BI2XUSD','TAO-BI2XUSD','ADA-BI2XUSD','XRP-BI2XUSD')
 THEN RAISE EXCEPTION 'dedicated stock prestate role required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep))
 THEN RAISE EXCEPTION 'exclusive current stock prestate scope required' USING ERRCODE='P8701'; END IF;
 b:=bitdx_v2_authority.atomic_v3_book_image(rel,ep,book,s.book_seq);
 src:=bitdx_v2_authority.atomic_v3_source_image(s,sha256(b));
 IF least(s.approved_until,s.lease_expires_at)<=clock_timestamp() THEN RAISE EXCEPTION 'prestate lease expired' USING ERRCODE='P8701'; END IF;
 RETURN jsonb_build_object('version',3,'releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,
 'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'sourceSha256',encode(sha256(src),'hex'),'bookSha256',encode(sha256(b),'hex'),
 'sourceBytes',replace(encode(src,'base64'),chr(10),''),'bookBytes',replace(encode(b,'base64'),chr(10),''));
END $read$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_atomic_v3_prestate_v1(text,bigint,text,text,bigint,bytea) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.read_bi2x_atomic_v4_prestate_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE s bitdx_v2_authority.bi2x_atomic_v4_scope%ROWTYPE; b bytea; src bytea;
BEGIN
 IF session_user<>'bitdx_futures_bi2x_prestate_reader' OR book IS DISTINCT FROM 'BI2X-BI2XUSD'
 OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on' OR octet_length(lease_hash) IS DISTINCT FROM 32
 THEN RAISE EXCEPTION 'dedicated BI2X prestate role required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.bi2x_atomic_v4_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 THEN RAISE EXCEPTION 'exclusive current BI2X prestate scope required' USING ERRCODE='P8701'; END IF;
 b:=bitdx_v2_authority.bi2x_atomic_v4_book_image(rel,ep,book,s.book_seq);
 src:=bitdx_v2_authority.bi2x_atomic_v4_source_image(s,sha256(b));
 IF least(s.approved_until,s.lease_expires_at)<=clock_timestamp() THEN RAISE EXCEPTION 'prestate lease expired' USING ERRCODE='P8701'; END IF;
 RETURN jsonb_build_object('version',4,'custodyLane','BI2X_ONLY','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,
 'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'sourceSha256',encode(sha256(src),'hex'),'bookSha256',encode(sha256(b),'hex'),
 'sourceBytes',replace(encode(src,'base64'),chr(10),''),'bookBytes',replace(encode(b,'base64'),chr(10),''));
END $read$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_bi2x_atomic_v4_prestate_v1(text,bigint,text,text,bigint,bytea) FROM PUBLIC;

CREATE FUNCTION bitdx_v2_authority.read_atomic_fee_v1_prestate_v1(rel text,ep bigint,book text,writer text,gen bigint,lease_hash bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE s bitdx_v2_authority.atomic_v3_scope%ROWTYPE; f bitdx_v2_authority.atomic_fee_v1_scope%ROWTYPE; b bytea; src bytea;
BEGIN
 IF session_user<>'bitdx_futures_fee_prestate_reader' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'on' OR octet_length(lease_hash) IS DISTINCT FROM 32
 OR book IS NULL OR book NOT IN ('BTC-BI2XUSD','ETH-BI2XUSD','AVAX-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','DOGE-BI2XUSD','TAO-BI2XUSD','ADA-BI2XUSD','XRP-BI2XUSD')
 THEN RAISE EXCEPTION 'dedicated fee prestate role required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT s FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch,x.symbol,x.writer_id,x.generation,x.token_digest)=(rel,ep,book,writer,gen,lease_hash)
 AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp();
 SELECT * INTO STRICT f FROM bitdx_v2_authority.atomic_fee_v1_scope x WHERE (x.release_ref,x.release_epoch,x.symbol)=(rel,ep,book)
 AND x.active AND x.approved_until>clock_timestamp();
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1 x WHERE x.symbol=book AND x.active AND least(x.approved_until,x.lease_expires_at)>clock_timestamp())
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope y WHERE (y.release_ref,y.release_epoch,y.symbol)=(x.release_ref,x.release_epoch,x.symbol) AND y.active AND y.approved_until>clock_timestamp()))
 THEN RAISE EXCEPTION 'exclusive current fee prestate scope required' USING ERRCODE='P8701'; END IF;
 b:=bitdx_v2_authority.atomic_fee_v1_book_image(rel,ep,book,s.book_seq);
 src:=bitdx_v2_authority.atomic_fee_v1_source_image(s,sha256(b));
 IF least(s.approved_until,s.lease_expires_at,f.approved_until)<=clock_timestamp()
 OR EXISTS(SELECT FROM bitdx_v2_authority.atomic_v3_scope x WHERE (x.release_ref,x.release_epoch)=(rel,ep)
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.atomic_fee_v1_scope y WHERE (y.release_ref,y.release_epoch,y.symbol)=(x.release_ref,x.release_epoch,x.symbol) AND y.active AND y.approved_until>clock_timestamp())) THEN RAISE EXCEPTION 'prestate lease expired' USING ERRCODE='P8701'; END IF;
 RETURN jsonb_build_object('version',5,'lane','STOCK_FEE_V1','releaseRef',rel,'releaseEpoch',ep,'symbol',book,'writerId',writer,'writerGeneration',gen,
 'sourceSequence',s.source_seq,'bookSequence',s.book_seq,'sourceSha256',encode(sha256(src),'hex'),'bookSha256',encode(sha256(b),'hex'),
 'sourceBytes',replace(encode(src,'base64'),chr(10),''),'bookBytes',replace(encode(b,'base64'),chr(10),''));
END $read$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.read_atomic_fee_v1_prestate_v1(text,bigint,text,text,bigint,bytea) FROM PUBLIC;
COMMIT;
