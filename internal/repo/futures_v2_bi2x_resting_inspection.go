package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const BI2XHeldOpeningInspectorRole = "bitdx_futures_v2_bi2x_opening_inspector"
const BI2XHeldOpeningInspectorProcedure = "bitdx_v2_authority.inspect_ordinary_bi2x_resting_v1(jsonb,text,bytea,bytea,bytea)"

type BI2XHeldOpeningInspectionRequest struct {
	Symbol             string `json:"symbol"`
	ReleaseRef         string `json:"releaseRef"`
	ReleaseEpoch       int64  `json:"releaseEpoch"`
	WriterGeneration   int64  `json:"writerGeneration"`
	CheckpointRef      string `json:"checkpointRef"`
	CheckpointSequence int64  `json:"checkpointSequence"`
	SnapshotDigest     string `json:"snapshotDigest"`
	Account            string `json:"account"`
	ClientID           string `json:"clientId"`
	OrderID            string `json:"orderId"`
	IntentID           string `json:"intentId"`
	Side               string `json:"side"`
	PriceRaw           int64  `json:"priceRaw"`
	QtyRaw             int64  `json:"qtyRaw"`
	Leverage           int64  `json:"leverage"`
	MarkDigest         string `json:"markDigest"`
	CandidateDigest    string `json:"candidateDigest"`
}
type BI2XHeldOpeningInspectionReply struct {
	State           string                           `json:"state"`
	Request         BI2XHeldOpeningInspectionRequest `json:"request"`
	PlacementDigest string                           `json:"placementDigest"`
	OrderVersion    int64                            `json:"orderVersion"`
	FilledRaw       int64                            `json:"filledRaw"`
}

func bi2xInspectionSHA(b []byte) string { h := sha256.Sum256(b); return hex.EncodeToString(h[:]) }
func (r BI2XHeldOpeningInspectionRequest) Digest() string {
	r.CandidateDigest = ""
	b, _ := json.Marshal(r)
	return bi2xInspectionSHA(append([]byte("BITDX_FUTURES_V2_BI2X_HELD_RESTING_CANDIDATE_V1\n"), b...))
}
func (r BI2XHeldOpeningInspectionRequest) Valid() bool {
	b, _ := json.Marshal([4]string{r.Symbol, r.ReleaseRef, r.Account, r.ClientID})
	return r.Symbol == BI2XHeldSymbol && recoveryID.MatchString(r.ReleaseRef) && r.ReleaseEpoch > 0 && r.WriterGeneration > 0 &&
		recoveryID.MatchString(r.CheckpointRef) && r.CheckpointSequence > 0 && recoveryHex(r.SnapshotDigest) &&
		recoveryID.MatchString(r.Account) && recoveryClientID.MatchString(r.ClientID) && recoveryID.MatchString(r.IntentID) &&
		r.OrderID == "v2-"+bi2xInspectionSHA(b) && (r.Side == "LONG" || r.Side == "SHORT") && r.PriceRaw > 0 && r.QtyRaw > 0 && r.Leverage >= 1 && r.Leverage <= 50 &&
		recoveryHex(r.MarkDigest) && r.MarkDigest != strings.Repeat("0", 64) && r.CandidateDigest == r.Digest()
}

// Upper-camel signing shapes match matcher 1cff40d; field order is part of the
// independently signed native mark/consent protocol.
type BI2XHeldInspectionMark struct {
	Version                                            int
	Symbol, Asset, Quote, RedisKey, Source             string
	Release, Writer, Checkpoint, SnapshotDigest        string
	ReleaseEpoch, WriterGeneration, CheckpointSequence int64
	PriceRaw, ObservedMillis, ExpiresMillis            int64
}
type BI2XHeldInspectionIntent struct {
	Version                                            int
	Purpose, IntentID, Symbol, Mode, TimeInForce       string
	Release, Writer, Checkpoint, SnapshotDigest        string
	Account, ClientID, Side, MarkDigest                string
	ReleaseEpoch, WriterGeneration, CheckpointSequence int64
	PriceRaw, QtyRaw, Leverage, ExpiresMillis          int64
}
type BI2XHeldOpeningInspectionPins struct {
	HeldOnly                                                                           bool
	Release, RuntimeDigest, RecoverySignerDigest, MarkSignerDigest, IntentSignerDigest string
	Epoch                                                                              int64
	RecoverySigner, MarkSigner, IntentSigner                                           ed25519.PublicKey
}
type BI2XHeldOpeningInspector struct {
	pool                    *pgxpool.Pool
	p                       BI2XHeldOpeningInspectionPins
	runtime, recoveryDigest []byte
}

func NewBI2XHeldOpeningInspector(ctx context.Context, dsn string, p BI2XHeldOpeningInspectionPins) (*BI2XHeldOpeningInspector, error) {
	if !p.HeldOnly || !recoveryID.MatchString(p.Release) || p.Epoch < 1 || !recoveryHex(p.RuntimeDigest) || p.RuntimeDigest == strings.Repeat("0", 64) ||
		!verifiedBI2XOpeningKey(p.RecoverySignerDigest, p.RecoverySigner) || !verifiedBI2XOpeningKey(p.MarkSignerDigest, p.MarkSigner) ||
		!verifiedBI2XOpeningKey(p.IntentSignerDigest, p.IntentSigner) || p.RecoverySignerDigest == p.MarkSignerDigest ||
		p.RecoverySignerDigest == p.IntentSignerDigest || p.MarkSignerDigest == p.IntentSignerDigest {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := pgxpool.ParseConfig(dsn)
	if e != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	x := c.ConnConfig
	if x.User != BI2XHeldOpeningInspectorRole || x.TLSConfig == nil || x.TLSConfig.InsecureSkipVerify || x.TLSConfig.ServerName == "" ||
		len(x.Fallbacks) != 0 || strings.HasPrefix(x.Host, "/") || strings.HasPrefix(x.Database, "bitdx_wallet_v2_") || strings.HasPrefix(x.Database, "bitdx_isolated_lab_") {
		return nil, ErrStandardV2WriteInvalid
	}
	c.MinConns = 0
	c.MaxConns = 2
	x.ConnectTimeout = 2 * time.Second
	pool, e := pgxpool.NewWithConfig(ctx, c)
	if e != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	p.RecoverySigner = append(ed25519.PublicKey(nil), p.RecoverySigner...)
	p.MarkSigner = append(ed25519.PublicKey(nil), p.MarkSigner...)
	p.IntentSigner = append(ed25519.PublicKey(nil), p.IntentSigner...)
	runtime, _ := hex.DecodeString(p.RuntimeDigest)
	recoveryDigest, _ := hex.DecodeString(p.RecoverySignerDigest)
	return &BI2XHeldOpeningInspector{pool, p, runtime, recoveryDigest}, nil
}

func verifiedBI2XOpeningKey(pin string, k ed25519.PublicKey) bool {
	return len(k) == ed25519.PublicKeySize && !bytes.Equal(k, make([]byte, ed25519.PublicKeySize)) && pin == bi2xInspectionSHA(k)
}

func (s *BI2XHeldOpeningInspector) Close() { s.pool.Close() }

func (s *BI2XHeldOpeningInspector) Inspect(ctx context.Context, id StandardV2WriteIdentity, r BI2XHeldOpeningInspectionRequest) (BI2XHeldOpeningInspectionReply, error) {
	var z BI2XHeldOpeningInspectionReply
	if s == nil || ctx == nil || !r.Valid() || r.Symbol != id.Symbol || r.ReleaseRef != id.ReleaseRef || r.ReleaseEpoch != id.ReleaseEpoch ||
		r.WriterGeneration != id.Generation || s.p.Release != id.ReleaseRef || s.p.Epoch != id.ReleaseEpoch || id.OrderMode != "LIMIT_GTC" ||
		!standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return z, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.pool, BI2XHeldOpeningInspectorRole, BI2XHeldOpeningInspectorProcedure, pgx.ReadOnly)
	if e != nil {
		return z, e
	}
	defer tx.Rollback(ctx)
	tok := sha256.Sum256([]byte(id.LeaseToken))
	req, _ := json.Marshal(r)
	var snap string
	var rec StandardV2RecoveryReply
	var observed, until time.Time
	var rawMark, markSig, rawIntent, intentSig []byte
	e = tx.QueryRow(ctx, `SELECT snapshot,manifest,signature,sequence_no,observed_at,lease_until,native_mark,mark_signature,resting_intent,intent_signature
	 FROM bitdx_v2_authority.inspect_ordinary_bi2x_resting_v1($1,$2,$3,$4,$5)`,
		req, id.WriterID, tok[:], s.runtime, s.recoveryDigest).Scan(&snap, &rec.Manifest, &rec.Signature, &rec.Sequence, &observed, &until, &rawMark, &markSig, &rawIntent, &intentSig)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) && (pe.Code == "P8701" || pe.Code == "P8703") {
			return z, ErrStandardV2WriteConflict
		}
		return z, ErrStandardV2WriteUnavailable
	}
	rec.Snapshot = []byte(snap)
	query := StandardV2RecoveryRequest{Symbol: id.Symbol, CheckpointRef: r.CheckpointRef, MinimumSequence: r.CheckpointSequence}
	deadline, good := verifyBI2XInspectionEvidence(s.p, id, r, rawMark, markSig, rawIntent, intentSig, observed)
	if !good || rec.Sequence != r.CheckpointSequence || bi2xInspectionSHA(rec.Snapshot) != r.SnapshotDigest ||
		!verifyOrdinaryRecovery(s.p.RecoverySigner, id, query, rec, observed, until) {
		return z, ErrStandardV2WriteConflict
	}
	var state canonicalRecoveryView
	if !decodeCanonicalRecovery(rec.Snapshot, &state) || !bi2xNonCrossingReview(r, state) {
		return z, ErrStandardV2WriteConflict
	}
	if tx.Commit(ctx) != nil || !deadline.After(time.Now().UTC()) {
		return z, ErrStandardV2WriteConflict
	}
	// No hold, placement, writer lease issue, or permission to execute.
	return BI2XHeldOpeningInspectionReply{State: "ready", Request: r}, nil
}

func bi2xOpeningEvidenceMessage(kind string, p []byte) []byte {
	return append([]byte("BITDX_FUTURES_V2_BI2X_HELD_OPENING_V1/"+kind+"\n"), p...)
}

func verifyBI2XInspectionEvidence(p BI2XHeldOpeningInspectionPins, id StandardV2WriteIdentity, r BI2XHeldOpeningInspectionRequest,
	mb, ms, ib, is []byte, at time.Time) (time.Time, bool) {
	var m BI2XHeldInspectionMark
	var i BI2XHeldInspectionIntent
	if !decodeCanonicalRecovery(mb, &m) || !decodeCanonicalRecovery(ib, &i) {
		return time.Time{}, false
	}
	gm, _ := json.Marshal(m)
	gi, _ := json.Marshal(i)
	if !bytes.Equal(gm, mb) || !bytes.Equal(gi, ib) {
		return time.Time{}, false
	}
	marked := bi2xOpeningEvidenceMessage("native-mark", mb)
	now := at.UnixMilli()
	if at.IsZero() || m.Version != 1 || m.Symbol != r.Symbol || m.Asset != "BI2X" || m.Quote != "BI2XUSD" || m.RedisKey != "v2mark:BI2X" || m.Source != "bitdxfeed:BI2X" ||
		m.Release != r.ReleaseRef || m.Writer != id.WriterID || m.Checkpoint != r.CheckpointRef || m.SnapshotDigest != r.SnapshotDigest ||
		m.ReleaseEpoch != r.ReleaseEpoch || m.WriterGeneration != r.WriterGeneration || m.CheckpointSequence != r.CheckpointSequence ||
		m.PriceRaw <= 0 || m.ObservedMillis <= 0 || m.ObservedMillis > now || m.ExpiresMillis <= now || m.ExpiresMillis-m.ObservedMillis > 4000 ||
		!ed25519.Verify(p.MarkSigner, marked, ms) || bi2xInspectionSHA(marked) != r.MarkDigest {
		return time.Time{}, false
	}
	if i.Version != 1 || i.Purpose != "BI2X_HELD_RESTING_PREPARE_ONLY" || i.Mode != "ISOLATED_LIMIT" || i.TimeInForce != "GTC" || i.IntentID != r.IntentID ||
		i.Symbol != r.Symbol || i.Release != r.ReleaseRef || i.Writer != id.WriterID || i.Checkpoint != r.CheckpointRef || i.SnapshotDigest != r.SnapshotDigest ||
		i.Account != r.Account || i.ClientID != r.ClientID || i.Side != r.Side || i.MarkDigest != r.MarkDigest || i.ReleaseEpoch != r.ReleaseEpoch ||
		i.WriterGeneration != r.WriterGeneration || i.CheckpointSequence != r.CheckpointSequence || i.PriceRaw != r.PriceRaw || i.QtyRaw != r.QtyRaw ||
		i.Leverage != r.Leverage || i.ExpiresMillis <= now || i.ExpiresMillis > m.ExpiresMillis ||
		!ed25519.Verify(p.IntentSigner, bi2xOpeningEvidenceMessage("resting-intent", ib), is) {
		return time.Time{}, false
	}
	return time.UnixMilli(i.ExpiresMillis), true
}

func bi2xNonCrossingReview(r BI2XHeldOpeningInspectionRequest, s canonicalRecoveryView) bool {
	if s.Symbol != r.Symbol || s.ReleaseRef != r.ReleaseRef || s.ReleaseEpoch != r.ReleaseEpoch || !s.CustodyReconciled || s.UnresolvedEffects != 0 || s.Orders == nil {
		return false
	}
	for _, old := range s.Orders {
		if old.ID == r.OrderID || (old.Account == r.Account && old.ClientID == r.ClientID) || old.PriceRaw <= 0 ||
			(old.Side != "LONG" && old.Side != "SHORT") || (r.Side == "LONG" && old.Side == "SHORT" && r.PriceRaw >= old.PriceRaw) ||
			(r.Side == "SHORT" && old.Side == "LONG" && r.PriceRaw <= old.PriceRaw) {
			return false
		}
	}
	return true
}
