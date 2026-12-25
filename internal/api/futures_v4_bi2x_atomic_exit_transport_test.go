package api

import (
	"bytes"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"strings"
	"testing"
	"time"
)

func TestPrivateBI2XV4ExitMarkFreeCancelProof(t *testing.T) {
	h := strings.Repeat("a", 64)
	now := time.Now().Unix()
	p := w.BI2XAtomicExitPlanV1{Version: 1, CustodyLane: w.BI2XAtomicCustodyLaneV1, Plan: w.AtomicBI2XExitCoreV4(w.AtomicV3ExitPlan{Version: 4, ActionRef: "exit-fixture", EffectID: "exit-effect", Kind: "CANCEL", ReleaseRef: "fixture-release", ReleaseEpoch: 7, Symbol: "BI2X-BI2XUSD", WriterID: "fixture-writer", WriterGeneration: 1, ApprovalRef: "fixture-approval", ApprovalSHA256: h, CheckpointRef: "fixture-checkpoint", SourceSequence: 1, BookSequence: 1, SourceSHA256: h, BookSHA256: h, ObservedUnix: now, ExpiresUnix: now + 30, First: w.AtomicV3ExitLeg{OwnerID: "fixture-owner", OrderID: "fixture-order", Side: "LONG", Version: 2, QtyRaw: 10, RiskRaw: 100, FeeRaw: 3, CustodyRef: "fixture-custody", CustodyVersion: 4, CustodySHA256: h, PolicyRef: "fixture-policy", PolicySHA256: h}})}
	raw, e := w.EncodeBI2XAtomicExitPlanV1(p)
	if e != nil {
		t.Fatal(e)
	}
	r := w.AtomicBI2XV4ExitRequest{Symbol: "BI2X-BI2XUSD", Plan: raw, FirstSignature: bytes.Repeat([]byte{1}, 64), PolicySignature: bytes.Repeat([]byte{2}, 64), CheckpointManifest: []byte("synthetic-exact-checkpoint"), CheckpointSignature: bytes.Repeat([]byte{3}, 64)}
	if q, proof, e := bi2xV4ExitProof(r); e != nil || q.Plan.Kind != "CANCEL" || proof.ReaderLeaseBytes != nil {
		t.Fatal("mark-free cancel shape refused", e)
	}
	r.ReaderLeaseBytes = []byte{}
	if _, _, e := bi2xV4ExitProof(r); e == nil {
		t.Fatal("non-null cancel mark lease accepted")
	}
	r.ReaderLeaseBytes = nil
	r.SecondSignature = bytes.Repeat([]byte{4}, 64)
	if _, _, e := bi2xV4ExitProof(r); e == nil {
		t.Fatal("extraneous close signature accepted")
	}
	r.SecondSignature = nil
	r.Symbol = "BTC-BI2XUSD"
	if _, _, e := bi2xV4ExitProof(r); e == nil {
		t.Fatal("stock scope accepted")
	}
}
