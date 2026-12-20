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
 ticket:=sha256(convert_to('owned native fixture ticket '||a,'UTF8'));
 payload:=convert_to(jsonb_build_object('version',2,'kind','reserve','effectId','reserve-'||oid,'symbol','BTC-BI2XUSD',
 'policyId','ordinary-approved-5x','orderId',oid,'userId',account,'qtyRaw',q,'limitPriceRaw',10000000000,
 'maxPriceRaw',10000000000,'leverage',5,'side',side,'timeInForce','GTC','riskRaw',q/5,'feeRaw',q/50+extra_fee)::text,'UTF8');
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
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$
DECLARE r fixture_owned.requests%ROWTYPE;
BEGIN
 SELECT * INTO r FROM fixture_owned.requests WHERE approval='approve-maker-a';
 BEGIN
  PERFORM bitdx_v2_authority.admit_ordinary_owned_place_v1('canonical-fixture-release',11,'BTC-BI2XUSD',14,
   'wallet-fixture-writer',sha256('fixture-current-owned-writer-token'::bytea),sha256('wrong-gateway-instance'::bytea),r.approval,r.payload);
  RAISE EXCEPTION 'gateway ticket spoof took custody';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: wrong independent gateway ticket blocks custody'; END;
 BEGIN
  PERFORM bitdx_v2_authority.admit_ordinary_owned_place_v1('canonical-fixture-release',11,'BTC-BI2XUSD',14,
   'wallet-fixture-writer',sha256('fixture-current-owned-writer-token'::bytea),r.ticket,r.approval,
   convert_to(replace(convert_from(r.payload,'UTF8'),r.account,'foreign-account'),'UTF8'));
  RAISE EXCEPTION 'changed account matched approved ownership';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: approved ticket cannot fund another account'; END;
 BEGIN
  PERFORM fixture_owned.admit('approve-bad-fee'); RAISE EXCEPTION 'gateway command bypassed canonical fee recomputation';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN
  IF SQLERRM<>'canonical wallet order or fee bounds differ from command' THEN RAISE; END IF;
  RAISE NOTICE 'PASS: digest-approved command still rejected when fee differs by one atom';
 END;
 BEGIN
  PERFORM fixture_owned.admit('approve-unfunded'); RAISE EXCEPTION 'unfunded owned order admitted';
 EXCEPTION WHEN SQLSTATE 'P8702' THEN RAISE NOTICE 'PASS: unfunded approved order created no pending or reserve entry'; END;
END $$;
DO $$
DECLARE wire bytea;
BEGIN
 BEGIN
  wire:=convert_to(jsonb_build_object('version',2,'kind','reserve','effectId','unowned-legacy-fixture-reserve',
  'symbol','BTC-BI2XUSD','policyId','ordinary-approved-5x','orderId','unowned-legacy-fixture',
  'userId','owned-maker-b','qtyRaw',100000000,'limitPriceRaw',10000000000,'maxPriceRaw',10000000000,
  'leverage',5,'side','LONG','timeInForce','GTC','riskRaw',20000000,'feeRaw',2000000)::text,'UTF8');
  INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
    (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
     policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
  VALUES('unowned-legacy-fixture-reserve','canonical-fixture-release',11,'BTC-BI2XUSD','owned-maker-b','unowned-legacy-fixture',
    'reserve',0,sha256(wire),clock_timestamp()+interval '10 minutes','fixture-raw-bypass-attempt','ordinary-approved-5x',
    100000000,10000000000,10000000000,5,'LONG',50,0,0,2000000,500000);
  PERFORM bitdx_v2_authority.apply_ordinary_order_hold_v1('canonical-fixture-release',11,'BTC-BI2XUSD',14,'wallet-fixture-writer',
   'unowned-legacy-fixture-reserve',wire,sha256('fixture-current-owned-writer-token'::bytea));
  BEGIN
    PERFORM fixture_owned.admit('approve-maker-a'); RAISE EXCEPTION 'unknown open order omitted to admit fresh custody';
  EXCEPTION WHEN SQLSTATE 'P8701' THEN
   IF SQLERRM<>'unknown or unsettled order prevents canonical book admission' THEN RAISE; END IF;
  END;
  RAISE EXCEPTION 'remove unowned test scenario before positive run' USING ERRCODE='P8799';
 EXCEPTION WHEN SQLSTATE 'P8799' THEN RAISE NOTICE 'PASS: a raw unowned open order blocks new admission, never omitted'; END;
END $$;
SELECT fixture_owned.assert_true((fixture_owned.admit('approve-maker-a')->>'version')::int=1,'approved maker owns one durable reservation');
SELECT fixture_owned.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1)=1
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_recovery_placements_v1),'pending held order not falsely sealed/resting');
DO $$ BEGIN
 BEGIN
  PERFORM bitdx_v2_authority.build_ordinary_recovery_snapshot_v1('canonical-fixture-release',11,'BTC-BI2XUSD');
  RAISE EXCEPTION 'pending order entered recovery';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: pending hold blocks snapshot rather than become resting'; END;
END $$;
SELECT fixture_owned.assert_true(fixture_owned.seal('approve-maker-a',1)='RESTING','uncrossed authoritative first maker sealed');
COMMIT;
SELECT pg_sleep(0.005);
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture_owned.assert_true((fixture_owned.admit('approve-maker-b')->>'version')::int=1,'second maker owns its independent reservation');
SELECT fixture_owned.assert_true(fixture_owned.seal('approve-maker-b',1)='RESTING','uncrossed second maker sealed');
COMMIT;

BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture_owned.assert_true((fixture_owned.admit('approve-taker')->>'version')::int=1,'approved crossing taker stays pending');
DO $$ BEGIN
 BEGIN PERFORM fixture_owned.seal('approve-taker',1); RAISE EXCEPTION 'crossing taker falsely marked resting';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: crossed pending order cannot be sealed before canonical fill'; END;
END $$;
COMMIT;
CREATE FUNCTION fixture_owned.candidate(maker_a text,trade text,account_override text DEFAULT NULL) RETURNS bytea LANGUAGE sql AS $$
 SELECT convert_to(jsonb_build_object(
 'Scope',jsonb_build_object('Symbol','BTC-BI2XUSD','Release','canonical-fixture-release','Writer','wallet-fixture-writer',
  'Checkpoint','fixture-owned-checkpoint','Epoch',11,'DrainOnly',false),'TradeID',trade,'Currency','BI2XUSD',
 'Buyer',jsonb_build_object('ID',b.order_key,'Account',coalesce(account_override,b.account),'ClientID',a.client_order_id,
  'Side','BUY','PriceRaw',10000000000,'QtyRaw',200000000,'FillRaw',0,'Leverage',5),
 'Seller',jsonb_build_object('ID',s.order_key,'Account',s.account,'ClientID','seller-0001',
  'Side','SELL','PriceRaw',10000000000,'QtyRaw',100000000,'FillRaw',0,'Leverage',5),
 'MakerOrderID',b.order_key,'TakerOrderID',s.order_key,'PriceRaw',10000000000,'QtyRaw',100000000,
 'ExecutedAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))::text,'UTF8')
 FROM fixture_owned.requests b
 JOIN bitdx_v2_authority.ordinary_owned_place_approvals_v1 a ON a.approval_id=b.approval
 JOIN fixture_owned.requests s ON s.approval='approve-taker' WHERE b.approval=maker_a;
$$;
CREATE FUNCTION fixture_owned.prepare(payload bytea) RETURNS jsonb LANGUAGE sql AS $$
 SELECT bitdx_v2_authority.prepare_ordinary_owned_opening_v1('canonical-fixture-release',11,'BTC-BI2XUSD',14,'wallet-fixture-writer',
  sha256('fixture-current-owned-writer-token'::bytea),'fixture-owned-checkpoint',payload);
$$;
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$ BEGIN
 BEGIN
  PERFORM fixture_owned.prepare(fixture_owned.candidate('approve-maker-b','owned-wrong-rank'));
  RAISE EXCEPTION 'newer equally priced unrelated maker filled';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: later same-price maker cannot bypass resting time priority'; END;
 BEGIN
  PERFORM fixture_owned.prepare(fixture_owned.candidate('approve-maker-a','owned-wrong-account','foreign-account'));
  RAISE EXCEPTION 'unowned execution proof issued';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: altered candidate account denied by canonical owned order'; END;
END $$;
INSERT INTO fixture_owned.fills(tag,candidate) VALUES('primary',fixture_owned.candidate('approve-maker-a','owned-canonical-trade'));
UPDATE fixture_owned.fills SET proof=fixture_owned.prepare(candidate) WHERE tag='primary';
SELECT fixture_owned.assert_true(proof->>'effectId' LIKE 'book-%' AND proof->>'evidenceId' LIKE 'own-fill-%',
 'wallet independently issued proof for authoritative best maker and pending taker') FROM fixture_owned.fills WHERE tag='primary';
COMMIT;
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT fixture_owned.assert_true((fixture_owned.prepare(candidate)->>'replayed')::bool,'exact prepared proof retry is idempotent')
 FROM fixture_owned.fills WHERE tag='primary';
DO $$ BEGIN
 BEGIN
  PERFORM fixture_owned.prepare(fixture_owned.candidate('approve-maker-a','different-trade-same-effect'));
  RAISE EXCEPTION 'changed candidate accepted for same owned pre-fill counters';
 EXCEPTION WHEN SQLSTATE 'P8701' THEN RAISE NOTICE 'PASS: changed candidate cannot create second effect at same order/counters'; END;
END $$;
SELECT fixture_owned.assert_true(bitdx_v2_authority.apply_ordinary_opening_fill_v1('canonical-fixture-release',11,'BTC-BI2XUSD',
 14,'wallet-fixture-writer',proof->>'effectId',
 convert_to('{"version":2,"kind":"execute","effectId":'||to_json(proof->>'effectId')::text||
 ',"symbol":"BTC-BI2XUSD","evidenceId":'||to_json(proof->>'evidenceId')::text||'}','UTF8'),
 sha256('fixture-current-owned-writer-token'::bytea))->>'status'='applied',
 'existing canonical wallet consumed prepared proof and committed actual custody') FROM fixture_owned.fills WHERE tag='primary';
SELECT fixture_owned.assert_true(fixture_owned.seal('approve-taker',2)='FILLED','committed taker seal derives terminal outcome from wallet');
COMMIT;
SELECT fixture_owned.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1)=3
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1)=3
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_recovery_placements_v1)=2
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_opening_preparations_v1)=1
 AND (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1)=1,
 'exact durable mappings, resting seals and single native wallet outbox');
SELECT fixture_owned.assert_true(
 (SELECT count(*) FROM jsonb_array_elements(bitdx_v2_authority.build_ordinary_recovery_snapshot_v1('canonical-fixture-release',11,'BTC-BI2XUSD')::jsonb->'orders'))=2
 AND (SELECT count(*) FROM jsonb_array_elements(bitdx_v2_authority.build_ordinary_recovery_snapshot_v1('canonical-fixture-release',11,'BTC-BI2XUSD')::jsonb->'positions'))=2,
 'recovery sees properly sealed resting orders and native owned position holds only');
RESET ROLE;
