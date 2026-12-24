package repo

import (
	"bytes"
	"errors"
	"slices"
	"time"
)

var errV1RetirementCountCorrelation = errors.New("independent wallet and queue count scope or commitment mismatch")

// V1RetirementCountCorrelation binds two unsigned count projections to their
// respective independently supplied signed expected-head fences. It neither
// verifies a live source stop nor proves complete V1 attribution or drain.
type V1RetirementCountCorrelation struct {
	Version                                                               int
	Release, Fence, EngineCheckpointHead, WalletCountHead, QueueCountHead string
	ReleaseEpoch, LegacyGeneration                                        int64
	WalletObservedUnix, QueueObservedUnix                                 int64
	Unsigned, CanRetire                                                   bool
}

// CorrelateV1RetirementCountObservations is an offline verifier for a pair of
// already collected projections. Its caller must independently provision the
// trusted pin digests and establish the actual source custody and stop; distinct
// keys alone are not proof of independent operators. Never consume this result
// as authority to retire, switch admission, or release funds.
func CorrelateV1RetirementCountObservations(
	w V1WalletRetirementCountExport, ws V1WalletRetirementSignedCountFence, wp []byte, wpin string,
	q V1RetirementQueueExport, qs V1RetirementSignedQueueFence, qp []byte, qpin string, now time.Time,
) (V1RetirementCountCorrelation, error) {
	var zero V1RetirementCountCorrelation
	wf, qf := ws.Fence, qs.Fence
	var wk, qk v1WalletCountPins
	if !validateV1WalletCountFence(wp, wpin, ws, now) || !validV1RetirementQueueFence(qp, qpin, qs, now) ||
		!decodeCanonicalRecovery(wp, &wk) || !decodeCanonicalRecovery(qp, &qk) || bytes.Equal(wk.PublicKey, qk.PublicKey) ||
		wf.Release != qf.Release || wf.ReleaseEpoch != qf.ReleaseEpoch || wf.LegacyGeneration != qf.LegacyGeneration ||
		wf.Fence != qf.Fence || wf.FencedUnix != qf.FencedUnix || wf.EngineCheckpointHead != qf.ApprovedEngineHead ||
		wf.ExpectedSourceHead != qf.ApprovedWalletHead {
		return zero, errV1RetirementCountCorrelation
	}
	within := func(observed, fenced, expires int64) bool {
		return observed >= fenced && observed < expires && observed <= now.Unix()
	}
	if w.Version != 1 || w.Source != wf.Source || w.Release != wf.Release || w.Fence != wf.Fence ||
		w.ReleaseEpoch != wf.ReleaseEpoch || w.LegacyGeneration != wf.LegacyGeneration ||
		w.ExternallyApprovedEngineCheckpointHead != wf.EngineCheckpointHead ||
		w.ExpectedAndVerifiedWalletCountHead != wf.ExpectedSourceHead ||
		!within(w.ObservedUnix, wf.FencedUnix, wf.Expires) || !w.Unsigned || !w.WalletSourceOnly ||
		w.NativeWalletWriterGenerationKnown || w.CanRetire || !slices.Equal(w.UnverifiedSources, v1WalletRetirementUnverifiedSources()) ||
		len(w.Rows) != len(wf.Symbols) || !validV1WalletCountObservation(w.UnattributedWalletSource, wf) ||
		v1WalletRetirementSourceHead(wf, w.UnattributedWalletSource) != wf.ExpectedSourceHead {
		return zero, errV1RetirementCountCorrelation
	}
	for i, row := range w.Rows {
		if row.Symbol != wf.Symbols[i] || row.ActiveOrderHolds != nil || row.ActivePositionHolds != nil ||
			row.CashWalletRows != nil || row.PendingWalletPostings != nil {
			return zero, errV1RetirementCountCorrelation
		}
	}
	if q.Version != 1 || q.Source != qf.Source || q.Release != qf.Release || q.Fence != qf.Fence ||
		q.ReleaseEpoch != qf.ReleaseEpoch || q.ApprovedEngineHead != qf.ApprovedEngineHead || q.ApprovedWalletHead != qf.ApprovedWalletHead ||
		q.ExpectedAndVerifiedQueueCountHead != qf.ExpectedQueueCountHead || !within(q.ObservedUnix, qf.FencedUnix, qf.Expires) ||
		!q.Unsigned || !q.PostgresSourceOnly || q.CanRetire || !slices.Equal(q.UnverifiedSources, v1QueueRetirementUnverifiedSources()) ||
		q.KafkaAcknowledged != nil || q.KafkaPending != nil || q.InMemoryOrRemoteWorkerJobs != nil ||
		!validV1RetirementQueueProjection(q.NativeLocalQueues, qf) {
		return zero, errV1RetirementCountCorrelation
	}
	return V1RetirementCountCorrelation{
		Version: 1, Release: wf.Release, Fence: wf.Fence, EngineCheckpointHead: wf.EngineCheckpointHead,
		WalletCountHead: wf.ExpectedSourceHead, QueueCountHead: qf.ExpectedQueueCountHead,
		ReleaseEpoch: wf.ReleaseEpoch, LegacyGeneration: wf.LegacyGeneration,
		WalletObservedUnix: w.ObservedUnix, QueueObservedUnix: q.ObservedUnix,
		Unsigned: true, CanRetire: false,
	}, nil
}
