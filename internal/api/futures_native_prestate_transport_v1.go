package api

import (
	"bytes"
	"context"
	"errors"
	"io"
	"mime"
	"net/http"
	"strconv"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type NativePrestateReadV1 func(context.Context, repo.StandardV2WriteIdentity) ([]byte, error)

func nativePrestateStockV1(s string) bool {
	switch s {
	case "BTC-BI2XUSD", "ETH-BI2XUSD", "AVAX-BI2XUSD", "LINK-BI2XUSD", "SOL-BI2XUSD", "DOGE-BI2XUSD", "TAO-BI2XUSD", "ADA-BI2XUSD", "XRP-BI2XUSD":
		return true
	}
	return false
}
func NewStockPrestatePrivateEndpointV1(g StandardV2SettlementEndpointGrant, read NativePrestateReadV1) (http.Handler, error) {
	if !nativePrestateStockV1(g.Contract) {
		return nil, errors.New("exact stock prestate scope required")
	}
	return newNativePrestatePrivateEndpointV1(g, read, w.NativeStockPrestatePathV1, repo.StandardV3AtomicOrderMode)
}
func NewBI2XPrestatePrivateEndpointV1(g StandardV2SettlementEndpointGrant, read NativePrestateReadV1) (http.Handler, error) {
	if g.Contract != "BI2X-BI2XUSD" {
		return nil, errors.New("exact BI2X prestate scope required")
	}
	return newNativePrestatePrivateEndpointV1(g, read, w.NativeBI2XPrestatePathV1, repo.StandardBI2XAtomicOrderModeV4)
}
func NewFeePrestatePrivateEndpointV1(g StandardV2SettlementEndpointGrant, read NativePrestateReadV1) (http.Handler, error) {
	if !nativePrestateStockV1(g.Contract) {
		return nil, errors.New("exact fee prestate scope required")
	}
	return newFeePrestatePrivateEndpointV1(g, read, false)
}

// The only difference is unsigned source grammar, selected by the
// protected fee listener configuration. Neither variant grants authority.
func NewFeeCumulativePrestatePrivateEndpointV1(g StandardV2SettlementEndpointGrant, read NativePrestateReadV1) (http.Handler, error) {
	return newFeePrestatePrivateEndpointV1(g, read, true)
}
func newFeePrestatePrivateEndpointV1(g StandardV2SettlementEndpointGrant, read NativePrestateReadV1, cumulative bool) (http.Handler, error) {
	if !nativePrestateStockV1(g.Contract) || read == nil {
		return nil, errors.New("exact fee prestate scope required")
	}
	bounded := func(ctx context.Context, id repo.StandardV2WriteIdentity) ([]byte, error) {
		raw, e := read(ctx, id)
		if e != nil {
			return nil, e
		}
		if ctx.Err() != nil || len(raw) == 0 || len(raw) > 4<<20 {
			return nil, repo.ErrStandardV2WriteUnavailable
		}
		raw = bytes.Clone(raw)
		if !w.ValidateNativeFeePrestateProjectionV1(raw, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, cumulative) || ctx.Err() != nil {
			return nil, repo.ErrStandardV2WriteUnavailable
		}
		return raw, nil
	}
	return newNativePrestatePrivateEndpointV1(g, bounded, w.NativeFeePrestatePathV1, repo.StandardFeeAtomicOrderModeV1)
}
func newNativePrestatePrivateEndpointV1(g StandardV2SettlementEndpointGrant, read NativePrestateReadV1, path, mode string) (http.Handler, error) {
	if read == nil || !standardV2SettlementWriter.MatchString(g.Writer) || !standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) {
		return nil, errors.New("exact private prestate role required")
	}
	return http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.EscapedPath() != path || r.URL.RawQuery != "" || r.URL.ForceQuery {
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
			writeError(out, http.StatusUnauthorized, "verified private prestate identity required")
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
		r.Body = http.MaxBytesReader(out, r.Body, 1024)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		var q w.NativePrestateRequestV1
		if e != nil || !atomicV3Canonical(raw, &q) || q.Symbol != g.Contract {
			atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
			return
		}
		id := repo.StandardV2WriteIdentity{WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, OrderMode: mode, LeaseToken: lease, Generation: gen}
		result, e := read(r.Context(), id)
		if e != nil {
			atomicV3WriteError(out, e)
			return
		}
		if r.Context().Err() != nil || len(result) == 0 || len(result) > 4<<20 {
			atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
			return
		}
		atomicV3Raw(out, bytes.Clone(result), 4<<20)
	}), nil
}
