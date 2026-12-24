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

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	StandardBI2XAtomicExecutorRoleV4 = "bitdx_futures_bi2x_atomic_plan_executor"
	standardBI2XAtomicExecutorProcV4 = "bitdx_v2_authority.execute_bi2x_atomic_owner_mode_v4(text,bigint,text,text,bigint,bytea,bytea,text,text,bytea,bytea,bytea,bytea,bytea,text,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea)"
	StandardBI2XAtomicOrderModeV4    = "BI2X_ATOMIC_OWNER_V4"
	standardBI2XAtomicSymbolV4       = "BI2X-BI2XUSD"
)

// Distinct independently supplied protected role pins. Mark parameters are
// expected identities only, never a caller's claimed standing observation.
type BI2XAtomicSignerPinsV4 struct {
	Plan               AtomicV3SignerPins
	Mark               AtomicV3SignerPin
	ReaderIssuer       AtomicV3SignerPin
	MarkHostRef        string
	ReaderPolicySHA256 string
}
type BI2XAtomicPlanProofV4 struct {
	AtomicV3PlanProof
	ReaderLeaseBytes []byte
}

// Exact existing standingmark lease envelope and original signed claims.
// This does not construct a standing observation or issue a lease.
type bi2xReaderLeaseClaimsV4 struct {
	Version         int    `json:"version"`
	Role            string `json:"role"`
	HostRef         string `json:"hostRef"`
	ReleaseRef      string `json:"releaseRef"`
	PolicySHA256    string `json:"policySha256"`
	Generation      uint64 `json:"generation"`
	NotBeforeUnixMS int64  `json:"notBeforeUnixMs"`
	ExpiresUnixMS   int64  `json:"expiresUnixMs"`
	Status          string `json:"status"`
}
type bi2xReaderLeaseEnvelopeV4 struct {
	Claims    []byte `json:"claims"`
	Signature []byte `json:"signature"`
}
type BI2XAtomicCheckpointManifestV4 struct {
	Version          int    `json:"version"`
	CustodyLane      string `json:"custodyLane"`
	CheckpointRef    string `json:"checkpointRef"`
	ReleaseRef       string `json:"releaseRef"`
	ReleaseEpoch     int64  `json:"releaseEpoch"`
	Symbol           string `json:"symbol"`
	WriterID         string `json:"writerId"`
	WriterGeneration int64  `json:"writerGeneration"`
	SourceSequence   int64  `json:"sourceSequence"`
	BookSequence     int64  `json:"bookSequence"`
	SourceSHA256     string `json:"sourceSha256"`
	BookSHA256       string `json:"bookSha256"`
	ObservedUnix     int64  `json:"observedUnix"`
	ExpiresUnix      int64  `json:"expiresUnix"`
}
type bi2xAtomicVerifiedProofV4 struct {
	raw, makers                                                                                                                                                             []byte
	plan                                                                                                                                                                    w.BI2XAtomicPlanV1
	owner, policy, checkpoint, mark                                                                                                                                         AtomicV3SignerPin
	ownerKey, policyKey, ownerSig, policySig, checkpointKey, checkpointManifest, checkpointSignature, markKey, markMessage, markSignature, readerIssuerKey, readerLeaseHash [32]byte
}
type StandardBI2XAtomicExecutorV4 struct {
	client *standardV2AuthorityClient
	pins   BI2XAtomicSignerPinsV4
}

func cloneBI2XAtomicPinsV4(p BI2XAtomicSignerPinsV4) (BI2XAtomicSignerPinsV4, bool) {
	q, ok := cloneAtomicV3Pins(p.Plan)
	if !ok || !ordinaryReleaseReference.MatchString(p.ReaderIssuer.Ref) || len(p.ReaderIssuer.PublicKey) != ed25519.PublicKeySize || bytes.Equal(p.ReaderIssuer.PublicKey, make([]byte, ed25519.PublicKeySize)) || !ordinaryReleaseReference.MatchString(p.Mark.Ref) || !ordinaryReleaseReference.MatchString(p.MarkHostRef) || !atomicV3ExitDigest(p.ReaderPolicySHA256) ||
		len(p.Mark.PublicKey) != ed25519.PublicKeySize || bytes.Equal(p.Mark.PublicKey, make([]byte, ed25519.PublicKeySize)) ||
		p.Mark.Ref == q.Policy.Ref || p.Mark.Ref == q.Checkpoint.Ref || bytes.Equal(p.Mark.PublicKey, q.Policy.PublicKey) || bytes.Equal(p.Mark.PublicKey, q.Checkpoint.PublicKey) ||
		p.ReaderIssuer.Ref == p.Mark.Ref || p.ReaderIssuer.Ref == q.Policy.Ref || p.ReaderIssuer.Ref == q.Checkpoint.Ref || bytes.Equal(p.ReaderIssuer.PublicKey, p.Mark.PublicKey) || bytes.Equal(p.ReaderIssuer.PublicKey, q.Policy.PublicKey) || bytes.Equal(p.ReaderIssuer.PublicKey, q.Checkpoint.PublicKey) {
		return BI2XAtomicSignerPinsV4{}, false
	}
	for _, pin := range q.Owners {
		if p.Mark.Ref == pin.Ref || bytes.Equal(p.Mark.PublicKey, pin.PublicKey) || p.ReaderIssuer.Ref == pin.Ref || bytes.Equal(p.ReaderIssuer.PublicKey, pin.PublicKey) {
			return BI2XAtomicSignerPinsV4{}, false
		}
	}
	return BI2XAtomicSignerPinsV4{Plan: q, Mark: AtomicV3SignerPin{p.Mark.Ref, append(ed25519.PublicKey(nil), p.Mark.PublicKey...)}, ReaderIssuer: AtomicV3SignerPin{p.ReaderIssuer.Ref, append(ed25519.PublicKey(nil), p.ReaderIssuer.PublicKey...)}, MarkHostRef: p.MarkHostRef, ReaderPolicySHA256: p.ReaderPolicySHA256}, true
}
func NewStandardBI2XAtomicExecutorV4(ctx context.Context, dsn string, scope StandardV2WriteScope, pins BI2XAtomicSignerPinsV4) (*StandardBI2XAtomicExecutorV4, error) {
	if ctx == nil || ctx.Err() != nil || scope.SymbolsCSV != standardBI2XAtomicSymbolV4 {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneBI2XAtomicPinsV4(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardBI2XAtomicExecutorRoleV4, "dedicated-bi2x-owner-v4", standardBI2XAtomicExecutorProcV4)
	if e != nil {
		return nil, e
	}
	return &StandardBI2XAtomicExecutorV4{c, p}, nil
}
func (s *StandardBI2XAtomicExecutorV4) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}

// This verifies original signed commitments, not a fabricated live read.
// The native singleton procedure independently binds the actual owner-
// provisioned mark observation and current reader lease and checks DB clock
// before any fresh effect. Historical exact original replay under a current
// writer lease does not re-authorize a previously expired mark.
func verifyBI2XAtomicProofV4(pins BI2XAtomicSignerPinsV4, p w.BI2XAtomicPlanV1, proof BI2XAtomicPlanProofV4) (bi2xAtomicVerifiedProofV4, error) {
	var out bi2xAtomicVerifiedProofV4
	raw, e := w.EncodeBI2XAtomicPlanV1(p)
	if e != nil {
		return out, ErrStandardV2WriteInvalid
	}
	p, e = w.DecodeBI2XAtomicPlanV1(raw)
	if e != nil {
		return out, ErrStandardV2WriteInvalid
	}
	plan := p.Plan
	if len(proof.Makers) != len(plan.Fills) || len(proof.OwnerSignature) != ed25519.SignatureSize || len(proof.PolicySignature) != ed25519.SignatureSize ||
		len(proof.CheckpointSignature) != ed25519.SignatureSize || len(proof.CheckpointManifest) == 0 || len(proof.CheckpointManifest) > 8192 || len(proof.ReaderLeaseBytes) == 0 || len(proof.ReaderLeaseBytes) > 8192 {
		return out, ErrStandardV2WriteInvalid
	}
	// Original bounded bytes are owned before verification/DB wait. Caller
	// must not concurrently mutate input slices during capture.
	ownerSig := append([]byte(nil), proof.OwnerSignature...)
	policySig := append([]byte(nil), proof.PolicySignature...)
	checkpointSig := append([]byte(nil), proof.CheckpointSignature...)
	checkpointRaw := append([]byte(nil), proof.CheckpointManifest...)
	markMessage, e := w.BI2XAtomicMarkSignBytesV1(p.Mark)
	if e != nil || p.Mark.MarkSignerRef != pins.Mark.Ref || p.Mark.HostRef != pins.MarkHostRef || p.Mark.ReaderPolicySHA256 != pins.ReaderPolicySHA256 ||
		len(pins.Mark.PublicKey) != ed25519.PublicKeySize || !ed25519.Verify(pins.Mark.PublicKey, markMessage, p.MarkSignature) {
		return out, ErrStandardV2WriteConflict
	}
	// The independently signed original standing reader lease is distinct
	// from the mark signer. Preserve exact original envelope bytes/hash; current
	// native reader lease validity and actual observation are separate facts.
	leaseRaw := append([]byte(nil), proof.ReaderLeaseBytes...)
	var env bi2xReaderLeaseEnvelopeV4
	var claims bi2xReaderLeaseClaimsV4
	if json.Unmarshal(leaseRaw, &env) != nil || len(env.Signature) != ed25519.SignatureSize || len(env.Claims) == 0 || len(env.Claims) > 8192 || json.Unmarshal(env.Claims, &claims) != nil {
		return out, ErrStandardV2WriteInvalid
	}
	envCanonical, e := json.Marshal(env)
	if e != nil || !bytes.Equal(bytes.TrimSpace(leaseRaw), envCanonical) {
		return out, ErrStandardV2WriteInvalid
	}
	claimCanonical, e := json.Marshal(claims)
	if e != nil || !bytes.Equal(env.Claims, claimCanonical) || claims.Version != 1 || claims.Role != "BI2X_MARK_READER" || claims.Status != "active" ||
		claims.HostRef != p.Mark.HostRef || claims.ReleaseRef != p.Mark.ReleaseRef || claims.PolicySHA256 != p.Mark.ReaderPolicySHA256 ||
		claims.Generation != p.Mark.ReaderLeaseGeneration || claims.NotBeforeUnixMS != p.Mark.ReaderLeaseStartMillis || claims.ExpiresUnixMS != p.Mark.ReaderLeaseEndMillis ||
		claims.NotBeforeUnixMS > p.Mark.ReadAtMillis || claims.ExpiresUnixMS <= p.Mark.ReadAtMillis || len(pins.ReaderIssuer.PublicKey) != ed25519.PublicKeySize ||
		!ed25519.Verify(pins.ReaderIssuer.PublicKey, append([]byte("BITDX_BI2X_STANDING_MARK_LEASE_V1\n"), env.Claims...), env.Signature) {
		return out, ErrStandardV2WriteConflict
	}
	var checkpoint BI2XAtomicCheckpointManifestV4
	if json.Unmarshal(checkpointRaw, &checkpoint) != nil {
		return out, ErrStandardV2WriteInvalid
	}
	canonical, e := json.Marshal(checkpoint)
	if e != nil || !bytes.Equal(canonical, checkpointRaw) || checkpoint.Version != 4 || checkpoint.CustodyLane != w.BI2XAtomicCustodyLaneV1 ||
		checkpoint.CheckpointRef != plan.CheckpointRef || checkpoint.ReleaseRef != plan.Intent.ReleaseRef || checkpoint.ReleaseEpoch != plan.Intent.ReleaseEpoch ||
		checkpoint.Symbol != standardBI2XAtomicSymbolV4 || checkpoint.WriterID != plan.WriterID || checkpoint.WriterGeneration != plan.WriterGeneration ||
		checkpoint.SourceSequence != plan.CheckpointSequence || checkpoint.BookSequence != plan.BookSequence || checkpoint.SourceSHA256 != plan.SourceHeadSHA256 || checkpoint.BookSHA256 != plan.BookHeadSHA256 ||
		checkpoint.ObservedUnix < 1 || checkpoint.ObservedUnix > plan.ObservedUnix || checkpoint.ExpiresUnix < plan.ExpiresUnix || checkpoint.ExpiresUnix > 999999999999 ||
		len(pins.Plan.Checkpoint.PublicKey) != ed25519.PublicKeySize || !ed25519.Verify(pins.Plan.Checkpoint.PublicKey, append([]byte(w.BI2XAtomicCheckpointDomainV1), checkpointRaw...), checkpointSig) {
		return out, ErrStandardV2WriteConflict
	}
	owner, ok := pins.Plan.Owners[plan.Intent.OwnerID]
	if !ok || len(owner.PublicKey) != ed25519.PublicKeySize || len(pins.Plan.Policy.PublicKey) != ed25519.PublicKeySize {
		return out, ErrStandardV2WriteUnavailable
	}
	if !ed25519.Verify(owner.PublicKey, append([]byte(w.BI2XAtomicOwnerDomainV1), raw...), ownerSig) ||
		!ed25519.Verify(pins.Plan.Policy.PublicKey, append([]byte(w.BI2XAtomicPolicyDomainV1), raw...), policySig) {
		return out, ErrStandardV2WriteConflict
	}
	rows := make([]atomicV3MakerProof, 0, len(plan.Fills))
	for n, f := range plan.Fills {
		consent := proof.Makers[n]
		pin, found := pins.Plan.Owners[f.MakerOwnerID]
		if !found || consent.EffectID != f.Effect.EffectID || len(pin.PublicKey) != ed25519.PublicKeySize || len(consent.Signature) != ed25519.SignatureSize {
			return out, ErrStandardV2WriteConflict
		}
		sig := append([]byte(nil), consent.Signature...)
		if !ed25519.Verify(pin.PublicKey, append([]byte(w.BI2XAtomicMakerDomainV1+f.Effect.EffectID+"\n"+f.MakerOwnerID+"\n"), raw...), sig) {
			return out, ErrStandardV2WriteConflict
		}
		k, h := sha256.Sum256(pin.PublicKey), sha256.Sum256(sig)
		rows = append(rows, atomicV3MakerProof{f.Effect.EffectID, f.MakerOwnerID, pin.Ref, hex.EncodeToString(k[:]), hex.EncodeToString(h[:])})
	}
	makers, e := json.Marshal(rows)
	if e != nil {
		return out, ErrStandardV2WriteInvalid
	}
	out = bi2xAtomicVerifiedProofV4{raw: raw, makers: makers, plan: p, owner: owner, policy: pins.Plan.Policy, checkpoint: pins.Plan.Checkpoint, mark: pins.Mark,
		ownerKey: sha256.Sum256(owner.PublicKey), policyKey: sha256.Sum256(pins.Plan.Policy.PublicKey), ownerSig: sha256.Sum256(ownerSig), policySig: sha256.Sum256(policySig),
		checkpointKey: sha256.Sum256(pins.Plan.Checkpoint.PublicKey), checkpointManifest: sha256.Sum256(checkpointRaw), checkpointSignature: sha256.Sum256(checkpointSig),
		markKey: sha256.Sum256(pins.Mark.PublicKey), markMessage: sha256.Sum256(markMessage), markSignature: sha256.Sum256(p.MarkSignature), readerIssuerKey: sha256.Sum256(pins.ReaderIssuer.PublicKey), readerLeaseHash: sha256.Sum256(leaseRaw)}
	return out, nil
}

type BI2XAtomicExecutionResultV4 struct {
	Outcome  w.BI2XAtomicOutcomeV1
	Original []byte
}

func (s *StandardBI2XAtomicExecutorV4) Execute(ctx context.Context, id StandardV2WriteIdentity, p w.BI2XAtomicPlanV1, proof BI2XAtomicPlanProofV4) (BI2XAtomicExecutionResultV4, error) {
	var zero BI2XAtomicExecutionResultV4
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardBI2XAtomicOrderModeV4 || id.Symbol != standardBI2XAtomicSymbolV4 ||
		id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || p.Plan.Intent.Symbol != id.Symbol || p.Plan.Intent.ReleaseRef != id.ReleaseRef || p.Plan.Intent.ReleaseEpoch != id.ReleaseEpoch ||
		id.Generation < 1 || p.Plan.WriterGeneration > id.Generation || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return zero, ErrStandardV2WriteInvalid
	}
	v, e := verifyBI2XAtomicProofV4(s.pins, p, proof)
	if e != nil {
		return zero, e
	}
	// The exact native DB clock and deferred check enforce mark expiry, not
	// this outer timeout. A delayed or lost acknowledgement is unknown.
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadWrite)
	if e != nil {
		return zero, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_bi2x_atomic_owner_mode_v4($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], v.raw, v.owner.Ref, v.policy.Ref, v.ownerKey[:], v.policyKey[:], v.ownerSig[:], v.policySig[:], v.makers,
		v.checkpoint.Ref, v.checkpointKey[:], v.checkpointManifest[:], v.checkpointSignature[:], v.mark.Ref, v.markKey[:], v.markMessage[:], v.markSignature[:], v.readerIssuerKey[:], v.readerLeaseHash[:]).Scan(&raw)
	if e != nil {
		var pgErr *pgconn.PgError
		if errors.As(e, &pgErr) {
			switch pgErr.Code {
			case "P8701":
				return zero, ErrStandardV2WriteConflict
			case "P8702":
				return zero, ErrStandardV2WriteUnfunded
			case "P8703":
				return zero, ErrStandardV2WriteInvalid
			}
		}
		return zero, ErrStandardV2WriteUnavailable
	}
	o, e := w.DecodeBI2XAtomicOutcomeV1(raw, v.plan)
	if e != nil {
		return zero, ErrStandardV2WriteConflict
	}
	if tx.Commit(ctx) != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return BI2XAtomicExecutionResultV4{o, append([]byte(nil), raw...)}, nil
}
