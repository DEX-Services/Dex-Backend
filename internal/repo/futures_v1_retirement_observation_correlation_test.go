package repo

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"strings"
	"testing"
	"time"
)

func TestV1RetirementCountObservationCorrelation(t *testing.T) {
	now := time.Unix(1800000000, 0)
	makeTestPins := func(seed byte) (ed25519.PrivateKey, []byte, string) {
		key := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{seed}, ed25519.SeedSize))
		raw, e := json.Marshal(v1WalletCountPins{Version: 1, PublicKey: key.Public().(ed25519.PublicKey)})
		if e != nil {
			t.Fatal(e)
		}
		h := sha256.Sum256(raw)
		return key, raw, hex.EncodeToString(h[:])
	}
	wkey, wp, wpin := makeTestPins(1)
	qkey, qp, qpin := makeTestPins(2)
	wf := V1WalletRetirementCountFence{Version: 1, Source: "wallet", Release: "fixture-release", Database: "fixture-wallet",
		TLSName: "fixture-source", Reader: V1WalletRetirementReaderRole, Fence: strings.Repeat("a", 64),
		EngineCheckpointHead: strings.Repeat("b", 64), ReleaseEpoch: 8, LegacyGeneration: 6,
		FencedUnix: now.Unix() - 10, Expires: now.Unix() + 60, WalletWriterStopped: true,
		Symbols: append([]string(nil), v1WalletCountContracts...)}
	o := v1WalletCountObservation{FuturesWalletRows: 1}
	locked := "0"
	for _, asset := range v1WalletCountAssets {
		o.Assets = append(o.Assets, v1WalletAssetObservation{Asset: asset, ObservedLockedRaw: &locked})
	}
	o.Assets[0].NonzeroCashCells = 1 // not an empty wallet, still only correlation
	wf.ExpectedSourceHead = v1WalletRetirementSourceHead(wf, o)
	ws := V1WalletRetirementSignedCountFence{Fence: wf, Signature: ed25519.Sign(wkey, V1WalletRetirementFenceSigningBytes(wf))}
	w := V1WalletRetirementCountExport{Version: 1, Source: wf.Source, Release: wf.Release, Fence: wf.Fence,
		ReleaseEpoch: wf.ReleaseEpoch, LegacyGeneration: wf.LegacyGeneration, ObservedUnix: now.Unix(),
		ExternallyApprovedEngineCheckpointHead: wf.EngineCheckpointHead, ExpectedAndVerifiedWalletCountHead: wf.ExpectedSourceHead,
		UnattributedWalletSource: o, Unsigned: true, WalletSourceOnly: true, UnverifiedSources: v1WalletRetirementUnverifiedSources()}
	for _, symbol := range wf.Symbols {
		w.Rows = append(w.Rows, v1WalletCountRow{Symbol: symbol})
	}
	qf := V1RetirementQueueFence{Version: 1, Source: "queues", Release: wf.Release, Database: "fixture-queue",
		TLSName: "fixture-source", Reader: V1RetirementQueueReaderRole, Fence: wf.Fence,
		ApprovedEngineHead: wf.EngineCheckpointHead, ApprovedWalletHead: wf.ExpectedSourceHead,
		ReleaseEpoch: wf.ReleaseEpoch, LegacyGeneration: wf.LegacyGeneration, FencedUnix: wf.FencedUnix, Expires: wf.Expires,
		ExpectedTrackingSinceUS: (wf.FencedUnix - 3) * 1000000, ExpectedLastFlushUS: (wf.FencedUnix - 1) * 1000000,
		EngineBackendQueueWritersStopped: true, Symbols: append([]string(nil), wf.Symbols...)}
	qo := V1RetirementQueueObservation{Generation: qf.LegacyGeneration, TrackingSinceUS: qf.ExpectedTrackingSinceUS,
		LastFlushUS: qf.ExpectedLastFlushUS, UnattributedSettlementPending: 1}
	for _, symbol := range wf.Symbols {
		qo.Rows = append(qo.Rows, V1RetirementQueueContractRow{Symbol: symbol})
	}
	qf.ExpectedQueueCountHead = v1RetirementQueueHead(qf, qo)
	qs := V1RetirementSignedQueueFence{Fence: qf, Signature: ed25519.Sign(qkey, V1RetirementQueueFenceSigningBytes(qf))}
	q := V1RetirementQueueExport{Version: 1, Source: qf.Source, Release: qf.Release, Fence: qf.Fence,
		ApprovedEngineHead: qf.ApprovedEngineHead, ApprovedWalletHead: qf.ApprovedWalletHead,
		ExpectedAndVerifiedQueueCountHead: qf.ExpectedQueueCountHead, ReleaseEpoch: qf.ReleaseEpoch,
		ObservedUnix: now.Unix(), NativeLocalQueues: qo, Unsigned: true, PostgresSourceOnly: true,
		UnverifiedSources: v1QueueRetirementUnverifiedSources()}
	result, e := CorrelateV1RetirementCountObservations(w, ws, wp, wpin, q, qs, qp, qpin, now)
	if e != nil || result.CanRetire || !result.Unsigned || result.WalletCountHead != wf.ExpectedSourceHead ||
		result.QueueCountHead != qf.ExpectedQueueCountHead {
		t.Fatal("valid correlation overclaimed or refused", e)
	}
	deny := func(w V1WalletRetirementCountExport, q V1RetirementQueueExport, qs V1RetirementSignedQueueFence, qp []byte, qpin string) {
		t.Helper()
		bad, e := CorrelateV1RetirementCountObservations(w, ws, wp, wpin, q, qs, qp, qpin, now)
		if e == nil || bad != (V1RetirementCountCorrelation{}) {
			t.Fatal("accepted invalid count correlation")
		}
	}
	badWallet := w
	badWallet.UnverifiedSources = badWallet.UnverifiedSources[1:]
	deny(badWallet, q, qs, qp, qpin)
	badWallet = w
	badWallet.UnverifiedSources = []string{"not complete"}
	deny(badWallet, q, qs, qp, qpin)
	badWallet = w
	badWallet.ObservedUnix = now.Unix() + 1
	deny(badWallet, q, qs, qp, qpin)
	badWallet = w
	badWallet.Rows = append([]v1WalletCountRow(nil), w.Rows...)
	zero := int64(0)
	badWallet.Rows[0].CashWalletRows = &zero // unknown is not zero
	deny(badWallet, q, qs, qp, qpin)
	badQueue := q
	badQueue.UnverifiedSources = badQueue.UnverifiedSources[1:]
	deny(w, badQueue, qs, qp, qpin)
	badQueue = q
	badQueue.UnverifiedSources = []string{"not complete"}
	deny(w, badQueue, qs, qp, qpin)
	badQueue = q
	badQueue.KafkaPending = &zero
	deny(w, badQueue, qs, qp, qpin)
	badQueue = q
	badQueue.NativeLocalQueues.UnattributedSettlementPending = 0
	deny(w, badQueue, qs, qp, qpin)
	// Re-sign the same fence using wallet key; separate pins alone do not
	// excuse using the same public key for both count commitments.
	shared := qs
	shared.Signature = ed25519.Sign(wkey, V1RetirementQueueFenceSigningBytes(qf))
	deny(w, q, shared, wp, wpin)
	// A valid individually signed but different cross-source scope refuses.
	badFence := qs
	badFence.Fence.FencedUnix--
	badFence.Signature = ed25519.Sign(qkey, V1RetirementQueueFenceSigningBytes(badFence.Fence))
	deny(w, q, badFence, qp, qpin)
}
