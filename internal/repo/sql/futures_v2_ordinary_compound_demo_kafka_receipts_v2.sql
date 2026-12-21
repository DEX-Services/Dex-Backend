-- Disposable Sydney real Kafka observer intake only. Producer and consumer
-- use different TLS broker identities. The independently verified consumer
-- role can record exactly one receipt per durable committed wallet effect.
BEGIN;
DO $isolated$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
 OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'compound Kafka observer limited to owned disposable fixture' USING ERRCODE='P8748'; END IF;
END $isolated$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_compound_demo_kafka_pins_v2(
 grant_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_native_compound_demo_grants_v2,
 observer_ref text NOT NULL,destination_ref text NOT NULL,
 cluster_id text NOT NULL CHECK(cluster_id~'^[A-Za-z0-9_-]{12,80}$'),
 topic text NOT NULL UNIQUE CHECK(topic~'^bitdx-v2-execution-bi2x-[a-z0-9][a-z0-9-]{1,74}$'),
 observer_key_sha256 bytea NOT NULL CHECK(octet_length(observer_key_sha256)=32),
 approved_until timestamptz NOT NULL
);
CREATE TABLE bitdx_v2_authority.ordinary_compound_demo_kafka_receipts_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_compound_demo_outbox_v2,
 grant_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_compound_demo_kafka_pins_v2,
 event_sha256 bytea NOT NULL CHECK(octet_length(event_sha256)=32),
 cash_receipt_sha256 bytea NOT NULL CHECK(octet_length(cash_receipt_sha256)=32),
 observation_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(observation_sha256)=32),
 topic text NOT NULL, partition integer NOT NULL CHECK(partition=0),
 first_offset bigint NOT NULL CHECK(first_offset>=0),dispatch_no bigint NOT NULL CHECK(dispatch_no>0),
 observed_at timestamptz NOT NULL,UNIQUE(topic,partition,first_offset),UNIQUE(grant_ref,dispatch_no)
);
CREATE TRIGGER ordinary_compound_demo_kafka_pins_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_compound_demo_kafka_pins_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_compound_demo_kafka_receipts_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_compound_demo_kafka_receipts_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.import_ordinary_compound_demo_kafka_receipt_v2(
 grant_arg text,event_bytes bytea,observation bytea,observer_key bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $observe$
DECLARE p bitdx_v2_authority.ordinary_compound_demo_kafka_pins_v2%ROWTYPE;
 r bitdx_v2_authority.ordinary_compound_demo_outbox_v2%ROWTYPE;
 old bitdx_v2_authority.ordinary_compound_demo_kafka_receipts_v2%ROWTYPE;
 msg jsonb; ev jsonb; expected_dispatch bigint;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR session_user<>'bitdx_fixture_compound_kafka_observer' OR inet_client_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR octet_length(observer_key) IS DISTINCT FROM 32 OR octet_length(event_bytes) IS NULL
 OR octet_length(event_bytes) NOT BETWEEN 1 AND 8192 OR octet_length(observation) IS NULL
 OR octet_length(observation) NOT BETWEEN 1 AND 8192 THEN
  RAISE EXCEPTION 'compound Kafka intake requires the isolated authenticated observer' USING ERRCODE='P8748'; END IF;
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_compound_demo_kafka_pins_v2 x
  WHERE x.grant_ref=grant_arg AND x.observer_key_sha256=observer_key AND x.approved_until>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'compound observer role/destination scope expired' USING ERRCODE='P8748'; END IF;
 msg:=convert_from(observation,'UTF8')::jsonb;ev:=convert_from(event_bytes,'UTF8')::jsonb;
 SELECT * INTO r FROM bitdx_v2_authority.ordinary_compound_demo_outbox_v2 o
  WHERE (o.grant_ref,o.effect_id)=(grant_arg,msg->>'effectId');
 IF NOT FOUND THEN RAISE EXCEPTION 'no physical committed wallet receipt for the observed event' USING ERRCODE='P8748'; END IF;
 IF r.kind NOT IN('PARTIAL_SLICE','TERMINAL_RESIDUAL_CLOSE') THEN
  RAISE EXCEPTION 'unexpected compound economic event kind' USING ERRCODE='P8748'; END IF;
 expected_dispatch:=CASE WHEN r.kind='PARTIAL_SLICE' THEN 1 ELSE 2 END;
 IF (msg->>'version',msg->>'kind',msg->>'tradeId',msg->>'receiptSha256',msg->>'eventSha256',
     msg->>'observerRef',msg->>'destinationRef',msg->>'clusterId',msg->>'topic',msg->>'partition',(msg->>'dispatchNo')::bigint)
 IS DISTINCT FROM ('2',r.kind,r.trade_id,encode(r.event_sha256,'hex'),encode(sha256(event_bytes),'hex'),
    p.observer_ref,p.destination_ref,p.cluster_id,p.topic,'0',expected_dispatch)
 OR (ev->>'effectId',ev->>'kind',ev->>'tradeId',ev->>'receiptSha256',ev->'scope')
    IS DISTINCT FROM (r.effect_id,r.kind,r.trade_id,encode(r.event_sha256,'hex'),msg->'scope')
 OR (msg->>'offset')::bigint IS NULL OR (msg->>'offset')::bigint<0 THEN
  RAISE EXCEPTION 'Kafka observation does not match exact committed bytes, observer and broker destination' USING ERRCODE='P8748'; END IF;
 SELECT * INTO old FROM bitdx_v2_authority.ordinary_compound_demo_kafka_receipts_v2 x WHERE x.effect_id=r.effect_id;
 IF FOUND THEN
  IF (old.grant_ref,old.event_sha256,old.cash_receipt_sha256,old.dispatch_no)
    IS DISTINCT FROM (grant_arg,sha256(event_bytes),r.event_sha256,expected_dispatch)
  OR (msg->>'offset')::bigint<old.first_offset THEN
    RAISE EXCEPTION 'logical Kafka replay disagrees with first independently recorded outcome' USING ERRCODE='P8748'; END IF;
  RETURN jsonb_build_object('effectId',r.effect_id,'recordedOffset',old.first_offset,'replayed',true);
 END IF;
 INSERT INTO bitdx_v2_authority.ordinary_compound_demo_kafka_receipts_v2
 VALUES(r.effect_id,grant_arg,sha256(event_bytes),r.event_sha256,sha256(observation),p.topic,0,
 (msg->>'offset')::bigint,expected_dispatch,clock_timestamp());
 RETURN jsonb_build_object('effectId',r.effect_id,'recordedOffset',(msg->>'offset')::bigint,'replayed',false);
END $observe$;
REVOKE ALL ON bitdx_v2_authority.ordinary_compound_demo_kafka_pins_v2,bitdx_v2_authority.ordinary_compound_demo_kafka_receipts_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.import_ordinary_compound_demo_kafka_receipt_v2(text,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
