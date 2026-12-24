package repo

import (
	"crypto/ed25519"
	"encoding/json"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"strings"
	"testing"
)

func TestAtomicV3IndependentSyntheticPlanProof(t *testing.T) {
	// Unit-only disposable signing fixtures; no real keys, role or funding.
	gen := func(b byte) (ed25519.PublicKey, ed25519.PrivateKey) {
		k := ed25519.NewKeyFromSeed([]byte(strings.Repeat(string(b), ed25519.SeedSize)))
		return k.Public().(ed25519.PublicKey), k
	}
	owner, okey := gen('o')
	policy, pkey := gen('p')
	maker, mkey := gen('m')
	checkpoint, ckey := gen('c')
	pins, ok := cloneAtomicV3Pins(AtomicV3SignerPins{Owners: map[string]AtomicV3SignerPin{
		"fixture-owner": {Ref: "fixture-owner-signer", PublicKey: owner}, "fixture-maker": {Ref: "fixture-maker-signer", PublicKey: maker}},
		Policy: AtomicV3SignerPin{Ref: "fixture-policy-signer", PublicKey: policy}, Checkpoint: AtomicV3SignerPin{Ref: "fixture-checkpoint-signer", PublicKey: checkpoint}})
	if !ok {
		t.Fatal("synthetic unique pins")
	}
	hash := func(s string) string { return strings.Repeat(s, 64) }
	p := w.OwnerModePlanV3{
		Version: 3, PlanRef: "fixture-plan", ApprovalRef: "fixture-approval", ApprovalSHA256: hash("a"), WriterID: "fixture-writer", WriterGeneration: 7,
		CheckpointRef: "fixture-checkpoint", CheckpointSequence: 4, SourceHeadSHA256: hash("b"), BookHeadSHA256: hash("c"), BookSequence: 6,
		ObservedUnix: 100, ExpiresUnix: 120, MatchableQtyRaw: 3,
		Intent: w.OwnerModeIntentV3{Version: 3, Symbol: "BTC-BI2XUSD", ReleaseRef: "fixture-release", ReleaseEpoch: 9, OwnerID: "fixture-owner", ClientID: "fixture-client",
			IntentRef: "fixture-intent", PolicyRef: "fixture-policy", PolicySHA256: hash("a"), CustodyRef: "fixture-custody", CustodyVersion: 2, CustodySHA256: hash("b"),
			Side: "LONG", OrderType: "LIMIT", TimeInForce: "IOC", MarginMode: "ISOLATED", QtyRaw: 5, Leverage: 10, LimitPriceRaw: 100, MaxPriceRaw: 100, NotBeforeUnix: 99, ExpiresUnix: 130},
		Reserve: &w.OwnerModeEffectV3{EffectID: "fixture-reserve", CommandSHA256: hash("d")},
		Fills: []w.OwnerModeFillV3{{MakerOrderID: "fixture-maker-order", MakerOwnerID: "fixture-maker", MakerOrderVersion: 2, MakerCustodyVersion: 3,
			MakerCustodySHA256: hash("a"), MakerPolicySHA256: hash("b"), MakerSide: "SHORT", MakerAvailableQtyRaw: 3, TradeID: "fixture-trade", EvidenceID: "fixture-evidence",
			EvidenceSHA256: hash("c"), Effect: w.OwnerModeEffectV3{EffectID: "fixture-fill", CommandSHA256: hash("d")}, PriceRaw: 99, QtyRaw: 3}},
		Remainder: &w.OwnerModeEffectV3{EffectID: "fixture-remainder", CommandSHA256: hash("d")},
	}
	p.Intent.OrderID = w.OwnerModeOrderIDV3(p.Intent.Symbol, p.Intent.ReleaseRef, p.Intent.OwnerID, p.Intent.ClientID)
	var e error
	p.IntentSHA256, e = w.OwnerModeIntentDigestV3(p.Intent)
	if e != nil {
		t.Fatal(e)
	}
	raw, e := w.EncodeOwnerModePlanV3(p)
	if e != nil {
		t.Fatal(e)
	}
	manifest, e := json.Marshal(AtomicV3CheckpointManifest{Version: 3, CheckpointRef: p.CheckpointRef, ReleaseRef: p.Intent.ReleaseRef, ReleaseEpoch: p.Intent.ReleaseEpoch, Symbol: p.Intent.Symbol, WriterID: p.WriterID, WriterGeneration: p.WriterGeneration, SourceSequence: p.CheckpointSequence, BookSequence: p.BookSequence, SourceSHA256: p.SourceHeadSHA256, BookSHA256: p.BookHeadSHA256, ObservedUnix: p.ObservedUnix, ExpiresUnix: p.ExpiresUnix})
	if e != nil {
		t.Fatal(e)
	}
	proof := AtomicV3PlanProof{
		CheckpointManifest: manifest, CheckpointSignature: ed25519.Sign(ckey, append([]byte("BITDX_FUTURES_V3_CHECKPOINT_V1\n"), manifest...)),
		OwnerSignature:  ed25519.Sign(okey, append([]byte("BITDX_FUTURES_V3_OWNER_PLAN_V1\n"), raw...)),
		PolicySignature: ed25519.Sign(pkey, append([]byte("BITDX_FUTURES_V3_POLICY_PLAN_V1\n"), raw...)),
		Makers:          []AtomicV3MakerConsent{{EffectID: "fixture-fill", Signature: ed25519.Sign(mkey, append([]byte("BITDX_FUTURES_V3_MAKER_PLAN_V1\nfixture-fill\nfixture-maker\n"), raw...))}}}
	if v, e := verifyAtomicV3Proof(pins, p, proof); e != nil || string(v.raw) != string(raw) {
		t.Fatal("exact signed fixture refused", e)
	}
	bad := proof
	bad.OwnerSignature = proof.PolicySignature
	if _, e := verifyAtomicV3Proof(pins, p, bad); e == nil {
		t.Fatal("role interchange")
	}
	bad = proof
	bad.Makers = nil
	if _, e := verifyAtomicV3Proof(pins, p, bad); e == nil {
		t.Fatal("missing maker")
	}
	bad = proof
	bad.Makers = []AtomicV3MakerConsent{{EffectID: "another-effect", Signature: proof.Makers[0].Signature}}
	if _, e := verifyAtomicV3Proof(pins, p, bad); e == nil {
		t.Fatal("wrong maker binding")
	}
	bad = proof
	bad.Makers = []AtomicV3MakerConsent{{EffectID: "fixture-fill", Signature: proof.OwnerSignature}}
	if _, e := verifyAtomicV3Proof(pins, p, bad); e == nil {
		t.Fatal("wrong maker signer")
	}
	bad = proof
	bad.CheckpointSignature = proof.OwnerSignature
	if _, e := verifyAtomicV3Proof(pins, p, bad); e == nil {
		t.Fatal("wrong checkpoint signer")
	}
	bad = proof
	bad.CheckpointManifest = append([]byte(nil), manifest...)
	bad.CheckpointManifest = append(bad.CheckpointManifest, ' ')
	if _, e := verifyAtomicV3Proof(pins, p, bad); e == nil {
		t.Fatal("noncanonical checkpoint")
	}
	p.ApprovalRef = "another-approval"
	if _, e := verifyAtomicV3Proof(pins, p, proof); e == nil {
		t.Fatal("changed plan")
	}
	if _, ok := cloneAtomicV3Pins(AtomicV3SignerPins{Owners: map[string]AtomicV3SignerPin{"fixture-owner": {Ref: "fixture-owner", PublicKey: owner}}, Policy: AtomicV3SignerPin{Ref: "policy", PublicKey: owner}, Checkpoint: AtomicV3SignerPin{Ref: "checkpoint", PublicKey: checkpoint}}); ok {
		t.Fatal("shared role keys")
	}
	if _, ok := cloneAtomicV3Pins(AtomicV3SignerPins{Owners: map[string]AtomicV3SignerPin{"fixture-owner": {Ref: "fixture-owner", PublicKey: owner}}, Policy: AtomicV3SignerPin{Ref: "policy", PublicKey: policy}, Checkpoint: AtomicV3SignerPin{Ref: "checkpoint", PublicKey: make([]byte, ed25519.PublicKeySize)}}); ok {
		t.Fatal("zero checkpoint key")
	}
}
