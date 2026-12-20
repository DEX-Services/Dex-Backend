//go:build bitdx_isolated_lab

package api

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"regexp"
	"time"

	"github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const FuturesV2BookRecoveryPath = "/internal/v2/futures/book-recovery"

var futuresV2RecoverySymbol = regexp.MustCompile(`^[A-Z0-9][A-Z0-9_-]{0,63}$`)

type FuturesV2BookSnapshotStore interface {
	LoadBookRecovery(context.Context, string) (repo.FuturesV2BookSnapshot, error)
}

// RegisterFuturesV2BookRecovery mounts an explicitly opted-in local-only
// read-only reconciliation route. A coherent snapshot does not grant an
// exclusive matcher lease or manufacture execution evidence.
func RegisterFuturesV2BookRecovery(mux *http.ServeMux, store FuturesV2BookSnapshotStore, secret string) error {
	return registerFuturesV2BookRecovery(mux, store, secret, 2<<20)
}

func registerFuturesV2BookRecovery(mux *http.ServeMux, store FuturesV2BookSnapshotStore, secret string, max int) error {
	if mux == nil || store == nil || !futuresV2Token.MatchString(secret) || max <= 0 {
		return errors.New("isolated book recovery configuration is incomplete")
	}
	mux.HandleFunc(FuturesV2BookRecoveryPath, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		peer, _, err := net.SplitHostPort(r.RemoteAddr)
		ip := net.ParseIP(peer)
		tokens := r.Header.Values("X-Engine-Secret")
		if err != nil || ip == nil || !ip.IsLoopback() || len(tokens) != 1 ||
			subtle.ConstantTimeCompare([]byte(tokens[0]), []byte(secret)) != 1 ||
			len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("Origin")) != 0 ||
			len(r.Header.Values("Cookie")) != 0 || len(r.Header.Values("Sec-Fetch-Site")) != 0 {
			futuresV2Error(w, 403, "forbidden")
			return
		}
		if r.Method != http.MethodGet {
			w.Header().Set("Allow", "GET")
			futuresV2Error(w, 405, "method_not_allowed")
			return
		}
		q := r.URL.Query()
		if r.URL.Path != FuturesV2BookRecoveryPath || r.URL.EscapedPath() != FuturesV2BookRecoveryPath ||
			len(q) != 1 || len(q["symbol"]) != 1 || r.URL.RawQuery != "symbol="+q.Get("symbol") ||
			!futuresV2RecoverySymbol.MatchString(q.Get("symbol")) || r.ContentLength != 0 || len(r.TransferEncoding) != 0 {
			futuresV2Error(w, 400, "invalid_request")
			return
		}
		ctx, stop := context.WithTimeout(r.Context(), 8*time.Second)
		defer stop()
		snap, e := store.LoadBookRecovery(ctx, q.Get("symbol"))
		if e != nil {
			if errors.Is(e, futuresv2wire.ErrConflict) {
				futuresV2Error(w, 409, "recovery_fenced")
			} else {
				futuresV2Error(w, 503, "unavailable")
			}
			return
		}
		if snap.Symbol != q.Get("symbol") || snap.ThroughSequence < 0 {
			futuresV2Error(w, 503, "unavailable")
			return
		}
		out, e := json.Marshal(struct {
			Version  int  `json:"version"`
			Verified bool `json:"verified"`
			repo.FuturesV2BookSnapshot
		}{2, true, snap})
		if e != nil || len(out) > max {
			futuresV2Error(w, 503, "unavailable")
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write(out)
	})
	return nil
}
