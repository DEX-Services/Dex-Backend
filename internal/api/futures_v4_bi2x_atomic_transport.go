package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"reflect"
	"strconv"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

// Separate protected BI2X-only opening and signed current observation.
// There is no stock or exit fallback or arbitrary signing interface.
type AtomicBI2XV4RecoverySigner interface {
	SignBI2XOpening(context.Context, w.AtomicBI2XV4IndependentSignRequest) (w.AtomicBI2XV4IndependentSignReply, error)
}
type AtomicBI2XV4TransportAuthorities struct {
	Open                                     func(context.Context, repo.StandardV2WriteIdentity, w.BI2XAtomicPlanV1, repo.BI2XAtomicPlanProofV4) (repo.BI2XAtomicExecutionResultV4, error)
	OpenRead                                 AtomicV3OriginalRead
	Checkpoint, Recovery, Mark, ReaderIssuer repo.AtomicV3SignerPin
	MarkHostRef, ReaderPolicySHA256          string
	Signer                                   AtomicBI2XV4RecoverySigner
}

func bi2xV4SignerPresent(s AtomicBI2XV4RecoverySigner) bool {
	if s == nil {
		return false
	}
	v := reflect.ValueOf(s)
	switch v.Kind() {
	case reflect.Pointer, reflect.Map, reflect.Interface, reflect.Func, reflect.Slice, reflect.Chan:
		return !v.IsNil()
	}
	return true
}

func bi2xV4OpenProof(r w.AtomicBI2XV4OpenRequest) (w.BI2XAtomicPlanV1, repo.BI2XAtomicPlanProofV4, error) {
	p, e := w.DecodeBI2XAtomicPlanV1(r.Plan)
	x := p.Plan
	if e != nil || r.Symbol != "BI2X-BI2XUSD" || x.Intent.Symbol != r.Symbol || x.Intent.ReduceOnly || r.Makers == nil || len(r.Makers) != len(x.Fills) || len(r.OwnerSignature) != 64 || len(r.PolicySignature) != 64 || len(r.CheckpointSignature) != 64 || len(r.CheckpointManifest) == 0 || len(r.CheckpointManifest) > 8192 || len(r.ReaderLeaseBytes) == 0 || len(r.ReaderLeaseBytes) > 8192 {
		return w.BI2XAtomicPlanV1{}, repo.BI2XAtomicPlanProofV4{}, repo.ErrStandardV2WriteInvalid
	}
	m := make([]repo.AtomicV3MakerConsent, 0, len(r.Makers))
	for j, s := range r.Makers {
		if len(s.Signature) != 64 || s.EffectID != x.Fills[j].Effect.EffectID {
			return w.BI2XAtomicPlanV1{}, repo.BI2XAtomicPlanProofV4{}, repo.ErrStandardV2WriteInvalid
		}
		m = append(m, repo.AtomicV3MakerConsent{EffectID: s.EffectID, Signature: bytes.Clone(s.Signature)})
	}
	return p, repo.BI2XAtomicPlanProofV4{AtomicV3PlanProof: repo.AtomicV3PlanProof{OwnerSignature: r.OwnerSignature, PolicySignature: r.PolicySignature, CheckpointManifest: r.CheckpointManifest, CheckpointSignature: r.CheckpointSignature, Makers: m}, ReaderLeaseBytes: r.ReaderLeaseBytes}, nil
}
func bi2xV4CheckpointPin(id repo.StandardV2WriteIdentity, a AtomicBI2XV4TransportAuthorities, raw, sig []byte, now int64) (w.BI2XAtomicRecoveryPinV1, error) {
	var cm w.AtomicBI2XV4TransportCheckpoint
	var zero w.BI2XAtomicRecoveryPinV1
	if len(raw) == 0 || len(raw) > 8192 || len(sig) != 64 || !atomicV3Canonical(raw, &cm) || !ed25519.Verify(a.Checkpoint.PublicKey, append([]byte(w.BI2XAtomicCheckpointDomainV1), raw...), sig) || cm.Version != 4 || cm.CustodyLane != w.BI2XAtomicCustodyLaneV1 || cm.ReleaseRef != id.ReleaseRef || cm.ReleaseEpoch != id.ReleaseEpoch || cm.Symbol != "BI2X-BI2XUSD" || cm.Symbol != id.Symbol || cm.WriterID != id.WriterID || cm.WriterGeneration != id.Generation || !standardV2SettlementIdentity.MatchString(cm.CheckpointRef) || cm.SourceSequence < 1 || cm.BookSequence < 1 || !atomicV3HexDigest(cm.SourceSHA256) || !atomicV3HexDigest(cm.BookSHA256) || cm.ObservedUnix < 1 || cm.ObservedUnix > now || cm.ExpiresUnix <= now || cm.ExpiresUnix <= cm.ObservedUnix {
		return zero, repo.ErrStandardV2WriteConflict
	}
	lease := sha256.Sum256([]byte(id.LeaseToken))
	key := sha256.Sum256(a.Checkpoint.PublicKey)
	return w.BI2XAtomicRecoveryPinV1{OwnerModeRecoveryPinV3: w.OwnerModeRecoveryPinV3{ReleaseRef: id.ReleaseRef, Symbol: id.Symbol, WriterID: id.WriterID, CurrentCheckpointRef: cm.CheckpointRef, ReleaseEpoch: id.ReleaseEpoch, WriterGeneration: id.Generation, CurrentSourceSequence: cm.SourceSequence, CurrentBookSequence: cm.BookSequence, CurrentSourceSHA256: cm.SourceSHA256, CurrentBookSHA256: cm.BookSHA256, LeaseSHA256: hex.EncodeToString(lease[:]), RecoverySignerRef: a.Recovery.Ref, CheckpointSignerRef: a.Checkpoint.Ref, CheckpointSignerSHA256: hex.EncodeToString(key[:]), RecoverySigner: bytes.Clone(a.Recovery.PublicKey), ExpiresUnix: cm.ExpiresUnix}, OriginalMarkSignerRef: a.Mark.Ref, OriginalMarkHostRef: a.MarkHostRef, OriginalReaderPolicySHA256: a.ReaderPolicySHA256, OriginalMarkSigner: bytes.Clone(a.Mark.PublicKey)}, nil
}
func bi2xV4Observe(ctx context.Context, a AtomicBI2XV4TransportAuthorities, id repo.StandardV2WriteIdentity, r w.AtomicBI2XV4ObservationRequest) (w.AtomicBI2XV4SignedObservationReply, int64, error) {
	var zero w.AtomicBI2XV4SignedObservationReply
	pin, e := bi2xV4CheckpointPin(id, a, r.CurrentCheckpointManifest, r.CurrentCheckpointSignature, time.Now().Unix())
	if e != nil {
		return zero, 0, e
	}
	p, e := w.DecodeBI2XAtomicPlanV1(r.Plan)
	if e != nil || p.Plan.Intent.ReduceOnly || p.Plan.Intent.Symbol != id.Symbol || p.Plan.Intent.ReleaseRef != id.ReleaseRef || p.Plan.Intent.ReleaseEpoch != id.ReleaseEpoch {
		return zero, 0, repo.ErrStandardV2WriteInvalid
	}
	h := sha256.Sum256(r.Plan)
	raw, e := a.OpenRead(ctx, id, hex.EncodeToString(h[:]))
	if e != nil {
		return zero, 0, e
	}
	if len(raw) == 0 || len(raw) > 3<<20 {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	raw = bytes.Clone(raw)
	// Independent service receives the exact scoped raw reader and original
	// marked plan; current writer lease commitment only, never raw token.
	req := w.AtomicBI2XV4IndependentSignRequest{Symbol: id.Symbol, Plan: bytes.Clone(r.Plan), Reader: bytes.Clone(raw), CurrentCheckpointManifest: bytes.Clone(r.CurrentCheckpointManifest), CurrentCheckpointSignature: bytes.Clone(r.CurrentCheckpointSignature), WriterLeaseSHA256: pin.LeaseSHA256}
	signed, e := a.Signer.SignBI2XOpening(ctx, req)
	if e != nil || ctx.Err() != nil || len(signed.Manifest) == 0 || len(signed.Manifest) > 8192 || len(signed.Signature) != ed25519.SignatureSize {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	signed.Manifest = bytes.Clone(signed.Manifest)
	signed.Signature = bytes.Clone(signed.Signature)
	v, e := w.VerifyBI2XAtomicRecoveryV1(pin, r.Plan, raw, signed.Manifest, signed.Signature, time.Now().Unix())
	if e != nil {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	expires, ok := v.ObservationExpiresUnix()
	now := time.Now().Unix()
	if !ok || ctx.Err() != nil || expires <= now || pin.ExpiresUnix <= now {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	if expires > pin.ExpiresUnix {
		expires = pin.ExpiresUnix
	}
	return w.AtomicBI2XV4SignedObservationReply{Reader: raw, Manifest: signed.Manifest, Signature: signed.Signature}, expires, nil
}

func NewAtomicBI2XV4PrivateEndpoint(g StandardV2SettlementEndpointGrant, a AtomicBI2XV4TransportAuthorities) (http.Handler, error) {
	if g.Contract != "BI2X-BI2XUSD" || !standardV2SettlementWriter.MatchString(g.Writer) || !standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) || a.Open == nil || a.OpenRead == nil || !bi2xV4SignerPresent(a.Signer) || !standardV2SettlementIdentity.MatchString(a.MarkHostRef) || !atomicV3HexDigest(a.ReaderPolicySHA256) {
		return nil, errors.New("exact private BI2X V4 role required")
	}
	pins := []*repo.AtomicV3SignerPin{&a.Checkpoint, &a.Recovery, &a.Mark, &a.ReaderIssuer}
	refs, keys := map[string]bool{}, map[string]bool{}
	for _, p := range pins {
		if len(p.PublicKey) != 32 {
			return nil, errors.New("exact independent BI2X signer pins required")
		}
		p.PublicKey = bytes.Clone(p.PublicKey)
		if !atomicV3GoodSigner(*p) || refs[p.Ref] || keys[string(p.PublicKey)] {
			return nil, errors.New("exact independent BI2X signer pins required")
		}
		refs[p.Ref] = true
		keys[string(p.PublicKey)] = true
	}
	return http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		path := r.URL.EscapedPath()
		if r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(out, r)
			return
		}
		var limit int64
		switch path {
		case w.AtomicBI2XV4OpenPath, w.AtomicBI2XV4OpenObservationPath:
			limit = 256 << 10
		case w.AtomicBI2XV4OpenOriginalPath:
			limit = 1024
		default:
			http.NotFound(out, r)
			return
		}
		if r.Method != http.MethodPost {
			out.Header().Set("Allow", "POST")
			writeError(out, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		uri, ok := verifiedSettlementClientURI(r)
		if !ok || uri != g.ClientURI || len(r.Header.Values("Origin")) != 0 || len(r.Header.Values("Cookie")) != 0 || len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("X-BitDx-Gateway-Ticket")) != 0 {
			writeError(out, http.StatusUnauthorized, "verified private BI2X V4 identity required")
			return
		}
		one := func(n string) string {
			v := r.Header.Values(n)
			if len(v) != 1 {
				return ""
			}
			return v[0]
		}
		writer, epoch, lease := one("X-BitDx-Writer"), one("X-BitDx-Writer-Epoch"), one("X-BitDx-Lease-Token")
		gen, e := strconv.ParseInt(epoch, 10, 64)
		if e != nil || gen < 1 || strconv.FormatInt(gen, 10) != epoch || writer != g.Writer || !standardV2SettlementOpaque.MatchString(lease) {
			atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
			return
		}
		mt, params, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || mt != "application/json" || len(params) != 0 || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(out, r.Body, limit)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		if e != nil {
			atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
			return
		}
		id := repo.StandardV2WriteIdentity{WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, OrderMode: repo.StandardBI2XAtomicOrderModeV4, LeaseToken: lease, Generation: gen}
		switch path {
		case w.AtomicBI2XV4OpenPath:
			var q w.AtomicBI2XV4OpenRequest
			if !atomicV3Canonical(raw, &q) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			p, proof, e := bi2xV4OpenProof(q)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			res, e := a.Open(r.Context(), id, p, proof)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			atomicV3Raw(out, res.Original, 512<<10)
		case w.AtomicBI2XV4OpenOriginalPath:
			var q w.AtomicBI2XV4OriginalRequest
			if !atomicV3Canonical(raw, &q) || q.Symbol != id.Symbol || !atomicV3HexDigest(q.PlanSHA256) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			res, e := a.OpenRead(r.Context(), id, q.PlanSHA256)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			atomicV3Raw(out, res, 3<<20)
		case w.AtomicBI2XV4OpenObservationPath:
			var q w.AtomicBI2XV4ObservationRequest
			if !atomicV3Canonical(raw, &q) || q.Symbol != id.Symbol {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
			defer cancel()
			res, expires, e := bi2xV4Observe(ctx, a, id, q)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			b, e := json.Marshal(res)
			if e != nil || len(b) == 0 || len(b) > 5<<20 || ctx.Err() != nil || expires <= time.Now().Unix() {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			out.Header().Set("Content-Type", "application/json")
			out.WriteHeader(http.StatusOK)
			_, _ = out.Write(b)
		}
	}), nil
}
