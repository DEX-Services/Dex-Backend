//go:build bitdx_isolated_lab

package api

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"time"

	"github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const FuturesV2WindowRiskPath = "/internal/v2/futures/window-risk"

type FuturesV2WindowRiskReader interface {
	GetWindowRisk(context.Context, string) (repo.WindowRisk, error)
}

// RegisterFuturesV2WindowRisk is an explicit, loopback-only lab status route.
// This aggregate status is not proof for committing any cancel or payout.
func RegisterFuturesV2WindowRisk(mux *http.ServeMux, store FuturesV2WindowRiskReader, secret, symbol string) error {
	if mux == nil || store == nil || !futuresV2Token.MatchString(secret) || !labWindowCapSymbol.MatchString(symbol) {
		return errors.New("invalid isolated Futures V2 window risk configuration")
	}
	mux.HandleFunc(FuturesV2WindowRiskPath, func(w http.ResponseWriter, r *http.Request) {
		if !allowFuturesV2WindowRead(w, r, secret, FuturesV2WindowRiskPath, symbol) {
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
		defer cancel()
		state, err := store.GetWindowRisk(ctx, symbol)
		if err != nil || state.Symbol != symbol || state.PendingWindows < 0 || state.Restricted != (state.PendingWindows > 0) ||
			(!state.Enabled && state.Restricted) {
			futuresV2Error(w, http.StatusServiceUnavailable, "unavailable")
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(state)
	})
	return nil
}

const FuturesV2RestrictedWindowPath = "/internal/v2/futures/restricted-window"

type FuturesV2RestrictedWindowReader interface {
	GetRestrictedWindow(context.Context, string) (repo.RestrictedWindowInfo, error)
}

// RegisterFuturesV2RestrictedWindow is a tagged, scoped status read. The
// authority to move funds is the separate in-transaction wallet revision check.
func RegisterFuturesV2RestrictedWindow(mux *http.ServeMux, store FuturesV2RestrictedWindowReader, secret, symbol string) error {
	if mux == nil || store == nil || !futuresV2Token.MatchString(secret) || !labWindowCapSymbol.MatchString(symbol) {
		return errors.New("invalid isolated Futures V2 restricted-window configuration")
	}
	mux.HandleFunc(FuturesV2RestrictedWindowPath, func(w http.ResponseWriter, r *http.Request) {
		if !allowFuturesV2WindowRead(w, r, secret, FuturesV2RestrictedWindowPath, symbol) {
			return
		}
		asOf := time.Now().UTC()
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
		defer cancel()
		current, err := store.GetRestrictedWindow(ctx, symbol)
		if errors.Is(err, futuresv2wire.ErrConflict) {
			futuresV2Error(w, http.StatusConflict, "conflict")
			return
		}
		if err != nil || current.Symbol != symbol || !f2WindowIdentifier.MatchString(current.WindowID) || current.Version < 1 {
			futuresV2Error(w, http.StatusServiceUnavailable, "unavailable")
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(struct {
			Symbol     string    `json:"symbol"`
			WindowID   string    `json:"windowId"`
			Version    int64     `json:"version"`
			ObservedAt time.Time `json:"observedAt"`
			ExpiresAt  time.Time `json:"expiresAt"`
		}{symbol, current.WindowID, current.Version, asOf, asOf.Add(5 * time.Second)})
	})
	return nil
}

var f2WindowIdentifier = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9:_-]{0,100}$`)

func allowFuturesV2WindowRead(w http.ResponseWriter, r *http.Request, secret, path, symbol string) bool {
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	peer, _, err := net.SplitHostPort(r.RemoteAddr)
	ip := net.ParseIP(peer)
	tokens := r.Header.Values("X-Engine-Secret")
	if err != nil || ip == nil || !ip.IsLoopback() || len(tokens) != 1 ||
		!futuresV2Token.MatchString(tokens[0]) || subtle.ConstantTimeCompare([]byte(tokens[0]), []byte(secret)) != 1 ||
		len(r.Header.Values("Origin")) != 0 || len(r.Header.Values("Cookie")) != 0 ||
		len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("Sec-Fetch-Site")) != 0 {
		futuresV2Error(w, http.StatusForbidden, "forbidden")
		return false
	}
	if r.Method != http.MethodGet {
		w.Header().Set("Allow", http.MethodGet)
		futuresV2Error(w, http.StatusMethodNotAllowed, "method_not_allowed")
		return false
	}
	if r.URL.Path != path || r.URL.EscapedPath() != path || r.URL.ForceQuery ||
		r.URL.RawQuery != "symbol="+url.QueryEscape(symbol) || r.ContentLength != 0 {
		futuresV2Error(w, http.StatusBadRequest, "invalid_request")
		return false
	}
	return true
}
