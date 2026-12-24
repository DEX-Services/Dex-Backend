package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const V1RetirementQueueReaderRole = "bitdx_v1_queue_retirement_reader"
const v1RetirementQueueObserveProc = "bitdx_v1_queue_retirement.observe_queue_counts_v1()"

var errV1RetirementQueueCounts = errors.New("independent read-only V1 native queue scope, generation and exact head required")

// All digests refer to independently approved records, not proofs produced
// by this count-only collector.
type V1RetirementQueueFence struct {
	Version                                                                                                           int
	Source, Release, Database, TLSName, Reader, Fence, ApprovedEngineHead, ApprovedWalletHead, ExpectedQueueCountHead string
	ReleaseEpoch, LegacyGeneration, FencedUnix, Expires, ExpectedTrackingSinceUS, ExpectedLastFlushUS                 int64
	EngineBackendQueueWritersStopped                                                                                  bool
	Symbols                                                                                                           []string
}
type V1RetirementSignedQueueFence struct {
	Fence     V1RetirementQueueFence
	Signature []byte
}
type V1RetirementQueueContractRow struct {
	Symbol                            string `json:"symbol"`
	LocalOutboxPending                int64  `json:"localOutboxPending"`
	LocalOutboxSettlementFailedEvents int64  `json:"localOutboxSettlementFailedEvents"`
	ProtectionReady                   int64  `json:"protectionReady"`
	ProtectionAwaitingParentOrProof   int64  `json:"protectionAwaitingParentOrProof"`
	ProtectionInstalling              int64  `json:"protectionInstalling"`
	ProtectionBlocked                 int64  `json:"protectionBlocked"`
}
type V1RetirementQueueObservation struct {
	Generation                            int64                          `json:"generation"`
	TrackingSinceUS                       int64                          `json:"trackingSinceUS"`
	LastFlushUS                           int64                          `json:"lastFlushUS"`
	LastQueueRowTimeUS                    int64                          `json:"lastQueueRowTimeUS"`
	Rows                                  []V1RetirementQueueContractRow `json:"rows"`
	LocalOutboxNonFutures                 int64                          `json:"localOutboxNonFutures"`
	LocalOutboxUnknown                    int64                          `json:"localOutboxUnknown"`
	ProtectionOtherMarketActive           int64                          `json:"protectionOtherMarketActive"`
	ProtectionUnknownActive               int64                          `json:"protectionUnknownActive"`
	ProtectionUnknownState                int64                          `json:"protectionUnknownState"`
	ProtectionHistoricalDone              int64                          `json:"protectionHistoricalDone"`
	UnattributedSettlementPending         int64                          `json:"unattributedSettlementPending"`
	UnattributedSettlementBlocked         int64                          `json:"unattributedSettlementBlocked"`
	UnknownSettlementState                int64                          `json:"unknownSettlementState"`
	HistoricalSettlementApplied           int64                          `json:"historicalSettlementApplied"`
	HistoricalSettlementAborted           int64                          `json:"historicalSettlementAborted"`
	UnattributedFuturesBackendSync        int64                          `json:"unattributedFuturesBackendSync"`
	UnattributedFuturesBackendSyncRetried int64                          `json:"unattributedFuturesBackendSyncRetried"`
	OtherMarketBackendSync                int64                          `json:"otherMarketBackendSync"`
	UnknownMarketBackendSync              int64                          `json:"unknownMarketBackendSync"`
	UnattributedFuturesBackendBackfill    int64                          `json:"unattributedFuturesBackendBackfill"`
	OtherMarketBackendBackfill            int64                          `json:"otherMarketBackendBackfill"`
	UnknownMarketBackendBackfill          int64                          `json:"unknownMarketBackendBackfill"`
}
type V1RetirementQueueExport struct {
	Version                                                                                           int
	Source, Release, Fence, ApprovedEngineHead, ApprovedWalletHead, ExpectedAndVerifiedQueueCountHead string
	ReleaseEpoch, ObservedUnix                                                                        int64
	NativeLocalQueues                                                                                 V1RetirementQueueObservation
	Unsigned, PostgresSourceOnly, CanRetire                                                           bool
	KafkaAcknowledged                                                                                 *int64 `json:"kafkaAcknowledged"`
	KafkaPending                                                                                      *int64 `json:"kafkaPending"`
	InMemoryOrRemoteWorkerJobs                                                                        *int64 `json:"inMemoryOrRemoteWorkerJobs"`
	UnverifiedSources                                                                                 []string
}

func V1RetirementQueueFenceSigningBytes(f V1RetirementQueueFence) []byte {
	b, _ := json.Marshal(f)
	return append([]byte("BITDX_FUTURES_V1_RETIREMENT_QUEUE_COUNT_FENCE_V1\n"), b...)
}
func v1RetirementQueueHead(f V1RetirementQueueFence, q V1RetirementQueueObservation) string {
	b, _ := json.Marshal(struct {
		Source, Release, Fence, ApprovedEngineHead, ApprovedWalletHead string
		ReleaseEpoch                                                   int64
		Queue                                                          V1RetirementQueueObservation
	}{f.Source, f.Release, f.Fence, f.ApprovedEngineHead, f.ApprovedWalletHead, f.ReleaseEpoch, q})
	h := sha256.Sum256(append([]byte("BITDX_FUTURES_V1_RETIREMENT_QUEUE_COUNT_HEAD_V1\n"), b...))
	return hex.EncodeToString(h[:])
}
func validV1RetirementQueueFence(pins []byte, pin string, s V1RetirementSignedQueueFence, now time.Time) bool {
	h := sha256.Sum256(pins)
	var p v1WalletCountPins
	if pin != hex.EncodeToString(h[:]) || !decodeCanonicalRecovery(pins, &p) || p.Version != 1 ||
		len(p.PublicKey) != ed25519.PublicKeySize || bytes.Equal(p.PublicKey, make([]byte, ed25519.PublicKeySize)) {
		return false
	}
	f := s.Fence
	return f.Version == 1 && f.Source == "queues" && f.Reader == V1RetirementQueueReaderRole && recoveryID.MatchString(f.Release) &&
		recoveryID.MatchString(f.Database) && recoveryID.MatchString(f.TLSName) && recoveryHex(f.Fence) && recoveryHex(f.ApprovedEngineHead) &&
		recoveryHex(f.ApprovedWalletHead) && recoveryHex(f.ExpectedQueueCountHead) && f.ReleaseEpoch > 0 && f.LegacyGeneration > 0 &&
		f.FencedUnix > 0 && f.FencedUnix <= now.Unix() && f.Expires > now.Unix() && f.Expires-f.FencedUnix <= 300 &&
		f.ExpectedTrackingSinceUS > 0 && f.ExpectedLastFlushUS >= f.ExpectedTrackingSinceUS && f.ExpectedLastFlushUS/1000000 <= f.FencedUnix &&
		f.EngineBackendQueueWritersStopped && slices.Equal(f.Symbols, v1WalletCountContracts) &&
		ed25519.Verify(ed25519.PublicKey(p.PublicKey), V1RetirementQueueFenceSigningBytes(f), s.Signature)
}
func validV1RetirementQueueProjection(q V1RetirementQueueObservation, f V1RetirementQueueFence) bool {
	if q.Generation != f.LegacyGeneration || q.TrackingSinceUS != f.ExpectedTrackingSinceUS || q.LastFlushUS != f.ExpectedLastFlushUS ||
		q.LastQueueRowTimeUS < 0 || q.LastQueueRowTimeUS/1000000 > f.FencedUnix || len(q.Rows) != len(f.Symbols) ||
		q.UnattributedFuturesBackendSyncRetried > q.UnattributedFuturesBackendSync {
		return false
	}
	for _, n := range []int64{q.LocalOutboxNonFutures, q.LocalOutboxUnknown, q.ProtectionOtherMarketActive, q.ProtectionUnknownActive,
		q.ProtectionUnknownState, q.ProtectionHistoricalDone, q.UnattributedSettlementPending, q.UnattributedSettlementBlocked,
		q.UnknownSettlementState, q.HistoricalSettlementApplied, q.HistoricalSettlementAborted, q.UnattributedFuturesBackendSync,
		q.UnattributedFuturesBackendSyncRetried, q.OtherMarketBackendSync, q.UnknownMarketBackendSync, q.UnattributedFuturesBackendBackfill,
		q.OtherMarketBackendBackfill, q.UnknownMarketBackendBackfill} {
		if n < 0 {
			return false
		}
	}
	for i, r := range q.Rows {
		if r.Symbol != f.Symbols[i] || r.LocalOutboxPending < 0 || r.LocalOutboxSettlementFailedEvents < 0 ||
			r.LocalOutboxSettlementFailedEvents > r.LocalOutboxPending || r.ProtectionReady < 0 || r.ProtectionAwaitingParentOrProof < 0 ||
			r.ProtectionInstalling < 0 || r.ProtectionBlocked < 0 {
			return false
		}
	}
	return v1RetirementQueueHead(f, q) == f.ExpectedQueueCountHead
}

var v1RetirementQueueAccessCheck = strings.ReplaceAll(v1WalletRetirementAccessCheck, "bitdx_v1_wallet_retirement", "bitdx_v1_queue_retirement")

func oneV1RetirementQueueObservation(ctx context.Context, pool *pgxpool.Pool, f V1RetirementQueueFence) (V1RetirementQueueObservation, error) {
	var o V1RetirementQueueObservation
	tx, e := pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable, AccessMode: pgx.ReadOnly})
	if e != nil {
		return o, errV1RetirementQueueCounts
	}
	defer tx.Rollback(ctx)
	var permitted bool
	e = tx.QueryRow(ctx, v1RetirementQueueAccessCheck, f.Database, f.Reader, v1RetirementQueueObserveProc).Scan(&permitted)
	if e != nil || !permitted {
		return o, errV1RetirementQueueCounts
	}
	var raw []byte
	var stamp time.Time
	e = tx.QueryRow(ctx, "SELECT bitdx_v1_queue_retirement.observe_queue_counts_v1(),clock_timestamp()").Scan(&raw, &stamp)
	if e != nil || len(raw) < 1 || len(raw) > 32768 || stamp.Unix() < f.FencedUnix || stamp.Unix() >= f.Expires || !decodeCanonicalRecovery(raw, &o) ||
		!validV1RetirementQueueProjection(o, f) || tx.Commit(ctx) != nil {
		return V1RetirementQueueObservation{}, errV1RetirementQueueCounts
	}
	return o, nil
}

// ExportV1RetirementQueues only reads a counted projection of the colocated
// reviewed native PG tables. Outbox rows are not Kafka acknowledgement,
// durable-backfill rows are not completed requests, and overlapping queues
// are not deduplicated, totaled, or used to authorize retirement.
func ExportV1RetirementQueues(ctx context.Context, dsn string, pins []byte, pin string, s V1RetirementSignedQueueFence) (V1RetirementQueueExport, error) {
	var z V1RetirementQueueExport
	if ctx == nil || !validV1RetirementQueueFence(pins, pin, s, time.Now().UTC()) {
		return z, errV1RetirementQueueCounts
	}
	f := s.Fence
	c, e := pgxpool.ParseConfig(dsn)
	if e != nil {
		return z, errV1RetirementQueueCounts
	}
	x := c.ConnConfig
	if x.User != f.Reader || x.Database != f.Database || x.TLSConfig == nil || x.TLSConfig.InsecureSkipVerify ||
		x.TLSConfig.ServerName != f.TLSName || (len(x.TLSConfig.Certificates) == 0 && x.TLSConfig.GetClientCertificate == nil) ||
		len(x.Fallbacks) != 0 || strings.HasPrefix(x.Host, "/") {
		return z, errV1RetirementQueueCounts
	}
	c.MinConns = 0
	c.MaxConns = 1
	x.ConnectTimeout = 3 * time.Second
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	pool, e := pgxpool.NewWithConfig(ctx, c)
	if e != nil {
		return z, errV1RetirementQueueCounts
	}
	defer pool.Close()
	a, e := oneV1RetirementQueueObservation(ctx, pool, f)
	if e != nil {
		return z, e
	}
	b, e := oneV1RetirementQueueObservation(ctx, pool, f)
	if e != nil {
		return z, e
	}
	x1, _ := json.Marshal(a)
	x2, _ := json.Marshal(b)
	now := time.Now().UTC()
	if !bytes.Equal(x1, x2) || !validV1RetirementQueueFence(pins, pin, s, now) {
		return z, errV1RetirementQueueCounts
	}
	return V1RetirementQueueExport{
		Version: 1, Source: "queues", Release: f.Release, Fence: f.Fence, ApprovedEngineHead: f.ApprovedEngineHead, ApprovedWalletHead: f.ApprovedWalletHead,
		ExpectedAndVerifiedQueueCountHead: f.ExpectedQueueCountHead, ReleaseEpoch: f.ReleaseEpoch, ObservedUnix: now.Unix(), NativeLocalQueues: b,
		Unsigned: true, PostgresSourceOnly: true, CanRetire: false,
		UnverifiedSources: v1QueueRetirementUnverifiedSources(),
	}, nil
}

func v1QueueRetirementUnverifiedSources() []string {
	return []string{"actual Kafka producer and receiver acknowledgement", "in-memory or noncolocated worker queues", "external backend request effects",
		"wallet posting or settlement proof", "independent writer stop and retirement authorization"}
}
