-- REVIEW ONLY: additive V7 paired physical component for exact incident v2.
-- Must be spliced with a reviewed common custody/lot/Book/source/outbox
-- transaction, exact independent proof adapter and actual fee/deficit
-- producers before this guard may be reconsidered. Not a runnable migration.
BEGIN;
DO $stop$ BEGIN RAISE EXCEPTION 'V7 paired mutation source UNSEALED; independent current common source/receipt and authority required' USING ERRCODE='P8701';END $stop$;

-- Exact native independently admitted ORIGINAL paired effect, never a
-- caller-selected execution price or a price inferred from current mark.
-- The fixed protected adapter must verify original signature and scope,
-- independent price policy/price proof, both actual fee policies and
-- the complete current risk rank/cap BEFORE issuing the one effect.
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_paired_plan(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_effect_admission,
 original_plan_bytes bytea NOT NULL CHECK(octet_length(original_plan_bytes) BETWEEN 1 AND 32768),
 original_plan_digest bytea NOT NULL UNIQUE CHECK(original_plan_digest=sha256(original_plan_bytes)),
 independent_plan_proof_digest bytea NOT NULL CHECK(octet_length(independent_plan_proof_digest)=32),
 approval_signer_ref text NOT NULL,approval_key_digest bytea NOT NULL CHECK(octet_length(approval_key_digest)=32),
 approval_signature bytea NOT NULL CHECK(octet_length(approval_signature)=64),
 approval_digest bytea NOT NULL CHECK(octet_length(approval_digest)=32),
 price_mode text NOT NULL CHECK(price_mode='ALLOCATED_BANKRUPTCY'),price_policy_ref text NOT NULL,price_policy_digest bytea NOT NULL CHECK(octet_length(price_policy_digest)=32),
 price_proof_digest bytea NOT NULL CHECK(octet_length(price_proof_digest)=32),price_bounds_digest bytea NOT NULL CHECK(octet_length(price_bounds_digest)=32),
 quantity_raw bigint NOT NULL CHECK(quantity_raw>0),execution_price_raw bigint NOT NULL CHECK(execution_price_raw>0),price_tick_raw bigint NOT NULL CHECK(price_tick_raw>0),price_min_raw bigint NOT NULL CHECK(price_min_raw>0),price_max_raw bigint NOT NULL CHECK(price_max_raw>=price_min_raw),
 CHECK(execution_price_raw BETWEEN price_min_raw AND price_max_raw AND mod(execution_price_raw,price_tick_raw)=0),
 debtor_fee_digest bytea NOT NULL CHECK(octet_length(debtor_fee_digest)=32),
 debtor_entry_rate bigint NOT NULL CHECK(debtor_entry_rate BETWEEN 0 AND 100000000),
 opposite_fee_digest bytea NOT NULL CHECK(octet_length(opposite_fee_digest)=32),
 opposite_fee_class text NOT NULL CHECK(opposite_fee_class IN('ENTRY_BANKRUPTCY','EXPLICIT_ZERO')),
 opposite_entry_rate bigint NOT NULL CHECK(opposite_entry_rate BETWEEN 0 AND 100000000),
 approved_until timestamptz NOT NULL,
 CHECK(opposite_fee_class<>'EXPLICIT_ZERO' OR opposite_entry_rate=0)
);
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_paired_plan_guard() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $admit$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;d jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_admitter' OR current_setting('transaction_isolation')<>'serializable' OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'fixed actual independent V7 paired admission only' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=NEW.effect_id AND x.kind='ADL' AND x.approved_until>clock_timestamp();
 d:=convert_from(NEW.original_plan_bytes,'UTF8')::jsonb;
 IF jsonb_typeof(d) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(d))<>25 OR NOT d ?& ARRAY['Version','Scope','Head','Kind','EffectID','ApprovalSHA256','PriceMode','PricePolicyRef','PricePolicySHA256','PriceProofSHA256','PriceBoundsSHA256','QuantityRaw','ExecutionPriceRaw','PriceTickRaw','PriceMinRaw','PriceMaxRaw','ObservedMS','ExpiresMS','Debtor','Opposite','DebtorFeePolicySHA256','OppositeFeePolicySHA256','OppositeFeeClass','DebtorEntryRateRaw8','OppositeEntryRateRaw8']
 OR NEW.approved_until<=clock_timestamp() OR NEW.approved_until>e.approved_until OR NEW.approval_digest<>e.approval_digest OR NEW.quantity_raw<>e.approved_max_qty_raw OR e.approved_max_trading_coverage_raw<>0 OR(NEW.price_mode,NEW.price_policy_digest,NEW.price_proof_digest,NEW.price_bounds_digest,NEW.execution_price_raw,NEW.price_tick_raw,NEW.price_min_raw,NEW.price_max_raw) IS DISTINCT FROM(e.execution_price_mode,e.execution_price_policy_digest,e.execution_price_proof_digest,e.execution_price_bounds_digest,e.approved_execution_price,e.execution_tick_raw,e.execution_min_raw,e.execution_max_raw) OR(NEW.debtor_fee_digest,NEW.debtor_entry_rate) IS DISTINCT FROM(e.bankruptcy_fee_policy_digest,e.effective_bankruptcy_rate)
 THEN RAISE EXCEPTION 'actual immutable exact paired plan admission required' USING ERRCODE='P8701';END IF;
 RETURN NEW;
END $admit$;
CREATE TRIGGER atomic_risk_v1_paired_plan_admission BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_paired_plan FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_paired_plan_guard();
CREATE TRIGGER atomic_risk_v1_paired_plan_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_paired_plan FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TABLE bitdx_v2_authority.atomic_risk_v1_paired_component(
 effect_id text PRIMARY KEY REFERENCES bitdx_v2_authority.atomic_risk_v1_paired_plan,
 original_plan_digest bytea NOT NULL CHECK(octet_length(original_plan_digest)=32),
 independent_plan_proof_digest bytea NOT NULL CHECK(octet_length(independent_plan_proof_digest)=32),
 component_bytes bytea NOT NULL CHECK(octet_length(component_bytes) BETWEEN 1 AND 65536),
 component_digest bytea NOT NULL UNIQUE CHECK(component_digest=sha256(component_bytes)),tx_id xid8 NOT NULL UNIQUE
);
CREATE TRIGGER atomic_risk_v1_paired_component_immutable BEFORE UPDATE OR DELETE ON bitdx_v2_authority.atomic_risk_v1_paired_component FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.immutable_ordinary_hold_evidence_v1();
CREATE TRIGGER atomic_risk_v1_paired_component_guard BEFORE INSERT ON bitdx_v2_authority.atomic_risk_v1_paired_component FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_physical_fact_guard();

-- Actual locked residual economics; independent timing gap and cash deficit
-- must never be combined or paid out without the corresponding source.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_paired_atoms(l jsonb,q bigint,px bigint,rate bigint,debtor boolean)
 RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $atoms$
DECLARE qty bigint;entry numeric;r bigint;f bigint;er numeric;rr numeric;fr numeric;marked numeric;pnl numeric;
 debit numeric;credit numeric;due numeric;paid numeric;unpaid numeric;bt numeric;bh numeric;at numeric;ah numeric;
BEGIN
 qty:=(l->>'QtyRaw')::bigint;entry:=(l->>'EntryNotionalRaw')::numeric;r:=(l->>'RiskRaw')::bigint;f:=(l->>'FeeRaw')::bigint;
 bt:=(l->'Custody'->>'TotalRaw')::numeric;bh:=(l->'Custody'->>'HeldRaw')::numeric;
 IF qty IS NULL OR q IS NULL OR px IS NULL OR rate IS NULL OR entry IS NULL OR r IS NULL OR f IS NULL OR bt IS NULL OR bh IS NULL OR qty<=0 OR q<=0 OR q>qty OR px<=0 OR rate NOT BETWEEN 0 AND 100000000 OR entry<=0 OR r<=0 OR f<0
 OR l->>'Side' NOT IN('LONG','SHORT') OR l->>'Mode' IS DISTINCT FROM 'ISOLATED'
 OR (l->>'Version')::bigint>=9223372036854775807 OR (l->'Custody'->>'Version')::bigint>=9223372036854775807
 OR bt<bh OR bh<r::numeric+f
 THEN RAISE EXCEPTION 'actual paired lot atom input invalid' USING ERRCODE='P8702';END IF;
 er:=CASE WHEN q=qty THEN entry ELSE div(entry*q,qty) END;
 rr:=CASE WHEN q=qty THEN r::numeric ELSE div(r::numeric*q,qty) END;
 fr:=CASE WHEN q=qty THEN f::numeric ELSE div(f::numeric*q,qty) END;
 marked:=div(q::numeric*px,10000000000);
 IF er<=0 OR rr<=0 OR marked<=0 THEN RAISE EXCEPTION 'actual partial atom amount rounds to zero' USING ERRCODE='P8702';END IF;
 pnl:=CASE WHEN l->>'Side'='LONG' THEN marked-er ELSE er-marked END;
 IF debtor AND pnl>0 OR NOT debtor AND pnl<0 THEN RAISE EXCEPTION 'unadmitted paired risk profit/loss direction' USING ERRCODE='P8702';END IF;
 debit:=CASE WHEN pnl<0 THEN least(-pnl,rr) ELSE 0 END;credit:=greatest(pnl,0);
 due:=div(er*rate,100000000);paid:=least(due,fr);unpaid:=due-paid;
 ah:=bh-rr-fr;at:=bt+credit-debit-paid;
 IF ah<0 OR at<ah OR at>=power(10::numeric,38) THEN RAISE EXCEPTION 'actual paired custody atom bound' USING ERRCODE='P8702';END IF;
 RETURN jsonb_build_object('EntryReleasedRaw',er::text,'RiskReleasedRaw',rr::bigint,'FeeReleasedRaw',fr::bigint,
 'TradingPnLRaw',pnl::text,'TradingDebitRaw',debit::text,'TradingCreditRaw',credit::text,'FeeDueRaw',due::text,'FeePaidRaw',paid::text,'FeeUnpaidRaw',unpaid::text,
 'NextTotalRaw',at::text,'NextHeldRaw',ah::text,'NextEntryRaw',(entry-er)::text,'NextQtyRaw',qty-q,'NextRiskRaw',r-rr::bigint,'NextFeeRaw',f-fr::bigint);
END $atoms$;

-- Internal actual physical component, not a public executor. Source-image
-- integration must make V7 residuals visible to every ordinary/fee/risk
-- reader and coordinate every writer before this can be mounted. No
-- security-definer or granted direct call. Same-XID deferred incident
-- guard forbids committing the capture without actual final original
-- receipt/effect/native physical facts/source witness.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_apply_balanced_leg(effect_arg text,leg_arg text,before_doc jsonb,a jsonb)
 RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $apply$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;
 cap bitdx_v2_authority.atomic_risk_v1_capture%ROWTYPE; c jsonb;ac jsonb;after_doc jsonb;lot_bytes bytea;posting bytea;
 stored_slice bitdx_v2_authority.atomic_risk_v1_lot_slice%ROWTYPE; p bitdx_v2_authority.atomic_risk_v1_paired_plan%ROWTYPE; terminal bytea;residual jsonb;
BEGIN
 RAISE EXCEPTION 'UNSEALED actual V7 native common source/receipt/price-policy integration' USING ERRCODE='P8701';
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin' OR leg_arg NOT IN('DEBTOR','ELIGIBLE')
 THEN RAISE EXCEPTION 'fixed actual V7 physical component only' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=effect_arg AND x.kind='ADL';
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id AND x.margin_mode='ISOLATED';
 SELECT * INTO STRICT cap FROM bitdx_v2_authority.atomic_risk_v1_capture x WHERE(x.effect_id,x.tx_id)=(effect_arg,pg_current_xact_id());
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_risk_v1_paired_plan x WHERE x.effect_id=effect_arg AND x.approved_until>clock_timestamp();
 IF a IS DISTINCT FROM bitdx_v2_authority.atomic_risk_v1_paired_atoms(before_doc,p.quantity_raw,p.execution_price_raw,CASE WHEN leg_arg='DEBTOR' THEN p.debtor_entry_rate ELSE p.opposite_entry_rate END,leg_arg='DEBTOR') OR (a->>'FeePaidRaw')::numeric<>0 THEN RAISE EXCEPTION 'exact derived physical risk atoms required' USING ERRCODE='P8702';END IF;
 IF before_doc IS DISTINCT FROM convert_from(CASE WHEN leg_arg='DEBTOR' THEN cap.before_debtor ELSE cap.before_eligible END,'UTF8')::jsonb
 OR before_doc IS DISTINCT FROM bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,before_doc->>'OwnerID',before_doc->>'ID')
 THEN RAISE EXCEPTION 'actual captured native V7 lot changed' USING ERRCODE='P8701';END IF;
 c:=before_doc->'Custody';
 IF i.lane='STOCK_NINE' THEN
  UPDATE bitdx_v2_authority.atomic_v3_custody x SET total_raw=(a->>'NextTotalRaw')::numeric,held_raw=(a->>'NextHeldRaw')::numeric,revision=revision+1
  WHERE(x.release_ref,x.release_epoch,x.owner_id,x.asset,x.custody_ref,x.independent_funding_evidence_ref,x.revision,x.total_raw,x.held_raw,encode(bitdx_v2_authority.atomic_v3_custody_digest(x),'hex'))
  =(i.release_ref,i.release_epoch,before_doc->>'OwnerID','BI2XUSD',c->>'CustodyRef',c->>'FundingEvidenceRef',(c->>'Version')::bigint,(c->>'TotalRaw')::numeric,(c->>'HeldRaw')::numeric,c->>'CustodySHA256');
 ELSIF i.lane='BI2X_ONLY' AND i.symbol='BI2X-BI2XUSD' THEN
  UPDATE bitdx_v2_authority.bi2x_atomic_v4_custody x SET total_raw=(a->>'NextTotalRaw')::numeric,held_raw=(a->>'NextHeldRaw')::numeric,revision=revision+1
  WHERE(x.release_ref,x.release_epoch,x.owner_id,x.asset,x.custody_ref,x.independent_funding_evidence_ref,x.revision,x.total_raw,x.held_raw,encode(bitdx_v2_authority.bi2x_atomic_v4_custody_digest(x),'hex'))
  =(i.release_ref,i.release_epoch,before_doc->>'OwnerID','BI2XUSD',c->>'CustodyRef',c->>'FundingEvidenceRef',(c->>'Version')::bigint,(c->>'TotalRaw')::numeric,(c->>'HeldRaw')::numeric,c->>'CustodySHA256');
 ELSE RAISE EXCEPTION 'actual exact V7 custody lane required' USING ERRCODE='P8701';END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'actual V7 native custody CAS failed' USING ERRCODE='P8701';END IF;
 ac:=bitdx_v2_authority.atomic_risk_v1_current_custody(i.lane,i.release_ref,i.release_epoch,before_doc->>'OwnerID');
 IF(ac->>'TotalRaw',ac->>'HeldRaw',(ac->>'Version')::bigint,ac->>'FundingEvidenceRef',ac->>'FundingSHA256')
 IS DISTINCT FROM(a->>'NextTotalRaw',a->>'NextHeldRaw',(c->>'Version')::bigint+1,c->>'FundingEvidenceRef',c->>'FundingSHA256')
 THEN RAISE EXCEPTION 'actual V7 native custody after readback mismatch' USING ERRCODE='P8701';END IF;
 -- Noncircular terminal and residual identity. Actual original native
 -- receipt binds this exact slice and captured custody in the same XID.
 residual:=(before_doc-ARRAY['LotSHA256','TerminalProofSHA256','Custody'])||jsonb_build_object('Version',(before_doc->>'Version')::bigint+1,'QtyRaw',(a->>'NextQtyRaw')::bigint,
 'EntryNotionalRaw',a->>'NextEntryRaw','RiskRaw',(a->>'NextRiskRaw')::bigint,'FeeRaw',(a->>'NextFeeRaw')::bigint);
 IF (a->>'NextQtyRaw')::bigint=0 THEN terminal:=sha256(convert_to(jsonb_build_object('effectId',effect_arg,'leg',leg_arg,'priorLotSha256',before_doc->>'LotSHA256','terminalResidual',residual,'txId',pg_current_xact_id()::text)::text,'UTF8'));END IF;
 residual:=residual||jsonb_build_object('TerminalProofSHA256',coalesce(encode(terminal,'hex'),''));
 after_doc:=residual||jsonb_build_object('LotSHA256',encode(sha256(convert_to(jsonb_build_object('effectId',effect_arg,'leg',leg_arg,'priorLotSha256',before_doc->>'LotSHA256','actualResidual',residual)::text,'UTF8')),'hex'),'Custody',ac);
 lot_bytes:=convert_to(after_doc::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_lot_slice(effect_id,leg,lane,release_ref,release_epoch,symbol,owner_id,lot_id,before_version,after_version,before_qty,after_qty,before_basis,after_basis,before_risk,after_risk,before_fee,after_fee,actual_after_lot_bytes,actual_after_lot_digest,terminal_proof_digest,tx_id)
 VALUES(effect_arg,leg_arg,i.lane,i.release_ref,i.release_epoch,i.symbol,before_doc->>'OwnerID',before_doc->>'ID',(before_doc->>'Version')::bigint,(after_doc->>'Version')::bigint,(before_doc->>'QtyRaw')::bigint,(after_doc->>'QtyRaw')::bigint,(before_doc->>'EntryNotionalRaw')::numeric,(after_doc->>'EntryNotionalRaw')::numeric,(before_doc->>'RiskRaw')::bigint,(after_doc->>'RiskRaw')::bigint,(before_doc->>'FeeRaw')::bigint,(after_doc->>'FeeRaw')::bigint,lot_bytes,sha256(lot_bytes),terminal,pg_current_xact_id())
 RETURNING * INTO stored_slice;
 posting:=convert_to(jsonb_build_object('effectId',effect_arg,'leg',leg_arg,'custodyBefore',c,'custodyAfter',ac,'tradingDebitRaw',a->>'TradingDebitRaw','tradingCreditRaw',a->>'TradingCreditRaw',
 'feePaidRaw',a->>'FeePaidRaw','feeUnpaidRaw',a->>'FeeUnpaidRaw','coverageDebitRaw','0','txId',pg_current_xact_id()::text)::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_cash_fact(effect_id,leg,owner_id,custody_ref,funding_ref,funding_digest,before_version,after_version,before_digest,after_digest,before_total,after_total,before_held,after_held,actual_trading_debit,actual_trading_credit,actual_fee_paid,actual_fee_unpaid,actual_coverage_debit,actual_native_posting_bytes,actual_native_posting_digest,tx_id)
 VALUES(effect_arg,leg_arg,before_doc->>'OwnerID',c->>'CustodyRef',c->>'FundingEvidenceRef',decode(c->>'FundingSHA256','hex'),(c->>'Version')::bigint,(ac->>'Version')::bigint,decode(c->>'CustodySHA256','hex'),decode(ac->>'CustodySHA256','hex'),(c->>'TotalRaw')::numeric,(ac->>'TotalRaw')::numeric,(c->>'HeldRaw')::numeric,(ac->>'HeldRaw')::numeric,(a->>'TradingDebitRaw')::numeric,(a->>'TradingCreditRaw')::numeric,(a->>'FeePaidRaw')::numeric,(a->>'FeeUnpaidRaw')::numeric,0,posting,sha256(posting),pg_current_xact_id());
 IF after_doc IS DISTINCT FROM bitdx_v2_authority.atomic_risk_v1_current_lot(i.lane,i.release_ref,i.release_epoch,i.symbol,before_doc->>'OwnerID',before_doc->>'ID')
 THEN RAISE EXCEPTION 'actual V7 residual readback mismatch' USING ERRCODE='P8701';END IF;
 RETURN jsonb_build_object('Before',before_doc,'After',after_doc,'QuantityRaw',(before_doc->>'QtyRaw')::bigint-(after_doc->>'QtyRaw')::bigint,'EntryReleasedRaw',a->>'EntryReleasedRaw',
 'RiskReleasedRaw',(a->>'RiskReleasedRaw')::bigint,'PositionFeeReleasedRaw',(a->>'FeeReleasedRaw')::bigint,'TradingDebitRaw',a->>'TradingDebitRaw','TradingCreditRaw',a->>'TradingCreditRaw',
 'FeePaidRaw',a->>'FeePaidRaw','FeeUnpaidRaw',a->>'FeeUnpaidRaw','CoverageDebitRaw','0','NativeCashPostingSHA256',encode(sha256(posting),'hex'),'NativeLotSliceSHA256',encode(sha256(convert_to(to_jsonb(stored_slice)::text,'UTF8')),'hex'));
END $apply$;

-- Exact two-leg atomic component, deliberately only the fully funded
-- zero-timing-gap / zero-paid-fee / zero-coverage subset. It never
-- credits an ADL trading deficit from foregone hypothetical profit.
-- Caller cannot choose raw cash/lot values; derive from actual capture.
-- No use of ordinary voluntary exit, old held, or another lane.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_apply_balanced_adl(effect_arg text,verified_plan_hash bytea,verified_plan_proof bytea,verified_plan_key bytea,verified_plan_sig_digest bytea)
 RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $pair$
DECLARE e bitdx_v2_authority.atomic_risk_v1_effect_admission%ROWTYPE;i bitdx_v2_authority.atomic_risk_v1_incident%ROWTYPE;
 p bitdx_v2_authority.atomic_risk_v1_paired_plan%ROWTYPE;cap bitdx_v2_authority.atomic_risk_v1_capture%ROWTYPE;h bitdx_v2_authority.atomic_risk_v1_head%ROWTYPE;
 doc jsonb;d jsonb;o jsonb;a jsonb;b jsonb;da jsonb;oa jsonb;selected jsonb;now_ms bigint;ret jsonb;raw bytea;
BEGIN
 -- Independent integration STOP, not an assertion that the required
 -- common projections, original outbox or actual authority exist.
 RAISE EXCEPTION 'UNSEALED actual V7 native common source/receipt/price-policy integration' USING ERRCODE='P8701';
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR current_setting('transaction_isolation')<>'serializable'
 OR current_setting('transaction_read_only')<>'off' OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'fixed actual V7 native paired role required' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT e FROM bitdx_v2_authority.atomic_risk_v1_effect_admission x WHERE x.effect_id=effect_arg AND x.kind='ADL' AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT i FROM bitdx_v2_authority.atomic_risk_v1_incident x WHERE x.incident_id=e.incident_id AND x.margin_mode='ISOLATED';
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_risk_v1_paired_plan x WHERE x.effect_id=effect_arg AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT cap FROM bitdx_v2_authority.atomic_risk_v1_capture x WHERE(x.effect_id,x.tx_id)=(effect_arg,pg_current_xact_id());
 SELECT * INTO STRICT h FROM bitdx_v2_authority.atomic_risk_v1_head x WHERE(x.incident_id,x.sequence,x.remaining_qty_raw)=(i.incident_id,e.expected_sequence,e.expected_remaining_raw) AND x.completion_digest IS NOT NULL FOR UPDATE;
 now_ms:=floor(extract(epoch FROM clock_timestamp())*1000)::bigint;doc:=convert_from(p.original_plan_bytes,'UTF8')::jsonb;
 d:=convert_from(cap.before_debtor,'UTF8')::jsonb;o:=convert_from(cap.before_eligible,'UTF8')::jsonb;
 IF (p.original_plan_digest,p.independent_plan_proof_digest,p.approval_key_digest,sha256(p.approval_signature))
 IS DISTINCT FROM(verified_plan_hash,verified_plan_proof,verified_plan_key,verified_plan_sig_digest)
 OR p.approval_digest<>e.approval_digest OR p.debtor_fee_digest<>i.bankruptcy_fee_policy_digest OR p.debtor_entry_rate<>i.effective_bankruptcy_rate
 OR p.quantity_raw<>e.approved_max_qty_raw OR p.quantity_raw>h.remaining_qty_raw OR e.approved_max_trading_coverage_raw<>0
 OR(p.price_mode,p.price_policy_digest,p.price_proof_digest,p.price_bounds_digest,p.execution_price_raw,p.price_tick_raw,p.price_min_raw,p.price_max_raw) IS DISTINCT FROM(e.execution_price_mode,e.execution_price_policy_digest,e.execution_price_proof_digest,e.execution_price_bounds_digest,e.approved_execution_price,e.execution_tick_raw,e.execution_min_raw,e.execution_max_raw)
 OR p.quantity_raw<=0 OR p.approved_until>e.approved_until OR now_ms>=e.mark_expires_ms OR now_ms-e.mark_source_ms>=4000
 OR NOT bitdx_v2_authority.atomic_risk_v1_scope_current(i,e,false,e.source_seq,e.book_seq)
 OR doc->'Debtor' IS DISTINCT FROM d OR doc->'Opposite' IS DISTINCT FROM o
 OR doc->'Scope' IS DISTINCT FROM (convert_from(i.start_bytes,'UTF8')::jsonb->'Scope')
 OR (doc->>'Version',doc->>'Kind',doc->>'EffectID',doc->>'ApprovalSHA256',doc->>'PriceMode',doc->>'PricePolicyRef',doc->>'PricePolicySHA256',doc->>'PriceProofSHA256',doc->>'PriceBoundsSHA256',doc->>'QuantityRaw',doc->>'ExecutionPriceRaw',doc->>'PriceTickRaw',doc->>'PriceMinRaw',doc->>'PriceMaxRaw',doc->>'DebtorFeePolicySHA256',doc->>'OppositeFeePolicySHA256',doc->>'OppositeFeeClass',doc->>'DebtorEntryRateRaw8',doc->>'OppositeEntryRateRaw8')
 IS DISTINCT FROM('2','ADL',effect_arg,encode(e.approval_digest,'hex'),p.price_mode,p.price_policy_ref,encode(p.price_policy_digest,'hex'),encode(p.price_proof_digest,'hex'),encode(p.price_bounds_digest,'hex'),p.quantity_raw::text,p.execution_price_raw::text,p.price_tick_raw::text,p.price_min_raw::text,p.price_max_raw::text,encode(p.debtor_fee_digest,'hex'),encode(p.opposite_fee_digest,'hex'),p.opposite_fee_class,p.debtor_entry_rate::text,p.opposite_entry_rate::text)
 OR (doc->'Head'->>'WriterID',doc->'Head'->>'Generation',doc->'Head'->>'LeaseSHA256',doc->'Head'->>'CheckpointRef',doc->'Head'->>'SourceSequence',doc->'Head'->>'SourceSHA256',doc->'Head'->>'BookSequence',doc->'Head'->>'BookSHA256',doc->'Head'->>'MarkProofSHA256',doc->'Head'->>'FrameSHA256',doc->'Head'->>'PolicyRef',doc->'Head'->>'PolicySHA256',doc->'Head'->>'AuthorityRef',doc->'Head'->>'AuthoritySHA256',doc->'Head'->>'PriceRaw',doc->'Head'->>'MaintenanceRateRaw8',doc->'Head'->>'SourceMS',doc->'Head'->>'ObservedMS',doc->'Head'->>'ExpiresMS')
 IS DISTINCT FROM(e.writer_id,e.generation::text,encode(e.lease_digest,'hex'),e.checkpoint_ref,e.source_seq::text,encode(e.source_digest,'hex'),e.book_seq::text,encode(e.book_digest,'hex'),encode(e.mark_proof_digest,'hex'),encode(e.mark_frame_digest,'hex'),i.policy_ref,encode(e.policy_digest,'hex'),e.authority_ref,encode(e.authority_digest,'hex'),e.mark_price_raw::text,e.maintenance_rate::text,e.mark_source_ms::text,e.mark_observed_ms::text,e.mark_expires_ms::text)
 OR (doc->>'ObservedMS')::bigint<e.mark_observed_ms OR (doc->>'ObservedMS')::bigint>now_ms OR (doc->>'ExpiresMS')::bigint<=now_ms
 OR (doc->>'ExpiresMS')::bigint>least(e.mark_expires_ms,floor(extract(epoch FROM p.approved_until)*1000)::bigint)
 OR (d->>'OwnerID',d->>'ID',d->>'Side') IS DISTINCT FROM(i.debtor_owner,i.debtor_lot_id,i.debtor_side)
 OR o->>'ID' IS DISTINCT FROM e.independently_verified_eligible_lot OR (o->>'Version')::bigint IS DISTINCT FROM e.independently_verified_eligible_version
 OR d->>'OwnerID'=o->>'OwnerID' OR d->>'Side'=o->>'Side' OR d->'Custody'->>'CustodyRef'=o->'Custody'->>'CustodyRef'
 OR d->'Custody'->>'FundingEvidenceRef'=o->'Custody'->>'FundingEvidenceRef' OR d->'Custody'->>'FundingSHA256'=o->'Custody'->>'FundingSHA256'
 THEN RAISE EXCEPTION 'actual exact protected V7 paired price/fee/rank/capture scope required' USING ERRCODE='P8701';END IF;
 PERFORM bitdx_v2_authority.atomic_risk_v1_check_rank(i,e,h);
 selected:=convert_from(e.rank_bytes,'UTF8')::jsonb->'ExecutionCursor'->-1;
 IF (selected->>'LotID',selected->>'LotVersion',selected->>'QuantityRaw',selected->>'FeePolicySHA256',selected->>'FeeClass',selected->>'EffectiveEntryFeeRateRaw8')
 IS DISTINCT FROM(o->>'ID',o->>'Version',p.quantity_raw::text,encode(p.opposite_fee_digest,'hex'),p.opposite_fee_class,p.opposite_entry_rate::text)
 THEN RAISE EXCEPTION 'actual selected original price eligibility proof/fee policy differs' USING ERRCODE='P8702';END IF;
 a:=bitdx_v2_authority.atomic_risk_v1_paired_atoms(d,p.quantity_raw,p.execution_price_raw,p.debtor_entry_rate,true);
 b:=bitdx_v2_authority.atomic_risk_v1_paired_atoms(o,p.quantity_raw,p.execution_price_raw,p.opposite_entry_rate,false);
 IF p.execution_price_raw IS DISTINCT FROM bitdx_v2_authority.atomic_risk_v1_bankruptcy_quote_v7((a->>'EntryReleasedRaw')::numeric,(a->>'RiskReleasedRaw')::bigint,p.quantity_raw,i.debtor_side)
 OR (b->>'TradingPnLRaw')::numeric-(b->>'FeeDueRaw')::numeric<=0
 THEN RAISE EXCEPTION 'actual allocated bankruptcy quote/positive selected opposite net required' USING ERRCODE='P8702';END IF;
 -- Actual ordinary timing gap is opposite gross PnL minus debtor
 -- realized loss, NOT opposite PnL minus amount actually paid.
 -- This subset has neither a new shortfall nor external timing gap,
 -- and no paid fee without actual recipient. No reserve or cash mint.
 IF (a->>'TradingDebitRaw')::numeric<>-(a->>'TradingPnLRaw')::numeric OR
 (a->>'TradingPnLRaw')::numeric+(b->>'TradingPnLRaw')::numeric<>0 OR
 (a->>'TradingDebitRaw')::numeric<>(b->>'TradingCreditRaw')::numeric OR
 (a->>'FeePaidRaw')::numeric<>0 OR (b->>'FeePaidRaw')::numeric<>0
 THEN RAISE EXCEPTION 'full paired mutation needs actual independently authorized timing/deficit/fee destination source' USING ERRCODE='P8702';END IF;
 da:=bitdx_v2_authority.atomic_risk_v1_apply_balanced_leg(effect_arg,'DEBTOR',d,a);
 oa:=bitdx_v2_authority.atomic_risk_v1_apply_balanced_leg(effect_arg,'ELIGIBLE',o,b);
 IF (da->'Before'->'Custody'->>'TotalRaw')::numeric+(oa->'Before'->'Custody'->>'TotalRaw')::numeric<>
 (da->'After'->'Custody'->>'TotalRaw')::numeric+(oa->'After'->'Custody'->>'TotalRaw')::numeric
 THEN RAISE EXCEPTION 'actual paired physical native cash conservation failed' USING ERRCODE='P8702';END IF;
 ret:=jsonb_build_object('Debtor',da,'Eligible',oa,'Coverage','null'::jsonb,'ActualTradingLossRaw',(-(a->>'TradingPnLRaw')::numeric)::text,'DebtorTradingPaidRaw',a->>'TradingDebitRaw','TradingDeficitAddedRaw','0','TradingCoveredRaw','0','UnpaidFeeAddedRaw',((a->>'FeeUnpaidRaw')::numeric+(b->>'FeeUnpaidRaw')::numeric)::text,
 'QuantityRaw',p.quantity_raw,'ExecutionPriceRaw',p.execution_price_raw,'ActualPlanDigest',encode(p.original_plan_digest,'hex'));
 raw:=convert_to(ret::text,'UTF8');
 INSERT INTO bitdx_v2_authority.atomic_risk_v1_paired_component VALUES(effect_arg,p.original_plan_digest,p.independent_plan_proof_digest,raw,sha256(raw),pg_current_xact_id());
 RETURN ret;
END $pair$;
-- Tie the actual native paired component, independent exact plan and
-- real original receipt. This does not synthesize the missing native
-- source/outbox or allow a component-only commit. The complete wrapper
-- must build actual noncircular physical Book/source, global actual
-- effect identity and separate original witness before append.
CREATE FUNCTION bitdx_v2_authority.atomic_risk_v1_paired_component_commit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $commit$
DECLARE p bitdx_v2_authority.atomic_risk_v1_paired_plan%ROWTYPE;n bitdx_v2_authority.atomic_risk_v1_native_effect%ROWTYPE;r bitdx_v2_authority.atomic_risk_v1_original_receipt%ROWTYPE;
 c jsonb;f jsonb;orig jsonb;
BEGIN
 IF session_user<>'bitdx_futures_v7_risk_native_executor' OR NEW.tx_id<>pg_current_xact_id() OR current_setting('transaction_isolation')<>'serializable'
 THEN RAISE EXCEPTION 'actual V7 paired common native commit only' USING ERRCODE='P8701';END IF;
 SELECT * INTO STRICT p FROM bitdx_v2_authority.atomic_risk_v1_paired_plan x WHERE(x.effect_id,x.original_plan_digest,x.independent_plan_proof_digest)=(NEW.effect_id,NEW.original_plan_digest,NEW.independent_plan_proof_digest) AND x.approved_until>clock_timestamp();
 SELECT * INTO STRICT n FROM bitdx_v2_authority.atomic_risk_v1_native_effect x WHERE(x.effect_id,x.tx_id)=(NEW.effect_id,NEW.tx_id);
 SELECT * INTO STRICT r FROM bitdx_v2_authority.atomic_risk_v1_original_receipt x WHERE(x.effect_id,x.tx_id,x.native_facts_digest)=(NEW.effect_id,NEW.tx_id,n.actual_native_facts_digest) AND x.kind='ADL';
 c:=convert_from(NEW.component_bytes,'UTF8')::jsonb;f:=convert_from(n.actual_native_facts_bytes,'UTF8')::jsonb;orig:=convert_from(r.original_bytes,'UTF8')::jsonb;
 IF c->'Debtor' IS DISTINCT FROM f->'Debtor' OR c->'Eligible' IS DISTINCT FROM f->'Eligible' OR c->'Coverage' IS DISTINCT FROM f->'Coverage'
 OR (c->>'QuantityRaw',c->>'ExecutionPriceRaw',c->>'ActualPlanDigest',c->>'ActualTradingLossRaw',c->>'DebtorTradingPaidRaw',c->>'TradingDeficitAddedRaw',c->>'TradingCoveredRaw',c->>'UnpaidFeeAddedRaw')
 IS DISTINCT FROM(p.quantity_raw::text,p.execution_price_raw::text,encode(p.original_plan_digest,'hex'),n.actual_trading_loss_raw::text,n.actual_debtor_paid_raw::text,n.actual_trading_deficit_added::text,n.actual_trading_covered::text,n.actual_unpaid_fee_added::text)
 OR (orig->>'QuantityRaw',orig->>'ExecutionPriceRaw',orig->>'TradingCoveredRaw',orig->>'UnpaidFeeAddedRaw') IS DISTINCT FROM(p.quantity_raw::text,p.execution_price_raw::text,'0',c->>'UnpaidFeeAddedRaw')
 THEN RAISE EXCEPTION 'actual native paired component/plan/original receipt mismatch' USING ERRCODE='P8701';END IF;
 RETURN NULL;
END $commit$;
CREATE CONSTRAINT TRIGGER atomic_risk_v1_paired_component_commit AFTER INSERT ON bitdx_v2_authority.atomic_risk_v1_paired_component DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION bitdx_v2_authority.atomic_risk_v1_paired_component_commit();
REVOKE ALL ON TABLE bitdx_v2_authority.atomic_risk_v1_paired_plan,bitdx_v2_authority.atomic_risk_v1_paired_component FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_risk_v1_paired_component_commit(),bitdx_v2_authority.atomic_risk_v1_paired_plan_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION bitdx_v2_authority.atomic_risk_v1_paired_atoms(jsonb,bigint,bigint,bigint,boolean),bitdx_v2_authority.atomic_risk_v1_apply_balanced_leg(text,text,jsonb,jsonb),bitdx_v2_authority.atomic_risk_v1_apply_balanced_adl(text,bytea,bytea,bytea,bytea) FROM PUBLIC;
COMMIT;
