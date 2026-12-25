package repo

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"strings"
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

func bi2xExitProofFixtureV4(t *testing.T, kind string) (w.BI2XAtomicExitPlanV1, BI2XAtomicExitPinsV4, BI2XAtomicExitProofV4) {
	t.Helper()
	// Deterministic synthetic keys only; never actual protected authority.
	key := func(name string) ed25519.PrivateKey {
		h := sha256.Sum256([]byte("synthetic-bi2x-exit-" + name))
		return ed25519.NewKeyFromSeed(h[:])
	}
	long, short, policy, checkpoint, clearing, match, mark, reader := key("long"), key("short"), key("policy"), key("checkpoint"), key("clearing"), key("match"), key("mark"), key("reader")
	pin := func(name string, k ed25519.PrivateKey) AtomicV3SignerPin {
		return AtomicV3SignerPin{Ref: "fixture-" + name, PublicKey: k.Public().(ed25519.PublicKey)}
	}
	h := strings.Repeat("a", 64)
	p := w.AtomicBI2XExitCoreV4{Version: 4, ActionRef: "exit-fixture-action", EffectID: "exit-fixture-effect", Kind: kind, ReleaseRef: "fixture-release", ReleaseEpoch: 1,
		Symbol: "BI2X-BI2XUSD", WriterID: "fixture-writer", WriterGeneration: 2, ApprovalRef: "fixture-approval", ApprovalSHA256: h, CheckpointRef: "fixture-checkpoint", SourceSequence: 1, BookSequence: 1,
		SourceSHA256: h, BookSHA256: h, ObservedUnix: 1700000000, ExpiresUnix: 1700000003, First: w.AtomicV3ExitLeg{OwnerID: "long", OrderID: "fixture-long-order", LotID: "fixture-long-lot", Side: "LONG", Version: 1,
			QtyRaw: 300000000, RiskRaw: 30000001, FeeRaw: 6000001, EntryNotionalRaw: 300000001, CustodyRef: "fixture-long-custody", CustodyVersion: 1, CustodySHA256: h, PolicyRef: "fixture-long-policy", PolicySHA256: h,
			InstructionRef: "fixture-close-long", LimitRaw: 10000000000}}
	outer := w.BI2XAtomicExitPlanV1{Version: 1, CustodyLane: w.BI2XAtomicCustodyLaneV1, Plan: p}
	if kind == "CANCEL" {
		outer.Plan.First.LotID = ""
		outer.Plan.First.EntryNotionalRaw = 0
		outer.Plan.First.InstructionRef = ""
		outer.Plan.First.LimitRaw = 0
	} else {
		x := &outer.Plan
		x.Second = &w.AtomicV3ExitLeg{OwnerID: "short", OrderID: "fixture-short-order", LotID: "fixture-short-lot", Side: "SHORT", Version: 1,
			QtyRaw: 300000000, RiskRaw: 30000001, FeeRaw: 6000001, EntryNotionalRaw: 300000001, CustodyRef: "fixture-short-custody", CustodyVersion: 1, CustodySHA256: h,
			PolicyRef: "fixture-short-policy", PolicySHA256: h, InstructionRef: "fixture-close-short", LimitRaw: 10000000000}
		x.Clearing = &w.AtomicV3ExitClearing{OwnerID: "pool", CustodyRef: "fixture-pool-custody", Version: 1, CustodySHA256: h, FundedRaw: 1000000, PrincipalRaw: 1000000}
		x.PriceRaw = 10000000000
		x.MakerSide = "LONG"
		x.TradeID = "fixture-close-trade"
		x.MatchEvidenceRef = "fixture-match"
		x.MatchEvidenceSHA256 = h
		if kind == "PARTIAL_PAIRED_CLOSE" {
			x.CloseQtyRaw = 100000000
		}
		m := w.BI2XAtomicNativeMarkV1{Version: 1, CustodyLane: w.BI2XAtomicCustodyLaneV1, Symbol: p.Symbol, Asset: "BI2X", Quote: "BI2XUSD", RedisKey: "v2mark:BI2X", Source: "bitdxfeed:BI2X",
			HostRef: "fixture-host", ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch, WriterID: p.WriterID, WriterGeneration: p.WriterGeneration, CheckpointRef: p.CheckpointRef, SourceSequence: p.SourceSequence, BookSequence: p.BookSequence,
			SourceHeadSHA256: p.SourceSHA256, BookHeadSHA256: p.BookSHA256, PriceRaw: 10000000000, OriginalTimestampMillis: 1700000000000, ReadAtMillis: 1700000000100, ExpiresMillis: 1700000003900, RawFrameSHA256: h, ReaderPolicySHA256: h,
			ReaderLeaseGeneration: 1, ReaderLeaseStartMillis: 1699999999000, ReaderLeaseEndMillis: 1700000010000, MarkSignerRef: "fixture-mark"}
		b, e := w.BI2XAtomicMarkSignBytesV1(m)
		if e != nil {
			t.Fatal(e)
		}
		d := sha256.Sum256(b)
		outer.Mark = &m
		outer.MarkSHA256 = hex.EncodeToString(d[:])
		outer.MarkSignature = ed25519.Sign(mark, b)
	}
	pins := BI2XAtomicExitPinsV4{Exit: AtomicV3ExitPins{Plan: AtomicV3SignerPins{Owners: map[string]AtomicV3SignerPin{"long": pin("long", long), "short": pin("short", short)}, Policy: pin("policy", policy), Checkpoint: pin("checkpoint", checkpoint)},
		Clearing: map[string]AtomicV3SignerPin{"pool": pin("clearing", clearing)}, Match: pin("match", match)}, Mark: pin("mark", mark), ReaderIssuer: pin("reader", reader), MarkHostRef: "fixture-host", ReaderPolicySHA256: h}
	cm := BI2XAtomicCheckpointManifestV4{Version: 4, CustodyLane: w.BI2XAtomicCustodyLaneV1, CheckpointRef: p.CheckpointRef, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch, Symbol: p.Symbol, WriterID: p.WriterID, WriterGeneration: p.WriterGeneration,
		SourceSequence: p.SourceSequence, BookSequence: p.BookSequence, SourceSHA256: p.SourceSHA256, BookSHA256: p.BookSHA256, ObservedUnix: p.ObservedUnix, ExpiresUnix: p.ExpiresUnix}
	cmRaw, e := json.Marshal(cm)
	if e != nil {
		t.Fatal(e)
	}
	raw, e := w.EncodeBI2XAtomicExitPlanV1(outer)
	if e != nil {
		t.Fatal(e)
	}
	sign := func(k ed25519.PrivateKey, role string) []byte {
		return ed25519.Sign(k, append([]byte(w.BI2XAtomicExitDomainV1+role+"\n"), raw...))
	}
	proof := BI2XAtomicExitProofV4{AtomicV3ExitProof: AtomicV3ExitProof{PolicySignature: sign(policy, "POLICY"), CheckpointManifest: cmRaw, CheckpointSignature: ed25519.Sign(checkpoint, append([]byte(w.BI2XAtomicCheckpointDomainV1), cmRaw...))}}
	if kind == "CANCEL" {
		proof.FirstSignature = sign(long, "OWNER")
	} else {
		proof.FirstSignature = sign(long, "LONG")
		proof.SecondSignature = sign(short, "SHORT")
		proof.ClearingSignature = sign(clearing, "CLEARING")
		proof.MatchSignature = sign(match, "MATCH")
		m := outer.Mark
		claims := bi2xReaderLeaseClaimsV4{Version: 1, Role: "BI2X_MARK_READER", HostRef: m.HostRef, ReleaseRef: m.ReleaseRef, PolicySHA256: m.ReaderPolicySHA256, Generation: m.ReaderLeaseGeneration, NotBeforeUnixMS: m.ReaderLeaseStartMillis, ExpiresUnixMS: m.ReaderLeaseEndMillis, Status: "active"}
		c, e := json.Marshal(claims)
		if e != nil {
			t.Fatal(e)
		}
		proof.ReaderLeaseBytes, e = json.Marshal(bi2xReaderLeaseEnvelopeV4{Claims: c, Signature: ed25519.Sign(reader, append([]byte("BITDX_BI2X_STANDING_MARK_LEASE_V1\n"), c...))})
		if e != nil {
			t.Fatal(e)
		}
	}
	return outer, pins, proof
}
func TestBI2XAtomicExitProofV4IndependentRolesAndSafetyCancel(t *testing.T) {
	p, pins, proof := bi2xExitProofFixtureV4(t, "CANCEL")
	v, e := verifyBI2XAtomicExitProofV4(pins, p, proof)
	if e != nil || v.hasMark {
		t.Fatal("mark-free release-only proof refused", e)
	}
	proof.ReaderLeaseBytes = []byte("{}")
	if _, e = verifyBI2XAtomicExitProofV4(pins, p, proof); e == nil {
		t.Fatal("cancel accepted reader proof")
	}
	p, pins, proof = bi2xExitProofFixtureV4(t, "PARTIAL_PAIRED_CLOSE")
	v, e = verifyBI2XAtomicExitProofV4(pins, p, proof)
	if e != nil || !v.hasMark {
		t.Fatal("original marked close proof", e)
	}
	missing := proof
	missing.ReaderLeaseBytes = nil
	if _, e = verifyBI2XAtomicExitProofV4(pins, p, missing); e == nil {
		t.Fatal("close accepted missing original reader lease")
	}
	wrong := pins
	wrong.ReaderIssuer = wrong.Mark
	if _, e = verifyBI2XAtomicExitProofV4(wrong, p, proof); e == nil {
		t.Fatal("same reader and mark role accepted")
	}
	bad := proof
	bad.MatchSignature = bad.PolicySignature
	if _, e = verifyBI2XAtomicExitProofV4(pins, p, bad); e == nil {
		t.Fatal("policy signature reused as match consent")
	}
}
