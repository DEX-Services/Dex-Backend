-- Optional owner-only canonical admission and ordinary opening proof candidate.
-- Install after signed recovery SQL. No routes, caller grants or activation.
BEGIN;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
SET LOCAL search_path=pg_catalog,bitdx_v2_authority,pg_temp;

-- A separately authenticated, independently authorized gateway/policy issuer
-- must persist this exact approval before any balance lock. No browser or
-- matcher role is allowed to create, alter or infer it from a login.
CREATE TABLE bitdx_v2_authority.ordinary_owned_place_approvals_v1(
 approval_id text PRIMARY KEY CHECK(approval_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 release_ref text NOT NULL CHECK(release_ref ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),release_epoch bigint NOT NULL, symbol text NOT NULL,
 checkpoint_ref text NOT NULL REFERENCES bitdx_v2_authority.ordinary_recovery_checkpoints_v1(checkpoint_ref),
 account_id text NOT NULL REFERENCES bitdx_v2_authority.ordinary_hold_cohort_v1 CHECK(account_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 client_order_id text NOT NULL CHECK(client_order_id ~ '^[A-Za-z0-9._:-]{1,64}$'),
 gateway_ticket_digest bytea NOT NULL UNIQUE CHECK(octet_length(gateway_ticket_digest)=32),
 gateway_actor_ref text NOT NULL CHECK(gateway_actor_ref<>''),
 account_auth_evidence text NOT NULL CHECK(account_auth_evidence<>''),
 policy_evidence text NOT NULL CHECK(policy_evidence<>''),
 expected_command_digest bytea NOT NULL CHECK(octet_length(expected_command_digest)=32),
 policy_id text NOT NULL CHECK(policy_id ~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'),
 side text NOT NULL CHECK(side IN('LONG','SHORT')),
 qty_raw bigint NOT NULL CHECK(qty_raw>0),limit_raw bigint NOT NULL CHECK(limit_raw>0),
 ceiling_raw bigint NOT NULL CHECK(ceiling_raw>=limit_raw AND (side='SHORT' OR ceiling_raw=limit_raw)),
 leverage bigint NOT NULL CHECK(leverage BETWEEN 1 AND 100),
 max_leverage bigint NOT NULL CHECK(max_leverage BETWEEN leverage AND 100),
 maker_rate bigint NOT NULL CHECK(maker_rate BETWEEN 0 AND 100000000),
 taker_rate bigint NOT NULL CHECK(taker_rate BETWEEN 0 AND 100000000),
 reserve_rate bigint NOT NULL CHECK(reserve_rate BETWEEN 0 AND 100000000),
 maintenance_rate bigint NOT NULL CHECK(maintenance_rate BETWEEN 1 AND (99999999/leverage)),
 issued_at timestamptz NOT NULL,expires_at timestamptz NOT NULL CHECK(expires_at>issued_at),
 UNIQUE(release_ref,release_epoch,symbol,account_id,client_order_id),
 FOREIGN KEY(release_ref,release_epoch,symbol) REFERENCES bitdx_v2_authority.ordinary_hold_leases_v1(release_ref,release_epoch,symbol)
);
CREATE TABLE bitdx_v2_authority.ordinary_owned_place_admissions_v1(
 order_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_order_holds_v1,
 approval_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_owned_place_approvals_v1,
 reserve_effect_id text NOT NULL UNIQUE REFERENCES bitdx_v2_authority.ordinary_hold_receipts_v1,
 command_digest bytea NOT NULL CHECK(octet_length(command_digest)=32),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,checkpoint_ref text NOT NULL,
 account_id text NOT NULL,client_order_id text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL,token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 UNIQUE(release_ref,release_epoch,symbol,account_id,client_order_id)
);
CREATE TABLE bitdx_v2_authority.ordinary_owned_place_outcomes_v1(
 order_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_owned_place_admissions_v1,
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 order_version bigint NOT NULL CHECK(order_version>0),filled_raw bigint NOT NULL CHECK(filled_raw>=0),
 outcome text NOT NULL CHECK(outcome IN('RESTING','FILLED')),
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TRIGGER ordinary_owned_approval_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_owned_place_approvals_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_owned_admission_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_owned_place_admissions_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER ordinary_owned_outcome_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_owned_place_outcomes_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE CONSTRAINT TRIGGER ordinary_owned_admission_writer_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_owned_place_admissions_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_hold_commit_v1();

CREATE CONSTRAINT TRIGGER ordinary_owned_outcome_writer_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_owned_place_outcomes_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_hold_commit_v1();

CREATE FUNCTION bitdx_v2_authority.check_owned_gateway_approval_commit_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $approved$
BEGIN
 IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_approvals_v1 a
  WHERE a.approval_id=NEW.approval_id AND a.account_id=NEW.account_id AND a.client_order_id=NEW.client_order_id
   AND a.expected_command_digest=NEW.command_digest AND a.release_ref=NEW.release_ref AND a.release_epoch=NEW.release_epoch
   AND a.symbol=NEW.symbol AND a.issued_at<=clock_timestamp() AND a.expires_at>clock_timestamp()) THEN
  RAISE EXCEPTION 'gateway ownership approval expired before custody commit' USING ERRCODE='P8701'; END IF;
 RETURN NULL;
END $approved$;
CREATE CONSTRAINT TRIGGER ordinary_owned_gateway_approval_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_owned_place_admissions_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_owned_gateway_approval_commit_v1();

CREATE TABLE bitdx_v2_authority.ordinary_owned_opening_preparations_v1(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.ordinary_opening_fill_proofs_v1(effect_id),
 release_ref text NOT NULL,release_epoch bigint NOT NULL,symbol text NOT NULL,
 writer_id text NOT NULL,generation bigint NOT NULL CHECK(generation>0),token_digest bytea NOT NULL CHECK(octet_length(token_digest)=32)
);
CREATE TRIGGER ordinary_owned_opening_preparations_immutable_v1 BEFORE UPDATE OR DELETE ON bitdx_v2_authority.ordinary_owned_opening_preparations_v1
FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE CONSTRAINT TRIGGER ordinary_owned_opening_writer_at_commit_v1 AFTER INSERT ON bitdx_v2_authority.ordinary_owned_opening_preparations_v1
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.check_ordinary_hold_commit_v1();

CREATE FUNCTION bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel text,ep bigint,book text,ref text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $checkpoint$
DECLARE latest text;
BEGIN
 SELECT checkpoint_ref INTO latest FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1
 WHERE release_ref=rel AND release_epoch=ep AND symbol=book ORDER BY seq DESC LIMIT 1;
 IF NOT FOUND OR latest IS DISTINCT FROM ref THEN
  RAISE EXCEPTION 'current independently verified admission checkpoint required' USING ERRCODE='P8701'; END IF;
END $checkpoint$;

-- No old, unowned or ambiguous open row can be ignored by this restricted
-- maker inventory, even if its price would not presently cross the taker.
CREATE FUNCTION bitdx_v2_authority.require_ordinary_owned_inventory_v1(rel text,ep bigint,book text,pending text)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $inventory$
BEGIN
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 o
   LEFT JOIN bitdx_v2_authority.ordinary_owned_place_admissions_v1 p ON p.order_id=o.order_id
     AND p.release_ref=o.release_ref AND p.release_epoch=o.release_epoch AND p.symbol=o.symbol
     AND p.account_id=o.user_id AND p.reserve_effect_id=o.reserve_effect_id
   LEFT JOIN bitdx_v2_authority.ordinary_owned_place_outcomes_v1 s ON s.order_id=o.order_id AND s.outcome='RESTING'
    AND s.release_ref=o.release_ref AND s.release_epoch=o.release_epoch AND s.symbol=o.symbol
   LEFT JOIN bitdx_v2_authority.ordinary_recovery_placements_v1 r ON r.order_id=o.order_id AND r.account_id=o.user_id
    AND r.release_ref=o.release_ref AND r.release_epoch=o.release_epoch AND r.symbol=o.symbol
    AND r.reserve_effect_id=o.reserve_effect_id AND r.client_id=p.client_order_id
   WHERE o.symbol=book AND o.state='OPEN' AND (o.release_ref<>rel OR o.release_epoch<>ep OR p.order_id IS NULL
      OR (o.order_id IS DISTINCT FROM pending AND (s.order_id IS NULL OR r.order_id IS NULL))))
 THEN RAISE EXCEPTION 'unknown or unsettled order prevents canonical book admission' USING ERRCODE='P8701'; END IF;
END $inventory$;

CREATE FUNCTION bitdx_v2_authority.admit_ordinary_owned_place_v1(rel text,ep bigint,book text,gen bigint,writer text,
 token bytea,ticket_hash bytea,approval text,command_bytes bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $admit$
DECLARE
 a bitdx_v2_authority.ordinary_owned_place_approvals_v1%ROWTYPE;
 prior bitdx_v2_authority.ordinary_owned_place_admissions_v1%ROWTYPE;
 order_key text; effect text; candidate jsonb; expected jsonb; receipt jsonb; d bytea;
 n numeric; risk numeric; fee numeric; opening numeric;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR command_bytes IS NULL OR octet_length(command_bytes)>16384
    OR ticket_hash IS NULL OR octet_length(ticket_hash)<>32 THEN
  RAISE EXCEPTION 'invalid scoped placement envelope' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,token);
 SELECT * INTO a FROM bitdx_v2_authority.ordinary_owned_place_approvals_v1
 WHERE approval_id=approval AND release_ref=rel AND release_epoch=ep AND symbol=book AND gateway_ticket_digest=ticket_hash
  AND issued_at<=clock_timestamp() AND expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'exact authorized gateway account intent required' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,a.checkpoint_ref);
 PERFORM 1 FROM bitdx_v2_authority.ordinary_hold_cohort_v1
 WHERE user_id=a.account_id AND release_ref=rel AND release_epoch=ep AND custody_kind='TRADER' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'account is not admitted under this V2 release' USING ERRCODE='P8701'; END IF;
 -- These strings have strictly validated identifier alphabets; use exact
 -- whitespace-free Go JSON identity used by standardV2OrderID.
 order_key:='v2-'||encode(sha256(convert_to('['||to_json(book)::text||','||to_json(rel)::text||','||
   to_json(a.account_id)::text||','||to_json(a.client_order_id)::text||']','UTF8')),'hex');
 effect:='reserve-'||order_key;
 d:=sha256(command_bytes);
 IF a.expected_command_digest<>d THEN RAISE EXCEPTION 'placement bytes differ from verified gateway approval' USING ERRCODE='P8701'; END IF;
 n:=div(a.qty_raw::numeric*a.ceiling_raw+9999999999,10000000000);
 risk:=div(n+a.leverage-1,a.leverage);
 fee:=div(n*a.reserve_rate+99999999,100000000);
 opening:=div(n*greatest(a.maker_rate,a.taker_rate)+99999999,100000000);
 IF n<=0 OR risk+fee+opening>9223372036854775807 THEN
  RAISE EXCEPTION 'approved collateral outside canonical atom range' USING ERRCODE='P8703'; END IF;
 expected:=jsonb_strip_nulls(jsonb_build_object('version',2,'kind','reserve','effectId',effect,'symbol',book,
  'policyId',a.policy_id,'orderId',order_key,'userId',a.account_id,'qtyRaw',a.qty_raw,'limitPriceRaw',a.limit_raw,
  'maxPriceRaw',a.ceiling_raw,'leverage',a.leverage,'side',a.side,'timeInForce','GTC','riskRaw',risk,
  'feeRaw',nullif(fee,0),'openingRaw',nullif(opening,0)));
 candidate:=convert_from(command_bytes,'UTF8')::jsonb;
 IF candidate IS DISTINCT FROM expected THEN
  RAISE EXCEPTION 'canonical wallet order or fee bounds differ from command' USING ERRCODE='P8701'; END IF;
 SELECT * INTO prior FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE order_id=order_key;
 IF FOUND THEN
  IF prior.approval_id<>approval OR prior.command_digest<>d OR prior.release_ref<>rel OR prior.release_epoch<>ep
   OR prior.symbol<>book OR prior.account_id<>a.account_id OR prior.client_order_id<>a.client_order_id THEN
   RAISE EXCEPTION 'changed owned placement replay' USING ERRCODE='P8701'; END IF;
  SELECT jsonb_set(r.receipt,'{replayed}','true'::jsonb) INTO STRICT receipt FROM bitdx_v2_authority.ordinary_hold_receipts_v1 r
    WHERE r.effect_id=prior.reserve_effect_id AND r.command_digest=d;
  RETURN receipt;
 END IF;
 PERFORM bitdx_v2_authority.require_ordinary_owned_inventory_v1(rel,ep,book,NULL);
 -- Fail before committing money rather than invoking legacy self-trade
 -- behavior or crossing another pending unsealed taker.
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 o
   JOIN bitdx_v2_authority.ordinary_hold_intents_v1 i ON i.effect_id=o.reserve_effect_id
   WHERE o.release_ref=rel AND o.release_epoch=ep AND o.symbol=book AND o.state='OPEN' AND o.user_id=a.account_id AND o.side<>a.side
     AND ((a.side='LONG' AND a.limit_raw>=i.limit_raw) OR (a.side='SHORT' AND a.limit_raw<=i.limit_raw)))
 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 p
   WHERE p.release_ref=rel AND p.release_epoch=ep AND p.symbol=book
    AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1 WHERE order_id=p.order_id))
 THEN RAISE EXCEPTION 'self-cross or unresolved pending owned placement' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
  policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
 VALUES(effect,rel,ep,book,a.account_id,order_key,'reserve',0,d,a.expires_at,a.approval_id,a.policy_id,
  a.qty_raw,a.limit_raw,a.ceiling_raw,a.leverage,a.side,a.max_leverage,a.maker_rate,a.taker_rate,a.reserve_rate,a.maintenance_rate);
 receipt:=bitdx_v2_authority.apply_ordinary_order_hold_v1(rel,ep,book,gen,writer,effect,command_bytes,token);
 INSERT INTO bitdx_v2_authority.ordinary_owned_place_admissions_v1 VALUES(order_key,approval,effect,d,rel,ep,book,
   a.checkpoint_ref,a.account_id,a.client_order_id,writer,gen,token);
 RETURN receipt;
END $admit$;

-- Resolve the best currently sealed, priced maker for an admitted taker.
-- Pending orders cannot become makers. No caller-supplied ranking.
CREATE FUNCTION bitdx_v2_authority.best_ordinary_owned_maker_v1(rel text,ep bigint,book text,side_arg text,lim bigint)
RETURNS text LANGUAGE sql STABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $best$
 SELECT o.order_id FROM bitdx_v2_authority.ordinary_order_holds_v1 o
 JOIN bitdx_v2_authority.ordinary_recovery_placements_v1 p ON p.order_id=o.order_id AND p.account_id=o.user_id
  AND p.release_ref=o.release_ref AND p.release_epoch=o.release_epoch AND p.symbol=o.symbol
  AND p.reserve_effect_id=o.reserve_effect_id
 JOIN bitdx_v2_authority.ordinary_owned_place_outcomes_v1 x ON x.order_id=o.order_id AND x.outcome='RESTING'
 JOIN bitdx_v2_authority.ordinary_hold_intents_v1 i ON i.effect_id=o.reserve_effect_id
 WHERE o.release_ref=rel AND o.release_epoch=ep AND o.symbol=book AND o.state='OPEN' AND o.side<>side_arg
  AND ((side_arg='LONG' AND i.limit_raw<=lim) OR (side_arg='SHORT' AND i.limit_raw>=lim))
 ORDER BY CASE WHEN side_arg='LONG' THEN i.limit_raw ELSE -i.limit_raw END,o.created_at,o.order_id LIMIT 1
$best$;

CREATE FUNCTION bitdx_v2_authority.seal_ordinary_owned_place_v1(rel text,ep bigint,book text,gen bigint,writer text,
 token bytea,order_key text,exact_version bigint)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $seal$
DECLARE p bitdx_v2_authority.ordinary_owned_place_admissions_v1%ROWTYPE;
 o bitdx_v2_authority.ordinary_order_holds_v1%ROWTYPE; old bitdx_v2_authority.ordinary_owned_place_outcomes_v1%ROWTYPE;
 lim bigint; outcome text;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' THEN RAISE EXCEPTION 'serializable seal required' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,token);
 SELECT * INTO p FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE order_id=order_key
  AND release_ref=rel AND release_epoch=ep AND symbol=book;
 IF NOT FOUND THEN RAISE EXCEPTION 'owned pending placement does not exist' USING ERRCODE='P8701'; END IF;
 PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,p.checkpoint_ref);
 SELECT * INTO old FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1 WHERE order_id=order_key;
 IF FOUND THEN
  IF old.order_version<>exact_version THEN RAISE EXCEPTION 'changed placement seal replay' USING ERRCODE='P8701'; END IF;
  RETURN old.outcome;
 END IF;
 PERFORM bitdx_v2_authority.require_ordinary_owned_inventory_v1(rel,ep,book,order_key);
 SELECT * INTO o FROM bitdx_v2_authority.ordinary_order_holds_v1
 WHERE order_id=order_key AND user_id=p.account_id AND version=exact_version AND reserve_effect_id=p.reserve_effect_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'owned placement version changed before seal' USING ERRCODE='P8701'; END IF;
 SELECT limit_raw INTO STRICT lim FROM bitdx_v2_authority.ordinary_hold_intents_v1 WHERE effect_id=p.reserve_effect_id;
 IF EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 q
    WHERE q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book
    AND order_key IN(q.buyer_order_id,q.seller_order_id)
    AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 WHERE effect_id=q.effect_id))
 THEN RAISE EXCEPTION 'pending canonical execution blocks final order placement' USING ERRCODE='P8701'; END IF;
 IF o.state='OPEN' AND bitdx_v2_authority.best_ordinary_owned_maker_v1(rel,ep,book,o.side,lim) IS NULL THEN
  outcome:='RESTING';
  INSERT INTO bitdx_v2_authority.ordinary_recovery_placements_v1 VALUES(o.order_id,rel,ep,book,o.user_id,p.client_order_id,
    p.reserve_effect_id,'owned-admission:'||p.approval_id);
 ELSIF o.state='FILLED' AND EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 q
   JOIN bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r ON r.effect_id=q.effect_id AND r.evidence_id=q.evidence_id
   WHERE q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book AND o.order_id=q.taker_order_id) THEN
  outcome:='FILLED';
 ELSE RAISE EXCEPTION 'authoritative crossing or terminal execution must resolve before seal' USING ERRCODE='P8701'; END IF;
 INSERT INTO bitdx_v2_authority.ordinary_owned_place_outcomes_v1 VALUES(order_key,rel,ep,book,o.version,o.filled_qty,outcome,writer,gen,token);
 RETURN outcome;
END $seal$;

CREATE FUNCTION bitdx_v2_authority.prepare_ordinary_owned_opening_v1(rel text,ep bigint,book text,gen bigint,writer text,
 token bytea,checkpoint text,candidate_bytes bytea)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $match$
DECLARE
 c jsonb; scope jsonb; buy bitdx_v2_authority.ordinary_order_holds_v1%ROWTYPE; sell bitdx_v2_authority.ordinary_order_holds_v1%ROWTYPE;
 bp bitdx_v2_authority.ordinary_owned_place_admissions_v1%ROWTYPE; sp bitdx_v2_authority.ordinary_owned_place_admissions_v1%ROWTYPE;
 bi bitdx_v2_authority.ordinary_hold_intents_v1%ROWTYPE; si bitdx_v2_authority.ordinary_hold_intents_v1%ROWTYPE;
 prior bitdx_v2_authority.ordinary_opening_fill_proofs_v1%ROWTYPE;
 taker_id text; maker_id text; trade text; executed text; take_side text; limit_at_taker bigint; px bigint; qty bigint;
 evidence text; effect text; cd bytea; wire text; expected jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' OR candidate_bytes IS NULL OR octet_length(candidate_bytes)>16384 THEN
   RAISE EXCEPTION 'invalid authoritative opening candidate' USING ERRCODE='P8703'; END IF;
 PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1(rel,ep,book,gen,writer,token);
 PERFORM bitdx_v2_authority.require_owned_admission_checkpoint_v1(rel,ep,book,checkpoint);
 c:=convert_from(candidate_bytes,'UTF8')::jsonb; cd:=sha256(candidate_bytes);
 scope:=jsonb_build_object('Symbol',book,'Release',rel,'Writer',writer,'Checkpoint',checkpoint,'Epoch',ep,'DrainOnly',false);
 IF c->'Scope' IS DISTINCT FROM scope OR c->>'Currency' IS DISTINCT FROM 'BI2XUSD'
  OR coalesce(c->>'TradeID','') !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$'
  OR coalesce(c->>'ExecutedAt','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z$'
 THEN RAISE EXCEPTION 'exact scoped opening candidate required' USING ERRCODE='P8701'; END IF;
 maker_id:=c->>'MakerOrderID';taker_id:=c->>'TakerOrderID';trade:=c->>'TradeID';executed:=c->>'ExecutedAt';
 px:=(c->>'PriceRaw')::bigint;qty:=(c->>'QtyRaw')::bigint;
 IF px IS NULL OR qty IS NULL OR px<=0 OR qty<=0 THEN RAISE EXCEPTION 'invalid opening size or price' USING ERRCODE='P8703'; END IF;
 IF c->'Buyer'->>'ID' IS NULL OR c->'Seller'->>'ID' IS NULL OR
  (c->'Buyer'->>'ID') !~ '^v2-[a-f0-9]{64}$' OR (c->'Seller'->>'ID') !~ '^v2-[a-f0-9]{64}$' OR
  coalesce(c->'Buyer'->>'FillRaw','') !~ '^(0|[1-9][0-9]{0,18})$' OR coalesce(c->'Seller'->>'FillRaw','') !~ '^(0|[1-9][0-9]{0,18})$'
 THEN RAISE EXCEPTION 'opening identities or counters invalid' USING ERRCODE='P8701'; END IF;
 -- Exact engine effect id: same pair and before-filled counters cannot
 -- prepare a second economic effect at different price, quantity or time.
 wire:='{"Version":1,"Release":'||to_json(rel)::text||',"Symbol":'||to_json(book)::text||',"BuyerOrder":'||
   to_json(c->'Buyer'->>'ID')::text||',"SellerOrder":'||to_json(c->'Seller'->>'ID')::text||
   ',"BuyerFilled":'||(c->'Buyer'->>'FillRaw')||',"SellerFilled":'||(c->'Seller'->>'FillRaw')||'}';
 effect:='book-'||encode(sha256(convert_to(wire,'UTF8')),'hex');
 SELECT * INTO prior FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 WHERE effect_id=effect;
 IF FOUND THEN
  IF NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_opening_preparations_v1 k WHERE k.effect_id=prior.effect_id)
   OR prior.release_ref<>rel OR prior.release_epoch<>ep OR prior.symbol<>book OR prior.candidate_digest<>cd
   OR prior.writer_id<>writer OR prior.writer_generation<>gen THEN
   RAISE EXCEPTION 'changed opening request for an existing effect' USING ERRCODE='P8701'; END IF;
  RETURN jsonb_build_object('effectId',effect,'evidenceId',prior.evidence_id,'candidateDigest',encode(cd,'hex'),'replayed',true);
 END IF;
 PERFORM bitdx_v2_authority.require_ordinary_owned_inventory_v1(rel,ep,book,taker_id);
 IF executed::timestamptz>clock_timestamp() OR executed::timestamptz<clock_timestamp()-interval '30 seconds' THEN
  RAISE EXCEPTION 'stale opening timestamp' USING ERRCODE='P8701'; END IF;
 SELECT * INTO buy FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id=c->'Buyer'->>'ID' AND release_ref=rel
  AND release_epoch=ep AND symbol=book AND state='OPEN' AND side='LONG' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'buy order not owned and active' USING ERRCODE='P8701'; END IF;
 SELECT * INTO sell FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id=c->'Seller'->>'ID' AND release_ref=rel
  AND release_epoch=ep AND symbol=book AND state='OPEN' AND side='SHORT' FOR UPDATE;
 IF NOT FOUND OR buy.user_id=sell.user_id OR maker_id IS NULL OR taker_id IS NULL OR maker_id=taker_id OR maker_id NOT IN(buy.order_id,sell.order_id)
    OR taker_id NOT IN(buy.order_id,sell.order_id) THEN
  RAISE EXCEPTION 'distinct owned opening pair required' USING ERRCODE='P8701'; END IF;
 SELECT * INTO STRICT bp FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE order_id=buy.order_id AND account_id=buy.user_id;
 SELECT * INTO STRICT sp FROM bitdx_v2_authority.ordinary_owned_place_admissions_v1 WHERE order_id=sell.order_id AND account_id=sell.user_id;
 SELECT * INTO STRICT bi FROM bitdx_v2_authority.ordinary_hold_intents_v1 WHERE effect_id=buy.reserve_effect_id;
 SELECT * INTO STRICT si FROM bitdx_v2_authority.ordinary_hold_intents_v1 WHERE effect_id=sell.reserve_effect_id;
 expected:=jsonb_build_object('Scope',scope,'TradeID',trade,'Currency','BI2XUSD','MakerOrderID',maker_id,'TakerOrderID',taker_id,
  'PriceRaw',px,'QtyRaw',qty,'ExecutedAt',executed,
  'Buyer',jsonb_build_object('ID',buy.order_id,'Account',buy.user_id,'ClientID',bp.client_order_id,'Side','BUY',
     'PriceRaw',bi.limit_raw,'QtyRaw',buy.order_qty,'FillRaw',buy.filled_qty,'Leverage',bi.leverage),
  'Seller',jsonb_build_object('ID',sell.order_id,'Account',sell.user_id,'ClientID',sp.client_order_id,'Side','SELL',
     'PriceRaw',si.limit_raw,'QtyRaw',sell.order_qty,'FillRaw',sell.filled_qty,'Leverage',si.leverage));
 IF c IS DISTINCT FROM expected OR bp.release_ref<>rel OR sp.release_ref<>rel OR bp.release_epoch<>ep OR sp.release_epoch<>ep
   OR bp.symbol<>book OR sp.symbol<>book OR bp.reserve_effect_id<>buy.reserve_effect_id OR sp.reserve_effect_id<>sell.reserve_effect_id
   OR executed::timestamptz<greatest(buy.created_at,sell.created_at)
   OR qty<>least(buy.remaining_qty,sell.remaining_qty) OR px>least(bi.limit_raw,bi.ceiling_raw,si.ceiling_raw) OR px<si.limit_raw
   OR px<>(CASE WHEN maker_id=buy.order_id THEN bi.limit_raw ELSE si.limit_raw END)
   OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1 WHERE order_id=taker_id)
   OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 q
      WHERE q.release_ref=rel AND q.release_epoch=ep AND q.symbol=book
      AND (buy.order_id IN(q.buyer_order_id,q.seller_order_id) OR sell.order_id IN(q.buyer_order_id,q.seller_order_id))
      AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 WHERE effect_id=q.effect_id))
 THEN RAISE EXCEPTION 'opening not bound to exact owned order versions, amounts and state' USING ERRCODE='P8701'; END IF;
 take_side:=CASE WHEN taker_id=buy.order_id THEN 'LONG' ELSE 'SHORT' END;
 limit_at_taker:=CASE WHEN taker_id=buy.order_id THEN bi.limit_raw ELSE si.limit_raw END;
 IF bitdx_v2_authority.best_ordinary_owned_maker_v1(rel,ep,book,take_side,limit_at_taker) IS DISTINCT FROM maker_id THEN
  RAISE EXCEPTION 'opening violated canonical maker price-time priority' USING ERRCODE='P8701'; END IF;
 IF ((CASE WHEN maker_id=buy.order_id THEN bi.maker_rate ELSE bi.taker_rate END)>0
  OR (CASE WHEN maker_id=sell.order_id THEN si.maker_rate ELSE si.taker_rate END)>0)
  AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1
    WHERE release_ref=rel AND release_epoch=ep AND symbol=book AND asset='BI2XUSD' AND active
    AND approved_until>clock_timestamp() AND custody_ref NOT IN(buy.user_id,sell.user_id)) THEN
  RAISE EXCEPTION 'opening fee custody is not independently authorized' USING ERRCODE='P8701'; END IF;
 evidence:='own-fill-'||encode(cd,'hex');
 wire:='{"version":2,"kind":"execute","effectId":'||to_json(effect)::text||',"symbol":'||to_json(book)::text||
  ',"evidenceId":'||to_json(evidence)::text||'}';
 INSERT INTO bitdx_v2_authority.ordinary_opening_fill_proofs_v1
 (evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,trade_id,candidate_digest,command_digest,
  buyer_order_id,buyer_user_id,buyer_version,buyer_filled_before,seller_order_id,seller_user_id,seller_version,seller_filled_before,
  maker_order_id,taker_order_id,qty_raw,price_raw,executed_at_rfc3339,expires_at,source_ref)
 VALUES(evidence,effect,rel,ep,book,writer,gen,trade,cd,sha256(convert_to(wire,'UTF8')),
  buy.order_id,buy.user_id,buy.version,buy.filled_qty,sell.order_id,sell.user_id,sell.version,sell.filled_qty,
  maker_id,taker_id,qty,px,executed,clock_timestamp()+interval '30 seconds','canonical-owned-opening-proof-v1');
 INSERT INTO bitdx_v2_authority.ordinary_owned_opening_preparations_v1 VALUES(effect,rel,ep,book,writer,gen,token);
 RETURN jsonb_build_object('effectId',effect,'evidenceId',evidence,'candidateDigest',encode(cd,'hex'),'replayed',false);
END $match$;

REVOKE ALL ON TABLE bitdx_v2_authority.ordinary_owned_place_approvals_v1,bitdx_v2_authority.ordinary_owned_place_admissions_v1,
 bitdx_v2_authority.ordinary_owned_place_outcomes_v1,bitdx_v2_authority.ordinary_owned_opening_preparations_v1 FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.check_owned_gateway_approval_commit_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.require_owned_admission_checkpoint_v1(text,bigint,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.require_ordinary_owned_inventory_v1(text,bigint,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.admit_ordinary_owned_place_v1(text,bigint,text,bigint,text,bytea,bytea,text,bytea) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.best_ordinary_owned_maker_v1(text,bigint,text,text,bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.seal_ordinary_owned_place_v1(text,bigint,text,bigint,text,bytea,text,bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.prepare_ordinary_owned_opening_v1(text,bigint,text,bigint,text,bytea,text,bytea) FROM PUBLIC;
COMMIT;
