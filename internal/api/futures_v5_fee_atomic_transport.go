package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"io"
	"mime"
	"net/http"
	"reflect"
	"strconv"
	"time"
)

type AtomicFeeV5RecoverySigner interface {
	SignFeeOpening(context.Context, w.AtomicFeeV5IndependentOpenSignRequest) (w.AtomicFeeV5IndependentOpenSignReply, error)
}
type AtomicFeeV5TransportAuthorities struct {
	Open                            func(context.Context, repo.StandardV2WriteIdentity, []byte, repo.FeeAtomicPlanProofV1, []byte, []byte) (repo.AtomicFeeExecutionResultV1, error)
	OpenRead                        AtomicV3OriginalRead
	Checkpoint, Recovery, Recipient repo.AtomicV3SignerPin
	OriginalLeaseSHA256             string
	CumulativeExitAware             bool
	Signer                          AtomicFeeV5RecoverySigner
}

func feeV5SignerPresent(s AtomicFeeV5RecoverySigner) bool {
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
func feeV5PlanProposal(raw []byte) (w.OwnerFeePlanV1, w.OwnerModePlanV3, error) {
	var p w.OwnerFeePlanV1
	var zero w.OwnerModePlanV3
	if len(raw) == 0 || len(raw) > 1<<20 || !atomicV3Canonical(raw, &p) {
		return p, zero, repo.ErrStandardV2WriteInvalid
	}
	b, e := w.EncodeOwnerFeeCurrentRecipientPlanProposalV1(p)
	if e != nil || !bytes.Equal(b, raw) {
		return p, zero, repo.ErrStandardV2WriteInvalid
	}
	i, e := w.DecodeOwnerModePlanV3(p.InnerPlan)
	if e != nil || i.Intent.ReduceOnly {
		return p, zero, repo.ErrStandardV2WriteInvalid
	}
	return p, i, nil
}
func feeV5OpenProof(id repo.StandardV2WriteIdentity, a AtomicFeeV5TransportAuthorities, r w.AtomicFeeV5CurrentOpenRequest, now int64) (repo.FeeAtomicPlanProofV1, error) {
	var zero repo.FeeAtomicPlanProofV1
	_, i, e := feeV5PlanProposal(r.Plan)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	digest := hex.EncodeToString(lease[:])
	if e != nil || !nativePrestateStockV1(r.Symbol) || r.Symbol != id.Symbol || i.Intent.ReleaseRef != id.ReleaseRef || i.Intent.ReleaseEpoch != id.ReleaseEpoch || i.Intent.Symbol != id.Symbol || i.WriterID != id.WriterID || i.WriterGeneration != id.Generation || digest != a.OriginalLeaseSHA256 || r.InnerMakers == nil || r.FeeMakers == nil || len(r.InnerMakers) != len(i.Fills) || len(r.FeeMakers) != len(i.Fills) ||
		len(r.InnerOwnerSignature) != 64 || len(r.InnerPolicySignature) != 64 || len(r.OuterOwnerSignature) != 64 || len(r.OuterPolicySignature) != 64 || len(r.TakerTermsSignature) != 64 || len(r.CheckpointManifest) == 0 || len(r.CheckpointManifest) > 8192 || len(r.CheckpointSignature) != 64 || len(r.CurrentRecipientProof) == 0 || len(r.CurrentRecipientProof) > 262144 || len(r.CurrentRecipientSignature) != 64 {
		return zero, repo.ErrStandardV2WriteInvalid
	}
	if _, e = w.VerifyOwnerFeeCurrentRecipientProofV1(r.Plan, r.CurrentRecipientProof, r.CurrentRecipientSignature, w.OwnerFeeSignerPinV1{Ref: a.Recipient.Ref, Key: a.Recipient.PublicKey}, digest, now); e != nil {
		return zero, repo.ErrStandardV2WriteConflict
	}
	m := make([]repo.AtomicV3MakerConsent, 0, len(r.InnerMakers))
	fm := make([]w.OwnerFeeMakerProofV1, 0, len(r.FeeMakers))
	for j, x := range r.InnerMakers {
		y := r.FeeMakers[j]
		if x.EffectID != i.Fills[j].Effect.EffectID || y.EffectID != x.EffectID || len(x.Signature) != 64 || len(y.TermsSignature) != 64 || len(y.ConsentSignature) != 64 {
			return zero, repo.ErrStandardV2WriteInvalid
		}
		m = append(m, repo.AtomicV3MakerConsent{EffectID: x.EffectID, Signature: bytes.Clone(x.Signature)})
		fm = append(fm, w.OwnerFeeMakerProofV1{EffectID: y.EffectID, TermsSignature: bytes.Clone(y.TermsSignature), ConsentSignature: bytes.Clone(y.ConsentSignature)})
	}
	return repo.FeeAtomicPlanProofV1{Inner: repo.AtomicV3PlanProof{OwnerSignature: bytes.Clone(r.InnerOwnerSignature), PolicySignature: bytes.Clone(r.InnerPolicySignature), CheckpointManifest: bytes.Clone(r.CheckpointManifest), CheckpointSignature: bytes.Clone(r.CheckpointSignature), Makers: m}, Outer: w.OwnerFeePlanProofV1{PolicySignature: bytes.Clone(r.OuterPolicySignature), OwnerSignature: bytes.Clone(r.OuterOwnerSignature), TakerTermsSignature: bytes.Clone(r.TakerTermsSignature), Makers: fm}}, nil
}
func feeV5CurrentCheckpointPin(id repo.StandardV2WriteIdentity, a AtomicFeeV5TransportAuthorities, raw, sig []byte, now int64) (w.OwnerFeeCurrentRecipientRecoveryPinV5, error) {
	var cm w.OwnerFeeCheckpointManifestV5
	var zero w.OwnerFeeCurrentRecipientRecoveryPinV5
	if len(raw) == 0 || len(raw) > 8192 || len(sig) != 64 || !atomicV3Canonical(raw, &cm) || !ed25519.Verify(a.Checkpoint.PublicKey, append([]byte(w.OwnerFeeCheckpointDomainV5), raw...), sig) || cm.Version != 5 || cm.Lane != w.OwnerFeeLaneV1 || cm.ReleaseRef != id.ReleaseRef || cm.ReleaseEpoch != id.ReleaseEpoch || cm.Symbol != id.Symbol || cm.WriterID != id.WriterID || cm.WriterGeneration != id.Generation || !standardV2SettlementIdentity.MatchString(cm.CheckpointRef) || cm.SourceSequence < 1 || cm.BookSequence < 1 || !atomicV3HexDigest(cm.SourceSHA256) || !atomicV3HexDigest(cm.BookSHA256) || cm.ObservedUnix < 1 || cm.ObservedUnix > now || cm.ExpiresUnix <= now || cm.ExpiresUnix <= cm.ObservedUnix || cm.ExpiresUnix > 999999999999 {
		return zero, repo.ErrStandardV2WriteConflict
	}
	lease := sha256.Sum256([]byte(id.LeaseToken))
	ck := sha256.Sum256(a.Checkpoint.PublicKey)
	return w.OwnerFeeCurrentRecipientRecoveryPinV5{OwnerFeeRecoveryPinV5: w.OwnerFeeRecoveryPinV5{OwnerModeRecoveryPinV3: w.OwnerModeRecoveryPinV3{ReleaseRef: id.ReleaseRef, Symbol: id.Symbol, WriterID: id.WriterID, CurrentCheckpointRef: cm.CheckpointRef, ReleaseEpoch: id.ReleaseEpoch, WriterGeneration: id.Generation, CurrentSourceSequence: cm.SourceSequence, CurrentBookSequence: cm.BookSequence, CurrentSourceSHA256: cm.SourceSHA256, CurrentBookSHA256: cm.BookSHA256, LeaseSHA256: hex.EncodeToString(lease[:]), RecoverySignerRef: a.Recovery.Ref, CheckpointSignerRef: a.Checkpoint.Ref, CheckpointSignerSHA256: hex.EncodeToString(ck[:]), RecoverySigner: bytes.Clone(a.Recovery.PublicKey), ExpiresUnix: cm.ExpiresUnix}, Lane: w.OwnerFeeLaneV1}, OriginalRecipientSigner: w.OwnerFeeSignerPinV1{Ref: a.Recipient.Ref, Key: bytes.Clone(a.Recipient.PublicKey)}, OriginalLeaseSHA256: a.OriginalLeaseSHA256}, nil
}
func feeV5Observe(ctx context.Context, a AtomicFeeV5TransportAuthorities, id repo.StandardV2WriteIdentity, r w.AtomicFeeV5ObservationRequest) (w.AtomicFeeV5SignedObservationReply, int64, error) {
	var zero w.AtomicFeeV5SignedObservationReply
	if ctx == nil || ctx.Err() != nil {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	pin, e := feeV5CurrentCheckpointPin(id, a, r.CurrentCheckpointManifest, r.CurrentCheckpointSignature, time.Now().Unix())
	if e != nil {
		return zero, 0, e
	}
	_, p, e := feeV5PlanProposal(r.Plan)
	if e != nil || r.Symbol != id.Symbol || p.Intent.Symbol != id.Symbol || p.Intent.ReleaseRef != id.ReleaseRef || p.Intent.ReleaseEpoch != id.ReleaseEpoch {
		return zero, 0, repo.ErrStandardV2WriteInvalid
	}
	d := sha256.Sum256(r.Plan)
	readID := id
	readID.OrderMode = repo.StandardFeeAtomicOrderModeV1
	raw, e := a.OpenRead(ctx, readID, hex.EncodeToString(d[:]))
	if e != nil {
		return zero, 0, e
	}
	if len(raw) == 0 || len(raw) > 10<<20 || ctx.Err() != nil {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	raw = bytes.Clone(raw)
	in := w.AtomicFeeV5IndependentOpenSignRequest{Symbol: id.Symbol, Plan: bytes.Clone(r.Plan), Reader: bytes.Clone(raw), CurrentCheckpointManifest: bytes.Clone(r.CurrentCheckpointManifest), CurrentCheckpointSignature: bytes.Clone(r.CurrentCheckpointSignature), WriterLeaseSHA256: pin.LeaseSHA256, OriginalLeaseSHA256: pin.OriginalLeaseSHA256}
	signed, e := a.Signer.SignFeeOpening(ctx, in)
	if e != nil || ctx.Err() != nil || len(signed.Manifest) == 0 || len(signed.Manifest) > 8192 || len(signed.Signature) != 64 {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	signed.Manifest = bytes.Clone(signed.Manifest)
	signed.Signature = bytes.Clone(signed.Signature)
	verify := w.VerifyOwnerFeeCurrentRecipientRecoveryV5
	if a.CumulativeExitAware {
		verify = w.VerifyOwnerFeeCurrentRecipientCumulativeRecoveryV5
	}
	v, e := verify(pin, r.Plan, raw, signed.Manifest, signed.Signature, time.Now().Unix())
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
	return w.AtomicFeeV5SignedObservationReply{Reader: raw, Manifest: signed.Manifest, Signature: signed.Signature}, expires, nil
}
func NewAtomicFeeV5CurrentPrivateEndpoint(g StandardV2SettlementEndpointGrant, a AtomicFeeV5TransportAuthorities) (http.Handler, error) {
	if !nativePrestateStockV1(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) || !standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) || a.Open == nil || a.OpenRead == nil || !feeV5SignerPresent(a.Signer) || !atomicV3HexDigest(a.OriginalLeaseSHA256) {
		return nil, errors.New("exact private fee V5 current recipient role required")
	}
	refs, keys := map[string]bool{}, map[string]bool{}
	for _, p := range []*repo.AtomicV3SignerPin{&a.Checkpoint, &a.Recovery, &a.Recipient} {
		if len(p.PublicKey) != 32 {
			return nil, errors.New("independent fee signer pins required")
		}
		p.PublicKey = bytes.Clone(p.PublicKey)
		if !atomicV3GoodSigner(*p) || refs[p.Ref] || keys[string(p.PublicKey)] {
			return nil, errors.New("independent fee signer pins required")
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
		case w.AtomicFeeV5CurrentOpenPath, w.AtomicFeeV5OpenObservationPath:
			limit = 2 << 20
		case w.AtomicFeeV5OpenOriginalPath:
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
			writeError(out, http.StatusUnauthorized, "verified private fee V5 identity required")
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
		id := repo.StandardV2WriteIdentity{WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, OrderMode: repo.StandardFeeAtomicCurrentModeV1, LeaseToken: lease, Generation: gen}
		switch path {
		case w.AtomicFeeV5CurrentOpenPath:
			var q w.AtomicFeeV5CurrentOpenRequest
			if !atomicV3Canonical(raw, &q) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			proof, e := feeV5OpenProof(id, a, q, time.Now().Unix())
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			result, e := a.Open(r.Context(), id, bytes.Clone(q.Plan), proof, bytes.Clone(q.CurrentRecipientProof), bytes.Clone(q.CurrentRecipientSignature))
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			if r.Context().Err() != nil || len(result.Original) == 0 || len(result.Original) > 2<<20 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, bytes.Clone(result.Original), 2<<20)
		case w.AtomicFeeV5OpenOriginalPath:
			var q w.AtomicFeeV5OriginalRequest
			if !atomicV3Canonical(raw, &q) || q.Symbol != g.Contract || !atomicV3HexDigest(q.PlanSHA256) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			id.OrderMode = repo.StandardFeeAtomicOrderModeV1
			b, e := a.OpenRead(r.Context(), id, q.PlanSHA256)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			if r.Context().Err() != nil || len(b) == 0 || len(b) > 10<<20 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, bytes.Clone(b), 10<<20)
		case w.AtomicFeeV5OpenObservationPath:
			var q w.AtomicFeeV5ObservationRequest
			if !atomicV3Canonical(raw, &q) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			obs, expires, e := feeV5Observe(r.Context(), a, id, q)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			b, e := json.Marshal(obs)
			if e != nil || len(b) > 16<<20 || r.Context().Err() != nil || time.Now().Unix() >= expires {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, b, 16<<20)
		}
	}), nil
}
