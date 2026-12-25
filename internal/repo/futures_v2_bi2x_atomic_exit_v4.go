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
	StandardBI2XAtomicExitRoleV4         = "bitdx_futures_bi2x_atomic_exit_executor"
	StandardBI2XAtomicExitRecoveryRoleV4 = "bitdx_futures_bi2x_atomic_exit_recovery_reader"
	StandardBI2XAtomicExitModeV4         = "BI2X_ATOMIC_EXIT_V4"
	standardBI2XAtomicExitProcV4         = "bitdx_v2_authority.execute_bi2x_atomic_v4_exit_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea,text,bytea,bytea,bytea,bytea,bytea)"
	standardBI2XAtomicExitRecoveryProcV4 = "bitdx_v2_authority.read_bi2x_atomic_v4_exit_v1(text,bigint,text,text,bigint,bytea,bytea)"
)

type BI2XAtomicExitPinsV4 struct {
	Exit                            AtomicV3ExitPins
	Mark, ReaderIssuer              AtomicV3SignerPin
	MarkHostRef, ReaderPolicySHA256 string
}
type BI2XAtomicExitProofV4 struct {
	AtomicV3ExitProof
	ReaderLeaseBytes []byte // exact original envelope, nil only for CANCEL
}
type bi2xExitVerifiedV4 struct {
	plan                                                                  w.BI2XAtomicExitPlanV1
	raw, proof                                                            []byte
	checkpointKey, checkpointManifest, checkpointSignature                [32]byte
	hasMark                                                               bool
	markRef                                                               string
	markKey, markMessage, markSignature, readerIssuerKey, readerLeaseHash [32]byte
}

func cloneBI2XAtomicExitPinsV4(p BI2XAtomicExitPinsV4) (BI2XAtomicExitPinsV4, bool) {
	x, ok := cloneAtomicV3ExitPins(p.Exit)
	if !ok || len(x.Clearing) > 1 {
		return BI2XAtomicExitPinsV4{}, false
	}
	m, ok := cloneBI2XAtomicPinsV4(BI2XAtomicSignerPinsV4{Plan: x.Plan, Mark: p.Mark, ReaderIssuer: p.ReaderIssuer, MarkHostRef: p.MarkHostRef, ReaderPolicySHA256: p.ReaderPolicySHA256})
	if !ok {
		return BI2XAtomicExitPinsV4{}, false
	}
	// The existing opening pin check covers owner, policy, checkpoint,
	// mark and reader issuer. Also exclude the actual exit-only roles.
	distinct := func(pin AtomicV3SignerPin) bool {
		return pin.Ref != m.Mark.Ref && pin.Ref != m.ReaderIssuer.Ref &&
			!bytes.Equal(pin.PublicKey, m.Mark.PublicKey) && !bytes.Equal(pin.PublicKey, m.ReaderIssuer.PublicKey)
	}
	for _, c := range x.Clearing {
		if !distinct(c) {
			return BI2XAtomicExitPinsV4{}, false
		}
	}
	if x.Match.Ref != "" && !distinct(x.Match) {
		return BI2XAtomicExitPinsV4{}, false
	}
	return BI2XAtomicExitPinsV4{Exit: x, Mark: m.Mark, ReaderIssuer: m.ReaderIssuer, MarkHostRef: m.MarkHostRef, ReaderPolicySHA256: m.ReaderPolicySHA256}, true
}

// Signature and exact original byte verification, not issuance/lease/funding.
// Native must check current DB clock and stored independent proofs again at
// the actual same-Tx settlement/decision/deferred boundary. Old exact replay
// can retain the old signed mark, never reauthorize a stale fresh trade.
func verifyBI2XAtomicExitProofV4(pins BI2XAtomicExitPinsV4, p w.BI2XAtomicExitPlanV1, proof BI2XAtomicExitProofV4) (bi2xExitVerifiedV4, error) {
	var out bi2xExitVerifiedV4
	pins, ok := cloneBI2XAtomicExitPinsV4(pins)
	if !ok {
		return out, ErrStandardV2WriteInvalid
	}
	raw, e := w.EncodeBI2XAtomicExitPlanV1(p)
	if e != nil {
		return out, ErrStandardV2WriteInvalid
	}
	p, e = w.DecodeBI2XAtomicExitPlanV1(raw)
	if e != nil {
		return out, ErrStandardV2WriteInvalid
	}
	x := p.Plan
	if len(proof.CheckpointManifest) == 0 || len(proof.CheckpointManifest) > 8192 || len(proof.CheckpointSignature) != ed25519.SignatureSize {
		return out, ErrStandardV2WriteInvalid
	}
	cmRaw := bytes.Clone(proof.CheckpointManifest)
	cmSig := bytes.Clone(proof.CheckpointSignature)
	var cm BI2XAtomicCheckpointManifestV4
	if json.Unmarshal(cmRaw, &cm) != nil {
		return out, ErrStandardV2WriteInvalid
	}
	canonical, e := json.Marshal(cm)
	if e != nil || !bytes.Equal(canonical, cmRaw) || cm.Version != 4 || cm.CustodyLane != w.BI2XAtomicCustodyLaneV1 ||
		cm.CheckpointRef != x.CheckpointRef || cm.ReleaseRef != x.ReleaseRef || cm.ReleaseEpoch != x.ReleaseEpoch || cm.Symbol != x.Symbol ||
		cm.WriterID != x.WriterID || cm.WriterGeneration != x.WriterGeneration || cm.SourceSequence != x.SourceSequence || cm.BookSequence != x.BookSequence ||
		cm.SourceSHA256 != x.SourceSHA256 || cm.BookSHA256 != x.BookSHA256 || cm.ObservedUnix < 1 || cm.ObservedUnix > x.ObservedUnix ||
		cm.ExpiresUnix < x.ExpiresUnix || cm.ExpiresUnix > 999999999999 ||
		!ed25519.Verify(pins.Exit.Plan.Checkpoint.PublicKey, append([]byte(w.BI2XAtomicCheckpointDomainV1), cmRaw...), cmSig) {
		return out, ErrStandardV2WriteConflict
	}
	rows := make([]atomicV3ExitProofRow, 0, 5)
	add := func(role, owner string, pin AtomicV3SignerPin, sig []byte) bool {
		if len(pin.PublicKey) != ed25519.PublicKeySize || len(sig) != ed25519.SignatureSize {
			return false
		}
		v := bytes.Clone(sig)
		if !ed25519.Verify(pin.PublicKey, append([]byte(w.BI2XAtomicExitDomainV1+role+"\n"), raw...), v) {
			return false
		}
		h := sha256.Sum256(pin.PublicKey)
		rows = append(rows, atomicV3ExitProofRow{role, owner, pin.Ref, hex.EncodeToString(h[:]), v})
		return true
	}
	if x.Kind == "CANCEL" {
		// Safety cancellation has independently authorized owner+policy and
		// exact current native checkpoint/lease only; no standing mark request.
		if proof.ReaderLeaseBytes != nil || len(proof.SecondSignature) != 0 || len(proof.ClearingSignature) != 0 || len(proof.MatchSignature) != 0 ||
			!add("OWNER", x.First.OwnerID, pins.Exit.Plan.Owners[x.First.OwnerID], proof.FirstSignature) || !add("POLICY", "", pins.Exit.Plan.Policy, proof.PolicySignature) {
			return out, ErrStandardV2WriteConflict
		}
	} else {
		if p.Mark == nil || len(proof.ReaderLeaseBytes) == 0 || len(proof.ReaderLeaseBytes) > 8192 ||
			!add("LONG", x.First.OwnerID, pins.Exit.Plan.Owners[x.First.OwnerID], proof.FirstSignature) ||
			!add("SHORT", x.Second.OwnerID, pins.Exit.Plan.Owners[x.Second.OwnerID], proof.SecondSignature) ||
			!add("POLICY", "", pins.Exit.Plan.Policy, proof.PolicySignature) || !add("CLEARING", x.Clearing.OwnerID, pins.Exit.Clearing[x.Clearing.OwnerID], proof.ClearingSignature) ||
			!add("MATCH", "", pins.Exit.Match, proof.MatchSignature) {
			return out, ErrStandardV2WriteConflict
		}
		m := *p.Mark
		markMessage, e := w.BI2XAtomicMarkSignBytesV1(m)
		if e != nil || m.MarkSignerRef != pins.Mark.Ref || m.HostRef != pins.MarkHostRef || m.ReaderPolicySHA256 != pins.ReaderPolicySHA256 ||
			!ed25519.Verify(pins.Mark.PublicKey, markMessage, p.MarkSignature) {
			return out, ErrStandardV2WriteConflict
		}
		leaseRaw := bytes.Clone(proof.ReaderLeaseBytes)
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
			claims.HostRef != m.HostRef || claims.ReleaseRef != m.ReleaseRef || claims.PolicySHA256 != m.ReaderPolicySHA256 ||
			claims.Generation != m.ReaderLeaseGeneration || claims.NotBeforeUnixMS != m.ReaderLeaseStartMillis || claims.ExpiresUnixMS != m.ReaderLeaseEndMillis ||
			claims.NotBeforeUnixMS > m.ReadAtMillis || claims.ExpiresUnixMS <= m.ReadAtMillis ||
			!ed25519.Verify(pins.ReaderIssuer.PublicKey, append([]byte("BITDX_BI2X_STANDING_MARK_LEASE_V1\n"), env.Claims...), env.Signature) {
			return out, ErrStandardV2WriteConflict
		}
		out.hasMark = true
		out.markRef = pins.Mark.Ref
		out.markKey = sha256.Sum256(pins.Mark.PublicKey)
		out.markMessage = sha256.Sum256(markMessage)
		out.markSignature = sha256.Sum256(p.MarkSignature)
		out.readerIssuerKey = sha256.Sum256(pins.ReaderIssuer.PublicKey)
		out.readerLeaseHash = sha256.Sum256(leaseRaw)
	}
	proofRaw, e := json.Marshal(rows)
	if e != nil || len(proofRaw) > 8192 {
		return bi2xExitVerifiedV4{}, ErrStandardV2WriteInvalid
	}
	out.plan = p
	out.raw = raw
	out.proof = proofRaw
	out.checkpointKey = sha256.Sum256(pins.Exit.Plan.Checkpoint.PublicKey)
	out.checkpointManifest = sha256.Sum256(cmRaw)
	out.checkpointSignature = sha256.Sum256(cmSig)
	return out, nil
}

type StandardBI2XAtomicExitExecutorV4 struct {
	client *standardV2AuthorityClient
	pins   BI2XAtomicExitPinsV4
}
type BI2XAtomicExitResultV4 struct {
	Receipt  w.BI2XAtomicExitReceiptV1
	Original []byte
}

func NewStandardBI2XAtomicExitExecutorV4(ctx context.Context, dsn string, scope StandardV2WriteScope, pins BI2XAtomicExitPinsV4) (*StandardBI2XAtomicExitExecutorV4, error) {
	if ctx == nil || ctx.Err() != nil || scope.SymbolsCSV != standardBI2XAtomicSymbolV4 {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneBI2XAtomicExitPinsV4(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardBI2XAtomicExitRoleV4, "dedicated-bi2x-exit-v4", standardBI2XAtomicExitProcV4)
	if e != nil {
		return nil, e
	}
	return &StandardBI2XAtomicExitExecutorV4{c, p}, nil
}
func (s *StandardBI2XAtomicExitExecutorV4) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardBI2XAtomicExitExecutorV4) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardBI2XAtomicExitExecutorV4) Execute(ctx context.Context, id StandardV2WriteIdentity, p w.BI2XAtomicExitPlanV1, proof BI2XAtomicExitProofV4) (BI2XAtomicExitResultV4, error) {
	var zero BI2XAtomicExitResultV4
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardBI2XAtomicExitModeV4 || id.Symbol != standardBI2XAtomicSymbolV4 ||
		id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || p.Plan.Symbol != id.Symbol || p.Plan.ReleaseRef != id.ReleaseRef || p.Plan.ReleaseEpoch != id.ReleaseEpoch ||
		id.Generation < 1 || p.Plan.WriterGeneration > id.Generation || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return zero, ErrStandardV2WriteInvalid
	}
	v, e := verifyBI2XAtomicExitProofV4(s.pins, p, proof)
	if e != nil {
		return zero, e
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadWrite)
	if e != nil {
		return zero, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw []byte
	var signer *string
	var markKey, markMessage, markSig, readerKey, readerLease []byte
	if v.hasMark {
		signer = &v.markRef
		markKey = v.markKey[:]
		markMessage = v.markMessage[:]
		markSig = v.markSignature[:]
		readerKey = v.readerIssuerKey[:]
		readerLease = v.readerLeaseHash[:]
	}
	// The six typed nil arguments for CANCEL encode SQL NULL, not placeholder
	// hash/mark authority or a new reader observation.
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_bi2x_atomic_v4_exit_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], v.raw, v.proof, s.pins.Exit.Plan.Checkpoint.Ref, v.checkpointKey[:], v.checkpointManifest[:], v.checkpointSignature[:],
		signer, markKey, markMessage, markSig, readerKey, readerLease).Scan(&raw)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) {
			switch pe.Code {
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
	receipt, e := w.DecodeBI2XAtomicExitReceiptV1(raw, v.raw)
	if e != nil {
		return zero, ErrStandardV2WriteConflict
	}
	if tx.Commit(ctx) != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return BI2XAtomicExitResultV4{receipt, bytes.Clone(raw)}, nil
}

// Distinct read-only original recovery role. No writer/mark/signature
// authority; matcher verifies independent signed current recovery manifest.
type StandardBI2XAtomicExitRecoveryReaderV4 struct{ client *standardV2AuthorityClient }

func NewStandardBI2XAtomicExitRecoveryReaderV4(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardBI2XAtomicExitRecoveryReaderV4, error) {
	if ctx == nil || ctx.Err() != nil || scope.SymbolsCSV != standardBI2XAtomicSymbolV4 {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardBI2XAtomicExitRecoveryRoleV4, "dedicated-bi2x-exit-original-v4", standardBI2XAtomicExitRecoveryProcV4)
	if e != nil {
		return nil, e
	}
	return &StandardBI2XAtomicExitRecoveryReaderV4{c}, nil
}
func (s *StandardBI2XAtomicExitRecoveryReaderV4) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardBI2XAtomicExitRecoveryReaderV4) Check(ctx context.Context) error {
	if s == nil {
		return ErrStandardV2WriteInvalid
	}
	return verifyAtomicV3NativeRole(ctx, s.client, pgx.ReadOnly)
}
func (s *StandardBI2XAtomicExitRecoveryReaderV4) ReadOriginal(ctx context.Context, id StandardV2WriteIdentity, digest string) ([]byte, error) {
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardBI2XAtomicExitModeV4 || id.Symbol != standardBI2XAtomicSymbolV4 ||
		id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return nil, ErrStandardV2WriteInvalid
	}
	d, e := hex.DecodeString(digest)
	if e != nil || len(d) != 32 || hex.EncodeToString(d) != digest || bytes.Equal(d, make([]byte, 32)) {
		return nil, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadOnly)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw string
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.read_bi2x_atomic_v4_exit_v1($1,$2,$3,$4,$5,$6,$7)::text`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], d).Scan(&raw)
	if e != nil || len(raw) == 0 || len(raw) > 3<<20 || !json.Valid([]byte(raw)) {
		return nil, ErrStandardV2WriteUnavailable
	}
	// Do not reserialize PostgreSQL's original bytes. Matcher validates
	// entire closed field roster, original receipt, signed current head.
	var h struct {
		Version          int    `json:"version"`
		CustodyLane      string `json:"custodyLane"`
		ReleaseRef       string `json:"releaseRef"`
		ReleaseEpoch     int64  `json:"releaseEpoch"`
		Symbol           string `json:"symbol"`
		WriterID         string `json:"writerId"`
		WriterGeneration int64  `json:"writerGeneration"`
		PlanSHA256       string `json:"planSha256"`
	}
	if json.Unmarshal([]byte(raw), &h) != nil || h.Version != 4 || h.CustodyLane != w.BI2XAtomicCustodyLaneV1 || h.ReleaseRef != id.ReleaseRef || h.ReleaseEpoch != id.ReleaseEpoch || h.Symbol != id.Symbol || h.WriterID != id.WriterID || h.WriterGeneration != id.Generation || h.PlanSHA256 != digest {
		return nil, ErrStandardV2WriteUnavailable
	}
	if tx.Commit(ctx) != nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return []byte(raw), nil
}
