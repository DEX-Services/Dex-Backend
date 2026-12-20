-- Real disposable wallet custody and audited effects. Approval/checkpoint
-- records here stand in for independently authenticated gateway ingestion.
CREATE SCHEMA fixture_owned;
GRANT USAGE,CREATE ON SCHEMA fixture_owned TO bitdx_futures_v2_wallet_authority;
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES
 ('owned-maker-a','FUTURES',100000000,0),('owned-maker-b','FUTURES',100000000,0),
 ('owned-taker-s','FUTURES',100000000,0),('owned-no-funds','FUTURES',10,0);
SET ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_hold_leases_v1
 SET generation=14,token_digest=sha256('fixture-current-owned-writer-token'::bytea),active=true
 WHERE symbol='BTC-BI2XUSD';
INSERT INTO bitdx_v2_authority.ordinary_recovery_checkpoints_v1 VALUES
 ('canonical-fixture-release',11,'BTC-BI2XUSD',1,'fixture-owned-checkpoint','owned approved checkpoint fixture'::bytea,
  sha256('fixture-cp-1'::bytea)||sha256('fixture-cp-2'::bytea));
SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1(id,'canonical-fixture-release',11,'synthetic-independently-drained-'||id)
 FROM unnest(ARRAY['owned-maker-a','owned-maker-b','owned-taker-s','owned-no-funds']) id;

CREATE TABLE fixture_owned.requests(approval text PRIMARY KEY,account text NOT NULL,order_key text NOT NULL,payload bytea NOT NULL,ticket bytea NOT NULL);
CREATE TABLE fixture_owned.fills(tag text PRIMARY KEY,candidate bytea NOT NULL,proof jsonb);
CREATE FUNCTION fixture_owned.assert_true(ok bool,label text) RETURNS void LANGUAGE plpgsql AS $assert$
BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAILED: %',label; END IF; RAISE NOTICE 'PASS: %',label; END $assert$;
CREATE FUNCTION fixture_owned.approve(a text,account text,client text,side text,q bigint,extra_fee bigint DEFAULT 0) RETURNS void LANGUAGE plpgsql AS $approve$
DECLARE oid text; payload bytea; ticket bytea;
BEGIN
 oid:='v2-'||encode(sha256(convert_to('["BTC-BI2XUSD","canonical-fixture-release",'||to_json(account)::text||','||to_json(client)::text||']','UTF8')),'hex');
 ticket:=sha256(convert_to('native-owned-gateway-ticket-'||a,'UTF8'));
 payload:=convert_to('{"version":2,"kind":"reserve","effectId":'||to_json('reserve-'||oid)::text||
 ',"symbol":"BTC-BI2XUSD","policyId":"ordinary-approved-5x","orderId":'||to_json(oid)::text||',"userId":'||to_json(account)::text||
 ',"riskRaw":'||(q/5)||',"feeRaw":'||(q/50+extra_fee)||',"qtyRaw":'||q||
 ',"limitPriceRaw":10000000000,"maxPriceRaw":10000000000,"leverage":5,"side":'||to_json(side)::text||',"timeInForce":"GTC"}','UTF8');
 INSERT INTO fixture_owned.requests VALUES(a,account,oid,payload,ticket);
 INSERT INTO bitdx_v2_authority.ordinary_owned_place_approvals_v1
  (approval_id,release_ref,release_epoch,symbol,checkpoint_ref,account_id,client_order_id,gateway_ticket_digest,
   gateway_actor_ref,account_auth_evidence,policy_evidence,expected_command_digest,policy_id,side,qty_raw,limit_raw,ceiling_raw,
   leverage,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate,issued_at,expires_at)
 VALUES(a,'canonical-fixture-release',11,'BTC-BI2XUSD','fixture-owned-checkpoint',account,client,ticket,
 'independent-gateway-fixture','verified-ownership:'||account,'reviewed-policy-fixture',sha256(payload),'ordinary-approved-5x',
 side,q,10000000000,10000000000,5,50,0,0,2000000,500000,clock_timestamp()-interval '1 second',clock_timestamp()+interval '10 minutes');
END $approve$;
CREATE FUNCTION fixture_owned.admit(a text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT bitdx_v2_authority.admit_ordinary_owned_place_v1('canonical-fixture-release',11,'BTC-BI2XUSD',14,
 'wallet-fixture-writer',sha256('fixture-current-owned-writer-token'::bytea),ticket,approval,payload)
 FROM fixture_owned.requests WHERE approval=a;
$$;
CREATE FUNCTION fixture_owned.seal(a text,v bigint) RETURNS text LANGUAGE sql AS $$
 SELECT bitdx_v2_authority.seal_ordinary_owned_place_v1('canonical-fixture-release',11,'BTC-BI2XUSD',14,
 'wallet-fixture-writer',sha256('fixture-current-owned-writer-token'::bytea),order_key,v)
 FROM fixture_owned.requests WHERE approval=a;
$$;
SELECT fixture_owned.approve('approve-maker-a','owned-maker-a','buyer-a-0001','LONG',200000000);
SELECT fixture_owned.approve('approve-maker-b','owned-maker-b','buyer-b-0001','LONG',200000000);
SELECT fixture_owned.approve('approve-taker','owned-taker-s','seller-0001','SHORT',100000000);
SELECT fixture_owned.approve('approve-unfunded','owned-no-funds','buyer-unfunded','LONG',100000000);
SELECT fixture_owned.approve('approve-bad-fee','owned-maker-a','buyer-outside-fee','LONG',100000000,1);
SELECT fixture_owned.assert_true(NOT has_function_privilege('bitdx_futures_v2_treasury_caller',
 'bitdx_v2_authority.admit_ordinary_owned_place_v1(text,bigint,text,bigint,text,bytea,bytea,text,bytea)','EXECUTE'),
 'existing Treasury caller has no owned admission grant');
