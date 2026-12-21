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

const StandardFuturesV2RecoveryPath = "/internal/v2/futures/recovery/snapshot"

type StandardRecoveryRead func(context.Context, repo.StandardV2WriteIdentity, repo.StandardV2RecoveryRequest) (repo.StandardV2RecoveryReply, error)

// NewStandardV2RecoveryEndpoint is mounted only on the separately configured
// private TLS 1.3 listener. It never admits an order or performs a wallet write.
func NewStandardV2RecoveryEndpoint(grants []StandardV2SettlementEndpointGrant, read StandardRecoveryRead) (http.Handler, error) {
	return newScopedV2RecoveryEndpoint(grants, read, StandardFuturesV2RecoveryPath, 9, standardV2SettlementContract.MatchString)
}

// Construct only an explicitly held BI2X endpoint. Neither standard service
// mounts it; the usual private route never accepts a BI2X grant.
const BI2XHeldRecoveryPath = "/internal/v2/futures/bi2x/held/recovery"

func NewBI2XHeldRecoveryEndpoint(grant StandardV2SettlementEndpointGrant, allowedHeld bool, read StandardRecoveryRead) (http.Handler, error) {
	if !allowedHeld {
		return nil, errors.New("held BI2X recovery is disabled")
	}
	return newScopedV2RecoveryEndpoint([]StandardV2SettlementEndpointGrant{grant}, read, BI2XHeldRecoveryPath, 1,
		func(s string) bool { return s == repo.BI2XHeldSymbol })
}

func newScopedV2RecoveryEndpoint(grants []StandardV2SettlementEndpointGrant, read StandardRecoveryRead, path string, max int, accept func(string) bool) (http.Handler, error) {
	if read == nil || len(grants) == 0 || len(grants) > max {
		return nil, errors.New("private Futures V2 recovery requires explicit scopes")
	}
	byContract := make(map[string]StandardV2SettlementEndpointGrant, len(grants))
	for _, g := range grants {
		if !accept(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) ||
			!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) ||
			byContract[g.Contract].Contract != "" {
			return nil, errors.New("invalid or duplicate Futures V2 recovery grant")
		}
		byContract[g.Contract] = g
	}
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
		clientURI, ok := verifiedSettlementClientURI(req)
		if !ok || len(req.Header.Values("Origin")) != 0 || len(req.Header.Values("Cookie")) != 0 ||
			len(req.Header.Values("Authorization")) != 0 {
			writeError(out, http.StatusUnauthorized, "verified private recovery identity required")
			return
		}
		one := func(name string) string {
			v := req.Header.Values(name)
			if len(v) != 1 {
				return ""
			}
			return v[0]
		}
		writer, rawGeneration, token := one("X-BitDx-Writer"), one("X-BitDx-Writer-Epoch"), one("X-BitDx-Lease-Token")
		gen, err := strconv.ParseInt(rawGeneration, 10, 64)
		if err != nil || gen < 1 || strconv.FormatInt(gen, 10) != rawGeneration || !standardV2SettlementWriter.MatchString(writer) ||
			!standardV2SettlementOpaque.MatchString(token) {
			writeError(out, http.StatusBadRequest, "invalid recovery fence")
			return
		}
		mt, _, err := mime.ParseMediaType(one("Content-Type"))
		if err != nil || mt != "application/json" || len(req.Header.Values("Content-Encoding")) != 0 {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		req.Body = http.MaxBytesReader(out, req.Body, 1024)
		defer req.Body.Close()
		raw, err := io.ReadAll(req.Body)
		var input repo.StandardV2RecoveryRequest
		if err != nil || json.Unmarshal(raw, &input) != nil {
			writeError(out, http.StatusBadRequest, "invalid recovery request")
			return
		}
		canonical, _ := json.Marshal(input)
		if !bytes.Equal(raw, canonical) || input.MinimumSequence < 1 || !standardV2SettlementIdentity.MatchString(input.CheckpointRef) {
			writeError(out, http.StatusBadRequest, "invalid recovery request")
			return
		}
		g := byContract[input.Symbol]
		if g.Contract == "" || g.ClientURI != clientURI || g.Writer != writer {
			writeError(out, http.StatusForbidden, "recovery scope not authorized")
			return
		}
		got, err := read(req.Context(), repo.StandardV2WriteIdentity{
			Symbol: g.Contract, WriterID: g.Writer, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch,
			Generation: gen, OrderMode: "LIMIT_GTC", LeaseToken: token,
		}, input)
		if errors.Is(err, repo.ErrStandardV2WriteConflict) {
			writeError(out, http.StatusConflict, "current sealed recovery unavailable")
			return
		}
		if err != nil || got.Sequence < input.MinimumSequence || len(got.Snapshot) == 0 || len(got.Snapshot) > 1<<20 ||
			len(got.Manifest) == 0 || len(got.Manifest) > 8192 || len(got.Signature) != 64 {
			writeError(out, http.StatusServiceUnavailable, "recovery authority unavailable")
			return
		}
		writeJSON(out, http.StatusOK, got)
	}), nil
}
