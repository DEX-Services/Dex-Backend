package api

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/repo"
)

type StandardOrdinaryClearingReader interface {
	ReadOrdinaryClearingAdmin(context.Context) ([]repo.OrdinaryClearingAdminSnapshot, error)
}

type StandardOrdinaryClearingAdminConfig struct {
	Enabled            bool
	SymbolsCSV, Origin string
	Reader             StandardOrdinaryClearingReader
}

// StandardOrdinaryClearingAdminOrigin validates the server-owned browser
// origin. No explicit origin is an unavailable configuration, not wildcard.
func StandardOrdinaryClearingAdminOrigin(origin string) bool {
	u, e := url.Parse(origin)
	return e == nil && u.Scheme == "https" && u.User == nil && u.Hostname() != "" && !strings.Contains(u.Host, "*") &&
		u.Path == "" && u.RawQuery == "" && !u.ForceQuery && u.Fragment == "" && u.Opaque == "" && origin == "https://"+u.Host
}

// RegisterStandardOrdinaryClearingAdmin registers only read capability. The
// handler is inert when disabled. The separately configured standard Treasury
// action does not alter this snapshot route.
func RegisterStandardOrdinaryClearingAdmin(mux *http.ServeMux, admin *AdminServer, cfg StandardOrdinaryClearingAdminConfig) error {
	if mux == nil || admin == nil {
		return errors.New("invalid ordinary clearing admin server")
	}
	// Production credentials and full role lookup are required before
	// attaching a real reader. No sticky enablement from a malformed flag.
	scope, scopeErr := repo.ParseOrdinaryClearingAdminScope(cfg.SymbolsCSV)
	originOK := StandardOrdinaryClearingAdminOrigin(cfg.Origin)
	adminOK := admin.Server != nil && admin.Server.JWT != nil && admin.Admin != nil && admin.AdminLoginID != "" && admin.AdminPassword != ""
	var roles ordinaryAdminProfileLookup
	if admin.Admin != nil {
		roles = admin.Admin
	}
	mux.HandleFunc(OrdinaryClearingAdminPath, standardOrdinaryClearingAdminHandler(admin.Server, roles, cfg, scope, scopeErr == nil && originOK && adminOK))
	return nil
}

func standardOrdinaryClearingAdminHandler(session *Server, roles ordinaryAdminProfileLookup, cfg StandardOrdinaryClearingAdminConfig, scope []string, secureConfig bool) http.HandlerFunc {
	return ordinaryClearingAdminWithAuth(func(w http.ResponseWriter, r *http.Request) (string, bool) {
		if session == nil || session.JWT == nil || roles == nil {
			writeError(w, http.StatusServiceUnavailable, "ordinary clearing data unavailable")
			return "", false
		}
		return authenticateOrdinaryClearingSuperAdmin(w, r, session, roles)
	}, cfg, scope, secureConfig)
}

type ordinaryAdminAuthorize func(http.ResponseWriter, *http.Request) (string, bool)

func ordinaryClearingAdminWithAuth(authorize ordinaryAdminAuthorize, cfg StandardOrdinaryClearingAdminConfig, scope []string, secureConfig bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Vary", "Origin")
		if !cfg.Enabled {
			writeError(w, http.StatusNotFound, "ordinary clearing disabled")
			return
		}
		if r.Method != http.MethodGet {
			w.Header().Set("Allow", "GET")
			writeError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		origins := r.Header.Values("Origin")
		if len(origins) > 1 || (len(origins) == 1 && origins[0] != cfg.Origin) {
			writeError(w, http.StatusForbidden, "origin not allowed")
			return
		}
		if r.URL.RawQuery != "" || r.URL.ForceQuery || r.ContentLength != 0 || len(r.TransferEncoding) != 0 {
			writeError(w, http.StatusBadRequest, "parameters and request bodies not allowed")
			return
		}
		if _, ok := authorize(w, r); !ok {
			return
		}
		if !secureConfig || cfg.Reader == nil {
			writeError(w, http.StatusServiceUnavailable, "ordinary clearing data unavailable")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
		defer cancel()
		val, err := cfg.Reader.ReadOrdinaryClearingAdmin(ctx)
		if err != nil {
			writeError(w, http.StatusServiceUnavailable, "ordinary clearing data unavailable")
			return
		}
		writeOrdinaryClearingAdminSnapshots(w, scope, val)
	}
}
