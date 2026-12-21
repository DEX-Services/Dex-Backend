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

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const (
	StandardV2OwnedClosePreparePath = "/internal/v2/futures/owned-close/prepare"
	StandardV2OwnedCloseExecutePath = "/internal/v2/futures/owned-close/execute"
	StandardV2OwnedCloseConfirmPath = "/internal/v2/futures/owned-close/confirm"
	// No caller-supplied workload authority is inferred from the body.
	// For prepare, this is the exact bound contract in canonical signed approval.
)

type StandardV2CloseActions struct {
	Prepare func(context.Context, repo.StandardV2WriteIdentity, repo.StandardV2ClosePrepareRequest) (repo.StandardV2ClosePrepareReply, error)
	Execute func(context.Context, repo.StandardV2WriteIdentity, wallet.Command) (repo.StandardV2CloseExecuteReply, error)
	Confirm func(context.Context, repo.StandardV2WriteIdentity, repo.StandardV2CloseConfirmRequest) (repo.StandardV2CloseConfirmReply, error)
}

func NewStandardV2OwnedCloseEndpoints(grants []StandardV2SettlementEndpointGrant, a StandardV2CloseActions) (http.Handler, error) {
	if a.Prepare == nil || a.Execute == nil || a.Confirm == nil || len(grants) == 0 || len(grants) > 9 {
		return nil, errors.New("private paired-close authority needs exact approved scope and three distinct actions")
	}
	byContract := make(map[string]StandardV2SettlementEndpointGrant, len(grants))
	for _, g := range grants {
		if g.Contract == "BI2X-BI2XUSD" || !standardV2SettlementContract.MatchString(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) ||
			!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) || byContract[g.Contract].Contract != "" {
			return nil, errors.New("invalid or duplicate private paired-close contract scope")
		}
		byContract[g.Contract] = g
	}
	return http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		path := r.URL.EscapedPath()
		if (path != StandardV2OwnedClosePreparePath && path != StandardV2OwnedCloseExecutePath && path != StandardV2OwnedCloseConfirmPath) ||
			r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(out, r)
			return
		}
		if r.Method != http.MethodPost {
			out.Header().Set("Allow", "POST")
			writeError(out, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		uri, ok := verifiedSettlementClientURI(r)
		if !ok || len(r.Header.Values("Origin")) != 0 || len(r.Header.Values("Cookie")) != 0 || len(r.Header.Values("Authorization")) != 0 ||
			len(r.Header.Values("X-BitDx-Gateway-Ticket")) != 0 || len(r.Header.Values("X-BitDx-V2-Gateway-Proof")) != 0 {
			writeError(out, http.StatusUnauthorized, "verified private paired-close workload required")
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
		if e != nil || gen <= 0 || strconv.FormatInt(gen, 10) != epoch || !standardV2SettlementWriter.MatchString(writer) || !standardV2SettlementOpaque.MatchString(lease) {
			writeError(out, http.StatusBadRequest, "invalid paired-close writer fence")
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
		var symbol string
		var prepare repo.StandardV2ClosePrepareRequest
		var execute wallet.Command
		var confirm repo.StandardV2CloseConfirmRequest
		if e == nil {
			switch path {
			case StandardV2OwnedClosePreparePath:
				var scope struct {
					Pair struct{ Scope struct{ Symbol string } }
				}
				e = json.Unmarshal(raw, &prepare)
				if e == nil {
					e = json.Unmarshal(prepare.Approval, &scope)
				}
				symbol = scope.Pair.Scope.Symbol
			case StandardV2OwnedCloseExecutePath:
				e = json.Unmarshal(raw, &execute)
				symbol = execute.Symbol
			case StandardV2OwnedCloseConfirmPath:
				e = json.Unmarshal(raw, &confirm)
				symbol = confirm.Symbol
			}
		}
		var exact []byte
		switch path {
		case StandardV2OwnedClosePreparePath:
			exact, _ = json.Marshal(prepare)
		case StandardV2OwnedCloseExecutePath:
			exact, _ = json.Marshal(execute)
		case StandardV2OwnedCloseConfirmPath:
			exact, _ = json.Marshal(confirm)
		}
		if e != nil || symbol == "" || !bytes.Equal(raw, exact) {
			writeError(out, http.StatusBadRequest, "canonical paired-close request required")
			return
		}
		g := byContract[symbol]
		if g.Contract == "" || g.Writer != writer || g.ClientURI != uri {
			writeError(out, http.StatusForbidden, "paired-close scope not authorized")
			return
		}
		id := repo.StandardV2WriteIdentity{WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch,
			OrderMode: "LIMIT_GTC", LeaseToken: lease, Generation: gen}
		var got any
		switch path {
		case StandardV2OwnedClosePreparePath:
			got, e = a.Prepare(r.Context(), id, prepare)
		case StandardV2OwnedCloseExecutePath:
			got, e = a.Execute(r.Context(), id, execute)
		case StandardV2OwnedCloseConfirmPath:
			got, e = a.Confirm(r.Context(), id, confirm)
		}
		switch {
		case errors.Is(e, repo.ErrStandardV2WriteInvalid):
			writeError(out, http.StatusBadRequest, "invalid paired close")
		case errors.Is(e, repo.ErrStandardV2WriteConflict), errors.Is(e, repo.ErrStandardV2WriteUnfunded):
			writeError(out, http.StatusConflict, "paired-close effect not approved or funded; reconcile")
		case e != nil:
			writeError(out, http.StatusServiceUnavailable, "paired-close evidence unavailable; reconcile")
		default:
			writeJSON(out, http.StatusOK, got)
		}
	}), nil
}
