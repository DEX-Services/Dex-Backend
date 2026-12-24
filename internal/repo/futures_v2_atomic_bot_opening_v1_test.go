package repo

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"strings"
	"testing"
	"time"
)

func TestAtomicV3BotAdditionalSyntheticGrantProof(t *testing.T) {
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
	v, e := verifyAtomicV3Proof(pins, p, proof)
	if e != nil {
		t.Fatal(e)
	}
	botPub, botKey := gen('b')
	bot, ok := cloneAtomicV3BotPin(pins, AtomicV3BotIssuerPin{Ref: "fixture-independent-bot-signer", KeyRef: "fixture-bot-key", Role: w.OpeningGrantIssuerRoleV1, PublicKey: botPub})
	if !ok {
		t.Fatal("distinct synthetic bot pin refused")
	}
	if _, ok := cloneAtomicV3BotPin(pins, AtomicV3BotIssuerPin{Ref: "fixture-bot", KeyRef: "fixture-bot-key", Role: w.OpeningGrantIssuerRoleV1, PublicKey: owner}); ok {
		t.Fatal("owner key conflated with bot issuer")
	}
	id := StandardV2WriteIdentity{OrderMode: StandardV3AtomicOrderMode, ReleaseRef: p.Intent.ReleaseRef, ReleaseEpoch: p.Intent.ReleaseEpoch, Symbol: p.Intent.Symbol, WriterID: p.WriterID, Generation: p.WriterGeneration, LeaseToken: "synthetic-token"}
	lease := sha256.Sum256([]byte(id.LeaseToken))
	ph := sha256.Sum256(v.raw)
	binding := AtomicV3BotBinding{BotID: "fixture-bot", OwnerID: p.Intent.OwnerID, BotSpecSHA256: hash("e"), BotPlanID: hash("f")}
	g := w.OpeningGrantV1{Version: 1, Purpose: w.OpeningGrantPurposeV1, GrantRef: "fixture-grant", Nonce: "fixture-nonce", IssuerRef: bot.Ref, IssuerKeyRef: bot.KeyRef, IssuerRole: bot.Role,
		BotID: binding.BotID, OwnerID: binding.OwnerID, BotSpecSHA256: binding.BotSpecSHA256, BotPlanID: binding.BotPlanID, ClientID: p.Intent.ClientID, OrderID: p.Intent.OrderID,
		Symbol: p.Intent.Symbol, ReleaseRef: p.Intent.ReleaseRef, ReleaseEpoch: p.Intent.ReleaseEpoch, WriterID: p.WriterID, WriterGeneration: p.WriterGeneration, WriterLeaseSHA256: hex.EncodeToString(lease[:]),
		SourceHeadSHA256: p.SourceHeadSHA256, BookHeadSHA256: p.BookHeadSHA256, BookSequence: p.BookSequence, CheckpointRef: p.CheckpointRef, CheckpointSequence: p.CheckpointSequence,
		IntentSHA256: p.IntentSHA256, PlanSHA256: hex.EncodeToString(ph[:]), IssuedUnix: 101, ExpiresUnix: 119}
	signed := func(g w.OpeningGrantV1, key ed25519.PrivateKey) AtomicV3BotGrantProof {
		raw, err := w.EncodeOpeningGrantV1(g)
		if err != nil {
			t.Fatal(err)
		}
		return AtomicV3BotGrantProof{GrantBytes: raw, Signature: ed25519.Sign(key, append([]byte(w.OpeningGrantDomainV1), raw...))}
	}
	grant := signed(g, botKey)
	now := time.Unix(105, 0)
	if got, err := verifyAtomicV3BotGrant(bot, binding, id, v, grant, now); err != nil || string(got.raw) != string(grant.GrantBytes) {
		t.Fatal("valid additional synthetic grant mismatch", err)
	}
	if _, err := verifyAtomicV3BotGrant(bot, binding, id, v, signed(g, okey), now); err == nil {
		t.Fatal("owner signature substituted for bot issuer")
	}
	bad := binding
	bad.BotID = "fixture-other-bot"
	if _, err := verifyAtomicV3BotGrant(bot, bad, id, v, grant, now); err == nil {
		t.Fatal("different admitted bot binding accepted")
	}
	badID := id
	badID.LeaseToken = "other-lease"
	if _, err := verifyAtomicV3BotGrant(bot, binding, badID, v, grant, now); err == nil {
		t.Fatal("wrong lease accepted")
	}
	if _, err := verifyAtomicV3BotGrant(bot, binding, id, v, grant, time.Unix(119, 0)); err == nil {
		t.Fatal("expired grant accepted")
	}
	changed := g
	changed.PlanSHA256 = hash("a")
	if _, err := verifyAtomicV3BotGrant(bot, binding, id, v, signed(changed, botKey), now); err == nil {
		t.Fatal("valid signature over wrong plan accepted")
	}
	changed = g
	changed.SourceHeadSHA256 = hash("a")
	if _, err := verifyAtomicV3BotGrant(bot, binding, id, v, signed(changed, botKey), now); err == nil {
		t.Fatal("wrong original source head accepted")
	}
	// Independently valid bot signature cannot replace the required owner/maker/policy proof.
	badOwner := proof
	badOwner.OwnerSignature = grant.Signature
	if _, err := verifyAtomicV3Proof(pins, p, badOwner); err == nil {
		t.Fatal("bot grant replaced owner proof")
	}
}
