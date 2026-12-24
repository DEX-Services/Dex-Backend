package repo

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"strings"
	"testing"
)

func TestBI2XAtomicNativeV4IndependentSyntheticProof(t *testing.T) {
	gen := func(b byte) (ed25519.PublicKey, ed25519.PrivateKey) {
		k := ed25519.NewKeyFromSeed([]byte(strings.Repeat(string(b), ed25519.SeedSize)))
		return k.Public().(ed25519.PublicKey), k
	}
	owner, okey := gen('o')
	policy, pkey := gen('p')
	maker, mkey := gen('m')
	checkpoint, ckey := gen('c')
	mark, zkey := gen('z')
	reader, rkey := gen('r')
	h := strings.Repeat("a", 64)
	pins, ok := cloneBI2XAtomicPinsV4(BI2XAtomicSignerPinsV4{Plan: AtomicV3SignerPins{Owners: map[string]AtomicV3SignerPin{"fixture-owner": {Ref: "fixture-owner-signer", PublicKey: owner}, "fixture-maker": {Ref: "fixture-maker-signer", PublicKey: maker}},
		Policy: AtomicV3SignerPin{Ref: "fixture-policy-signer", PublicKey: policy}, Checkpoint: AtomicV3SignerPin{Ref: "fixture-checkpoint-signer", PublicKey: checkpoint}}, Mark: AtomicV3SignerPin{Ref: "fixture-mark-signer", PublicKey: mark}, ReaderIssuer: AtomicV3SignerPin{Ref: "fixture-reader-issuer", PublicKey: reader}, MarkHostRef: "fixture-host", ReaderPolicySHA256: h})
	if !ok {
		t.Fatal("distinct synthetic role pins")
	}
	x := w.OwnerModePlanV3{Version: 4, PlanRef: "fixture-plan", ApprovalRef: "fixture-approval", ApprovalSHA256: h, WriterID: "fixture-writer", WriterGeneration: 7,
		CheckpointRef: "fixture-checkpoint", CheckpointSequence: 4, SourceHeadSHA256: h, BookHeadSHA256: h, BookSequence: 6, ObservedUnix: 1700000000, ExpiresUnix: 1700000003, MatchableQtyRaw: 3,
		Intent: w.OwnerModeIntentV3{Version: 4, Symbol: "BI2X-BI2XUSD", ReleaseRef: "fixture-release", ReleaseEpoch: 9, OwnerID: "fixture-owner", ClientID: "fixture-client", IntentRef: "fixture-intent", PolicyRef: "fixture-policy",
			PolicySHA256: h, CustodyRef: "fixture-custody", CustodyVersion: 2, CustodySHA256: h, Side: "LONG", OrderType: "LIMIT", TimeInForce: "IOC", MarginMode: "ISOLATED", QtyRaw: 5, Leverage: 10, LimitPriceRaw: 100,
			MaxPriceRaw: 100, NotBeforeUnix: 1699999999, ExpiresUnix: 1700000004},
		Reserve: &w.OwnerModeEffectV3{EffectID: "fixture-reserve", CommandSHA256: h}, Fills: []w.OwnerModeFillV3{{MakerOrderID: "fixture-maker-order", MakerOwnerID: "fixture-maker", MakerOrderVersion: 2,
			MakerCustodyVersion: 3, MakerCustodySHA256: h, MakerPolicySHA256: h, MakerSide: "SHORT", MakerAvailableQtyRaw: 3, TradeID: "fixture-trade", EvidenceID: "fixture-evidence", EvidenceSHA256: h,
			Effect: w.OwnerModeEffectV3{EffectID: "fixture-fill", CommandSHA256: h}, PriceRaw: 99, QtyRaw: 3}}, Remainder: &w.OwnerModeEffectV3{EffectID: "fixture-remainder", CommandSHA256: h}}
	x.Intent.OrderID = w.OwnerModeOrderIDV3(x.Intent.Symbol, x.Intent.ReleaseRef, x.Intent.OwnerID, x.Intent.ClientID)
	var e error
	x.IntentSHA256, e = w.BI2XAtomicIntentDigestV1(x.Intent)
	if e != nil {
		t.Fatal(e)
	}
	m := w.BI2XAtomicNativeMarkV1{Version: 1, CustodyLane: w.BI2XAtomicCustodyLaneV1, Symbol: x.Intent.Symbol, Asset: "BI2X", Quote: "BI2XUSD", RedisKey: "v2mark:BI2X", Source: "bitdxfeed:BI2X",
		HostRef: "fixture-host", ReleaseRef: x.Intent.ReleaseRef, ReleaseEpoch: x.Intent.ReleaseEpoch, WriterID: x.WriterID, WriterGeneration: x.WriterGeneration, CheckpointRef: x.CheckpointRef,
		SourceSequence: x.CheckpointSequence, BookSequence: x.BookSequence, SourceHeadSHA256: h, BookHeadSHA256: h, PriceRaw: 100, OriginalTimestampMillis: 1700000000000, ReadAtMillis: 1700000000100, ExpiresMillis: 1700000003900,
		RawFrameSHA256: h, ReaderPolicySHA256: h, ReaderLeaseGeneration: 1, ReaderLeaseStartMillis: 1699999999000, ReaderLeaseEndMillis: 1700000010000, MarkSignerRef: "fixture-mark-signer"}
	msg, e := w.BI2XAtomicMarkSignBytesV1(m)
	if e != nil {
		t.Fatal(e)
	}
	hs := sha256.Sum256(msg)
	plan := w.BI2XAtomicPlanV1{Version: 1, CustodyLane: w.BI2XAtomicCustodyLaneV1, Plan: x, Mark: m, MarkSHA256: hex.EncodeToString(hs[:]), MarkSignature: ed25519.Sign(zkey, msg)}
	raw, e := w.EncodeBI2XAtomicPlanV1(plan)
	if e != nil {
		t.Fatal(e)
	}
	cm, e := json.Marshal(BI2XAtomicCheckpointManifestV4{Version: 4, CustodyLane: w.BI2XAtomicCustodyLaneV1, CheckpointRef: x.CheckpointRef, ReleaseRef: x.Intent.ReleaseRef, ReleaseEpoch: x.Intent.ReleaseEpoch,
		Symbol: x.Intent.Symbol, WriterID: x.WriterID, WriterGeneration: x.WriterGeneration, SourceSequence: x.CheckpointSequence, BookSequence: x.BookSequence, SourceSHA256: h, BookSHA256: h, ObservedUnix: x.ObservedUnix, ExpiresUnix: x.ExpiresUnix})
	if e != nil {
		t.Fatal(e)
	}
	claims, e := json.Marshal(bi2xReaderLeaseClaimsV4{Version: 1, Role: "BI2X_MARK_READER", HostRef: m.HostRef, ReleaseRef: m.ReleaseRef, PolicySHA256: m.ReaderPolicySHA256, Generation: m.ReaderLeaseGeneration, NotBeforeUnixMS: m.ReaderLeaseStartMillis, ExpiresUnixMS: m.ReaderLeaseEndMillis, Status: "active"})
	if e != nil {
		t.Fatal(e)
	}
	lease, e := json.Marshal(bi2xReaderLeaseEnvelopeV4{Claims: claims, Signature: ed25519.Sign(rkey, append([]byte("BITDX_BI2X_STANDING_MARK_LEASE_V1\n"), claims...))})
	if e != nil {
		t.Fatal(e)
	}
	proof := BI2XAtomicPlanProofV4{ReaderLeaseBytes: lease, AtomicV3PlanProof: AtomicV3PlanProof{OwnerSignature: ed25519.Sign(okey, append([]byte(w.BI2XAtomicOwnerDomainV1), raw...)), PolicySignature: ed25519.Sign(pkey, append([]byte(w.BI2XAtomicPolicyDomainV1), raw...)),
		CheckpointManifest: cm, CheckpointSignature: ed25519.Sign(ckey, append([]byte(w.BI2XAtomicCheckpointDomainV1), cm...)),
		Makers: []AtomicV3MakerConsent{{EffectID: "fixture-fill", Signature: ed25519.Sign(mkey, append([]byte(w.BI2XAtomicMakerDomainV1+"fixture-fill\nfixture-maker\n"), raw...))}}}}
	// Test only original typed historical commitment validation; no real live
	// standing observation, native current mark, key custody or actual approval.
	v, e := verifyBI2XAtomicProofV4(pins, plan, proof)
	if e != nil || string(v.raw) != string(raw) {
		t.Fatal("exact marked proof", e)
	}
	bad := proof
	bad.OwnerSignature = ed25519.Sign(okey, append([]byte("BITDX_FUTURES_V3_OWNER_PLAN_V1\n"), raw...))
	if _, e := verifyBI2XAtomicProofV4(pins, plan, bad); e == nil {
		t.Fatal("old stock domain accepted")
	}
	bad = proof
	bad.Makers = nil
	if _, e := verifyBI2XAtomicProofV4(pins, plan, bad); e == nil {
		t.Fatal("missing maker consent")
	}
	bad = proof
	bad.ReaderLeaseBytes = nil
	if _, e := verifyBI2XAtomicProofV4(pins, plan, bad); e == nil {
		t.Fatal("missing independently signed reader lease")
	}
	wrongPins := pins
	wrongPins.ReaderIssuer.PublicKey = mark
	if _, e := verifyBI2XAtomicProofV4(wrongPins, plan, proof); e == nil {
		t.Fatal("wrong reader issuer")
	}
	wrongPins = pins
	wrongPins.ReaderPolicySHA256 = strings.Repeat("b", 64)
	if _, e := verifyBI2XAtomicProofV4(wrongPins, plan, proof); e == nil {
		t.Fatal("wrong independently expected reader policy")
	}
	wrongPins = pins
	wrongPins.Mark = wrongPins.Plan.Policy
	if _, ok := cloneBI2XAtomicPinsV4(wrongPins); ok {
		t.Fatal("same mark/policy key")
	}
}
