-- Draft, operator-installed held-only BI2X admission on the SAME canonical
-- ledger. Requires the owned opening binding, recovery and canonical treasury
-- or dedicated real custody to be reconciled independently. No role, grant,
-- startup registration, production approval, fund transfer, or public switch.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.ordinary_bi2x_held_approvals_v1(
 release_ref text NOT NULL, release_epoch bigint NOT NULL CHECK(release_epoch>0),
 symbol text NOT NULL CHECK(symbol='BI2X-BI2XUSD'), asset text NOT NULL CHECK(asset='BI2XUSD'),
 mark_key text NOT NULL CHECK(mark_key='v2mark:BI2X'), source_id text NOT NULL CHECK(source_id='bitdxfeed:BI2X'),
 writer_id text NOT NULL, generation bigint NOT NULL CHECK(generation>0),
 writer_token_digest bytea NOT NULL CHECK(octet_length(writer_token_digest)=32),
 checkpoint_ref text NOT NULL, checkpoint_pubkey_digest bytea NOT NULL CHECK(octet_length(checkpoint_pubkey_digest)=32),
 runtime_digest bytea NOT NULL UNIQUE CHECK(octet_length(runtime_digest)=32),
 market_approval_ref text NOT NULL, writer_approval_ref text NOT NULL, custody_approval_ref text NOT NULL,
 checkpoint_approval_ref text NOT NULL, custody_user_id text NOT NULL, funding_receipt_ref text NOT NULL,
 approved_at timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 release_stage text NOT NULL DEFAULT 'HELD' CHECK(release_stage='HELD'),
 revoked boolean NOT NULL DEFAULT false,
 PRIMARY KEY(release_ref,release_epoch,generation),
 CHECK(length(release_ref) BETWEEN 3 AND 95 AND length(writer_id) BETWEEN 1 AND 120 AND length(checkpoint_ref) BETWEEN 1 AND 120
  AND length(market_approval_ref) BETWEEN 1 AND 120 AND length(writer_approval_ref) BETWEEN 1 AND 120
  AND length(custody_approval_ref) BETWEEN 1 AND 120 AND length(checkpoint_approval_ref) BETWEEN 1 AND 120
  AND length(custody_user_id) BETWEEN 1 AND 120 AND length(funding_receipt_ref) BETWEEN 1 AND 120),
 CHECK(market_approval_ref<>writer_approval_ref AND market_approval_ref<>custody_approval_ref AND market_approval_ref<>checkpoint_approval_ref
  AND writer_approval_ref<>custody_approval_ref AND writer_approval_ref<>checkpoint_approval_ref AND custody_approval_ref<>checkpoint_approval_ref),
 CHECK(approved_at<expires_at AND expires_at-approved_at<=interval '15 minutes')
);
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_held_approval_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF TG_OP='DELETE' OR OLD.revoked OR NOT NEW.revoked
  OR (to_jsonb(OLD)-'revoked') IS DISTINCT FROM (to_jsonb(NEW)-'revoked')
 THEN RAISE EXCEPTION 'held BI2X approval is immutable except revocation' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER bi2x_held_approval_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_bi2x_held_approvals_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_held_approval_v1();

-- Replace the original finite CHECK only after a second independently scoped
-- guard exists. Existing nine-contract rows are not rewritten or expanded.
CREATE FUNCTION bitdx_v2_authority.guard_bi2x_held_lease_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $guard$
BEGIN
 IF NEW.symbol='BI2X-BI2XUSD' AND NOT EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
   WHERE b.release_ref=NEW.release_ref AND b.release_epoch=NEW.release_epoch AND b.symbol=NEW.symbol
    AND b.generation=NEW.generation AND b.writer_id=NEW.writer_id AND b.writer_token_digest=NEW.token_digest
    AND b.approved_at<=clock_timestamp() AND b.expires_at>=NEW.approved_until AND b.expires_at>clock_timestamp() AND NOT b.revoked)
 THEN RAISE EXCEPTION 'exact independent BI2X held writer approval required' USING ERRCODE='P8701'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER bi2x_held_lease_gate_v1 BEFORE INSERT OR UPDATE ON bitdx_v2_authority.ordinary_hold_leases_v1
FOR EACH ROW WHEN (NEW.symbol='BI2X-BI2XUSD' AND NEW.active) EXECUTE FUNCTION bitdx_v2_authority.guard_bi2x_held_lease_v1();
ALTER TABLE bitdx_v2_authority.ordinary_hold_leases_v1
 ADD CONSTRAINT ordinary_hold_leases_symbol_with_held_bi2x_v1
 CHECK (symbol IN('BI2X-BI2XUSD','BTC-BI2XUSD','ETH-BI2XUSD','AVAX-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','DOGE-BI2XUSD','TAO-BI2XUSD','ADA-BI2XUSD','XRP-BI2XUSD'));
ALTER TABLE bitdx_v2_authority.ordinary_hold_leases_v1 DROP CONSTRAINT ordinary_hold_leases_v1_symbol_check;

-- Exact approved pool receipt, real same-contract dedicated custody, and
-- scoped checkpoint are checked again on every held operation and COMMIT.
-- No fall back to a different contract pool even if it holds the same asset.
CREATE FUNCTION bitdx_v2_authority.require_ordinary_bi2x_held_v1(
 rel text,ep bigint,book text,gen bigint,writer text,token bytea,checkpoint text,runtime bytea,checkpoint_key bytea,read_mode boolean)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $require$
BEGIN
 IF book IS DISTINCT FROM 'BI2X-BI2XUSD' OR read_mode IS NULL OR
  (read_mode AND session_user<>'bitdx_futures_v2_bi2x_held_recovery') OR
  (NOT read_mode AND session_user<>'bitdx_futures_v2_bi2x_held_writer')
 THEN RAISE EXCEPTION 'explicit BI2X-only held role required' USING ERRCODE='P8701'; END IF;
 -- A revocation transaction must serialize with any held financial write.
 -- Recheck by database clock again below and on each deferred receipt guard.
 IF NOT read_mode THEN
   PERFORM 1 FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 q
    WHERE (q.release_ref,q.release_epoch,q.symbol,q.generation)=(rel,ep,book,gen)
      AND NOT q.revoked AND q.expires_at>clock_timestamp()
   FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'held BI2X consent expired or revoked' USING ERRCODE='P8701'; END IF;
 END IF;
 IF NOT EXISTS(
  SELECT FROM bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 b
   JOIN bitdx_v2_authority.ordinary_close_allocation_proofs_v1 p USING(release_ref,release_epoch,symbol)
   JOIN bitdx_v2_authority.ordinary_close_pools_v1 c USING(release_ref,release_epoch,symbol)
   JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 u ON u.user_id=c.custody_user_id
      AND (u.release_ref,u.release_epoch)=(b.release_ref,b.release_epoch) AND u.custody_kind='ORDINARY_CLEARING'
   JOIN public.user_balances cash ON cash.user_id=c.custody_user_id AND cash.market_type='FUTURES'
   JOIN bitdx_v2_authority.ordinary_recovery_checkpoints_v1 anchor ON
    (anchor.release_ref,anchor.release_epoch,anchor.symbol,anchor.checkpoint_ref)=(b.release_ref,b.release_epoch,b.symbol,b.checkpoint_ref)
   CROSS JOIN LATERAL(SELECT k.checkpoint_ref,k.seq FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 k
    WHERE (k.release_ref,k.release_epoch,k.symbol)=(b.release_ref,b.release_epoch,b.symbol) ORDER BY k.seq DESC LIMIT 1) k
  WHERE (b.release_ref,b.release_epoch,b.symbol,b.generation,b.writer_id,b.writer_token_digest)=(rel,ep,book,gen,writer,token)
   AND NOT b.revoked AND b.approved_at<=clock_timestamp() AND b.expires_at>clock_timestamp()
   AND k.seq>=anchor.seq AND (checkpoint IS NULL OR checkpoint=k.checkpoint_ref)
   AND (runtime IS NULL OR runtime=b.runtime_digest) AND (checkpoint_key IS NULL OR checkpoint_key=b.checkpoint_pubkey_digest)
   AND p.active AND p.approved_until>clock_timestamp() AND (p.custody_user_id,p.approval_ref,p.funding_receipt_ref)=(b.custody_user_id,b.custody_approval_ref,b.funding_receipt_ref)
   AND (p.custody_user_id,p.funded_raw)=(c.custody_user_id,c.funded_raw) AND p.asset='BI2XUSD'
   AND cash."BI2XUSD"=c.principal_raw::numeric+c.surplus_raw AND cash."BI2XUSD_locked"=cash."BI2XUSD")
 THEN RAISE EXCEPTION 'current independent BI2X checkpoint, runtime or dedicated custody not verified' USING ERRCODE='P8701'; END IF;
END $require$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.require_ordinary_hold_lease_v1(rel text, epoch bigint, book text,
 generation_arg bigint, writer text, token bytea)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, bitdx_v2_authority, pg_temp AS $lease$
BEGIN
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_leases_v1
 WHERE release_ref=rel AND release_epoch=epoch AND symbol=book AND generation=generation_arg AND writer_id=writer
   AND token_digest=token AND active AND lease_expires_at>clock_timestamp() AND approved_until>clock_timestamp()
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'order hold writer is not currently authorized' USING ERRCODE='P8701'; END IF;
 IF book='BI2X-BI2XUSD' THEN
  PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,epoch,book,generation_arg,writer,token,NULL,NULL,NULL,false);
 END IF;
END $lease$;

-- Only explicitly granted held opening operations. No cancel, close, fund,
-- grant mutation, normal order path, or generic market alias.
CREATE FUNCTION bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1(
 rel text,ep bigint,book text,gen bigint,writer text,token bytea,checkpoint text,runtime bytea,
 op text,approval text,account text,client text,oid text,version_arg bigint,gate bytea,payload bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $dispatch$
DECLARE result jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
  OR runtime IS NULL OR octet_length(runtime)<>32 OR checkpoint IS NULL OR op IS NULL
 THEN RAISE EXCEPTION 'invalid explicitly held BI2X command' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,ep,book,gen,writer,token,checkpoint,runtime,NULL,false);
 IF op IN('admit','seal','prepare') THEN
  RETURN bitdx_v2_authority.dispatch_ordinary_owned_v1(rel,ep,book,gen,writer,token,op,approval,account,client,oid,version_arg,gate,payload);
 END IF;
 IF op NOT IN('execute','confirmOpening') OR approval IS NOT NULL OR account IS NOT NULL OR client IS NOT NULL
  OR version_arg IS NOT NULL OR gate IS NOT NULL OR oid IS NULL OR oid !~ '^book-[a-f0-9]{64}$'
  OR (op='execute') IS DISTINCT FROM (payload IS NOT NULL)
 THEN RAISE EXCEPTION 'unsupported BI2X held operation' USING ERRCODE='P8703'; END IF;
 IF op='execute' THEN
  PERFORM bitdx_v2_authority.apply_owned_opening_settlement_v1(rel,book,ep,gen,writer,'LIMIT_GTC',oid,payload,token);
 END IF;
 result:=bitdx_v2_authority.dispatch_ordinary_owned_v1(rel,ep,book,gen,writer,token,
  'confirmOpening',NULL,NULL,checkpoint,oid,NULL,NULL,NULL);
 RETURN result;
END $dispatch$;

CREATE OR REPLACE FUNCTION bitdx_v2_authority.read_ordinary_recovery_snapshot_v1(
 rel text,ep bigint,book text,writer text,gen bigint,token_hash bytea,min_seq bigint,wanted text)
RETURNS TABLE(snapshot text,manifest bytea,signature bytea,sequence_no bigint, observed_at timestamptz, lease_until timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
DECLARE permit bitdx_v2_authority.ordinary_hold_leases_v1%ROWTYPE;
 cp bitdx_v2_authority.ordinary_recovery_checkpoints_v1%ROWTYPE;
BEGIN
 IF book='BI2X-BI2XUSD' AND session_user<>'bitdx_futures_v2_bi2x_held_recovery'
 THEN RAISE EXCEPTION 'BI2X requires its distinct held recovery authority' USING ERRCODE='P8701'; END IF;
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
    OR token_hash IS NULL OR octet_length(token_hash)<>32 OR min_seq IS NULL OR min_seq<1 THEN
   RAISE EXCEPTION 'invalid recovery request' USING ERRCODE='P8703'; END IF;
 SELECT * INTO permit FROM bitdx_v2_authority.ordinary_hold_leases_v1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book AND writer_id=writer AND generation=gen
   AND active AND token_digest=token_hash AND least(lease_expires_at,approved_until)>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'unverified current recovery fence' USING ERRCODE='P8701'; END IF;
 SELECT * INTO cp FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book ORDER BY seq DESC LIMIT 1;
 IF NOT FOUND OR cp.seq<min_seq OR cp.checkpoint_ref IS DISTINCT FROM wanted THEN
   RAISE EXCEPTION 'noncurrent recovery checkpoint' USING ERRCODE='P8701'; END IF;
 snapshot:=bitdx_v2_authority.build_ordinary_recovery_snapshot_v1(rel,ep,book);
 observed_at:=clock_timestamp();
 lease_until:=least(permit.lease_expires_at,permit.approved_until);
 IF lease_until<=observed_at OR octet_length(snapshot)>1048576 THEN
   RAISE EXCEPTION 'expired or oversized recovery snapshot' USING ERRCODE='P8701'; END IF;
 manifest:=cp.signed_manifest;signature:=cp.signature;sequence_no:=cp.seq;
 RETURN NEXT;
END $read$;

-- Dedicated held recovery: a distinct login cannot write or read other books.
-- The caller still verifies the independently pinned Ed25519 public key and
-- snapshot exactly; an independently signed V1-drain claim is not inferred.
CREATE FUNCTION bitdx_v2_authority.read_ordinary_bi2x_held_v1(
 rel text,ep bigint,book text,writer text,gen bigint,token bytea,min_seq bigint,checkpoint text,runtime bytea,checkpoint_key bytea)
RETURNS TABLE(snapshot text,manifest bytea,signature bytea,sequence_no bigint,observed_at timestamptz,lease_until timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $read$
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
  OR runtime IS NULL OR octet_length(runtime)<>32 OR checkpoint_key IS NULL OR octet_length(checkpoint_key)<>32
  OR checkpoint IS NULL THEN RAISE EXCEPTION 'held BI2X read needs independently verified pins' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_bi2x_held_v1(rel,ep,book,gen,writer,token,checkpoint,runtime,checkpoint_key,true);
 RETURN QUERY SELECT * FROM bitdx_v2_authority.read_ordinary_recovery_snapshot_v1(rel,ep,book,writer,gen,token,min_seq,checkpoint);
END $read$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.guard_bi2x_held_approval_v1(),bitdx_v2_authority.guard_bi2x_held_lease_v1(),
 bitdx_v2_authority.require_ordinary_bi2x_held_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,boolean),
 bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1(text,bigint,text,bigint,text,bytea,text,bytea,text,text,text,text,text,bigint,bytea,bytea),
 bitdx_v2_authority.read_ordinary_bi2x_held_v1(text,bigint,text,text,bigint,bytea,bigint,text,bytea,bytea) FROM PUBLIC;
COMMIT;
