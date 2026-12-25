package api

import (
	"bytes"
	"context"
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

// Separate explicit fee-aware native exit and independent signed recovery.
type AtomicFeeV5ExitRecoverySigner interface {
	SignFeeExit(context.Context, w.AtomicFeeV5IndependentExitSignRequest) (w.AtomicFeeV5IndependentExitSignReply, error)
}
type AtomicFeeV5ExitTransportAuthorities struct {
	Exit                            func(context.Context, repo.StandardV2WriteIdentity, []byte, repo.FeeAtomicExitProofV1) (repo.AtomicFeeExitResultV1, error)
	ExitRead                        AtomicV3OriginalRead
	Checkpoint, Recovery, Recipient repo.AtomicV3SignerPin
	CloseEnabled                    bool
	OriginalLeaseSHA256             string
	Signer                          AtomicFeeV5ExitRecoverySigner
}

func feeV5ExitSignerPresent(s AtomicFeeV5ExitRecoverySigner) bool {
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
func feeV5ExitPlan(raw []byte) (w.AtomicV3ExitPlan, error) {
	var z w.AtomicV3ExitPlan
	p, e := w.DecodeOwnerFeeExitPlanV1(raw)
	if e != nil {
		return z, repo.ErrStandardV2WriteInvalid
	}
	i, e := w.DecodeAtomicV3ExitPlan(p.InnerExitPlan)
	if e != nil {
		return z, repo.ErrStandardV2WriteInvalid
	}
	return i, nil
}
func feeV5ExitProof(id repo.StandardV2WriteIdentity, a AtomicFeeV5ExitTransportAuthorities, r w.AtomicFeeV5ExitRequest, now int64) (w.AtomicV3ExitPlan, repo.FeeAtomicExitProofV1, error) {
	var z repo.FeeAtomicExitProofV1
	i, e := feeV5ExitPlan(r.Plan)
	if e != nil || r.Symbol != id.Symbol || i.Symbol != id.Symbol || i.ReleaseRef != id.ReleaseRef || i.ReleaseEpoch != id.ReleaseEpoch || i.WriterID != id.WriterID || i.WriterGeneration != id.Generation || i.ObservedUnix > now || i.ExpiresUnix <= now || len(r.InnerFirstSignature) != 64 || len(r.InnerPolicySignature) != 64 || len(r.OuterFirstSignature) != 64 || len(r.OuterPolicySignature) != 64 || len(r.CheckpointManifest) == 0 || len(r.CheckpointManifest) > 8192 || len(r.CheckpointSignature) != 64 {
		return i, z, repo.ErrStandardV2WriteInvalid
	}
	extra := [][]byte{r.InnerSecondSignature, r.InnerClearingSignature, r.InnerMatchSignature, r.OuterSecondSignature, r.OuterClearingSignature, r.OuterMatchSignature, r.FirstTermsSignature, r.SecondTermsSignature, r.CurrentRecipientSignature}
	if i.Kind == "CANCEL" {
		for _, v := range extra {
			if v != nil {
				return i, z, repo.ErrStandardV2WriteInvalid
			}
		}
		if r.CurrentRecipientProof != nil {
			return i, z, repo.ErrStandardV2WriteInvalid
		}
	} else {
		l := sha256.Sum256([]byte(id.LeaseToken))
		if !a.CloseEnabled || hex.EncodeToString(l[:]) != a.OriginalLeaseSHA256 || len(r.CurrentRecipientProof) == 0 || len(r.CurrentRecipientProof) > 262144 {
			return i, z, repo.ErrStandardV2WriteConflict
		}
		for _, v := range extra {
			if len(v) != 64 {
				return i, z, repo.ErrStandardV2WriteInvalid
			}
		}
	}
	cp, e := feeV5CurrentCheckpointPin(id, AtomicFeeV5TransportAuthorities{Checkpoint: a.Checkpoint, Recovery: a.Recovery}, r.CheckpointManifest, r.CheckpointSignature, now)
	if e != nil || cp.CurrentCheckpointRef != i.CheckpointRef || cp.CurrentSourceSequence != i.SourceSequence || cp.CurrentBookSequence != i.BookSequence || cp.CurrentSourceSHA256 != i.SourceSHA256 || cp.CurrentBookSHA256 != i.BookSHA256 || i.ExpiresUnix > cp.ExpiresUnix {
		return i, z, repo.ErrStandardV2WriteConflict
	}
	return i, repo.FeeAtomicExitProofV1{Inner: repo.AtomicV3ExitProof{FirstSignature: bytes.Clone(r.InnerFirstSignature), SecondSignature: bytes.Clone(r.InnerSecondSignature), PolicySignature: bytes.Clone(r.InnerPolicySignature), ClearingSignature: bytes.Clone(r.InnerClearingSignature), MatchSignature: bytes.Clone(r.InnerMatchSignature), CheckpointManifest: bytes.Clone(r.CheckpointManifest), CheckpointSignature: bytes.Clone(r.CheckpointSignature)}, Outer: w.OwnerFeeExitProofV1{FirstSignature: bytes.Clone(r.OuterFirstSignature), SecondSignature: bytes.Clone(r.OuterSecondSignature), PolicySignature: bytes.Clone(r.OuterPolicySignature), ClearingSignature: bytes.Clone(r.OuterClearingSignature), MatchSignature: bytes.Clone(r.OuterMatchSignature), FirstTermsSignature: bytes.Clone(r.FirstTermsSignature), SecondTermsSignature: bytes.Clone(r.SecondTermsSignature)}, CurrentRecipientBytes: bytes.Clone(r.CurrentRecipientProof), CurrentRecipientSignature: bytes.Clone(r.CurrentRecipientSignature)}, nil
}
func feeV5ExitObserve(ctx context.Context, a AtomicFeeV5ExitTransportAuthorities, id repo.StandardV2WriteIdentity, r w.AtomicFeeV5ExitObservationRequest) (w.AtomicFeeV5SignedExitObservationReply, int64, error) {
	var z w.AtomicFeeV5SignedExitObservationReply
	if ctx == nil || ctx.Err() != nil {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	i, e := feeV5ExitPlan(r.Plan)
	if e != nil || r.Symbol != id.Symbol || i.Symbol != id.Symbol || i.ReleaseRef != id.ReleaseRef || i.ReleaseEpoch != id.ReleaseEpoch {
		return z, 0, repo.ErrStandardV2WriteInvalid
	}
	cp, e := feeV5CurrentCheckpointPin(id, AtomicFeeV5TransportAuthorities{Checkpoint: a.Checkpoint, Recovery: a.Recovery}, r.CurrentCheckpointManifest, r.CurrentCheckpointSignature, time.Now().Unix())
	if e != nil {
		return z, 0, e
	}
	pin := w.OwnerFeeExitRecoveryPinV5{OwnerFeeRecoveryPinV5: cp.OwnerFeeRecoveryPinV5}
	if i.Kind != "CANCEL" {
		if !a.CloseEnabled {
			return z, 0, repo.ErrStandardV2WriteConflict
		}
		pin.OriginalRecipientSigner = w.OwnerFeeSignerPinV1{Ref: a.Recipient.Ref, Key: bytes.Clone(a.Recipient.PublicKey)}
		pin.OriginalLeaseSHA256 = a.OriginalLeaseSHA256
	}
	d := sha256.Sum256(r.Plan)
	raw, e := a.ExitRead(ctx, id, hex.EncodeToString(d[:]))
	if e != nil {
		return z, 0, e
	}
	if len(raw) == 0 || len(raw) > w.OwnerFeeExitRecoveryReadMaxV5 || ctx.Err() != nil {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	raw = bytes.Clone(raw)
	in := w.AtomicFeeV5IndependentExitSignRequest{Symbol: id.Symbol, Plan: bytes.Clone(r.Plan), Reader: bytes.Clone(raw), CurrentCheckpointManifest: bytes.Clone(r.CurrentCheckpointManifest), CurrentCheckpointSignature: bytes.Clone(r.CurrentCheckpointSignature), WriterLeaseSHA256: pin.LeaseSHA256, OriginalLeaseSHA256: pin.OriginalLeaseSHA256}
	signed, e := a.Signer.SignFeeExit(ctx, in)
	if e != nil || ctx.Err() != nil || len(signed.Manifest) == 0 || len(signed.Manifest) > 8192 || len(signed.Signature) != 64 {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	signed.Manifest = bytes.Clone(signed.Manifest)
	signed.Signature = bytes.Clone(signed.Signature)
	v, e := w.VerifyOwnerFeeExitRecoveryV5(pin, r.Plan, raw, signed.Manifest, signed.Signature, time.Now().Unix())
	if e != nil {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	exp, ok := v.ObservationExpiresUnix()
	now := time.Now().Unix()
	if !ok || ctx.Err() != nil || exp <= now || pin.ExpiresUnix <= now {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	if exp > pin.ExpiresUnix {
		exp = pin.ExpiresUnix
	}
	return w.AtomicFeeV5SignedExitObservationReply{Reader: raw, Manifest: signed.Manifest, Signature: signed.Signature}, exp, nil
}
func NewAtomicFeeV5ExitPrivateEndpoint(g StandardV2SettlementEndpointGrant, a AtomicFeeV5ExitTransportAuthorities) (http.Handler, error) {
	bad := func() (http.Handler, error) { return nil, errors.New("exact private fee V5 exit role required") }
	if !nativePrestateStockV1(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) || !standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) || a.Exit == nil || a.ExitRead == nil || !feeV5ExitSignerPresent(a.Signer) {
		return bad()
	}
	pins := []*repo.AtomicV3SignerPin{&a.Checkpoint, &a.Recovery}
	if a.CloseEnabled {
		if !atomicV3HexDigest(a.OriginalLeaseSHA256) {
			return bad()
		}
		pins = append(pins, &a.Recipient)
	} else if a.OriginalLeaseSHA256 != "" || a.Recipient.Ref != "" || len(a.Recipient.PublicKey) != 0 {
		return bad()
	}
	refs, keys := map[string]bool{}, map[string]bool{}
	for _, p := range pins {
		if len(p.PublicKey) != 32 {
			return bad()
		}
		p.PublicKey = bytes.Clone(p.PublicKey)
		if !atomicV3GoodSigner(*p) || refs[p.Ref] || keys[string(p.PublicKey)] {
			return bad()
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
		case w.AtomicFeeV5ExitPath, w.AtomicFeeV5ExitObservationPath:
			limit = 512 << 10
		case w.AtomicFeeV5ExitOriginalPath:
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
			writeError(out, http.StatusUnauthorized, "verified private fee V5 exit identity required")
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
		id := repo.StandardV2WriteIdentity{WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, OrderMode: repo.StandardFeeExitModeV1, LeaseToken: lease, Generation: gen}
		switch path {
		case w.AtomicFeeV5ExitPath:
			var q w.AtomicFeeV5ExitRequest
			if !atomicV3Canonical(raw, &q) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			p, proof, e := feeV5ExitProof(id, a, q, time.Now().Unix())
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			var current *w.VerifiedOwnerFeeExitRecipientsV1
			expiry := p.ExpiresUnix
			if p.Kind != "CANCEL" {
				v, e := w.VerifyOwnerFeeExitCurrentRecipientsV1(q.Plan, proof.CurrentRecipientBytes, proof.CurrentRecipientSignature, w.OwnerFeeSignerPinV1{Ref: a.Recipient.Ref, Key: a.Recipient.PublicKey}, a.OriginalLeaseSHA256, time.Now().Unix())
				if e != nil {
					atomicV3WriteError(out, repo.ErrStandardV2WriteConflict)
					return
				}
				current = &v
				if v.ExpiryUnix() < expiry {
					expiry = v.ExpiryUnix()
				}
			}
			if r.Context().Err() != nil || time.Now().Unix() >= expiry {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			res, e := a.Exit(r.Context(), id, bytes.Clone(q.Plan), proof)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			if len(res.Original) == 0 || len(res.Original) > 131072 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			original := bytes.Clone(res.Original)
			if _, e := w.DecodeOwnerFeeExitReceiptV1(original, q.Plan, current); e != nil || r.Context().Err() != nil || time.Now().Unix() >= expiry {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, original, 131072)
		case w.AtomicFeeV5ExitOriginalPath:
			var q w.AtomicFeeV5ExitOriginalRequest
			if !atomicV3Canonical(raw, &q) || q.Symbol != id.Symbol || !atomicV3HexDigest(q.PlanSHA256) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			res, e := a.ExitRead(r.Context(), id, q.PlanSHA256)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			if r.Context().Err() != nil || len(res) == 0 || len(res) > w.OwnerFeeExitRecoveryReadMaxV5 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			original := bytes.Clone(res)
			// Native row is JSONB text, not a Go-canonical reconstruction.
			// Its unsigned scope is restricted even when no recovery signature
			// is requested. A cancel-only actor cannot read close evidence.
			var scope struct {
				Version          int    `json:"version"`
				Lane             string `json:"lane"`
				Kind             string `json:"kind"`
				ReleaseRef       string `json:"releaseRef"`
				ReleaseEpoch     int64  `json:"releaseEpoch"`
				Symbol           string `json:"symbol"`
				WriterID         string `json:"writerId"`
				WriterGeneration int64  `json:"writerGeneration"`
				OuterPlanSHA256  string `json:"outerPlanSha256"`
			}
			if json.Unmarshal(original, &scope) != nil || scope.Version != 5 || scope.Lane != w.OwnerFeeLaneV1 || scope.ReleaseRef != id.ReleaseRef || scope.ReleaseEpoch != id.ReleaseEpoch || scope.Symbol != id.Symbol || scope.WriterID != id.WriterID || scope.WriterGeneration != id.Generation || scope.OuterPlanSHA256 != q.PlanSHA256 || !(scope.Kind == "CANCEL" || a.CloseEnabled && (scope.Kind == "WHOLE_PAIRED_CLOSE" || scope.Kind == "PARTIAL_PAIRED_CLOSE")) || r.Context().Err() != nil {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, original, w.OwnerFeeExitRecoveryReadMaxV5)
		case w.AtomicFeeV5ExitObservationPath:
			var q w.AtomicFeeV5ExitObservationRequest
			if !atomicV3Canonical(raw, &q) || q.Symbol != id.Symbol {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
			defer cancel()
			res, expires, e := feeV5ExitObserve(ctx, a, id, q)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			b, e := json.Marshal(res)
			if e != nil || len(b) == 0 || len(b) > 8<<20 || ctx.Err() != nil || expires <= time.Now().Unix() {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			out.Header().Set("Content-Type", "application/json")
			out.WriteHeader(http.StatusOK)
			_, _ = out.Write(b)
		}
	}), nil
}
