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

type HistoricalReleaseObservationSignerV1 interface {
	SignHistoricalRelease(context.Context, w.HistoricalReleaseIndependentSignRequestV1) (w.HistoricalReleaseIndependentSignReplyV1, error)
}
type HistoricalReleaseTransportAuthoritiesV1 struct {
	ExecuteEnabled                              bool
	FeeCumulativeExitAware                      bool
	Execute                                     func(context.Context, repo.StandardV2WriteIdentity, []byte, w.HistoricalReleaseProofV1) (repo.HistoricalReleaseResultV1, error)
	ReadOriginal                                func(context.Context, repo.StandardV2WriteIdentity, []byte) ([]byte, error)
	OriginalPin                                 w.HistoricalReleasePinV1
	OrderID, ActionRef, CurrentAuthorityRef     string
	CurrentLatestExpiryUnix                     int64
	CurrentRelease, CurrentCheckpoint, Recovery repo.AtomicV3SignerPin
	Signer                                      HistoricalReleaseObservationSignerV1
}

func historicalReleaseSignerPresentV1(s HistoricalReleaseObservationSignerV1) bool {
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
func historicalReleaseExactPlanV1(id repo.StandardV2WriteIdentity, a HistoricalReleaseTransportAuthoritiesV1, symbol string, raw []byte) (w.HistoricalReleasePlanV1, error) {
	p, e := w.DecodeHistoricalReleasePlanV1(raw)
	if e != nil || symbol != id.Symbol || p.Symbol != id.Symbol || p.ReleaseRef != id.ReleaseRef || p.ReleaseEpoch != id.ReleaseEpoch || p.Lane != a.OriginalPin.Lane || p.OwnerID != a.OriginalPin.OwnerID || p.OrderID != a.OrderID || p.ActionRef != a.ActionRef || p.ReleaseAuthorityRef != a.OriginalPin.AuthorityRef || p.ReleaseAuthoritySHA256 != a.OriginalPin.AuthoritySHA256 || p.CancelWriterID != a.OriginalPin.WriterID || p.CancelWriterGeneration != a.OriginalPin.WriterGeneration || p.CancelLeaseSHA256 != a.OriginalPin.LeaseSHA256 || p.CheckpointRef != a.OriginalPin.CheckpointRef || p.ExpiresUnix > a.OriginalPin.LatestExpiryUnix {
		return w.HistoricalReleasePlanV1{}, repo.ErrStandardV2WriteInvalid
	}
	return p, nil
}
func historicalReleaseProofForRequestV1(q w.HistoricalReleaseCancelRequestV1) (w.HistoricalReleaseProofV1, error) {
	if len(q.OwnerSignature) != 64 || len(q.ReleaseSignature) != 64 || len(q.CheckpointSignature) != 64 {
		return w.HistoricalReleaseProofV1{}, repo.ErrStandardV2WriteInvalid
	}
	return w.HistoricalReleaseProofV1{OwnerSignature: bytes.Clone(q.OwnerSignature), ReleaseSignature: bytes.Clone(q.ReleaseSignature), CheckpointSignature: bytes.Clone(q.CheckpointSignature)}, nil
}
func historicalReleaseCurrentPinV1(id repo.StandardV2WriteIdentity, a HistoricalReleaseTransportAuthoritiesV1, q w.HistoricalReleaseObservationRequestV1, now int64) (w.HistoricalReleaseRecoveryPinV1, error) {
	var z w.HistoricalReleaseRecoveryPinV1
	lease := sha256.Sum256([]byte(id.LeaseToken))
	digest := hex.EncodeToString(lease[:])
	cp := w.HistoricalReleaseCurrentCheckpointPinV1{Lane: a.OriginalPin.Lane, ReleaseRef: id.ReleaseRef, Symbol: id.Symbol, AuthorityRef: a.CurrentAuthorityRef, CancelWriterID: id.WriterID, CancelLeaseSHA256: digest, ReleaseEpoch: id.ReleaseEpoch, CancelWriterGeneration: id.Generation, LatestExpiryUnix: a.CurrentLatestExpiryUnix, Release: w.HistoricalReleaseSignerPinV1{Ref: a.CurrentRelease.Ref, Key: a.CurrentRelease.PublicKey}, Checkpoint: w.HistoricalReleaseSignerPinV1{Ref: a.CurrentCheckpoint.Ref, Key: a.CurrentCheckpoint.PublicKey}}
	c, e := w.VerifyHistoricalReleaseCurrentCheckpointV1(q.CurrentCheckpoint, q.CurrentReleaseSignature, q.CurrentCheckpointSignature, cp, now)
	if e != nil {
		return z, repo.ErrStandardV2WriteConflict
	}
	rel, chk := sha256.Sum256(a.CurrentRelease.PublicKey), sha256.Sum256(a.CurrentCheckpoint.PublicKey)
	return w.HistoricalReleaseRecoveryPinV1{Lane: c.Lane, ReleaseRef: c.ReleaseRef, Symbol: c.Symbol, OwnerID: a.OriginalPin.OwnerID, OrderID: a.OrderID, ActionRef: a.ActionRef, ReleaseEpoch: c.ReleaseEpoch, AuthorityRef: c.AuthorityRef, CancelWriterID: c.CancelWriterID, CancelLeaseSHA256: c.CancelLeaseSHA256, CurrentCheckpointRef: c.CurrentCheckpointRef, CancelWriterGeneration: c.CancelWriterGeneration, CurrentSourceSequence: c.CurrentSourceSequence, CurrentBookSequence: c.CurrentBookSequence, CurrentSourceSHA256: c.CurrentSourceSHA256, CurrentBookSHA256: c.CurrentBookSHA256, RecoverySignerRef: a.Recovery.Ref, CurrentCheckpointSignerRef: a.CurrentCheckpoint.Ref, CurrentCheckpointSignerSHA256: hex.EncodeToString(chk[:]), CurrentReleaseSignerRef: a.CurrentRelease.Ref, CurrentReleaseSignerSHA256: hex.EncodeToString(rel[:]), RecoverySigner: bytes.Clone(a.Recovery.PublicKey), ExpiresUnix: c.ExpiresUnix}, nil
}
func historicalReleaseObserveV1(ctx context.Context, a HistoricalReleaseTransportAuthoritiesV1, id repo.StandardV2WriteIdentity, q w.HistoricalReleaseObservationRequestV1) (w.HistoricalReleaseSignedObservationReplyV1, int64, error) {
	var z w.HistoricalReleaseSignedObservationReplyV1
	if ctx == nil || ctx.Err() != nil {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	p, e := historicalReleaseExactPlanV1(id, a, q.Symbol, q.Plan)
	if e != nil {
		return z, 0, e
	}
	proof, e := historicalReleaseProofForRequestV1(q.HistoricalReleaseCancelRequestV1)
	if e != nil {
		return z, 0, e
	}
	now := time.Now().Unix()
	// Original approval is historical authenticity only; it is never
	// an authorization to execute a currently expired original action.
	if p.ObservedUnix > now {
		return z, 0, repo.ErrStandardV2WriteConflict
	}
	if _, e = w.VerifyHistoricalReleasePlanV1(q.Plan, proof, a.OriginalPin, p.ObservedUnix); e != nil {
		return z, 0, repo.ErrStandardV2WriteConflict
	}
	pin, e := historicalReleaseCurrentPinV1(id, a, q, now)
	if e != nil {
		return z, 0, e
	}
	raw, e := a.ReadOriginal(ctx, id, bytes.Clone(q.Plan))
	if e != nil {
		return z, 0, e
	}
	if len(raw) == 0 || len(raw) > 4<<20 || ctx.Err() != nil {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	raw = bytes.Clone(raw)
	in := w.HistoricalReleaseIndependentSignRequestV1{HistoricalReleaseObservationRequestV1: w.HistoricalReleaseObservationRequestV1{HistoricalReleaseCancelRequestV1: w.HistoricalReleaseCancelRequestV1{Symbol: id.Symbol, Plan: bytes.Clone(q.Plan), OwnerSignature: bytes.Clone(proof.OwnerSignature), ReleaseSignature: bytes.Clone(proof.ReleaseSignature), CheckpointSignature: bytes.Clone(proof.CheckpointSignature)}, CurrentCheckpoint: bytes.Clone(q.CurrentCheckpoint), CurrentReleaseSignature: bytes.Clone(q.CurrentReleaseSignature), CurrentCheckpointSignature: bytes.Clone(q.CurrentCheckpointSignature)}, Reader: bytes.Clone(raw), CurrentLeaseSHA256: pin.CancelLeaseSHA256}
	signed, e := a.Signer.SignHistoricalRelease(ctx, in)
	if e != nil || len(signed.Manifest) == 0 || len(signed.Manifest) > 8192 || len(signed.Signature) != 64 || ctx.Err() != nil {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	signed.Manifest = bytes.Clone(signed.Manifest)
	signed.Signature = bytes.Clone(signed.Signature)
	verify := w.VerifyHistoricalReleaseRecoveryV1
	if a.FeeCumulativeExitAware {
		verify = w.VerifyHistoricalReleaseFeeCumulativeRecoveryV1
	}
	v, e := verify(pin, a.OriginalPin, proof, q.Plan, raw, signed.Manifest, signed.Signature, time.Now().Unix())
	if e != nil {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	expiry, ok := v.ObservationExpiresUnix()
	now = time.Now().Unix()
	if !ok || ctx.Err() != nil || expiry <= now || pin.ExpiresUnix <= now {
		return z, 0, repo.ErrStandardV2WriteUnavailable
	}
	if expiry > pin.ExpiresUnix {
		expiry = pin.ExpiresUnix
	}
	return w.HistoricalReleaseSignedObservationReplyV1{Reader: raw, Manifest: signed.Manifest, Signature: signed.Signature}, expiry, nil
}
func NewHistoricalReleasePrivateEndpointV1(g StandardV2SettlementEndpointGrant, a HistoricalReleaseTransportAuthoritiesV1) (http.Handler, error) {
	bad := func() (http.Handler, error) {
		return nil, errors.New("exact historical release-only private role required")
	}
	o := a.OriginalPin
	if a.FeeCumulativeExitAware && o.Lane != "STOCK_FEE_V1" {
		return bad()
	}
	if !standardV2SettlementWriter.MatchString(g.Writer) || !standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) || a.ReadOriginal == nil || !historicalReleaseSignerPresentV1(a.Signer) || o.ReleaseRef != g.ReleaseRef || o.ReleaseEpoch != g.ReleaseEpoch || o.Symbol != g.Contract || !standardV2SettlementIdentity.MatchString(o.OwnerID) || !standardV2SettlementIdentity.MatchString(a.OrderID) || !standardV2SettlementIdentity.MatchString(a.ActionRef) || !standardV2SettlementIdentity.MatchString(a.CurrentAuthorityRef) || a.CurrentLatestExpiryUnix <= time.Now().Unix() || !atomicV3HexDigest(o.LeaseSHA256) || !atomicV3HexDigest(o.AuthoritySHA256) || !standardV2SettlementIdentity.MatchString(o.AuthorityRef) || !standardV2SettlementIdentity.MatchString(o.CheckpointRef) || !standardV2SettlementWriter.MatchString(o.WriterID) || o.WriterGeneration < 1 || o.LatestExpiryUnix <= 0 {
		return bad()
	}
	if !(o.Lane == "BI2X_ONLY" && g.Contract == "BI2X-BI2XUSD" || (o.Lane == "STOCK_ZERO_V3" || o.Lane == "STOCK_FEE_V1") && nativePrestateStockV1(g.Contract)) {
		return bad()
	}
	for _, k := range []ed25519.PublicKey{o.Owner, o.Release, o.Checkpoint, a.CurrentRelease.PublicKey, a.CurrentCheckpoint.PublicKey, a.Recovery.PublicKey} {
		if len(k) != 32 {
			return bad()
		}
	}
	a.OriginalPin.Owner = bytes.Clone(o.Owner)
	a.OriginalPin.Release = bytes.Clone(o.Release)
	a.OriginalPin.Checkpoint = bytes.Clone(o.Checkpoint)
	orig := []repo.AtomicV3SignerPin{{Ref: o.OwnerSignerRef, PublicKey: a.OriginalPin.Owner}, {Ref: o.ReleaseSignerRef, PublicKey: a.OriginalPin.Release}, {Ref: o.CheckpointSignerRef, PublicKey: a.OriginalPin.Checkpoint}}
	for _, p := range []*repo.AtomicV3SignerPin{&a.CurrentRelease, &a.CurrentCheckpoint, &a.Recovery} {
		p.PublicKey = bytes.Clone(p.PublicKey)
		if !atomicV3GoodSigner(*p) {
			return bad()
		}
	}
	sameRole := func(x, y repo.AtomicV3SignerPin) bool { return x.Ref == y.Ref && bytes.Equal(x.PublicKey, y.PublicKey) }
	overlaps := func(x, y repo.AtomicV3SignerPin) bool { return x.Ref == y.Ref || bytes.Equal(x.PublicKey, y.PublicKey) }
	for j, x := range orig {
		if !atomicV3GoodSigner(x) || overlaps(x, a.Recovery) {
			return bad()
		}
		for k := 0; k < j; k++ {
			if overlaps(x, orig[k]) {
				return bad()
			}
		}
		if overlaps(x, a.CurrentRelease) && (j != 1 || !sameRole(x, a.CurrentRelease)) {
			return bad()
		}
		if overlaps(x, a.CurrentCheckpoint) && (j != 2 || !sameRole(x, a.CurrentCheckpoint)) {
			return bad()
		}
	}
	if overlaps(a.CurrentRelease, a.CurrentCheckpoint) || overlaps(a.CurrentRelease, a.Recovery) || overlaps(a.CurrentCheckpoint, a.Recovery) {
		return bad()
	}
	if a.ExecuteEnabled {
		if a.Execute == nil || o.AuthorityRef != a.CurrentAuthorityRef || o.WriterID != g.Writer || o.LatestExpiryUnix <= time.Now().Unix() || o.LatestExpiryUnix > a.CurrentLatestExpiryUnix || !sameRole(orig[1], a.CurrentRelease) || !sameRole(orig[2], a.CurrentCheckpoint) {
			return bad()
		}
	} else if a.Execute != nil {
		return bad()
	}
	return http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		path := r.URL.EscapedPath()
		if r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(out, r)
			return
		}
		var cap int64
		switch path {
		case w.HistoricalReleaseCancelPathV1, w.HistoricalReleaseObservationPathV1:
			cap = 128 << 10
		case w.HistoricalReleaseOriginalPathV1:
			cap = 32 << 10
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
			writeError(out, http.StatusUnauthorized, "verified private historical release-only identity required")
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
		r.Body = http.MaxBytesReader(out, r.Body, cap)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		if e != nil {
			atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
			return
		}
		if r.Context().Err() != nil || time.Now().Unix() >= a.CurrentLatestExpiryUnix {
			atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
			return
		}
		id := repo.StandardV2WriteIdentity{WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, OrderMode: repo.HistoricalReleaseModeV1, LeaseToken: lease, Generation: gen}
		switch path {
		case w.HistoricalReleaseCancelPathV1:
			if !a.ExecuteEnabled {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			var q w.HistoricalReleaseCancelRequestV1
			if !atomicV3Canonical(raw, &q) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			if _, e := historicalReleaseExactPlanV1(id, a, q.Symbol, q.Plan); e != nil {
				atomicV3WriteError(out, e)
				return
			}
			proof, e := historicalReleaseProofForRequestV1(q)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			digest := sha256.Sum256([]byte(id.LeaseToken))
			now := time.Now().Unix()
			if id.WriterID != a.OriginalPin.WriterID || id.Generation != a.OriginalPin.WriterGeneration || hex.EncodeToString(digest[:]) != a.OriginalPin.LeaseSHA256 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteConflict)
				return
			}
			p, e := w.VerifyHistoricalReleasePlanV1(q.Plan, proof, a.OriginalPin, now)
			if e != nil {
				atomicV3WriteError(out, repo.ErrStandardV2WriteConflict)
				return
			}
			result, e := a.Execute(r.Context(), id, bytes.Clone(q.Plan), proof)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			if r.Context().Err() != nil || time.Now().Unix() >= p.ExpiresUnix || time.Now().Unix() >= a.CurrentLatestExpiryUnix || len(result.Original) == 0 || len(result.Original) > 8192 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, bytes.Clone(result.Original), 8192)
		case w.HistoricalReleaseOriginalPathV1:
			var q w.HistoricalReleaseOriginalRequestV1
			if !atomicV3Canonical(raw, &q) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			if _, e := historicalReleaseExactPlanV1(id, a, q.Symbol, q.Plan); e != nil {
				atomicV3WriteError(out, e)
				return
			}
			b, e := a.ReadOriginal(r.Context(), id, bytes.Clone(q.Plan))
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			if r.Context().Err() != nil || time.Now().Unix() >= a.CurrentLatestExpiryUnix || len(b) == 0 || len(b) > 4<<20 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, bytes.Clone(b), 4<<20)
		case w.HistoricalReleaseObservationPathV1:
			var q w.HistoricalReleaseObservationRequestV1
			if !atomicV3Canonical(raw, &q) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			obs, expiry, e := historicalReleaseObserveV1(r.Context(), a, id, q)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			b, e := json.Marshal(obs)
			if e != nil || len(b) > 6<<20 || r.Context().Err() != nil || time.Now().Unix() >= expiry {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, b, 6<<20)
		}
	}), nil
}
