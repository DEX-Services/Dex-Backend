//go:build bitdx_isolated_lab

package api

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type restrictedWindowReader func(context.Context, string) (repo.RestrictedWindowInfo, error)

func (f restrictedWindowReader) GetRestrictedWindow(ctx context.Context, symbol string) (repo.RestrictedWindowInfo, error) {
	return f(ctx, symbol)
}

func TestFuturesV2RestrictedWindowHTTP(t *testing.T) {
	const secret = "isolated-control-authority-fixture-secret"
	for _, row := range []struct {
		name string
		read restrictedWindowReader
		want int
	}{
		{"current", func(_ context.Context, s string) (repo.RestrictedWindowInfo, error) {
			return repo.RestrictedWindowInfo{Symbol: s, WindowID: "btc-window-1", Version: 3}, nil
		}, 200},
		{"not exactly one", func(_ context.Context, _ string) (repo.RestrictedWindowInfo, error) {
			return repo.RestrictedWindowInfo{}, w.ErrConflict
		}, 409},
		{"mismatched scope", func(_ context.Context, _ string) (repo.RestrictedWindowInfo, error) {
			return repo.RestrictedWindowInfo{Symbol: "ETH-PERP", WindowID: "eth-window", Version: 3}, nil
		}, 503},
	} {
		t.Run(row.name, func(t *testing.T) {
			mux := http.NewServeMux()
			if e := RegisterFuturesV2RestrictedWindow(mux, row.read, secret, "BTC-PERP"); e != nil {
				t.Fatal(e)
			}
			url := FuturesV2RestrictedWindowPath + "?symbol=BTC-PERP"
			request := func(method, path, key, peer, origin string) *httptest.ResponseRecorder {
				r := httptest.NewRequest(method, path, nil)
				r.RemoteAddr = peer
				if key != "" {
					r.Header.Set("X-Engine-Secret", key)
				}
				if origin != "" {
					r.Header.Set("Origin", origin)
				}
				got := httptest.NewRecorder()
				mux.ServeHTTP(got, r)
				if got.Header().Get("Cache-Control") != "private, no-store" {
					t.Fatal("status result must never be cached")
				}
				return got
			}
			for _, c := range []struct {
				method, path, key, peer, origin string
				want                            int
			}{
				{"GET", url, "", "127.0.0.1:4000", "", 403},
				{"GET", url, secret, "192.0.2.50:4000", "", 403},
				{"GET", url, secret, "127.0.0.1:4000", "http://127.0.0.1:4173", 403},
				{"POST", url, secret, "127.0.0.1:4000", "", 405},
				{"GET", url + "&symbol=ETH-PERP", secret, "127.0.0.1:4000", "", 400},
			} {
				if r := request(c.method, c.path, c.key, c.peer, c.origin); r.Code != c.want {
					t.Fatalf("status %d want %d", r.Code, c.want)
				}
			}
			result := request("GET", url, secret, "127.0.0.1:4000", "")
			if result.Code != row.want {
				t.Fatalf("status %d want %d: %s", result.Code, row.want, result.Body.String())
			}
			if row.want == 200 {
				var body struct {
					Symbol     string    `json:"symbol"`
					WindowID   string    `json:"windowId"`
					Version    int64     `json:"version"`
					ObservedAt time.Time `json:"observedAt"`
					ExpiresAt  time.Time `json:"expiresAt"`
				}
				e := json.Unmarshal(result.Body.Bytes(), &body)
				if e != nil || body.Symbol != "BTC-PERP" || body.WindowID != "btc-window-1" || body.Version != 3 ||
					time.Since(body.ObservedAt) < 0 || time.Since(body.ObservedAt) > 3*time.Second || body.ExpiresAt.Sub(body.ObservedAt) != 5*time.Second {
					t.Fatalf("bad exact-window evidence: %+v %v", body, e)
				}
			}
		})
	}
}
