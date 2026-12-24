package repo

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"strings"
	"testing"
)

func atomicV3ExitFixture() AtomicV3ExitPlan {
	h := strings.Repeat("a", 64)
	return AtomicV3ExitPlan{Version: 3, ActionRef: "exit-action", EffectID: "exit-effect", Kind: "WHOLE_PAIRED_CLOSE", ReleaseRef: "fixture-release", ReleaseEpoch: 3, Symbol: "BTC-BI2XUSD", WriterID: "fixture-writer", WriterGeneration: 4,
		ApprovalRef: "fixture-approval", ApprovalSHA256: h, CheckpointRef: "fixture-checkpoint", SourceSequence: 6, BookSequence: 5, SourceSHA256: h, BookSHA256: h, ObservedUnix: 100, ExpiresUnix: 120,
		First:    AtomicV3ExitLeg{OwnerID: "long-owner", OrderID: "v2-long-order", LotID: "lot-long", Side: "LONG", Version: 1, QtyRaw: 100000000, RiskRaw: 10000000, FeeRaw: 2000000, EntryNotionalRaw: 100000000, CustodyRef: "long-custody", CustodyVersion: 2, CustodySHA256: h, PolicyRef: "policy-long", PolicySHA256: h, InstructionRef: "close-long", LimitRaw: 10500000000},
		Second:   &AtomicV3ExitLeg{OwnerID: "short-owner", OrderID: "v2-short-order", LotID: "lot-short", Side: "SHORT", Version: 1, QtyRaw: 100000000, RiskRaw: 10000000, FeeRaw: 2000000, EntryNotionalRaw: 100000000, CustodyRef: "short-custody", CustodyVersion: 2, CustodySHA256: h, PolicyRef: "policy-short", PolicySHA256: h, InstructionRef: "close-short", LimitRaw: 10500000000},
		Clearing: &AtomicV3ExitClearing{OwnerID: "pool-owner", CustodyRef: "pool-custody", Version: 1, CustodySHA256: h, FundedRaw: 50000000, PrincipalRaw: 50000000},
		PriceRaw: 10500000000, MakerSide: "LONG", TradeID: "close-trade", MatchEvidenceRef: "independent-match", MatchEvidenceSHA256: h}
}
func TestAtomicV3ExitExactSyntheticEconomics(t *testing.T) {
	p := atomicV3ExitFixture()
	if _, e := EncodeAtomicV3ExitPlan(p); e != nil {
		t.Fatal(e)
	}
	l, s, pr, su, ok := atomicV3WholeCloseMath(p)
	if !ok || l != 5000000 || s != -5000000 || pr != 50000000 || su != 0 {
		t.Fatal("equal-entry close", l, s, pr, su, ok)
	}
	one := atomicV3ExitFixture()
	one.PriceRaw = 11000000100
	one.First.LimitRaw = one.PriceRaw
	one.Second.LimitRaw = one.PriceRaw
	if _, _, _, _, ok := atomicV3WholeCloseMath(one); ok {
		t.Fatal("one-atom loss beyond risk")
	}
	net := atomicV3ExitFixture()
	net.First.EntryNotionalRaw = 80000000
	net.Clearing.FundedRaw = 20000000
	net.Clearing.PrincipalRaw = 20000000
	l, s, pr, su, ok = atomicV3WholeCloseMath(net)
	if !ok || l != 25000000 || s != -5000000 || pr != 0 || su != 0 {
		t.Fatal("exact clearing spend", l, s, pr, su, ok)
	}
	net.Clearing.FundedRaw = 19999999
	net.Clearing.PrincipalRaw = 19999999
	if _, _, _, _, ok := atomicV3WholeCloseMath(net); ok {
		t.Fatal("one-atom clearing short")
	}
	partial := atomicV3ExitFixture()
	partial.Second.QtyRaw--
	if _, e := EncodeAtomicV3ExitPlan(partial); e == nil {
		t.Fatal("partial unsupported")
	}
	p.Second.OwnerID = p.First.OwnerID
	if _, e := EncodeAtomicV3ExitPlan(p); e == nil {
		t.Fatal("self close")
	}
}
func TestAtomicV3ExitIndependentSyntheticProofAndReceipt(t *testing.T) {
	// Unit fixtures only: no real keys, actual role, signer or funds.
	gen := func(b byte) (ed25519.PublicKey, ed25519.PrivateKey) {
		k := ed25519.NewKeyFromSeed([]byte(strings.Repeat(string(b), 32)))
		return k.Public().(ed25519.PublicKey), k
	}
	l, lk := gen('l')
	s, sk := gen('s')
	p, pk := gen('p')
	c, ck := gen('c')
	m, mk := gen('m')
	k, kk := gen('k')
	pins, ok := cloneAtomicV3ExitPins(AtomicV3ExitPins{Plan: AtomicV3SignerPins{Owners: map[string]AtomicV3SignerPin{"long-owner": {Ref: "long-signer", PublicKey: l}, "short-owner": {Ref: "short-signer", PublicKey: s}}, Policy: AtomicV3SignerPin{Ref: "policy-signer", PublicKey: p}, Checkpoint: AtomicV3SignerPin{Ref: "checkpoint-signer", PublicKey: k}}, Clearing: map[string]AtomicV3SignerPin{"pool-owner": {Ref: "pool-signer", PublicKey: c}}, Match: AtomicV3SignerPin{Ref: "match-signer", PublicKey: m}})
	if !ok {
		t.Fatal("distinct synthetic signers")
	}
	plan := atomicV3ExitFixture()
	raw, e := EncodeAtomicV3ExitPlan(plan)
	if e != nil {
		t.Fatal(e)
	}
	cm, e := json.Marshal(AtomicV3CheckpointManifest{Version: 3, CheckpointRef: plan.CheckpointRef, ReleaseRef: plan.ReleaseRef, ReleaseEpoch: plan.ReleaseEpoch, Symbol: plan.Symbol, WriterID: plan.WriterID, WriterGeneration: plan.WriterGeneration, SourceSequence: plan.SourceSequence, BookSequence: plan.BookSequence, SourceSHA256: plan.SourceSHA256, BookSHA256: plan.BookSHA256, ObservedUnix: plan.ObservedUnix, ExpiresUnix: plan.ExpiresUnix})
	if e != nil {
		t.Fatal(e)
	}
	sign := func(role string, key ed25519.PrivateKey, raw []byte) []byte {
		return ed25519.Sign(key, append([]byte("BITDX_FUTURES_V3_EXIT_V1/"+role+"\n"), raw...))
	}
	proof := AtomicV3ExitProof{FirstSignature: sign("LONG", lk, raw), SecondSignature: sign("SHORT", sk, raw), PolicySignature: sign("POLICY", pk, raw), ClearingSignature: sign("CLEARING", ck, raw), MatchSignature: sign("MATCH", mk, raw), CheckpointManifest: cm, CheckpointSignature: ed25519.Sign(kk, append([]byte("BITDX_FUTURES_V3_CHECKPOINT_V1\n"), cm...))}
	v, e := verifyAtomicV3ExitProof(pins, plan, proof)
	if e != nil || string(v.raw) != string(raw) {
		t.Fatal("exact signed exit", e)
	}
	// Decoding into a fresh zero-value plan must own both pointees.
	plan.Second.QtyRaw--
	plan.Clearing.PrincipalRaw--
	if v.plan.Second.QtyRaw != 100000000 || v.plan.Clearing.PrincipalRaw != 50000000 {
		t.Fatal("verified plan aliases caller pointers")
	}
	plan.Second.QtyRaw++
	plan.Clearing.PrincipalRaw++
	bad := proof
	bad.ClearingSignature = proof.PolicySignature
	if _, e := verifyAtomicV3ExitProof(pins, plan, bad); e == nil {
		t.Fatal("policy not clearing")
	}
	bad = proof
	bad.MatchSignature = nil
	if _, e := verifyAtomicV3ExitProof(pins, plan, bad); e == nil {
		t.Fatal("missing match proof")
	}
	h := sha256.Sum256(raw)
	r := AtomicV3ExitReceipt{Version: 3, Kind: plan.Kind, ActionRef: plan.ActionRef, EffectID: plan.EffectID, PlanSHA256: hex.EncodeToString(h[:]), Status: "COMMITTED", WriterGeneration: plan.WriterGeneration, DecisionUnix: plan.ObservedUnix, QtyRaw: plan.First.QtyRaw, LongLotID: plan.First.LotID, ShortLotID: plan.Second.LotID, TradeID: plan.TradeID, LongPnLRaw: 5000000, ShortPnLRaw: -5000000, LongHeldReleased: 12000000, ShortHeldReleased: 12000000, PoolPrincipalAfter: 50000000, PoolVersionAfter: 2}
	rraw, _ := json.Marshal(r)
	if _, e := decodeAtomicV3ExitReceipt(rraw, raw, plan); e != nil {
		t.Fatal("exact synthetic receipt", e)
	}
	r.ShortPnLRaw++
	rraw, _ = json.Marshal(r)
	if _, e := decodeAtomicV3ExitReceipt(rraw, raw, plan); e == nil {
		t.Fatal("one atom result mutation")
	}
	partial := atomicV3ExitFixture()
	partial.Kind = "PARTIAL_PAIRED_CLOSE"
	partial.CloseQtyRaw = 50000000
	prRaw, e := EncodeAtomicV3ExitPlan(partial)
	if e != nil {
		t.Fatal(e)
	}
	prProof := AtomicV3ExitProof{FirstSignature: sign("LONG", lk, prRaw), SecondSignature: sign("SHORT", sk, prRaw), PolicySignature: sign("POLICY", pk, prRaw), ClearingSignature: sign("CLEARING", ck, prRaw), MatchSignature: sign("MATCH", mk, prRaw), CheckpointManifest: cm, CheckpointSignature: proof.CheckpointSignature}
	if _, e := verifyAtomicV3ExitProof(pins, partial, prProof); e != nil {
		t.Fatal("synthetic independently signed partial", e)
	}
	partial.CloseQtyRaw++
	if _, e := verifyAtomicV3ExitProof(pins, partial, prProof); e == nil {
		t.Fatal("signed partial quantity mutation")
	}
	cancel := atomicV3ExitFixture()
	cancel.Kind = "CANCEL"
	cancel.Second = nil
	cancel.Clearing = nil
	cancel.PriceRaw = 0
	cancel.TradeID = ""
	cancel.MakerSide = ""
	cancel.MatchEvidenceRef = ""
	cancel.MatchEvidenceSHA256 = ""
	cancel.First.LotID = ""
	cancel.First.EntryNotionalRaw = 0
	cancel.First.InstructionRef = ""
	cancel.First.LimitRaw = 0
	raw, e = EncodeAtomicV3ExitPlan(cancel)
	if e != nil {
		t.Fatal(e)
	}
	cancelProof := AtomicV3ExitProof{FirstSignature: sign("OWNER", lk, raw), PolicySignature: sign("POLICY", pk, raw), CheckpointManifest: cm, CheckpointSignature: proof.CheckpointSignature}
	if _, e := verifyAtomicV3ExitProof(pins, cancel, cancelProof); e != nil {
		t.Fatal("synthetic cancel", e)
	}
	h = sha256.Sum256(raw)
	r = AtomicV3ExitReceipt{Version: 3, Kind: "CANCEL", ActionRef: cancel.ActionRef, EffectID: cancel.EffectID, PlanSHA256: hex.EncodeToString(h[:]), Status: "COMMITTED", WriterGeneration: cancel.WriterGeneration, DecisionUnix: cancel.ObservedUnix, QtyRaw: cancel.First.QtyRaw, CanceledOrderID: cancel.First.OrderID, CanceledVersion: cancel.First.Version + 1, CancelHeldReleased: 12000000}
	rraw, _ = json.Marshal(r)
	if _, e := decodeAtomicV3ExitReceipt(rraw, raw, cancel); e != nil {
		t.Fatal("synthetic cancel receipt", e)
	}
	r.CancelHeldReleased++
	rraw, _ = json.Marshal(r)
	if _, e := decodeAtomicV3ExitReceipt(rraw, raw, cancel); e == nil {
		t.Fatal("cancel receipt amount mutation")
	}
}

func TestAtomicV3ExitThreeSliceExactResidual(t *testing.T) {
	p := atomicV3ExitFixture()
	p.Kind = "PARTIAL_PAIRED_CLOSE"
	p.CloseQtyRaw = 100000000
	for _, l := range []*AtomicV3ExitLeg{&p.First, p.Second} {
		l.QtyRaw = 300000000
		l.EntryNotionalRaw = 300000001
		l.RiskRaw = 30000001
		l.FeeRaw = 6000001
	}
	p.PriceRaw = 10000000000
	p.First.LimitRaw = p.PriceRaw
	p.Second.LimitRaw = p.PriceRaw
	var basis, risk, fee int64
	for step := 0; step < 2; step++ {
		raw, e := EncodeAtomicV3ExitPlan(p)
		if e != nil {
			t.Fatal(e)
		}
		a, b, slice, ok := atomicV3ExitAllocatedLegs(p)
		if !ok || slice == nil || a.EntryNotionalRaw != 100000000 || a.RiskRaw != 10000000 || a.FeeRaw != 2000000 || b.EntryNotionalRaw != a.EntryNotionalRaw {
			t.Fatal("nonfinal floor", a, b, ok)
		}
		l, s, pr, su, ok := atomicV3WholeCloseMath(p)
		if !ok || l != 0 || s != 0 || pr != 50000000 || su != 0 {
			t.Fatal("partial atom conservation")
		}
		h := sha256.Sum256(raw)
		r := AtomicV3ExitReceipt{Version: 3, Kind: p.Kind, ActionRef: p.ActionRef, EffectID: p.EffectID, PlanSHA256: hex.EncodeToString(h[:]), Status: "COMMITTED", WriterGeneration: p.WriterGeneration, DecisionUnix: p.ObservedUnix, QtyRaw: p.CloseQtyRaw, LongLotID: p.First.LotID, ShortLotID: p.Second.LotID, TradeID: p.TradeID, LongPnLRaw: l, ShortPnLRaw: s, LongHeldReleased: a.RiskRaw + a.FeeRaw, ShortHeldReleased: b.RiskRaw + b.FeeRaw, PoolPrincipalAfter: pr, PoolSurplusAfter: su, PoolVersionAfter: p.Clearing.Version + 1, Slice: slice}
		rr, _ := json.Marshal(r)
		if _, e := decodeAtomicV3ExitReceipt(rr, raw, p); e != nil {
			t.Fatal("exact partial receipt", e)
		}
		r.Slice.Long.BasisAfter++
		rr, _ = json.Marshal(r)
		if _, e := decodeAtomicV3ExitReceipt(rr, raw, p); e == nil {
			t.Fatal("one atom partial residual mismatch")
		}
		r.Slice.Long.BasisAfter--
		basis += a.EntryNotionalRaw
		risk += a.RiskRaw
		fee += a.FeeRaw
		// Synthetic arithmetic-only successive remaining values, no actual database.
		for _, l := range []*AtomicV3ExitLeg{&p.First, p.Second} {
			l.QtyRaw -= a.QtyRaw
			l.EntryNotionalRaw -= a.EntryNotionalRaw
			l.RiskRaw -= a.RiskRaw
			l.FeeRaw -= a.FeeRaw
			l.Version++
		}
		p.Clearing.Version++
	}
	p.Kind = "WHOLE_PAIRED_CLOSE"
	p.CloseQtyRaw = 0
	raw, e := EncodeAtomicV3ExitPlan(p)
	if e != nil {
		t.Fatal(e)
	}
	if strings.Contains(string(raw), "closeQtyRaw") {
		t.Fatal("existing canonical whole shape changed")
	}
	a, b, slice, ok := atomicV3ExitAllocatedLegs(p)
	if !ok || slice != nil || a.EntryNotionalRaw != 100000001 || a.RiskRaw != 10000001 || a.FeeRaw != 2000001 || b.EntryNotionalRaw != a.EntryNotionalRaw {
		t.Fatal("exact final residual", a, b)
	}
	l, s, pr, su, ok := atomicV3WholeCloseMath(p)
	if !ok || l != -1 || s != 1 || pr != 50000000 || su != 0 || basis+a.EntryNotionalRaw != 300000001 || risk+a.RiskRaw != 30000001 || fee+a.FeeRaw != 6000001 {
		t.Fatal("final atom conservation")
	}
	p.Kind = "PARTIAL_PAIRED_CLOSE"
	p.CloseQtyRaw = 100000000
	if _, e := EncodeAtomicV3ExitPlan(p); e == nil {
		t.Fatal("final must consume exact whole residual")
	}
	p.CloseQtyRaw = 1
	if _, e := EncodeAtomicV3ExitPlan(p); e == nil {
		t.Fatal("invalid zero released risk")
	}
}
