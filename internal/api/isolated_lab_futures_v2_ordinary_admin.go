//go:build bitdx_isolated_lab

package api

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/repo"
)

const IsolatedOrdinaryClearingAdminPath = "/admin/futures-v2/ordinary-clearing"

// IsolatedOrdinaryClearingReader exposes only a read contract. It provides no
// capability to allocate, transfer, disburse or settle actual capital.
type IsolatedOrdinaryClearingReader interface {
	OrdinaryClearingAdminSnapshots(context.Context, []string) ([]repo.OrdinaryClearingAdminSnapshot, error)
}

// RegisterIsolatedLabFuturesV2OrdinaryClearingAdmin installs the read-only
// candidate on an explicitly assembled tagged lab mux. Normal server startup
// never invokes it. Scope is chosen by the gateway, not a request parameter.
func RegisterIsolatedLabFuturesV2OrdinaryClearingAdmin(mux *http.ServeMux, session *Server, roles IsolatedLabAdminProfileLookup, origin string, symbols []string, store IsolatedOrdinaryClearingReader) error {
	if mux == nil || session == nil || session.JWT == nil || roles == nil || store == nil || !localLabOrigin(origin) ||
		len(symbols) == 0 || len(symbols) > repo.MaxOrdinaryClearingAdminSymbols {
		return errors.New("invalid isolated ordinary-clearing configuration")
	}
	scope := append([]string(nil), symbols...)
	seen := make(map[string]bool, len(scope))
	for _, symbol := range scope {
		if !labWindowCapSymbol.MatchString(symbol) || seen[symbol] {
			return errors.New("invalid isolated ordinary-clearing scope")
		}
		seen[symbol] = true
	}
	mux.HandleFunc(IsolatedOrdinaryClearingAdminPath, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Vary", "Origin")
		origins := r.Header.Values("Origin")
		if len(origins) > 1 || (len(origins) == 1 && origins[0] != origin) {
			writeError(w, http.StatusForbidden, "origin not allowed")
			return
		}
		if len(origins) == 1 {
			w.Header().Set("Access-Control-Allow-Origin", origin)
		}
		if r.Method != http.MethodGet && r.Method != http.MethodOptions {
			w.Header().Set("Allow", "GET, OPTIONS")
			writeError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		if r.URL.RawQuery != "" || r.URL.ForceQuery || r.ContentLength != 0 || len(r.TransferEncoding) != 0 {
			writeError(w, http.StatusBadRequest, "parameters and request bodies not allowed")
			return
		}
		if r.Method == http.MethodOptions {
			if len(origins) != 1 || r.Header.Get("Access-Control-Request-Method") != http.MethodGet {
				writeError(w, http.StatusForbidden, "preflight not allowed")
				return
			}
			for _, value := range r.Header.Values("Access-Control-Request-Headers") {
				for _, header := range strings.Split(value, ",") {
					switch strings.ToLower(strings.TrimSpace(header)) {
					case "", "authorization":
					default:
						writeError(w, http.StatusForbidden, "preflight not allowed")
						return
					}
				}
			}
			w.Header().Set("Access-Control-Allow-Methods", "GET")
			w.Header().Set("Access-Control-Allow-Headers", "Authorization")
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if _, ok := authenticateOrdinaryClearingSuperAdmin(w, r, session, roles); !ok {
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		snapshots, err := store.OrdinaryClearingAdminSnapshots(ctx, scope)
		if err != nil || len(snapshots) != len(scope) {
			writeError(w, http.StatusServiceUnavailable, "ordinary clearing data unavailable")
			return
		}
		writeOrdinaryClearingAdminSnapshots(w, scope, snapshots)
	})
	return nil
}
