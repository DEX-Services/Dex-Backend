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

const StandardFuturesV2OpeningResolvePath = "/internal/v2/futures/owned-order/resolve"

type StandardOpeningResolve func(context.Context, repo.StandardV2WriteIdentity, repo.StandardV2OpeningResolveRequest, string) (repo.StandardV2OpeningResolveReply, error)

// NewStandardV2OpeningResolverEndpoint is for the explicitly configured private mTLS
// listener only. It cannot issue, change or use custody authority.
func NewStandardV2OpeningResolverEndpoint(grants []StandardV2SettlementEndpointGrant, resolve StandardOpeningResolve) (http.Handler, error) {
	if resolve == nil || len(grants) == 0 || len(grants) > 9 {
		return nil, errors.New("private Futures V2 opening proof resolver needs exact scopes")
	}
	byContract := make(map[string]StandardV2SettlementEndpointGrant, len(grants))
	for _, g := range grants {
		if !standardV2SettlementContract.MatchString(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) ||
			!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) ||
			byContract[g.Contract].Contract != "" {
			return nil, errors.New("invalid or duplicate Futures V2 opening proof resolver scope")
		}
		byContract[g.Contract] = g
	}
	return http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.EscapedPath() != StandardFuturesV2OpeningResolvePath || r.URL.RawQuery != "" || r.URL.ForceQuery {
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
			writeError(out, http.StatusUnauthorized, "verified private opening proof resolver identity required")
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
			writeError(out, http.StatusBadRequest, "invalid opening proof resolver fence")
			return
		}
		mt, _, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || mt != "application/json" || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(out, r.Body, 1024)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		var in repo.StandardV2OpeningResolveRequest
		if e != nil || json.Unmarshal(raw, &in) != nil {
			writeError(out, http.StatusBadRequest, "invalid opening proof resolver request")
			return
		}
		canonical, _ := json.Marshal(in)
		if !bytes.Equal(canonical, raw) {
			writeError(out, http.StatusBadRequest, "invalid opening proof resolver request")
			return
		}
		g := byContract[in.Symbol]
		if g.Contract == "" || g.Writer != writer || g.ClientURI != uri {
			writeError(out, http.StatusForbidden, "opening proof resolver scope not authorized")
			return
		}
		ticket := one("X-BitDx-Gateway-Ticket")
		if !repo.StandardV2OpeningOpaqueTicket.MatchString(ticket) {
			writeError(out, http.StatusUnauthorized, "independent gateway ticket required")
			return
		}
		got, e := resolve(r.Context(), repo.StandardV2WriteIdentity{
			WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch,
			OrderMode: "LIMIT_GTC", LeaseToken: lease, Generation: gen,
		}, in, ticket)
		switch {
		case errors.Is(e, repo.ErrStandardV2WriteInvalid):
			writeError(out, http.StatusBadRequest, "invalid opening proof resolver request")
		case errors.Is(e, repo.ErrStandardV2WriteConflict):
			writeError(out, http.StatusConflict, "opening proof resolver not approved or current")
		case e != nil:
			writeError(out, http.StatusServiceUnavailable, "opening proof resolver unavailable; reconcile or retry exact request")
		default:
			writeJSON(out, http.StatusOK, got)
		}
	}), nil
}
