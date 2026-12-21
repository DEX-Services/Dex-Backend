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
	StandardFuturesV2PublicationPath = "/internal/v2/futures/publication-authority"
	StandardV2PublisherEpochHeader   = "X-BitDx-Publisher-Epoch"
	StandardV2PublisherTokenHeader   = "X-BitDx-Publisher-Token"
)

type StandardV2PublicationGrant struct {
	Contract     string `json:"contract"`
	ClientURI    string `json:"clientURI"`
	ReleaseRef   string `json:"releaseRef"`
	ReleaseEpoch int64  `json:"releaseEpoch"`
	Destination  string `json:"destination"`
}

type StandardV2PublicationDispatch func(context.Context, repo.StandardV2PublicationIdentity, repo.StandardV2PublicationRequest) (repo.StandardV2PublicationReply, error)

func NewStandardV2PublicationEndpoint(grants []StandardV2PublicationGrant, dispatch StandardV2PublicationDispatch) (http.Handler, error) {
	if dispatch == nil || len(grants) == 0 || len(grants) > 9 {
		return nil, errors.New("private publication authority needs exact scoped grants")
	}
	byContract := make(map[string]StandardV2PublicationGrant, len(grants))
	for _, g := range grants {
		if !standardV2SettlementContract.MatchString(g.Contract) || !validSettlementClientURI(g.ClientURI) ||
			!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 ||
			!standardV2SettlementIdentity.MatchString(g.Destination) || byContract[g.Contract].Contract != "" {
			return nil, errors.New("invalid or duplicate private publication scope")
		}
		byContract[g.Contract] = g
	}
	return newScopedV2PublicationEndpoint(StandardFuturesV2PublicationPath, byContract, dispatch, nil), nil
}

func newScopedV2PublicationEndpoint(path string, byContract map[string]StandardV2PublicationGrant, dispatch StandardV2PublicationDispatch,
	pin func(*http.Request) bool) http.Handler {
	return http.HandlerFunc(func(out http.ResponseWriter, req *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		if req.URL.EscapedPath() != path || req.URL.RawQuery != "" || req.URL.ForceQuery {
			http.NotFound(out, req)
			return
		}
		if req.Method != http.MethodPost {
			out.Header().Set("Allow", "POST")
			writeError(out, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		uri, ok := verifiedSettlementClientURI(req)
		if !ok || (pin != nil && !pin(req)) || len(req.Header.Values("Authorization")) != 0 || len(req.Header.Values("Cookie")) != 0 ||
			len(req.Header.Values("Origin")) != 0 || len(req.Header.Values("X-BitDx-Writer")) != 0 ||
			len(req.Header.Values("X-BitDx-Writer-Epoch")) != 0 || len(req.Header.Values("X-BitDx-Lease-Token")) != 0 ||
			len(req.Header.Values("X-BitDx-Gateway-Ticket")) != 0 {
			writeError(out, http.StatusUnauthorized, "verified private publisher required")
			return
		}
		one := func(name string) string {
			v := req.Header.Values(name)
			if len(v) != 1 {
				return ""
			}
			return v[0]
		}
		epoch, token := one(StandardV2PublisherEpochHeader), one(StandardV2PublisherTokenHeader)
		gen, e := strconv.ParseInt(epoch, 10, 64)
		if e != nil || gen < 1 || strconv.FormatInt(gen, 10) != epoch || !standardV2SettlementOpaque.MatchString(token) {
			writeError(out, http.StatusBadRequest, "invalid publisher grant")
			return
		}
		mt, _, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || mt != "application/json" || len(req.Header.Values("Content-Encoding")) != 0 {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		req.Body = http.MaxBytesReader(out, req.Body, 4096)
		defer req.Body.Close()
		raw, e := io.ReadAll(req.Body)
		var in repo.StandardV2PublicationRequest
		if e != nil || json.Unmarshal(raw, &in) != nil {
			writeError(out, http.StatusBadRequest, "invalid private publication request")
			return
		}
		canonical, _ := json.Marshal(in)
		if !bytes.Equal(canonical, raw) {
			writeError(out, http.StatusBadRequest, "invalid private publication request")
			return
		}
		g, ok := byContract[in.Symbol]
		if !ok || uri != g.ClientURI {
			writeError(out, http.StatusForbidden, "publisher scope not authorized")
			return
		}
		got, e := dispatch(req.Context(), repo.StandardV2PublicationIdentity{
			Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch,
			Destination: g.Destination, GrantEpoch: gen, GrantToken: token,
		}, in)
		switch {
		case errors.Is(e, repo.ErrStandardV2WriteInvalid):
			writeError(out, http.StatusBadRequest, "invalid private publication request")
		case errors.Is(e, repo.ErrStandardV2WriteConflict):
			writeError(out, http.StatusConflict, "publication evidence or grant not current")
		case e != nil:
			writeError(out, http.StatusServiceUnavailable, "publication authority unavailable; reconcile or retry exact request")
		default:
			writeJSON(out, http.StatusOK, got)
		}
	})
}
