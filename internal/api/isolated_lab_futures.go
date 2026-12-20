//go:build bitdx_isolated_lab

package api

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	IsolatedLabFuturesFeesPath    = "/trade/futures-fees"
	IsolatedLabFuturesPreviewPath = "/trade/isolated-lab/preview"
)

var (
	isolatedLabSymbol        = regexp.MustCompile(`^[A-Z0-9][A-Z0-9_-]{0,63}$`)
	isolatedLabWalletID      = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$`)
	isolatedLabWalletAddress = regexp.MustCompile(`^0x[0-9A-Fa-f]{40}$`)
	isolatedLabPrice         = regexp.MustCompile(`^(0|[1-9][0-9]{0,10})(\.[0-9]{1,8})?$`)
	isolatedLabLeverage      = regexp.MustCompile(`^[1-9][0-9]{0,2}$`)
)

// RegisterIsolatedLabFuturesPreview adds two read-only routes to an independent
// explicit lab mux. Do not register alongside the standard live gateway
// routes, which remain untouched. Shares the owner-only private lab transport
// and distinct synthetic service token with the isolated cap admin bridge.
func RegisterIsolatedLabFuturesPreview(mux *http.ServeMux, session *Server, cfg IsolatedLabProfitCapConfig) error {
	if mux == nil || session == nil || session.JWT == nil || !localLabOrigin(cfg.Origin) || !localLabSocket(cfg.UnixSocket) ||
		len(cfg.ServiceToken) < 32 || len(cfg.ServiceToken) > 256 || strings.ContainsAny(cfg.ServiceToken, " \t\r\n") {
		return errors.New("invalid lab Futures read-only gateway configuration")
	}
	transport := &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		if !localLabSocket(cfg.UnixSocket) {
			return nil, errors.New("private lab socket is unavailable")
		}
		return (&net.Dialer{Timeout: time.Second}).DialContext(ctx, "unix", cfg.UnixSocket)
	}, DisableKeepAlives: true}
	client := &http.Client{Transport: transport, Timeout: 4 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	handler := func(preview bool, endpoint string) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Cache-Control", "private, no-store")
			w.Header().Set("X-Content-Type-Options", "nosniff")
			w.Header().Set("Vary", "Origin")
			origin := r.Header.Values("Origin")
			if len(origin) > 1 || (len(origin) == 1 && origin[0] != cfg.Origin) {
				writeError(w, http.StatusForbidden, "origin not allowed")
				return
			}
			if len(origin) == 1 {
				w.Header().Set("Access-Control-Allow-Origin", cfg.Origin)
			}
			if r.Method == http.MethodOptions {
				if len(origin) != 1 || r.Header.Get("Access-Control-Request-Method") != http.MethodGet {
					writeError(w, http.StatusForbidden, "preflight not allowed")
					return
				}
				for _, v := range strings.Split(r.Header.Get("Access-Control-Request-Headers"), ",") {
					switch strings.ToLower(strings.TrimSpace(v)) {
					case "", "authorization", "content-type":
					default:
						writeError(w, http.StatusForbidden, "preflight not allowed")
						return
					}
				}
				w.Header().Set("Access-Control-Allow-Methods", "GET")
				w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type")
				w.WriteHeader(http.StatusNoContent)
				return
			}
			if r.Method != http.MethodGet {
				w.Header().Set("Allow", "GET, OPTIONS")
				writeError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			if len(r.Header.Values("Authorization")) != 1 || !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") ||
				len(r.Header.Values("Cookie")) != 0 {
				writeError(w, http.StatusUnauthorized, "wallet bearer session required")
				return
			}
			claims, ok := session.authenticate(r)
			if !ok || claims.ExpiresAt == nil || !isolatedLabWalletID.MatchString(claims.UserID) {
				writeError(w, http.StatusUnauthorized, "invalid wallet session")
				return
			}
			if claims.UserID == adminLoginID || !isolatedLabWalletAddress.MatchString(claims.WalletAddress) {
				writeError(w, http.StatusForbidden, "wallet session required")
				return
			}
			q, ok := isolatedLabTradeQuery(r.URL.RawQuery, preview)
			if !ok {
				writeError(w, http.StatusBadRequest, "invalid lab Futures request")
				return
			}
			up, err := http.NewRequestWithContext(r.Context(), http.MethodGet, "http://private-bitdx-lab"+endpoint+"?"+q.Encode(), nil)
			if err != nil {
				writeError(w, http.StatusServiceUnavailable, "lab Futures quote unavailable")
				return
			}
			up.Header.Set("Authorization", "Lab-Service "+cfg.ServiceToken)
			up.Header.Set("X-BitDx-Lab-Actor", claims.UserID)
			resp, err := client.Do(up)
			if err != nil {
				writeError(w, http.StatusServiceUnavailable, "lab Futures quote unavailable")
				return
			}
			defer resp.Body.Close()
			switch resp.StatusCode {
			case http.StatusOK:
				ct, _, e := mime.ParseMediaType(resp.Header.Get("Content-Type"))
				data, readErr := io.ReadAll(io.LimitReader(resp.Body, 8193))
				var local struct {
					AccountID string `json:"accountId"`
					Symbol    string `json:"symbol"`
				}
				if e != nil || ct != "application/json" || readErr != nil || len(data) > 8192 ||
					json.Unmarshal(data, &local) != nil || local.AccountID != claims.UserID || local.Symbol != q.Get("symbol") {
					writeError(w, http.StatusServiceUnavailable, "invalid lab Futures quote")
					return
				}
				w.Header().Set("Content-Type", "application/json")
				_, _ = w.Write(data)
			case http.StatusBadRequest:
				writeError(w, http.StatusBadRequest, "invalid lab Futures request")
			case http.StatusNotFound:
				writeError(w, http.StatusNotFound, "lab Futures quote not found")
			case http.StatusConflict:
				writeError(w, http.StatusConflict, "lab Futures quote not eligible")
			case http.StatusUnprocessableEntity:
				writeError(w, http.StatusUnprocessableEntity, "lab Futures request not affordable or supported")
			default:
				writeError(w, http.StatusServiceUnavailable, "lab Futures quote unavailable")
			}
		}
	}
	mux.HandleFunc(IsolatedLabFuturesFeesPath, handler(false, "/internal/isolated-lab/futures/fees"))
	mux.HandleFunc(IsolatedLabFuturesPreviewPath, handler(true, "/internal/isolated-lab/futures/preview"))
	return nil
}

func isolatedLabTradeQuery(raw string, preview bool) (url.Values, bool) {
	if len(raw) > 550 {
		return nil, false
	}
	q, err := url.ParseQuery(raw)
	if err != nil || !isolatedLabSymbol.MatchString(q.Get("symbol")) {
		return nil, false
	}
	count := 1
	if preview {
		count = 5
		leverage := q.Get("leverage")
		n, e := strconv.Atoi(leverage)
		if q.Get("side") != "LONG" && q.Get("side") != "SHORT" || e != nil || !isolatedLabLeverage.MatchString(leverage) || n > 1000 ||
			!isolatedLabPrice.MatchString(q.Get("limitPrice")) || !isolatedLabPrice.MatchString(q.Get("ceilingPrice")) {
			return nil, false
		}
	}
	if len(q) != count {
		return nil, false
	}
	for key, value := range q {
		if len(value) != 1 {
			return nil, false
		}
		if key == "symbol" {
			continue
		}
		if !preview || key != "side" && key != "leverage" && key != "limitPrice" && key != "ceilingPrice" {
			return nil, false
		}
	}
	return q, true
}
