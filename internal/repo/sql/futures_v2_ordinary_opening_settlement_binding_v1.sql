-- Optional wallet-owner composition, after canonical owned transport and opening fees.
-- No startup migration, release rules, evidence rows, roles or grants are installed.
-- This ABI serves independently prepared dual openings only, not cancel/close.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

CREATE TABLE bitdx_v2_authority.owned_opening_release_v1(
 release_ref text NOT NULL CHECK(release_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'),
 release_epoch bigint NOT NULL CHECK(release_epoch>0),symbol text NOT NULL,
 approval_ref text NOT NULL UNIQUE CHECK(approval_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$'),
 custody_ref text NOT NULL CHECK(custody_ref<>''),
 cash_reconciliation_ref text NOT NULL CHECK(cash_reconciliation_ref<>''),
 recovery_ref text NOT NULL CHECK(recovery_ref<>''),
 procedure_review_ref text NOT NULL CHECK(procedure_review_ref<>''),
 approved_at timestamptz NOT NULL,expires_at timestamptz NOT NULL CHECK(expires_at>approved_at),
 authority_verified boolean NOT NULL DEFAULT false,custody_verified boolean NOT NULL DEFAULT false,
 cash_reconciled boolean NOT NULL DEFAULT false,writer_fenced boolean NOT NULL DEFAULT false,
 recovery_verified boolean NOT NULL DEFAULT false,procedures_verified boolean NOT NULL DEFAULT false,
 active boolean NOT NULL DEFAULT false,
 CHECK(NOT active OR (authority_verified AND custody_verified AND cash_reconciled
  AND writer_fenced AND recovery_verified AND procedures_verified)),
 PRIMARY KEY(release_ref,release_epoch,symbol),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.owned_opening_settlement_audit_v1(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_opening_fill_receipts_v1(effect_id),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 approval_ref text NOT NULL,writer_id text NOT NULL,generation bigint NOT NULL,
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 FOREIGN KEY(release_ref,release_epoch,symbol)
 REFERENCES bitdx_v2_authority.owned_opening_release_v1(release_ref,release_epoch,symbol)
);

CREATE VIEW bitdx_v2_authority.owned_opening_write_grants_v1 WITH (security_barrier=true) AS
 SELECT DISTINCT 'settlement'::text AS purpose,symbol,release_ref,release_epoch,1::integer AS contract_version,
 'standard-wallet-v2'::text AS ledger_mode,'BI2XUSD'::text AS currency,
 CASE WHEN active THEN 'ACTIVE' ELSE 'OFF' END AS release_state,
 approved_at,expires_at,authority_verified,custody_verified,cash_reconciled,
 writer_fenced,recovery_verified,procedures_verified,
 approval_ref,0::bigint AS maximum_raw,ARRAY['LIMIT_GTC']::text[] AS approved_order_modes
 FROM bitdx_v2_authority.owned_opening_release_v1;

CREATE VIEW bitdx_v2_authority.owned_opening_writer_fences_v1 WITH (security_barrier=true) AS
 SELECT DISTINCT l.release_ref,l.release_epoch,l.symbol,l.writer_id,l.generation AS writer_generation,
 'LIMIT_GTC'::text AS approved_order_mode,l.token_digest AS lease_token_sha256,
 l.active AND g.active AS active,g.approved_at AS lease_issued_at,least(l.lease_expires_at,g.expires_at) AS lease_expires_at
 FROM bitdx_v2_authority.ordinary_hold_leases_v1 l
 JOIN bitdx_v2_authority.owned_opening_release_v1 g USING (release_ref,release_epoch,symbol);

CREATE VIEW bitdx_v2_authority.owned_opening_effect_receipts_v1 WITH (security_barrier=true) AS
 SELECT DISTINCT r.effect_id,r.release_ref,r.symbol,r.writer_id,'LIMIT_GTC'::text AS order_mode,
 a.approval_ref,r.release_epoch,r.generation AS writer_generation,r.command_digest AS command_sha256,
 r.receipt,true AS sealed,true AS authority_audited
 FROM bitdx_v2_authority.owned_opening_settlement_audit_v1 a
 JOIN bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r
  ON r.effect_id=a.effect_id AND r.release_ref=a.release_ref AND r.release_epoch=a.release_epoch AND r.symbol=a.symbol
  AND r.writer_id=a.writer_id AND r.generation=a.generation AND r.command_digest=a.command_digest AND r.token_digest=a.token_digest;

CREATE FUNCTION bitdx_v2_authority.check_owned_opening_binding_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $f$
BEGIN
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(NEW.release_ref,NEW.release_epoch,NEW.symbol,
  NEW.generation,NEW.writer_id,NEW.token_digest);
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.owned_opening_release_v1 g
  WHERE g.release_ref=NEW.release_ref AND g.release_epoch=NEW.release_epoch AND g.symbol=NEW.symbol
  AND g.approval_ref=NEW.approval_ref AND g.active AND g.approved_at<=clock_timestamp() AND g.expires_at>clock_timestamp()) THEN
  RAISE EXCEPTION 'owned opening release expired or revoked before commit' USING ERRCODE='P8701';
 END IF;
 RETURN NULL;
END $f$;
CREATE TRIGGER owned_opening_binding_immutable_v1 BEFORE UPDATE OR DELETE
 ON bitdx_v2_authority.owned_opening_settlement_audit_v1
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE CONSTRAINT TRIGGER owned_opening_binding_at_commit_v1 AFTER INSERT
 ON bitdx_v2_authority.owned_opening_settlement_audit_v1 DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_owned_opening_binding_commit_v1();

CREATE FUNCTION bitdx_v2_authority.apply_owned_opening_settlement_v1(
 rel text,book text,ep bigint,gen bigint,writer text,mode text,effect text,payload bytea,token bytea)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $f$
DECLARE approval text; digest bytea; response jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off'
  OR mode IS DISTINCT FROM 'LIMIT_GTC' OR effect IS NULL OR effect !~ '^book-[a-f0-9]{64}$'
  OR payload IS NULL OR octet_length(payload) NOT BETWEEN 1 AND 8192 OR token IS NULL OR octet_length(token)<>32
 THEN RAISE EXCEPTION 'only independently prepared ordinary openings are enabled' USING ERRCODE='P8703'; END IF;
 digest:=sha256(payload);
 SELECT g.approval_ref INTO approval FROM bitdx_v2_authority.owned_opening_release_v1 g
  WHERE g.release_ref=rel AND g.release_epoch=ep AND g.symbol=book AND g.active
   AND g.approved_at<=clock_timestamp() AND g.expires_at>clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'owned opening release not approved' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,token);
 IF NOT EXISTS (SELECT FROM bitdx_v2_authority.ordinary_owned_opening_preparations_v1 k
   JOIN bitdx_v2_authority.ordinary_opening_fill_proofs_v1 p ON p.effect_id=k.effect_id
   AND p.release_ref=k.release_ref AND p.release_epoch=k.release_epoch AND p.symbol=k.symbol
   AND p.writer_id=k.writer_id AND p.writer_generation=k.generation
   WHERE p.effect_id=effect AND p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book
   AND p.writer_id=writer AND p.writer_generation=gen AND k.token_digest=token AND p.command_digest=digest
   AND p.source_ref='canonical-owned-opening-proof-v1' AND p.expires_at>clock_timestamp())
  OR EXISTS (SELECT FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r WHERE r.effect_id=effect)
 THEN RAISE EXCEPTION 'fresh exact owned preparation required; use read-only replay projection' USING ERRCODE='P8701'; END IF;
 response:=bitdx_v2_authority.apply_ordinary_opening_fill_v1(rel,ep,book,gen,writer,effect,payload,token);
 INSERT INTO bitdx_v2_authority.owned_opening_settlement_audit_v1
 SELECT r.effect_id,rel,ep,book,approval,writer,gen,digest,token
 FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r
 WHERE r.effect_id=effect AND r.release_ref=rel AND r.release_epoch=ep AND r.symbol=book AND r.generation=gen
 AND r.writer_id=writer AND r.command_digest=digest AND r.token_digest=token AND r.receipt=response;
 IF NOT FOUND THEN RAISE EXCEPTION 'canonical opening receipt was not reconciled' USING ERRCODE='P8701'; END IF;
 RETURN true;
END $f$;

REVOKE ALL ON TABLE bitdx_v2_authority.owned_opening_release_v1,bitdx_v2_authority.owned_opening_settlement_audit_v1,
 bitdx_v2_authority.owned_opening_write_grants_v1,bitdx_v2_authority.owned_opening_writer_fences_v1,
 bitdx_v2_authority.owned_opening_effect_receipts_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_owned_opening_binding_commit_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea) FROM PUBLIC;
COMMIT;
