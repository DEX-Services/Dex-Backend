package repo

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"strings"
	"testing"
)

func TestFeeAtomicV1DistinctCheckpointAndPlanProofSynthetic(t *testing.T) {
	key := func(n byte) ed25519.PrivateKey { return ed25519.NewKeyFromSeed(bytes.Repeat([]byte{n}, 32)) }
	pk, okey, ckey := key(1), key(2), key(3)
	pin := func(ref string, k ed25519.PrivateKey) AtomicV3SignerPin {
		return AtomicV3SignerPin{Ref: ref, PublicKey: k.Public().(ed25519.PublicKey)}
	}
	pins, ok := cloneAtomicV3Pins(AtomicV3SignerPins{Owners: map[string]AtomicV3SignerPin{"fixture-owner": pin("owner", okey)}, Policy: pin("policy", pk), Checkpoint: pin("checkpoint", ckey)})
	if !ok {
		t.Fatal("fixture pins")
	}
	h := func(c string) string { return strings.Repeat(c, 64) }
	digest := func(b []byte) string { x := sha256.Sum256(b); return hex.EncodeToString(x[:]) }
	// Post-only crossing refusal (no monetary effects) still needs original
	// fee policy and exact separate fee checkpoint/outer signature.
	i := w.OwnerModeIntentV3{Version: 3, Symbol: "BTC-BI2XUSD", ReleaseRef: "fixture-release", ReleaseEpoch: 1, OwnerID: "fixture-owner", ClientID: "client", IntentRef: "intent", PolicyRef: "policy", PolicySHA256: h("a"), CustodyRef: "custody", CustodyVersion: 1, CustodySHA256: h("b"), Side: "LONG", OrderType: "LIMIT", TimeInForce: "GTC", MarginMode: "ISOLATED", QtyRaw: 100000000, Leverage: 10, LimitPriceRaw: 10000000000, MaxPriceRaw: 10000000000, PostOnly: true, NotBeforeUnix: 99, ExpiresUnix: 130}
	i.OrderID = w.OwnerModeOrderIDV3(i.Symbol, i.ReleaseRef, i.OwnerID, i.ClientID)
	di, e := w.OwnerModeIntentDigestV3(i)
	if e != nil {
		t.Fatal(e)
	}
	p := w.OwnerModePlanV3{Version: 3, PlanRef: "plan", Intent: i, IntentSHA256: di, ApprovalRef: "approval", ApprovalSHA256: h("c"), WriterID: "writer", WriterGeneration: 1, CheckpointRef: "checkpoint", CheckpointSequence: 1, SourceHeadSHA256: h("d"), BookHeadSHA256: h("e"), BookSequence: 1, ObservedUnix: 100, ExpiresUnix: 120, BestOpposingPriceRaw: 10000000000, RefusalReason: "POST_ONLY_CROSS", Fills: []w.OwnerModeFillV3{}}
	inner, e := w.EncodeOwnerModePlanV3(p)
	if e != nil {
		t.Fatal(e)
	}
	terms := w.OwnerFeeTermsV1{Version: 1, Lane: w.OwnerFeeLaneV1, ReleaseRef: i.ReleaseRef, ReleaseEpoch: i.ReleaseEpoch, Symbol: i.Symbol, OwnerID: i.OwnerID, PolicyRef: i.PolicyRef, PolicySHA256: i.PolicySHA256,
		ConfigurationRef: "config", ConfigurationSHA256: h("a"), GlobalMakerRateRaw8: 45000, GlobalTakerRateRaw8: 45000, AccountClass: "NORMAL", AccountClassRef: "class", AccountClassSHA256: h("b"), DiscountRef: "discount", DiscountSHA256: h("c"),
		ReferralRef: "no-referral", ReferralSHA256: h("d"), Treasury: w.OwnerFeeRecipientV1{RecipientID: "treasury", CustodyRef: "treasury-custody", CustodyVersion: 1, CustodySHA256: h("e"), ApprovalRef: "recipient-approval", ApprovalSHA256: h("f")}, ObservedUnix: 99, ExpiresUnix: 130}
	tr, e := w.EncodeOwnerFeeTermsV1(terms)
	if e != nil {
		t.Fatal(e)
	}
	fee := w.OwnerFeePlanV1{Version: 1, Lane: w.OwnerFeeLaneV1, InnerPlan: inner, InnerPlanSHA256: digest(inner), TakerTerms: tr, TakerTermsSHA256: digest(tr), Fills: []w.OwnerFeeFillV1{}}
	outer, e := w.EncodeOwnerFeePlanV1(fee)
	if e != nil {
		t.Fatal(e)
	}
	cm, e := json.Marshal(w.OwnerFeeCheckpointManifestV5{Version: 5, Lane: w.OwnerFeeLaneV1, CheckpointRef: p.CheckpointRef, ReleaseRef: i.ReleaseRef, ReleaseEpoch: i.ReleaseEpoch, Symbol: i.Symbol, WriterID: p.WriterID, WriterGeneration: p.WriterGeneration, SourceSequence: p.CheckpointSequence, BookSequence: p.BookSequence, SourceSHA256: p.SourceHeadSHA256, BookSHA256: p.BookHeadSHA256, ObservedUnix: 100, ExpiresUnix: 120})
	if e != nil {
		t.Fatal(e)
	}
	sign := func(k ed25519.PrivateKey, domain string, raw []byte) []byte {
		return ed25519.Sign(k, append([]byte(domain), raw...))
	}
	proof := FeeAtomicPlanProofV1{Inner: AtomicV3PlanProof{OwnerSignature: sign(okey, "BITDX_FUTURES_V3_OWNER_PLAN_V1\n", inner), PolicySignature: sign(pk, "BITDX_FUTURES_V3_POLICY_PLAN_V1\n", inner), CheckpointManifest: cm, CheckpointSignature: sign(ckey, w.OwnerFeeCheckpointDomainV5, cm), Makers: []AtomicV3MakerConsent{}}, Outer: w.OwnerFeePlanProofV1{OwnerSignature: sign(okey, w.OwnerFeeOwnerDomainV1, outer), PolicySignature: sign(pk, w.OwnerFeePlanDomainV1, outer), TakerTermsSignature: sign(pk, w.OwnerFeeTermsDomainV1, tr), Makers: []w.OwnerFeeMakerProofV1{}}}
	v, e := verifyFeeAtomicProofV1(pins, outer, proof, 110)
	if e != nil || !bytes.Equal(v.outerRaw, outer) {
		t.Fatal("exact separate synthetic proof", e)
	}
	bad := proof
	bad.Inner.CheckpointSignature = sign(ckey, "BITDX_FUTURES_V3_CHECKPOINT_V1\n", cm)
	if _, e = verifyFeeAtomicProofV1(pins, outer, bad, 110); e == nil {
		t.Fatal("zero mode checkpoint accepted")
	}
	if _, e = verifyFeeAtomicProofV1(pins, outer, proof, 120); e == nil {
		t.Fatal("expired fee plan accepted")
	}
	out, e := json.Marshal(w.OwnerFeeOutcomeV1{Version: 1, Lane: w.OwnerFeeLaneV1, OuterPlanSHA256: digest(outer), InnerPlanSHA256: digest(inner), Outcome: "REFUSED", RefusalReason: p.RefusalReason, DecisionUnix: 110, WriterGeneration: 1, Fills: []w.OwnerFeeOriginalV1{}, DecisionEvidenceSHA256: h("a")})
	if e != nil {
		t.Fatal(e)
	}
	if _, e = w.DecodeOwnerFeeOutcomeV1(out, outer); e != nil {
		t.Fatal("exact no effect outcome", e)
	}
	if _, e = w.DecodeOwnerFeeOutcomeV1(bytes.Replace(out, []byte(`"filledRaw":0`), []byte(`"filledRaw":1`), 1), outer); e == nil {
		t.Fatal("false fill refusal")
	}
}
