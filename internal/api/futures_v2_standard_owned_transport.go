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

const StandardFuturesV2OwnedPath = "/internal/v2/futures/owned-authority"

type StandardOwnedDispatch func(context.Context, repo.StandardV2WriteIdentity, repo.StandardV2OwnedRequest, string) (repo.StandardV2OwnedReply, error)

// NewStandardV2OwnedEndpoint is for the explicitly configured private mTLS
// listener only. This is not user login or a route which can issue approvals.
func NewStandardV2OwnedEndpoint(grants []StandardV2SettlementEndpointGrant, dispatch StandardOwnedDispatch) (http.Handler, error) {
	if dispatch == nil || len(grants) == 0 || len(grants) > 9 {
		return nil, errors.New("private Futures V2 owned authority needs exact scopes")
	}
	byContract := make(map[string]StandardV2SettlementEndpointGrant, len(grants))
	for _, g := range grants {
		if !standardV2SettlementContract.MatchString(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) ||
			!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) ||
			byContract[g.Contract].Contract != "" {
			return nil, errors.New("invalid or duplicate Futures V2 owned authority scope")
		}
		byContract[g.Contract] = g
	}
	return http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.EscapedPath() != StandardFuturesV2OwnedPath || r.URL.RawQuery != "" || r.URL.ForceQuery {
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
			writeError(out, http.StatusUnauthorized, "verified private owned authority identity required")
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
			writeError(out, http.StatusBadRequest, "invalid owned authority fence")
			return
		}
		mt, _, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || mt != "application/json" || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(out, r.Body, 24<<10)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		var in repo.StandardV2OwnedRequest
		if e != nil || json.Unmarshal(raw, &in) != nil {
			writeError(out, http.StatusBadRequest, "invalid owned authority request")
			return
		}
		canonical, _ := json.Marshal(in)
		if !bytes.Equal(canonical, raw) {
			writeError(out, http.StatusBadRequest, "invalid owned authority request")
			return
		}
		g := byContract[in.Symbol]
		if g.Contract == "" || g.Writer != writer || g.ClientURI != uri {
			writeError(out, http.StatusForbidden, "owned authority scope not authorized")
			return
		}
		var ticket string
		if in.Operation == "admit" {
			ticket = one("X-BitDx-Gateway-Ticket")
			if !standardV2SettlementOpaque.MatchString(ticket) {
				writeError(out, http.StatusUnauthorized, "independent gateway ticket required")
				return
			}
		} else if len(r.Header.Values("X-BitDx-Gateway-Ticket")) != 0 {
			writeError(out, http.StatusBadRequest, "gateway ticket not permitted")
			return
		}
		got, e := dispatch(r.Context(), repo.StandardV2WriteIdentity{
			WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch,
			OrderMode: "LIMIT_GTC", LeaseToken: lease, Generation: gen,
		}, in, ticket)
		switch {
		case errors.Is(e, repo.ErrStandardV2WriteInvalid):
			writeError(out, http.StatusBadRequest, "invalid owned authority request")
		case errors.Is(e, repo.ErrStandardV2WriteConflict), errors.Is(e, repo.ErrStandardV2WriteUnfunded):
			writeError(out, http.StatusConflict, "owned authority not approved or current")
		case e != nil:
			writeError(out, http.StatusServiceUnavailable, "owned authority unavailable; reconcile or retry exact request")
		default:
			writeJSON(out, http.StatusOK, got)
		}
	}), nil
}
