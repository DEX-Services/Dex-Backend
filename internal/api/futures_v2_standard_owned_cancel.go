package api

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"strconv"

	"github.com/dex/dex-backend/internal/repo"
)

const (
	StandardFuturesV2OwnedCancelResolvePath = "/internal/v2/futures/owned-cancel/resolve"
	StandardFuturesV2OwnedCancelExecutePath = "/internal/v2/futures/owned-cancel/execute"
)

type StandardOwnedCancelApply func(context.Context, repo.StandardV2WriteIdentity, repo.StandardFuturesV2CancelInput) (repo.StandardFuturesV2CancelResult, error)

// NewStandardV2OwnedCancelEndpoint is for the explicitly configured private mTLS
// listener only. It cannot issue, change or use custody authority.
func NewStandardV2OwnedCancelEndpoint(grants []StandardV2SettlementEndpointGrant, execute bool, apply StandardOwnedCancelApply) (http.Handler, error) {
	path := StandardFuturesV2OwnedCancelResolvePath
	if execute {
		path = StandardFuturesV2OwnedCancelExecutePath
	}
	return newScopedV2OwnedCancelEndpoint(grants, path, 9, standardV2SettlementContract.MatchString, apply)
}

const (
	BI2XHeldOwnedCancelResolvePath = "/internal/v2/futures/bi2x/held/cancel/resolve"
	BI2XHeldOwnedCancelExecutePath = "/internal/v2/futures/bi2x/held/cancel/execute"
)

// This explicitly held singleton is not mounted by normal startup. Its
// authority must be the distinct BI2X resolver/executor, not a legacy writer.
func NewBI2XHeldOwnedCancelEndpoint(g StandardV2SettlementEndpointGrant, allowedHeld, execute bool, apply StandardOwnedCancelApply) (http.Handler, error) {
	if !allowedHeld {
		return nil, errors.New("held BI2X cancellation is disabled")
	}
	path := BI2XHeldOwnedCancelResolvePath
	if execute {
		path = BI2XHeldOwnedCancelExecutePath
	}
	return newScopedV2OwnedCancelEndpoint([]StandardV2SettlementEndpointGrant{g}, path, 1,
		func(s string) bool { return s == repo.BI2XHeldSymbol }, apply)
}

func newScopedV2OwnedCancelEndpoint(grants []StandardV2SettlementEndpointGrant, path string, max int, accept func(string) bool, apply StandardOwnedCancelApply) (http.Handler, error) {
	if apply == nil || len(grants) == 0 || len(grants) > max {
		return nil, errors.New("private Futures V2 owned cancellation needs exact scopes")
	}
	byContract := make(map[string]StandardV2SettlementEndpointGrant, len(grants))
	for _, g := range grants {
		if !accept(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) ||
			!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) ||
			byContract[g.Contract].Contract != "" {
			return nil, errors.New("invalid or duplicate Futures V2 owned cancellation scope")
		}
		byContract[g.Contract] = g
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
		if !ok || len(r.Header.Values("Origin")) != 0 || len(r.Header.Values("Cookie")) != 0 ||
			len(r.Header.Values("Authorization")) != 0 {
			writeError(out, http.StatusUnauthorized, "verified private owned cancellation identity required")
			return
		}
		one := func(name string) string {
			v := r.Header.Values(name)
			if len(v) != 1 {
				return ""
			}
			return v[0]
		}
		writer, epoch, lease := one("X-BitDx-Writer"), one("X-BitDx-Writer-Epoch"), one("X-BitDx-Lease-Token")
		gen, e := strconv.ParseInt(epoch, 10, 64)
		if e != nil || gen < 1 || strconv.FormatInt(gen, 10) != epoch || !standardV2SettlementWriter.MatchString(writer) ||
			!standardV2SettlementOpaque.MatchString(lease) {
			writeError(out, http.StatusBadRequest, "invalid owned cancellation fence")
			return
		}
		mt, _, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || mt != "application/json" || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(out, r.Body, 4096)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		var in repo.StandardFuturesV2CancelInput
		if e != nil || json.Unmarshal(raw, &in) != nil {
			writeError(out, http.StatusBadRequest, "invalid owned cancellation request")
			return
		}
		canonical, _ := json.Marshal(in)
		if !bytes.Equal(canonical, raw) {
			writeError(out, http.StatusBadRequest, "invalid owned cancellation request")
			return
		}
		g := byContract[in.Command.Symbol]
		if g.Contract == "" || g.Writer != writer || g.ClientURI != uri {
			writeError(out, http.StatusForbidden, "owned cancellation scope not authorized")
			return
		}
		if len(r.Header.Values("X-BitDx-Gateway-Ticket")) != 0 || len(r.Header.Values("X-BitDx-V2-Gateway-Proof")) != 0 {
			writeError(out, http.StatusBadRequest, "opening tickets cannot authorize cancellation")
			return
		}
		got, e := apply(r.Context(), repo.StandardV2WriteIdentity{WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef,
			ReleaseEpoch: g.ReleaseEpoch, OrderMode: "LIMIT_GTC", LeaseToken: lease, Generation: gen}, in)
		switch {
		case errors.Is(e, repo.ErrStandardV2WriteInvalid):
			writeError(out, http.StatusBadRequest, "invalid owned cancellation request")
		case errors.Is(e, repo.ErrStandardV2WriteConflict):
			writeError(out, http.StatusConflict, "owned cancellation not approved or current")
		case e != nil:
			writeError(out, http.StatusServiceUnavailable, "owned cancellation unavailable; reconcile or retry exact request")
		default:
			writeJSON(out, http.StatusOK, got)
		}
	}), nil
}
