package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	BI2XHeldPublicationObserverRole = "bitdx_futures_v2_bi2x_held_observer"
	bi2xHeldPublicationArchiveProc  = "bitdx_v2_authority.read_bi2x_held_publication_archive_v1(text,bigint,text,text,bigint,bytea,text,text,text,bigint,text,bytea,bytea,bytea)"
)

// Exact agreed observer wire; neither broker offset nor publisher authority
// belongs here. A holder of this observer transport cannot enumerate events.
type BI2XHeldArchiveRequest struct {
	Symbol             string `json:"symbol"`
	ReleaseRef         string `json:"releaseRef"`
	ReleaseEpoch       int64  `json:"releaseEpoch"`
	CheckpointRef      string `json:"checkpointRef"`
	CheckpointSequence int64  `json:"checkpointSequence"`
	SnapshotDigest     string `json:"snapshotDigest"`
	Destination        string `json:"destination"`
	ClusterID          string `json:"clusterId"`
	Topic              string `json:"topic"`
	DispatchNo         int64  `json:"dispatchNo"`
	EffectID           string `json:"effectId"`
	EventDigest        string `json:"eventDigest"`
}
type BI2XHeldArchiveReply struct {
	DispatchNo  int64  `json:"dispatchNo"`
	EffectID    string `json:"effectId"`
	EventDigest string `json:"eventDigest"`
	EventHex    string `json:"eventHex"`
}

type BI2XHeldArchivePins struct {
	Publication      BI2XHeldPublicationPins
	RuntimeDigest    string
	CheckpointSigner ed25519.PublicKey
}

type BI2XHeldArchiveReader struct {
	pool         *pgxpool.Pool
	pins         BI2XHeldArchivePins
	runtime      []byte
	signerDigest [32]byte
}

func NewBI2XHeldArchiveReader(ctx context.Context, dsn string, p BI2XHeldArchivePins) (*BI2XHeldArchiveReader, error) {
	if !p.Publication.valid() || !recoveryHex(p.RuntimeDigest) || len(p.CheckpointSigner) != ed25519.PublicKeySize ||
		bytes.Equal(p.CheckpointSigner, make([]byte, ed25519.PublicKeySize)) || bytes.Equal(p.CheckpointSigner, p.Publication.VerifierKey) {
		return nil, ErrStandardV2WriteInvalid
	}
	pool, e := bi2xHeldPublicationPool(ctx, dsn, BI2XHeldPublicationObserverRole)
	if e != nil {
		return nil, e
	}
	runtime, _ := hex.DecodeString(p.RuntimeDigest)
	p.CheckpointSigner = bytes.Clone(p.CheckpointSigner)
	p.Publication.VerifierKey = bytes.Clone(p.Publication.VerifierKey)
	return &BI2XHeldArchiveReader{pool: pool, pins: p, runtime: runtime, signerDigest: sha256.Sum256(p.CheckpointSigner)}, nil
}
func (r *BI2XHeldArchiveReader) Close() { r.pool.Close() }
func (r *BI2XHeldArchiveReader) Check(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, r.pool, BI2XHeldPublicationObserverRole, bi2xHeldPublicationArchiveProc, pgx.ReadOnly)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}
func (r *BI2XHeldArchiveReader) Read(ctx context.Context, in BI2XHeldArchiveRequest) (BI2XHeldArchiveReply, error) {
	var zero BI2XHeldArchiveReply
	if r == nil {
		return zero, ErrStandardV2WriteInvalid
	}
	p := r.pins.Publication
	if in.Symbol != p.Symbol || in.ReleaseRef != p.ReleaseRef || in.ReleaseEpoch != p.ReleaseEpoch || in.Destination != p.Destination ||
		in.ClusterID != p.ClusterID || in.Topic != p.Topic || !recoveryID.MatchString(in.CheckpointRef) || in.CheckpointSequence < 1 ||
		!recoveryHex(in.SnapshotDigest) || in.DispatchNo < 1 || !publicationEffect(in.EffectID) || !recoveryHex(in.EventDigest) {
		return zero, ErrStandardV2WriteInvalid
	}
	snap, _ := hex.DecodeString(in.SnapshotDigest)
	event, _ := hex.DecodeString(in.EventDigest)
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, r.pool, BI2XHeldPublicationObserverRole, bi2xHeldPublicationArchiveProc, pgx.ReadOnly)
	if e != nil {
		return zero, e
	}
	defer tx.Rollback(ctx)
	var raw, manifest, signature []byte
	var writer string
	var gen int64
	var observed, until time.Time
	e = tx.QueryRow(ctx, `SELECT event_bytes,signed_manifest,signature,writer_id,writer_generation,observed_at,expires_at
 FROM bitdx_v2_authority.read_bi2x_held_publication_archive_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)`,
		in.ReleaseRef, in.ReleaseEpoch, in.Symbol, in.CheckpointRef, in.CheckpointSequence, snap,
		in.Destination, in.ClusterID, in.Topic, in.DispatchNo, in.EffectID, event, r.runtime, r.signerDigest[:]).Scan(&raw, &manifest, &signature, &writer, &gen, &observed, &until)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) && pe.Code == "P8701" {
			return zero, ErrStandardV2WriteConflict
		}
		if errors.As(e, &pe) && pe.Code == "P8703" {
			return zero, ErrStandardV2WriteInvalid
		}
		return zero, ErrStandardV2WriteUnavailable
	}
	now := time.Now().UTC()
	if !verifyBI2XHeldArchiveManifest(r.pins.CheckpointSigner, in, manifest, signature, writer, gen, observed, until, now) {
		return zero, ErrStandardV2WriteConflict
	}
	cur := in.DispatchNo - 1
	val := StandardV2PublicationReply{Cursor: &cur, Destination: in.Destination, DispatchNo: in.DispatchNo,
		EffectID: in.EffectID, EventDigest: in.EventDigest, EventHex: hex.EncodeToString(raw)}
	if !verifyPublicationResult(StandardV2PublicationIdentity{Symbol: in.Symbol, ReleaseRef: in.ReleaseRef,
		Destination: in.Destination, ReleaseEpoch: in.ReleaseEpoch}, StandardV2PublicationRequest{Operation: "read", Symbol: in.Symbol}, val) || tx.Commit(ctx) != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return BI2XHeldArchiveReply{in.DispatchNo, in.EffectID, in.EventDigest, val.EventHex}, nil
}

func verifyBI2XHeldArchiveManifest(key ed25519.PublicKey, in BI2XHeldArchiveRequest, raw, sig []byte, writer string, gen int64,
	observed, until, now time.Time) bool {
	if len(raw) == 0 || len(raw) > 8192 || len(sig) != ed25519.SignatureSize || !ed25519.Verify(key, raw, sig) {
		return false
	}
	var m RecoveryManifest
	if !decodeCanonicalRecovery(raw, &m) {
		return false
	}
	exact, _ := json.Marshal(m)
	return bytes.Equal(exact, raw) && m.Version == 1 && m.Symbol == in.Symbol && m.ReleaseRef == in.ReleaseRef && m.ReleaseEpoch == in.ReleaseEpoch &&
		m.CheckpointRef == in.CheckpointRef && m.Sequence == in.CheckpointSequence && m.SnapshotSHA256 == in.SnapshotDigest &&
		m.Writer == writer && recoveryID.MatchString(writer) && m.Generation == gen && gen > 0 && recoveryID.MatchString(m.ApprovalRef) &&
		m.Product == "LIMIT_GTC" && m.Currency == "BI2XUSD" && !m.IssuedAt.IsZero() && !m.IssuedAt.After(observed) && m.ExpiresAt.After(observed) &&
		m.ExpiresAt.After(now) && until.After(observed) && until.After(now) && m.ExpiresAt.Sub(m.IssuedAt) <= 15*time.Minute &&
		m.V1Drained && m.V1Orders == 0 && m.V1Positions == 0 && m.V1OrderLocks == 0 && m.V1CashLocks == 0 && m.V1UnreconciledEffects == 0
}
