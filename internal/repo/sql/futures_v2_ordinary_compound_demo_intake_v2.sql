-- Isolated-only intake. The separate fixture verifier checks Ed25519 proof
-- from the independent approver and both owner keys. SQL consumes an exact
-- immutable operator-pinned manifest, not an arbitrary "verified" flag made
-- by a wallet writer. No login, runtime grant or real environment is added.
BEGIN;
DO $isolated$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
 OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'compound intake limited to the local disposable fixture' USING ERRCODE='P8747'; END IF;
END $isolated$;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- The independent fixture operator pins the exact signed grant bytes and
-- identity of its trusted verifying importer. This table has no role grant.
CREATE TABLE bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2(
 grant_ref text PRIMARY KEY,
 grant_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(grant_sha256)=32),
 slice_instruction_sha256 bytea NOT NULL CHECK(octet_length(slice_instruction_sha256)=32),
 terminal_instruction_sha256 bytea NOT NULL CHECK(octet_length(terminal_instruction_sha256)=32
  AND terminal_instruction_sha256<>slice_instruction_sha256),
 importer_role name NOT NULL CHECK(importer_role='bitdx_fixture_compound_signed_importer'),
 release_ref text NOT NULL,release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'),
 writer_id text NOT NULL,writer_generation bigint NOT NULL CHECK(writer_generation>0),
 token_sha256 bytea NOT NULL CHECK(octet_length(token_sha256)=32),
 checkpoint_ref text NOT NULL,checkpoint_sequence bigint NOT NULL CHECK(checkpoint_sequence>0),
 approver_ref text NOT NULL,long_account text NOT NULL,short_account text NOT NULL,
 recovery_key_sha256 bytea NOT NULL CHECK(octet_length(recovery_key_sha256)=32),
 writer_key_sha256 bytea NOT NULL CHECK(octet_length(writer_key_sha256)=32 AND writer_key_sha256<>recovery_key_sha256),
 custody_approval_ref text NOT NULL,funding_receipt_ref text NOT NULL,
 approved_until timestamptz NOT NULL,
 CHECK(approver_ref<>writer_id AND long_account<>short_account)
);
CREATE TABLE bitdx_v2_authority.ordinary_compound_demo_intake_seals_v2(
 grant_ref text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2,
 grant_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(grant_sha256)=32),
 slice_instruction_sha256 bytea NOT NULL CHECK(octet_length(slice_instruction_sha256)=32),
 terminal_instruction_sha256 bytea NOT NULL CHECK(octet_length(terminal_instruction_sha256)=32),
 verified_envelope_sha256 bytea NOT NULL UNIQUE CHECK(octet_length(verified_envelope_sha256)=32),
 source_role name NOT NULL CHECK(source_role='bitdx_fixture_compound_signed_importer'),tx_id xid8 NOT NULL
);
CREATE TRIGGER ordinary_compound_demo_pin_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_compound_demo_seal_immutable_v2 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_compound_demo_intake_seals_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();

CREATE FUNCTION bitdx_v2_authority.guard_ordinary_compound_demo_import_v2()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR session_user<>'bitdx_fixture_compound_signed_importer'
 OR NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2 p
   JOIN bitdx_v2_authority.ordinary_compound_demo_intake_seals_v2 s USING(grant_ref)
   WHERE p.grant_ref=NEW.grant_ref AND p.importer_role=session_user AND s.source_role=session_user
    AND s.tx_id=pg_current_xact_id_if_assigned() AND p.approved_until>=NEW.expires_at AND p.approved_until>clock_timestamp()
    AND (p.slice_instruction_sha256,p.terminal_instruction_sha256)=(s.slice_instruction_sha256,s.terminal_instruction_sha256)
    AND (p.grant_sha256,s.grant_sha256,s.verified_envelope_sha256,s.slice_instruction_sha256,s.terminal_instruction_sha256,
         p.release_ref,p.release_epoch,p.symbol,p.writer_id,p.writer_generation,p.token_sha256,p.approver_ref,p.long_account,p.short_account,
         p.recovery_key_sha256,p.custody_approval_ref)
     =(NEW.verified_signed_grant_sha256,NEW.verified_signed_grant_sha256,NEW.verified_signed_grant_sha256,
       NEW.slice_approval_sha256,NEW.terminal_approval_sha256,
       NEW.release_ref,NEW.release_epoch,NEW.symbol,NEW.writer_id,NEW.writer_generation,NEW.token_sha256,NEW.independent_signer_ref,
       NEW.long_account,NEW.short_account,NEW.independent_recovery_key_sha256,NEW.custody_approval_ref))
 THEN RAISE EXCEPTION 'compound demo import lacks its separate exact authenticated role, pin and current transaction seal' USING ERRCODE='P8747'; END IF;
 RETURN NEW;
END $guard$;
-- Only this test-only installer changes the held grant event. The blanket
-- denial is replaced by the exact independent intake predicate, never
-- disabled. Receipt, CAS and cash holds are not changed here.
DROP TRIGGER ordinary_native_compound_demo_grant_held_v2 ON bitdx_v2_authority.ordinary_native_compound_demo_grants_v2;
CREATE TRIGGER ordinary_native_compound_demo_grant_import_v2 BEFORE INSERT
 ON bitdx_v2_authority.ordinary_native_compound_demo_grants_v2
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_ordinary_compound_demo_import_v2();

-- The legacy BI2X lease predicate intentionally rejects non-V1 login roles.
-- An isolated V2 caller is authorized here by its own pin and its existing
-- signed intake seal, not by a V1 login, a GUC, or broader role membership.
-- Retain exact writer, fenced V1 opening anchor, independent held approvals,
-- funding limits and physical same-contract pool checks.
CREATE FUNCTION bitdx_v2_authority.require_ordinary_compound_fixture_fence_v2(
 rel text,ep bigint,book text,gen bigint,writer text,token bytea)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $fence$
DECLARE pin bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2%ROWTYPE;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture'
 OR current_user<>'bitdx_futures_v2_wallet_authority'
 OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off'
 OR inet_client_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR session_user NOT IN('bitdx_fixture_compound_signed_importer','bitdx_fixture_compound_demo_writer')
 OR book IS DISTINCT FROM 'BI2X-BI2XUSD' OR octet_length(token) IS DISTINCT FROM 32
 THEN RAISE EXCEPTION 'independent fixture-only compound lease role required' USING ERRCODE='P8747'; END IF;
 -- The statistics view is filtered by effective role and is not proof of
 -- encryption inside a SECURITY DEFINER call. The fixture's private
 -- official sslinfo functions read this backend's active connection.
 IF bitdx_fixture_tls_private.ssl_is_used() IS DISTINCT FROM true
 OR bitdx_fixture_tls_private.ssl_version() IS DISTINCT FROM 'TLSv1.3' THEN
  RAISE EXCEPTION 'compound fixture lease requires an authenticated TLS 1.3 connection' USING ERRCODE='P8747'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_leases_v1 l
  WHERE (l.release_ref,l.release_epoch,l.symbol,l.generation,l.writer_id,l.token_digest)=(rel,ep,book,gen,writer,token)
  AND l.active AND least(l.lease_expires_at,l.approved_until)>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'compound fixture writer is fenced or expired' USING ERRCODE='P8747'; END IF;
 SELECT * INTO STRICT pin FROM bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2 f
  WHERE (f.release_ref,f.release_epoch,f.symbol,f.writer_generation,f.writer_id,f.token_sha256)=(rel,ep,book,gen,writer,token)
   AND f.importer_role='bitdx_fixture_compound_signed_importer' AND f.approved_until>clock_timestamp() FOR SHARE;
 IF session_user='bitdx_fixture_compound_demo_writer' AND NOT EXISTS(
   SELECT FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 g
   JOIN bitdx_v2_authority.ordinary_compound_demo_intake_seals_v2 s USING(grant_ref)
   WHERE (g.grant_ref,g.verified_signed_grant_sha256,g.slice_approval_sha256,g.terminal_approval_sha256,
          s.grant_sha256,s.slice_instruction_sha256,s.terminal_instruction_sha256,s.source_role)
   =(pin.grant_ref,pin.grant_sha256,pin.slice_instruction_sha256,pin.terminal_instruction_sha256,
     pin.grant_sha256,pin.slice_instruction_sha256,pin.terminal_instruction_sha256,pin.importer_role)
   AND g.not_before<=clock_timestamp() AND g.expires_at>clock_timestamp()
 ) THEN RAISE EXCEPTION 'compound writer has no independently imported current grant' USING ERRCODE='P8747'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
  JOIN bitdx_v2_authority.ordinary_close_allocation_proofs_v1 p USING(release_ref,release_epoch,symbol)
  JOIN bitdx_v2_authority.ordinary_close_pools_v1 c USING(release_ref,release_epoch,symbol)
  JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 u ON u.user_id=c.custody_user_id
    AND (u.release_ref,u.release_epoch)=(b.release_ref,b.release_epoch) AND u.custody_kind='ORDINARY_CLEARING'
  JOIN public.user_balances cash ON cash.user_id=c.custody_user_id AND cash.market_type='FUTURES'
  JOIN bitdx_v2_authority.ordinary_recovery_checkpoints_v1 a
    ON (a.release_ref,a.release_epoch,a.symbol,a.checkpoint_ref)=(b.release_ref,b.release_epoch,b.symbol,b.checkpoint_ref)
  JOIN bitdx_v2_authority.ordinary_recovery_checkpoints_v1 k
    ON (k.release_ref,k.release_epoch,k.symbol,k.checkpoint_ref,k.seq)=(rel,ep,book,pin.checkpoint_ref,pin.checkpoint_sequence)
 WHERE (b.release_ref,b.release_epoch,b.symbol,b.generation,b.writer_id,b.writer_token_digest)=(rel,ep,book,gen,writer,token)
  AND NOT b.revoked AND b.approved_at<=clock_timestamp() AND b.expires_at>clock_timestamp()
  AND b.checkpoint_pubkey_digest=pin.recovery_key_sha256
  AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 newer
      WHERE (newer.release_ref,newer.release_epoch,newer.symbol)=(rel,ep,book) AND newer.seq>k.seq)
  AND k.seq>=a.seq
  AND (p.custody_user_id,p.approval_ref,p.funding_receipt_ref)=(b.custody_user_id,b.custody_approval_ref,b.funding_receipt_ref)
  AND (p.approval_ref,p.funding_receipt_ref)=(pin.custody_approval_ref,pin.funding_receipt_ref)
  AND (p.custody_user_id,p.funded_raw)=(c.custody_user_id,c.funded_raw)
  AND p.asset='BI2XUSD' AND p.active AND p.approved_until>clock_timestamp()
  AND cash."BI2XUSD"=c.principal_raw::numeric+c.surplus_raw AND cash."BI2XUSD_locked"=cash."BI2XUSD"
 FOR SHARE OF b,p,c,u,cash,a,k;
 IF NOT FOUND THEN RAISE EXCEPTION 'compound fixture independent opening anchor or exact custody proof no longer matches' USING ERRCODE='P8747'; END IF;
END $fence$;

CREATE FUNCTION bitdx_v2_authority.import_ordinary_compound_demo_grant_v2(
 raw bytea, slice_sha bytea, terminal_sha bytea, token bytea)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $import$
DECLARE j jsonb; q jsonb; t jsonb; k jsonb; p bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2%ROWTYPE;
 old bitdx_v2_authority.ordinary_native_compound_demo_grants_v2%ROWTYPE;
 digest_arg bytea; opens timestamptz; expires timestamptz;
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_setting('transaction_isolation')<>'serializable'
 OR session_user<>'bitdx_fixture_compound_signed_importer' OR inet_client_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR octet_length(raw) IS NULL OR octet_length(raw) NOT BETWEEN 1 AND 8192
 OR octet_length(slice_sha) IS DISTINCT FROM 32 OR octet_length(terminal_sha) IS DISTINCT FROM 32
 OR octet_length(token) IS DISTINCT FROM 32 THEN
  RAISE EXCEPTION 'compound demo intake requires the separate local verified signer role' USING ERRCODE='P8747'; END IF;
 j:=convert_from(raw,'UTF8')::jsonb; q:=j->'slice'; t:=j->'terminal'; k:=j->'scope';
 digest_arg:=sha256(raw);
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2 f
 WHERE (f.grant_ref,f.grant_sha256,f.importer_role)=(j->>'grantRef',digest_arg,session_user)
  AND (f.token_sha256,f.slice_instruction_sha256,f.terminal_instruction_sha256)=(token,slice_sha,terminal_sha)
  AND f.approved_until>clock_timestamp() FOR UPDATE;
 IF NOT FOUND OR (j->>'version',j->>'fixture',j->>'policy') IS DISTINCT FROM
  ('2','bitdx_bi2x_shared_fixture','VOLUNTARY_ISOLATED_LIMIT_GTC_ZERO_EXACT')
 OR (k->>'releaseRef',(k->>'releaseEpoch')::bigint,k->>'symbol',k->>'asset',k->>'writerId',(k->>'writerGeneration')::bigint,
      k->>'checkpointRef',(k->>'checkpointSequence')::bigint,j->>'approverRef',j->>'longAccount',j->>'shortAccount',
      j->>'custodyApprovalRef',j->>'fundingReceiptRef',j->>'recoveryKeySha256',j->>'writerKeySha256')
 IS DISTINCT FROM (p.release_ref,p.release_epoch,p.symbol,'BI2XUSD',p.writer_id,p.writer_generation,
      p.checkpoint_ref,p.checkpoint_sequence,p.approver_ref,p.long_account,p.short_account,
      p.custody_approval_ref,p.funding_receipt_ref,encode(p.recovery_key_sha256,'hex'),encode(p.writer_key_sha256,'hex'))
 OR (q->>'kind',t->>'kind',q->>'closingFeeRaw',t->>'closingFeeRaw')
     IS DISTINCT FROM ('PARTIAL_SLICE','TERMINAL_RESIDUAL_CLOSE','0','0')
 OR (q->>'longVersion')::numeric+1 IS DISTINCT FROM (t->>'longVersion')::numeric
 OR (q->>'shortVersion')::numeric+1 IS DISTINCT FROM (t->>'shortVersion')::numeric THEN
  RAISE EXCEPTION 'compound demo grant diverges from independently pinned scope, kinds, participants or versions' USING ERRCODE='P8747';
 END IF;
 opens:=to_timestamp((j->>'notBeforeUnix')::bigint);
 expires:=to_timestamp((j->>'expiresUnix')::bigint);
 IF opens IS NULL OR expires IS NULL OR opens>clock_timestamp() OR expires<=clock_timestamp()
 OR expires>p.approved_until OR expires>opens+interval '15 minutes' THEN
  RAISE EXCEPTION 'compound demo grant outside approved window' USING ERRCODE='P8747'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_compound_fixture_fence_v2(p.release_ref,p.release_epoch,p.symbol,p.writer_generation,p.writer_id,token);
 PERFORM 1 FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 c
 WHERE (c.release_ref,c.release_epoch,c.symbol,c.checkpoint_ref,c.seq)=(p.release_ref,p.release_epoch,p.symbol,p.checkpoint_ref,p.checkpoint_sequence)
  AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 x
      WHERE (x.release_ref,x.release_epoch,x.symbol)=(p.release_ref,p.release_epoch,p.symbol) AND x.seq>c.seq) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture independently verified recovery checkpoint became stale' USING ERRCODE='P8747'; END IF;
 PERFORM 1 FROM bitdx_v2_authority.ordinary_close_allocation_proofs_v1 a
 WHERE (a.release_ref,a.release_epoch,a.symbol,a.asset,a.approval_ref,a.funding_receipt_ref)=
 (p.release_ref,p.release_epoch,p.symbol,'BI2XUSD',p.custody_approval_ref,p.funding_receipt_ref)
 AND a.active AND a.approved_until>=expires FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture exact separate native same-contract funding not approved' USING ERRCODE='P8747'; END IF;
 SELECT * INTO old FROM bitdx_v2_authority.ordinary_native_compound_demo_grants_v2 WHERE grant_ref=p.grant_ref;
 IF FOUND THEN
  IF (old.verified_signed_grant_sha256,old.slice_approval_sha256,old.terminal_approval_sha256) IS DISTINCT FROM
    (digest_arg,slice_sha,terminal_sha) THEN RAISE EXCEPTION 'compound demo grant replay differed' USING ERRCODE='P8747'; END IF;
  RETURN old.grant_ref;
 END IF;
 INSERT INTO bitdx_v2_authority.ordinary_compound_demo_intake_seals_v2
 VALUES(p.grant_ref,digest_arg,slice_sha,terminal_sha,digest_arg,session_user,pg_current_xact_id());
 INSERT INTO bitdx_v2_authority.ordinary_native_compound_demo_grants_v2(grant_ref,release_ref,release_epoch,symbol,asset,market,scope,
  writer_id,writer_generation,token_sha256,custody_approval_ref,long_account,short_account,long_lot,short_lot,
  initial_long_version,initial_short_version,slice_effect_id,slice_approval_ref,slice_approval_sha256,terminal_effect_id,
  terminal_approval_ref,terminal_approval_sha256,independent_signer_ref,verified_signed_grant_sha256,independent_recovery_key_sha256,not_before,expires_at)
 VALUES(p.grant_ref,p.release_ref,p.release_epoch,p.symbol,'BI2XUSD','FUTURES','VOLUNTARY_ISOLATED_LIMIT_GTC_ZERO_EXACT',
  p.writer_id,p.writer_generation,token,p.custody_approval_ref,p.long_account,p.short_account,j->>'longLot',j->>'shortLot',
  (q->>'longVersion')::bigint,(q->>'shortVersion')::bigint,q->>'effectId',q->>'approvalRef',slice_sha,t->>'effectId',
  t->>'approvalRef',terminal_sha,p.approver_ref,digest_arg,p.recovery_key_sha256,opens,expires);
 RETURN p.grant_ref;
END $import$;
REVOKE ALL ON bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2,bitdx_v2_authority.ordinary_compound_demo_intake_seals_v2 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_ordinary_compound_demo_import_v2(),
 bitdx_v2_authority.import_ordinary_compound_demo_grant_v2(bytea,bytea,bytea,bytea),
 bitdx_v2_authority.require_ordinary_compound_fixture_fence_v2(text,bigint,text,bigint,text,bytea) FROM PUBLIC;
COMMIT;
