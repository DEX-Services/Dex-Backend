-- This fixture-only action intake pins fresh independently verified signed
-- commands to already-authorized exact compound instructions. It does not
-- change legacy privileges or accept a grant as a fresh execution approval.
BEGIN;
DO $isolated$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
 OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'compound action intake limited to the local disposable fixture' USING ERRCODE='P8747'; END IF;
END $isolated$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_compound_demo_action_pins_v2(
 effect_id text PRIMARY KEY, grant_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_compound_demo_grants_v2,
 action_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(action_sha256)=32),
 independent_recovery_sha256 bytea NOT NULL CHECK(octet_length(independent_recovery_sha256)=32),
 approved_until timestamptz NOT NULL
);
CREATE TABLE bitdx_v2_authority.ordinary_compound_demo_actions_v2(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_compound_demo_action_pins_v2,
 grant_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_native_compound_demo_grants_v2,
 kind text NOT NULL CHECK(kind IN('PARTIAL_SLICE','TERMINAL_RESIDUAL_CLOSE')),
 action_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(action_sha256)=32),
 command_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(command_sha256)=32),
 candidate_sha256 bytea NOT NULL CHECK(octet_length(candidate_sha256)=32),
 snapshot_sha256 bytea NOT NULL CHECK(octet_length(snapshot_sha256)=32),
 long_head_sha256 bytea NOT NULL CHECK(octet_length(long_head_sha256)=32),
 short_head_sha256 bytea NOT NULL CHECK(octet_length(short_head_sha256)=32 AND short_head_sha256<>long_head_sha256),
 checkpoint_ref text NOT NULL,checkpoint_sequence bigint NOT NULL CHECK(checkpoint_sequence>0),
 instruction_sha256 bytea NOT NULL CHECK(octet_length(instruction_sha256)=32),
 qty bigint NOT NULL CHECK(qty>0),price bigint NOT NULL CHECK(price>0),
 trade_id text NOT NULL UNIQUE CHECK(trade_id<>''),
 long_ver bigint NOT NULL CHECK(long_ver>0),short_ver bigint NOT NULL CHECK(short_ver>0),
 expires_at timestamptz NOT NULL,UNIQUE(grant_ref,kind)
);
CREATE TRIGGER ordinary_compound_demo_action_pin_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_compound_demo_action_pins_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_compound_demo_action_immutable_v2 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.ordinary_compound_demo_actions_v2 FOR EACH ROW
 EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

-- The verifier has only this entrypoint, on a dedicated verify-full loopback
-- role. It receives exact canonical grant/action bytes already verified
-- under approver + both owner pins by the separate Go intake.
CREATE FUNCTION bitdx_v2_authority.import_ordinary_compound_demo_action_v2(grant_raw bytea, action_raw bytea)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $intake$
DECLARE j jsonb;r jsonb;k jsonb;p jsonb; a bitdx_v2_authority.ordinary_compound_demo_actions_v2%ROWTYPE;
 g bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 pin bitdx_v2_authority.ordinary_compound_demo_action_pins_v2%ROWTYPE;
 effect text; outcome_kind text; instruction_digest bytea; deadline timestamptz;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR session_user<>'bitdx_fixture_compound_signed_importer' OR inet_client_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR octet_length(grant_raw) IS NULL OR octet_length(grant_raw) NOT BETWEEN 1 AND 8192
 OR octet_length(action_raw) IS NULL OR octet_length(action_raw) NOT BETWEEN 1 AND 8192 THEN
  RAISE EXCEPTION 'compound action requires the separate TLS fixture verifier' USING ERRCODE='P8747'; END IF;
 r:=convert_from(grant_raw,'UTF8')::jsonb;j:=convert_from(action_raw,'UTF8')::jsonb;k:=j->'scope';effect:=j->>'effectId';
 SELECT * INTO g FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 x
 WHERE x.grant_ref=r->>'grantRef' AND x.verified_signed_grant_sha256=sha256(grant_raw);
 IF NOT FOUND OR g.not_before>clock_timestamp() OR g.expires_at<=clock_timestamp()
 OR (j->>'version',j->>'grantSha256',j->>'approverRef',k->>'releaseRef',(k->>'releaseEpoch')::bigint,
     k->>'symbol',k->>'asset',k->>'writerId',(k->>'writerGeneration')::bigint)
 IS DISTINCT FROM ('2',encode(g.verified_signed_grant_sha256,'hex'),g.independent_signer_ref,g.release_ref,g.release_epoch,
      g.symbol,g.asset,g.writer_id,g.writer_generation) THEN
  RAISE EXCEPTION 'fresh signed action does not match its imported exact demo grant' USING ERRCODE='P8747'; END IF;
 SELECT * INTO pin FROM bitdx_v2_authority.ordinary_compound_demo_action_pins_v2 x
 WHERE (x.effect_id,x.grant_ref,x.action_sha256,x.independent_recovery_sha256)
  =(effect,g.grant_ref,sha256(action_raw),decode(j->>'snapshotSha256','hex')) AND x.approved_until>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'independent fresh action/recovery pin absent' USING ERRCODE='P8747'; END IF;
 deadline:=to_timestamp((j->>'expiresUnix')::bigint);
 IF deadline IS NULL OR deadline<=clock_timestamp() OR deadline>least(g.expires_at,pin.approved_until)
 OR to_timestamp((j->>'notBeforeUnix')::bigint)>clock_timestamp() THEN
  RAISE EXCEPTION 'fresh action scope expired' USING ERRCODE='P8747'; END IF;
 IF effect=g.slice_effect_id THEN
  outcome_kind:='PARTIAL_SLICE';p:=r->'slice';instruction_digest:=g.slice_approval_sha256;
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 c
      WHERE (c.release_ref,c.release_epoch,c.symbol,c.checkpoint_ref,c.seq)
        =(g.release_ref,g.release_epoch,g.symbol,k->>'checkpointRef',(k->>'checkpointSequence')::bigint)
      AND (convert_from(c.signed_manifest,'UTF8')::jsonb->>'snapshotSHA256')=j->>'snapshotSha256'
      AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 newer
        WHERE (newer.release_ref,newer.release_epoch,newer.symbol)=(g.release_ref,g.release_epoch,g.symbol) AND newer.seq>c.seq)) THEN
   RAISE EXCEPTION 'slice action checkpoint does not match the current native signed snapshot' USING ERRCODE='P8747'; END IF;
 ELSIF effect=g.terminal_effect_id THEN
  outcome_kind:='TERMINAL_RESIDUAL_CLOSE';p:=r->'terminal';instruction_digest:=g.terminal_approval_sha256;
  IF sha256(convert_to(bitdx_v2_authority.build_ordinary_compound_demo_snapshot_v2(g.grant_ref),'UTF8'))
      IS DISTINCT FROM pin.independent_recovery_sha256
  OR (SELECT count(*) FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 h
    WHERE h.state='ACTIVE' AND h.last_effect_id=g.slice_effect_id
    AND ((h.lot_id,h.version,encode(h.chain_sha256,'hex'))=(g.long_lot,g.initial_long_version+1,j->>'longHeadSha256')
      OR (h.lot_id,h.version,encode(h.chain_sha256,'hex'))=(g.short_lot,g.initial_short_version+1,j->>'shortHeadSha256')))<>2 THEN
   RAISE EXCEPTION 'terminal action does not bind both genuinely committed active residual heads' USING ERRCODE='P8747'; END IF;
 ELSE RAISE EXCEPTION 'action not a pinned compound effect' USING ERRCODE='P8747'; END IF;
 IF (j->>'instructionSha256',p->>'effectId',p->>'kind',p->>'closingFeeRaw')
  IS DISTINCT FROM (encode(instruction_digest,'hex'),effect,outcome_kind,'0') THEN
   RAISE EXCEPTION 'fresh action does not approve the exact separate instructed amount and fee' USING ERRCODE='P8747'; END IF;
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_compound_demo_actions_v2 x WHERE x.effect_id=effect;
 IF FOUND THEN
  IF a.action_sha256<>sha256(action_raw) THEN RAISE EXCEPTION 'altered action replay' USING ERRCODE='P8747'; END IF;
  RETURN a.effect_id;
 END IF;
 INSERT INTO bitdx_v2_authority.ordinary_compound_demo_actions_v2(effect_id,grant_ref,kind,action_sha256,command_sha256,candidate_sha256,
  snapshot_sha256,long_head_sha256,short_head_sha256,checkpoint_ref,checkpoint_sequence,instruction_sha256,qty,price,trade_id,long_ver,short_ver,expires_at)
 VALUES(effect,g.grant_ref,outcome_kind,sha256(action_raw),decode(j->>'commandSha256','hex'),decode(j->>'candidateSha256','hex'),
  decode(j->>'snapshotSha256','hex'),decode(j->>'longHeadSha256','hex'),decode(j->>'shortHeadSha256','hex'),k->>'checkpointRef',
  (k->>'checkpointSequence')::bigint,instruction_digest,(p->>'qtyRaw')::bigint,(p->>'priceRaw')::bigint,p->>'tradeId',
  (p->>'longVersion')::bigint,(p->>'shortVersion')::bigint,deadline);
 RETURN effect;
END $intake$;
REVOKE ALL ON bitdx_v2_authority.ordinary_compound_demo_action_pins_v2,bitdx_v2_authority.ordinary_compound_demo_actions_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.import_ordinary_compound_demo_action_v2(bytea,bytea) FROM PUBLIC;
COMMIT;
