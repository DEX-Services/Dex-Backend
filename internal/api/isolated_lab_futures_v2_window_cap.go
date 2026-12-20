//go:build bitdx_isolated_lab

package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"strconv"
	"strings"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const labWindowCapScale int64 = 100_000_000

var (
	labWindowCapSymbol  = regexp.MustCompile(`^[A-Z0-9][A-Z0-9_-]{0,63}$`)
	labWindowCapRate    = regexp.MustCompile(`^([01])(?:\.([0-9]{1,8}))?$`)
	labWindowCapRequest = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9_-]{0,95}$`)
)

type IsolatedLabWindowCapStore interface {
	GetWindowCap(context.Context, string) (repo.WindowCap, error)
	UpdateWindowCap(context.Context, string, string, int64, int64) (repo.WindowCap, error)
	GetWindowRisk(context.Context, string) (repo.WindowRisk, error)
}

// RegisterIsolatedLabFuturesV2WindowCap connects the existing lab Admin Panel
// to the authoritative window policy. It replaces, not supplements, the
// fixture-only proxy on this mux. The configured contract is server-owned.
func RegisterIsolatedLabFuturesV2WindowCap(mux *http.ServeMux, session *Server, roles IsolatedLabAdminProfileLookup, origin, symbol string, store IsolatedLabWindowCapStore) error {
	if store == nil || !labWindowCapSymbol.MatchString(symbol) {
		return errors.New("invalid isolated Futures V2 cap store or contract")
	}
	return registerIsolatedLabCapRoute(mux, session, roles, origin, func(rw http.ResponseWriter, r *http.Request, actor string, body []byte) {
		ctx := r.Context()
		var cap repo.WindowCap
		var err error
		// Check the lab scope before mutation. This is informational and does not
		// activate recovery; sealing and settlement enforce their own gates.
		risk, err := store.GetWindowRisk(ctx, symbol)
		if err != nil || risk.Symbol != symbol {
			writeError(rw, http.StatusServiceUnavailable, "window policy unavailable")
			return
		}
		if r.Method == http.MethodPut {
			var req struct {
				Version int64  `json:"expectedVersion"`
				Rate    string `json:"capRate"`
				ID      string `json:"requestId"`
			}
			if decodeFuturesV2(body, &req) != nil || req.Version < 1 || !labWindowCapRequest.MatchString(req.ID) {
				writeError(rw, http.StatusBadRequest, "invalid cap request")
				return
			}
			raw, ok := parseLabWindowCapRate(req.Rate)
			if !ok {
				writeError(rw, http.StatusBadRequest, "invalid cap rate")
				return
			}
			// A stale or retried CAS cannot silently change another version.
			cap, err = store.UpdateWindowCap(ctx, symbol, actor, req.Version, raw)
		} else {
			cap, err = store.GetWindowCap(ctx, symbol)
		}
		switch {
		case errors.Is(err, w.ErrConflict):
			writeError(rw, http.StatusConflict, "cap policy version conflict")
		case errors.Is(err, w.ErrInvalid):
			writeError(rw, http.StatusBadRequest, "invalid cap request")
		case err != nil || cap.Symbol != symbol || cap.Version < 1 || cap.CapRaw < 0 || cap.CapRaw > labWindowCapScale:
			writeError(rw, http.StatusServiceUnavailable, "window policy unavailable")
		default:
			sendRate := strings.TrimRight(strings.TrimRight(fmt.Sprintf("%d.%08d", cap.CapRaw/labWindowCapScale, cap.CapRaw%labWindowCapScale), "0"), ".")
			rw.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(rw).Encode(struct {
				Version  int64  `json:"version"`
				Enabled  bool   `json:"enabled"`
				Rate     string `json:"capRate"`
				Contract string `json:"symbol"`
			}{cap.Version, risk.Enabled, sendRate, symbol})
		}
	})
}

func parseLabWindowCapRate(rate string) (int64, bool) {
	m := labWindowCapRate.FindStringSubmatch(rate)
	if m == nil {
		return 0, false
	}
	padded := m[2] + strings.Repeat("0", 8-len(m[2]))
	frac, err := strconv.ParseInt(padded, 10, 64)
	raw := int64(m[1][0]-'0')*labWindowCapScale + frac
	return raw, err == nil && raw <= labWindowCapScale
}
