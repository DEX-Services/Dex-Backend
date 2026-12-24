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

func TestAtomicV3BotCancelAdditionalSyntheticGrant(t *testing.T) {
	// Test-only keys and typed fixture; no real authority, order or DB.
	gen := func(b byte) (ed25519.PublicKey, ed25519.PrivateKey) {
		k := ed25519.NewKeyFromSeed([]byte(strings.Repeat(string(b), ed25519.SeedSize)))
		return k.Public().(ed25519.PublicKey), k
	}
	owner, okey := gen('o')
	policy, pkey := gen('p')
	checkpoint, ckey := gen('c')
	opening, _ := gen('b')
	stop, skey := gen('s')
	p := atomicV3ExitFixture()
	p.Kind = "CANCEL"
	p.Second = nil
	p.Clearing = nil
	p.PriceRaw = 0
	p.TradeID = ""
	p.MakerSide = ""
	p.MatchEvidenceRef = ""
	p.MatchEvidenceSHA256 = ""
	p.First.LotID = ""
	p.First.EntryNotionalRaw = 0
	p.First.InstructionRef = ""
	p.First.LimitRaw = 0
	client := "fixture-client"
	p.First.OrderID = w.OwnerModeOrderIDV3(p.Symbol, p.ReleaseRef, p.First.OwnerID, client)
	pins, ok := cloneAtomicV3ExitPins(AtomicV3ExitPins{Plan: AtomicV3SignerPins{Owners: map[string]AtomicV3SignerPin{p.First.OwnerID: {Ref: "fixture-owner", PublicKey: owner}}, Policy: AtomicV3SignerPin{Ref: "fixture-policy", PublicKey: policy}, Checkpoint: AtomicV3SignerPin{Ref: "fixture-checkpoint", PublicKey: checkpoint}}})
	if !ok {
		t.Fatal("synthetic role pins")
	}
	op := AtomicV3BotIssuerPin{Ref: "fixture-bot-issuer", KeyRef: "fixture-opening-key", Role: w.OpeningGrantIssuerRoleV1, PublicKey: opening}
	stopPin := AtomicV3BotCancelIssuerPin{Ref: "fixture-bot-issuer", KeyRef: "fixture-stop-key", Role: w.CancelGrantIssuerRoleV1, PublicKey: stop}
	pin, ok := cloneAtomicV3BotCancelPin(pins, op, stopPin)
	if !ok {
		t.Fatal("distinct synthetic cancel issuer refused")
	}
	wrong := stopPin
	wrong.PublicKey = opening
	if _, ok := cloneAtomicV3BotCancelPin(pins, op, wrong); ok {
		t.Fatal("opening key reused for stop")
	}
	raw, err := EncodeAtomicV3ExitPlan(p)
	if err != nil {
		t.Fatal(err)
	}
	cm, err := json.Marshal(AtomicV3CheckpointManifest{Version: 3, CheckpointRef: p.CheckpointRef, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch, Symbol: p.Symbol,
		WriterID: p.WriterID, WriterGeneration: p.WriterGeneration, SourceSequence: p.SourceSequence, BookSequence: p.BookSequence, SourceSHA256: p.SourceSHA256, BookSHA256: p.BookSHA256,
		ObservedUnix: p.ObservedUnix, ExpiresUnix: p.ExpiresUnix})
	if err != nil {
		t.Fatal(err)
	}
	proof := AtomicV3ExitProof{FirstSignature: ed25519.Sign(okey, append([]byte("BITDX_FUTURES_V3_EXIT_V1/OWNER\n"), raw...)),
		PolicySignature: ed25519.Sign(pkey, append([]byte("BITDX_FUTURES_V3_EXIT_V1/POLICY\n"), raw...)), CheckpointManifest: cm,
		CheckpointSignature: ed25519.Sign(ckey, append([]byte("BITDX_FUTURES_V3_CHECKPOINT_V1\n"), cm...))}
	v, err := verifyAtomicV3ExitProof(pins, p, proof)
	if err != nil {
		t.Fatal(err)
	}
	hash := func(v string) string { return strings.Repeat(v, 64) }
	id := StandardV2WriteIdentity{OrderMode: StandardV3AtomicExitMode, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch, Symbol: p.Symbol, WriterID: p.WriterID, Generation: p.WriterGeneration, LeaseToken: "synthetic-token"}
	lease, ph := sha256.Sum256([]byte(id.LeaseToken)), sha256.Sum256(raw)
	binding := AtomicV3BotCancelBinding{Bot: AtomicV3BotBinding{BotID: "fixture-bot", OwnerID: p.First.OwnerID, BotSpecSHA256: hash("a"), BotPlanID: hash("b")},
		ClientID: client, OrderID: p.First.OrderID, OpeningIntentSHA256: hash("c"), OpeningPlanSHA256: hash("d"), OpeningGrantSHA256: hash("e"), OpeningOutcomeSHA256: hash("f")}
	g := w.CancelGrantV1{Version: 1, Purpose: w.CancelGrantPurposeV1, GrantRef: "fixture-cancel", Nonce: "fixture-cancel-nonce", IssuerRef: pin.Ref, IssuerKeyRef: pin.KeyRef, IssuerRole: pin.Role,
		BotID: binding.Bot.BotID, OwnerID: binding.Bot.OwnerID, BotSpecSHA256: binding.Bot.BotSpecSHA256, BotPlanID: binding.Bot.BotPlanID, ClientID: binding.ClientID, OrderID: binding.OrderID,
		Symbol: p.Symbol, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch, OpeningIntentSHA256: binding.OpeningIntentSHA256, OpeningPlanSHA256: binding.OpeningPlanSHA256,
		OpeningGrantSHA256: binding.OpeningGrantSHA256, OpeningOutcomeSHA256: binding.OpeningOutcomeSHA256, ExitActionRef: p.ActionRef, ExitEffectID: p.EffectID, ExitPlanSHA256: hex.EncodeToString(ph[:]),
		ExpectedOrderVersion: p.First.Version, RemainingQtyRaw: p.First.QtyRaw, RemainingRiskRaw: p.First.RiskRaw, RemainingFeeRaw: p.First.FeeRaw, WriterID: p.WriterID, WriterGeneration: p.WriterGeneration,
		WriterLeaseSHA256: hex.EncodeToString(lease[:]), SourceSHA256: p.SourceSHA256, BookSHA256: p.BookSHA256, SourceSequence: p.SourceSequence, BookSequence: p.BookSequence, CheckpointRef: p.CheckpointRef,
		IssuedUnix: p.ObservedUnix, ExpiresUnix: p.ExpiresUnix}
	signed := func(g w.CancelGrantV1, key ed25519.PrivateKey) AtomicV3BotCancelGrantProof {
		raw, err := w.EncodeCancelGrantV1(g)
		if err != nil {
			t.Fatal(err)
		}
		return AtomicV3BotCancelGrantProof{raw, ed25519.Sign(key, append([]byte(w.CancelGrantDomainV1), raw...))}
	}
	grant := signed(g, skey)
	now := time.Unix(g.IssuedUnix, 0)
	if _, err := verifyAtomicV3BotCancelGrant(pin, binding, id, v, grant, now); err != nil {
		t.Fatal("valid extra synthetic cancel grant", err)
	}
	if _, err := verifyAtomicV3BotCancelGrant(pin, binding, id, v, signed(g, okey), now); err == nil {
		t.Fatal("owner key substituted for stop")
	}
	bad := binding
	bad.OpeningGrantSHA256 = hash("a")
	if _, err := verifyAtomicV3BotCancelGrant(pin, bad, id, v, grant, now); err == nil {
		t.Fatal("different original grant accepted")
	}
	changed := g
	changed.ExpectedOrderVersion++
	if _, err := verifyAtomicV3BotCancelGrant(pin, binding, id, v, signed(changed, skey), now); err == nil {
		t.Fatal("wrong current cancel version accepted")
	}
	badID := id
	badID.LeaseToken = "other-token"
	if _, err := verifyAtomicV3BotCancelGrant(pin, binding, badID, v, grant, now); err == nil {
		t.Fatal("wrong current lease accepted")
	}
	if _, err := verifyAtomicV3BotCancelGrant(pin, binding, id, v, grant, time.Unix(g.ExpiresUnix, 0)); err == nil {
		t.Fatal("expired grant accepted")
	}
	badProof := proof
	badProof.FirstSignature = grant.Signature
	if _, err := verifyAtomicV3ExitProof(pins, p, badProof); err == nil {
		t.Fatal("bot signature replaced actual independent owner exit proof")
	}
}
