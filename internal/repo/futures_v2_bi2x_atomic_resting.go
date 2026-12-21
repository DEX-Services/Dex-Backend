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

const BI2XHeldAtomicRestingRole = "bitdx_futures_v2_bi2x_atomic_resting"
const bi2xHeldAtomicRestingProcedure = "bitdx_v2_authority.place_ordinary_bi2x_atomic_resting_v1(jsonb,text,bytea,bytea,bytea,bytea,bytea,bytea)"

// BI2XHeldAtomicRestingAuthority is distinct from the review-only intent. Its
// independently verified exact digest must already be durably pinned by the
// wallet policy producer. This client cannot issue or import an approval.
type BI2XHeldAtomicRestingAuthority struct {
	Version                                                                           int
	Purpose, PolicyRef, ApprovalID, IntentID, Account, ClientID                       string
	Release, Writer, Checkpoint, CandidateDigest, ReserveDigest, MarkDigest           string
	ReleaseEpoch, WriterGeneration, CheckpointSequence, ObservedMillis, ExpiresMillis int64
}

func (a BI2XHeldAtomicRestingAuthority) SigningBytes() []byte {
	b, _ := json.Marshal(a)
	return append([]byte("BITDX_FUTURES_V2_BI2X_HELD_ATOMIC_RESTING_AUTHORITY_V1\n"), b...)
}
func (a BI2XHeldAtomicRestingAuthority) Digest(sig []byte) [32]byte {
	return sha256.Sum256(append(a.SigningBytes(), sig...))
}

type BI2XHeldAtomicRestingPins struct {
	BI2XHeldOpeningInspectionPins
	PlacementSignerDigest string
	PlacementSigner       ed25519.PublicKey
}

type BI2XHeldAtomicResting struct {
	pool              *pgxpool.Pool
	p                 BI2XHeldAtomicRestingPins
	runtime, recovery []byte
}

func NewBI2XHeldAtomicResting(ctx context.Context, dsn string, p BI2XHeldAtomicRestingPins) (*BI2XHeldAtomicResting, error) {
	if !p.HeldOnly || !recoveryID.MatchString(p.Release) || p.Epoch < 1 ||
		!recoveryHex(p.RuntimeDigest) || !recoveryHex(p.RecoverySignerDigest) || p.RuntimeDigest == strings.Repeat("0", 64) ||
		p.RecoverySignerDigest == p.PlacementSignerDigest || p.MarkSignerDigest == p.PlacementSignerDigest || p.IntentSignerDigest == p.PlacementSignerDigest ||
		p.MarkSignerDigest == p.RecoverySignerDigest || p.IntentSignerDigest == p.RecoverySignerDigest || p.IntentSignerDigest == p.MarkSignerDigest ||
		!verifiedBI2XOpeningKey(p.RecoverySignerDigest, p.RecoverySigner) || !verifiedBI2XOpeningKey(p.MarkSignerDigest, p.MarkSigner) ||
		!verifiedBI2XOpeningKey(p.IntentSignerDigest, p.IntentSigner) ||
		!verifiedBI2XOpeningKey(p.PlacementSignerDigest, p.PlacementSigner) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := pgxpool.ParseConfig(dsn)
	if e != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	x := c.ConnConfig
	if x.User != BI2XHeldAtomicRestingRole || x.TLSConfig == nil || x.TLSConfig.InsecureSkipVerify || x.TLSConfig.ServerName == "" ||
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
	p.PlacementSigner = append(ed25519.PublicKey(nil), p.PlacementSigner...)
	p.RecoverySigner = append(ed25519.PublicKey(nil), p.RecoverySigner...)
	p.MarkSigner = append(ed25519.PublicKey(nil), p.MarkSigner...)
	p.IntentSigner = append(ed25519.PublicKey(nil), p.IntentSigner...)
	runtime, _ := hex.DecodeString(p.RuntimeDigest)
	recovery, _ := hex.DecodeString(p.RecoverySignerDigest)
	return &BI2XHeldAtomicResting{pool, p, runtime, recovery}, nil
}

func (x *BI2XHeldAtomicResting) Close() { x.pool.Close() }

// Place returns the original exact outcome on a settled retry under the same
// currently authorized writer; it does not claim a current working order or
// republish anything. Uncertain transport/serialization must reconcile the
// same ID, never request a fresh reservation or switch execution mode.
func (x *BI2XHeldAtomicResting) Place(ctx context.Context, id StandardV2WriteIdentity,
	r BI2XHeldOpeningInspectionRequest, auth BI2XHeldAtomicRestingAuthority, sig []byte, ticket [32]byte, command []byte) (BI2XHeldOpeningInspectionReply, error) {
	var zero BI2XHeldOpeningInspectionReply
	if x == nil || ctx == nil || !r.Valid() || r.Symbol != id.Symbol || r.ReleaseRef != id.ReleaseRef || r.ReleaseEpoch != id.ReleaseEpoch ||
		r.WriterGeneration != id.Generation || x.p.Release != id.ReleaseRef || x.p.Epoch != id.ReleaseEpoch || id.OrderMode != "LIMIT_GTC" ||
		!standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) ||
		len(command) == 0 || len(command) > 4096 || ticket == ([32]byte{}) {
		return zero, ErrStandardV2WriteInvalid
	}
	if auth.Version != 1 || auth.Purpose != "BI2X_HELD_RESTING_ATOMIC_PLACE_V1" || !recoveryID.MatchString(auth.PolicyRef) || !recoveryID.MatchString(auth.ApprovalID) ||
		auth.IntentID != r.IntentID || auth.Release != r.ReleaseRef || auth.ReleaseEpoch != r.ReleaseEpoch ||
		auth.Account != r.Account || auth.ClientID != r.ClientID || auth.Checkpoint != r.CheckpointRef || auth.CheckpointSequence != r.CheckpointSequence ||
		auth.Writer != id.WriterID || auth.WriterGeneration != id.Generation || auth.CandidateDigest != r.CandidateDigest || auth.MarkDigest != r.MarkDigest ||
		auth.ReserveDigest != bi2xInspectionSHA(command) || auth.ObservedMillis <= 0 || auth.ExpiresMillis <= auth.ObservedMillis ||
		auth.ExpiresMillis-auth.ObservedMillis > 4000 || !ed25519.Verify(x.p.PlacementSigner, auth.SigningBytes(), sig) {
		return zero, ErrStandardV2WriteConflict
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, x.pool, BI2XHeldAtomicRestingRole, bi2xHeldAtomicRestingProcedure, pgx.ReadWrite)
	if e != nil {
		return zero, e
	}
	defer tx.Rollback(ctx)
	writerHash := sha256.Sum256([]byte(id.LeaseToken))
	body, _ := json.Marshal(r)
	authorization := auth.Digest(sig)
	var b []byte
	e = tx.QueryRow(ctx, "SELECT bitdx_v2_authority.place_ordinary_bi2x_atomic_resting_v1($1,$2,$3,$4,$5,$6,$7,$8)",
		body, id.WriterID, writerHash[:], x.runtime, x.recovery, authorization[:], ticket[:], command).Scan(&b)
	if e != nil {
		return zero, bi2xAtomicRestingError(e)
	}
	var evidence struct {
		Placement         BI2XHeldOpeningInspectionReply `json:"placement"`
		ApprovalID        string                         `json:"approvalId"`
		PolicyRef         string                         `json:"policyRef"`
		ObservedMillis    int64                          `json:"observedMillis"`
		ExpiresMillis     int64                          `json:"expiresMillis"`
		WitnessedMillis   int64                          `json:"witnessedMillis"`
		Manifest          []byte                         `json:"manifest"`
		ManifestSignature []byte                         `json:"manifestSignature"`
		NativeMark        []byte                         `json:"nativeMark"`
		MarkSignature     []byte                         `json:"markSignature"`
		ReviewIntent      []byte                         `json:"reviewIntent"`
		ReviewSignature   []byte                         `json:"reviewSignature"`
	}
	if !decodeCanonicalRecovery(b, &evidence) {
		return zero, ErrStandardV2WriteUnavailable
	}
	out := evidence.Placement
	pin, _ := hex.DecodeString(r.CandidateDigest)
	dig := sha256.Sum256(command)
	expected := append([]byte("BITDX_FUTURES_V2_BI2X_HELD_ATOMIC_RESTING_RESULT_V1\n"), pin...)
	expected = append(expected, dig[:]...)
	expected = append(expected, authorization[:]...)
	if out.State != "committed" || out.Request != r ||
		out.OrderVersion != 1 || out.FilledRaw != 0 || out.PlacementDigest != bi2xInspectionSHA(expected) {
		return zero, ErrStandardV2WriteUnavailable
	}
	observed := time.UnixMilli(evidence.WitnessedMillis)
	expires, checked := verifyBI2XInspectionEvidence(x.p.BI2XHeldOpeningInspectionPins, id, r, evidence.NativeMark, evidence.MarkSignature,
		evidence.ReviewIntent, evidence.ReviewSignature, observed)
	if !checked || evidence.ApprovalID != auth.ApprovalID || evidence.PolicyRef != auth.PolicyRef ||
		evidence.ObservedMillis != auth.ObservedMillis || evidence.ExpiresMillis != auth.ExpiresMillis ||
		evidence.WitnessedMillis < auth.ObservedMillis || evidence.WitnessedMillis >= auth.ExpiresMillis || auth.ExpiresMillis > expires.UnixMilli() ||
		!verifyBI2XAtomicOriginalCheckpoint(x.p.RecoverySigner, id, r, evidence.Manifest, evidence.ManifestSignature, observed) {
		return zero, ErrStandardV2WriteConflict
	}
	if e = tx.Commit(ctx); e != nil {
		return zero, bi2xAtomicRestingError(e)
	}
	return out, nil
}

func bi2xAtomicRestingError(e error) error {
	var p *pgconn.PgError
	if errors.As(e, &p) && (p.Code == "P8701" || p.Code == "P8702" || p.Code == "P8703" || p.Code == "40001" || p.Code == "40P01" || p.Code == "23505") {
		return ErrStandardV2WriteConflict
	}
	return ErrStandardV2WriteUnavailable
}

// The SQL boundary verifies the hash of the actual bounded canonical snapshot
// under the lane lock. This separately verifies the independently signed
// manifest for that same hash, even during historical terminal replay.
func verifyBI2XAtomicOriginalCheckpoint(key ed25519.PublicKey, id StandardV2WriteIdentity, r BI2XHeldOpeningInspectionRequest, raw, sig []byte, at time.Time) bool {
	var m RecoveryManifest
	if len(raw) < 1 || len(raw) > 8192 || !ed25519.Verify(key, raw, sig) || !decodeCanonicalRecovery(raw, &m) {
		return false
	}
	canonical, _ := json.Marshal(m)
	return bytes.Equal(canonical, raw) && m.Version == 1 && m.Symbol == r.Symbol && m.ReleaseRef == r.ReleaseRef &&
		m.ReleaseEpoch == r.ReleaseEpoch && m.Writer == id.WriterID && m.Generation == r.WriterGeneration &&
		m.CheckpointRef == r.CheckpointRef && m.Sequence == r.CheckpointSequence && m.SnapshotSHA256 == r.SnapshotDigest &&
		recoveryID.MatchString(m.ApprovalRef) && m.Product == "LIMIT_GTC" && m.Currency == "BI2XUSD" && !m.IssuedAt.IsZero() &&
		!m.IssuedAt.After(at) && m.ExpiresAt.After(at) && m.ExpiresAt.Sub(m.IssuedAt) <= 15*time.Minute && m.V1Drained &&
		m.V1Orders == 0 && m.V1Positions == 0 && m.V1OrderLocks == 0 && m.V1CashLocks == 0 && m.V1UnreconciledEffects == 0
}
