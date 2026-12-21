-- Wallet-owner, optional read-only exact opening proof resolution following the
-- independent gateway issuer. Installs no roles, grants, tickets or orders.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;
CREATE FUNCTION bitdx_v2_authority.resolve_ordinary_opening_ticket_v1(
 rel text,ep bigint,book text,gen bigint,writer text,lease_hash bytea,ticket_hash bytea,
 account text,client text,side_arg text,price bigint,qty bigint,leverage_arg bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $resolve$
DECLARE r bitdx_v2_authority.ordinary_gateway_issues_v1%ROWTYPE; observed timestamptz:=clock_timestamp();
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'on'
 OR lease_hash IS NULL OR octet_length(lease_hash)<>32 OR ticket_hash IS NULL OR octet_length(ticket_hash)<>32
 OR ep IS NULL OR ep<=0 OR gen IS NULL OR gen<=0 OR account IS NULL OR client IS NULL
 OR side_arg IS NULL OR side_arg NOT IN('LONG','SHORT') OR price IS NULL OR price<=0 OR qty IS NULL OR qty<=0
 OR leverage_arg IS NULL OR leverage_arg<1 OR leverage_arg>100 THEN
   RAISE EXCEPTION 'invalid exact opening proof resolution request' USING ERRCODE='P8703';
 END IF;
 SELECT j.* INTO r FROM bitdx_v2_authority.ordinary_gateway_issues_v1 j
 JOIN bitdx_v2_authority.ordinary_gateway_verified_intents_v1 i ON i.intent_id=j.intent_id
 JOIN bitdx_v2_authority.ordinary_gateway_issuer_grants_v1 g USING(release_ref,release_epoch,symbol)
 JOIN bitdx_v2_authority.ordinary_hold_leases_v1 l USING(release_ref,release_epoch,symbol)
 JOIN bitdx_v2_authority.ordinary_hold_cohort_v1 h ON h.user_id=i.account_id AND h.release_ref=i.release_ref AND h.release_epoch=i.release_epoch
 JOIN bitdx_v2_authority.ordinary_owned_place_approvals_v1 a ON a.approval_id=j.approval_id
 WHERE j.ticket_digest=ticket_hash AND i.release_ref=rel AND i.release_epoch=ep AND i.symbol=book AND i.account_id=account
 AND i.client_order_id=client AND i.side=side_arg AND i.limit_raw=price AND i.qty_raw=qty AND i.leverage=leverage_arg
 AND i.order_mode='LIMIT_GTC' AND i.margin_mode='ISOLATED' AND h.custody_kind='TRADER'
 AND i.verified_at<=observed AND i.consent_expires_at>observed AND i.revoked_at IS NULL
 AND i.checkpoint_ref=(SELECT c.checkpoint_ref FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 c
                       WHERE c.release_ref=rel AND c.release_epoch=ep AND c.symbol=book ORDER BY c.seq DESC LIMIT 1)
 AND l.active AND l.writer_id=writer AND l.generation=gen AND l.token_digest=lease_hash
 AND l.lease_expires_at>observed AND l.approved_until>observed
 AND g.active AND g.expires_at>observed AND g.issuer_role=j.issuer_role AND g.issuer_ref=j.issuer_ref
 AND g.key_ref=j.key_ref AND g.grant_epoch=j.issuer_generation AND g.consent_verifier_ref=i.consent_verifier_ref
 AND j.issued_at<=observed AND j.expires_at>observed
 AND a.release_ref=rel AND a.release_epoch=ep AND a.symbol=book AND a.checkpoint_ref=i.checkpoint_ref
 AND a.account_id=account AND a.client_order_id=client AND a.gateway_ticket_digest=ticket_hash
 AND a.expected_command_digest=j.command_digest AND a.gateway_actor_ref=j.issuer_ref
 AND a.issued_at<=observed AND a.expires_at=j.expires_at;
 IF NOT FOUND THEN RAISE EXCEPTION 'exact opening proof not approved or current' USING ERRCODE='P8701'; END IF;
 RETURN jsonb_build_object('approvalId',r.approval_id,'orderId',r.order_id,'commandHex',encode(r.command,'hex'),
  'commandDigest',encode(r.command_digest,'hex'),'expiresAt',r.expires_at);
END $resolve$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.resolve_ordinary_opening_ticket_v1(text,bigint,text,bigint,text,bytea,bytea,text,text,text,bigint,bigint,bigint)
 FROM PUBLIC;
COMMIT;
