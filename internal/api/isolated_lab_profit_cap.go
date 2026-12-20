//go:build bitdx_isolated_lab

package api

import (
	"bytes"
	"context"
	"errors"
	"io"
	"mime"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/dex/dex-backend/internal/models"
)

const IsolatedLabProfitCapPath = "/admin/isolated-lab/profit-cap"
const labCapUpstream = "http://private-bitdx-lab/internal/isolated-lab/profit-cap"

type IsolatedLabAdminProfileLookup interface {
	Profile(context.Context, string) (models.AdminProfile, error)
}

// IsolatedLabProfitCapConfig requires an explicit synthetic, local-only setup.
// ServiceToken is different from the lab JWT signing key and is never included
// in browser responses. Do not reuse production credentials.
type IsolatedLabProfitCapConfig struct {
	Origin, UnixSocket, ServiceToken string
}

// RegisterIsolatedLabProfitCap is deliberately not invoked by server startup.
// Only an explicitly assembled, lab-tagged local gateway exposes this route.
func RegisterIsolatedLabProfitCap(mux *http.ServeMux, session *Server, roles IsolatedLabAdminProfileLookup, cfg IsolatedLabProfitCapConfig) error {
	if !localLabSocket(cfg.UnixSocket) || len(cfg.ServiceToken) < 32 || len(cfg.ServiceToken) > 256 ||
		strings.ContainsAny(cfg.ServiceToken, " \t\r\n") {
		return errors.New("invalid isolated-lab admin gateway configuration")
	}
	transport := &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		// Revalidate after any listener restart; never follow a symlink or
		// connect to a host via the user's URI/Host.
		if !localLabSocket(cfg.UnixSocket) {
			return nil, errors.New("private lab socket is unavailable")
		}
		return (&net.Dialer{Timeout: time.Second}).DialContext(ctx, "unix", cfg.UnixSocket)
	}, DisableKeepAlives: true}
	client := &http.Client{Transport: transport, Timeout: 4 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	return registerIsolatedLabCapRoute(mux, session, roles, cfg.Origin, func(w http.ResponseWriter, r *http.Request, actor string, body []byte) {
		up, err := http.NewRequestWithContext(r.Context(), r.Method, labCapUpstream, bytes.NewReader(body))
		if err != nil {
			writeError(w, http.StatusServiceUnavailable, "lab policy unavailable")
			return
		}
		up.Header.Set("Authorization", "Lab-Service "+cfg.ServiceToken)
		up.Header.Set("X-BitDx-Lab-Actor", actor)
		if r.Method == http.MethodPut {
			up.Header.Set("Content-Type", "application/json")
		}
		resp, err := client.Do(up)
		if err != nil {
			writeError(w, http.StatusServiceUnavailable, "lab policy unavailable")
			return
		}
		defer resp.Body.Close()
		switch resp.StatusCode {
		case http.StatusOK:
			ct, _, err := mime.ParseMediaType(resp.Header.Get("Content-Type"))
			out, readErr := io.ReadAll(io.LimitReader(resp.Body, 4097))
			if err != nil || ct != "application/json" || readErr != nil || len(out) > 4096 {
				writeError(w, http.StatusServiceUnavailable, "invalid lab policy response")
				return
			}
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write(out)
		case http.StatusBadRequest:
			writeError(w, http.StatusBadRequest, "invalid cap request")
		case http.StatusConflict:
			writeError(w, http.StatusConflict, "cap policy version or request conflict")
		default:
			writeError(w, http.StatusServiceUnavailable, "lab policy unavailable")
		}
	})
}

func registerIsolatedLabCapRoute(mux *http.ServeMux, session *Server, roles IsolatedLabAdminProfileLookup, origin string, serve func(http.ResponseWriter, *http.Request, string, []byte)) error {
	if mux == nil || session == nil || session.JWT == nil || roles == nil || !localLabOrigin(origin) || serve == nil {
		return errors.New("invalid isolated-lab admin gateway configuration")
	}
	mux.HandleFunc(IsolatedLabProfitCapPath, func(w http.ResponseWriter, r *http.Request) {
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
		if r.Method == http.MethodOptions {
			method := r.Header.Get("Access-Control-Request-Method")
			if len(origins) == 0 || (method != http.MethodGet && method != http.MethodPut) {
				writeError(w, http.StatusForbidden, "preflight not allowed")
				return
			}
			for _, h := range strings.Split(r.Header.Get("Access-Control-Request-Headers"), ",") {
				switch strings.ToLower(strings.TrimSpace(h)) {
				case "", "authorization", "content-type":
				default:
					writeError(w, http.StatusForbidden, "preflight not allowed")
					return
				}
			}
			w.Header().Set("Access-Control-Allow-Methods", "GET, PUT")
			w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type")
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if r.Method != http.MethodGet && r.Method != http.MethodPut {
			w.Header().Set("Allow", "GET, PUT, OPTIONS")
			writeError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		if r.URL.RawQuery != "" {
			writeError(w, http.StatusBadRequest, "query parameters not allowed")
			return
		}
		if r.Method == http.MethodPut && len(origins) != 1 {
			writeError(w, http.StatusForbidden, "origin required")
			return
		}
		actor, ok := authenticateIsolatedLabSuperAdmin(w, r, session, roles)
		if !ok {
			return
		}
		var body []byte
		if r.Method == http.MethodPut {
			ct, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
			if err != nil || ct != "application/json" {
				writeError(w, http.StatusUnsupportedMediaType, "JSON required")
				return
			}
			r.Body = http.MaxBytesReader(w, r.Body, 2048)
			defer r.Body.Close()
			// Consume/validate the byte limit before initiating upstream writes.
			buf, err := io.ReadAll(r.Body)
			if err != nil {
				writeError(w, http.StatusBadRequest, "invalid request body")
				return
			}
			body = buf
		}
		serve(w, r, actor, body)
	})
	return nil
}

// authenticateIsolatedLabSuperAdmin requires a current verified admin role,
// not just a JWT with an administrator-like address. Lab admin routes never
// accept cookie credentials.
func authenticateIsolatedLabSuperAdmin(w http.ResponseWriter, r *http.Request, session *Server, roles IsolatedLabAdminProfileLookup) (string, bool) {
	if len(r.Header.Values("Authorization")) != 1 || !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") ||
		len(r.Header.Values("Cookie")) != 0 {
		writeError(w, http.StatusUnauthorized, "bearer admin session required")
		return "", false
	}
	claims, ok := session.authenticate(r)
	if !ok || claims.ExpiresAt == nil {
		writeError(w, http.StatusUnauthorized, "invalid admin session")
		return "", false
	}
	if claims.UserID != adminLoginID || claims.WalletAddress != "admin" {
		writeError(w, http.StatusForbidden, "not authorized")
		return "", false
	}
	profile, err := roles.Profile(r.Context(), claims.UserID)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "lab admin access unavailable")
		return "", false
	}
	if profile.LoginID != claims.UserID || profile.Role != "Super Admin" {
		writeError(w, http.StatusForbidden, "not authorized")
		return "", false
	}
	return claims.UserID, true
}

func localLabOrigin(origin string) bool {
	u, err := url.Parse(origin)
	if err != nil || u.Scheme != "http" || u.User != nil || u.Port() == "" || u.Path != "" || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" || u.Opaque != "" {
		return false
	}
	switch u.Hostname() {
	case "localhost", "127.0.0.1", "::1":
		return origin == "http://"+u.Host
	}
	return false
}

func localLabSocket(path string) bool {
	dir := filepath.Dir(path)
	top := filepath.Dir(dir)
	if path != filepath.Clean(path) || (top != "/tmp" && top != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(dir), "bitdx-isolated-lab-") || filepath.Base(path) != "profit-cap.sock" {
		return false
	}
	owned := func(info os.FileInfo) bool {
		identity, ok := info.Sys().(*syscall.Stat_t)
		return ok && int(identity.Uid) == os.Geteuid() && info.Mode().Perm()&0077 == 0
	}
	i, err := os.Lstat(dir)
	if err != nil || !i.IsDir() || !owned(i) {
		return false
	}
	i, err = os.Lstat(path)
	return err == nil && i.Mode().Type() == os.ModeSocket && owned(i)
}
