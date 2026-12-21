package api

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/repo"
)

const StandardOrdinaryClearingTreasuryPath = OrdinaryClearingAdminPath + "/treasury-allocations"

var (
	standardTreasuryUUID   = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
	standardTreasuryAmount = regexp.MustCompile(`^(0|[1-9][0-9]{0,12})(\.[0-9]{1,6})?$`)
)

type StandardOrdinaryTreasuryAdminAuthority interface {
	TreasuryCapabilities(context.Context, int64) (repo.StandardOrdinaryTreasuryStatus, error)
	AllocateOrdinaryClearingFromTreasury(context.Context, string, string, string, int64) (repo.StandardOrdinaryTreasuryReceipt, error)
}

type StandardOrdinaryTreasuryAdminConfig struct {
	TLSProxyHeaderRewriteVerified  bool
	Enabled                        bool
	SymbolsCSV, Origin, TLSProxyIP string
	OperatorMaxRaw                 int64
	Authority                      StandardOrdinaryTreasuryAdminAuthority
}

// ParseStandardOrdinaryTreasuryLimit converts with six decimals, never a float.
// Empty, zero and malformed limits never enable the action.
func ParseStandardOrdinaryTreasuryLimit(value string) (int64, bool) {
	if !standardTreasuryAmount.MatchString(value) {
		return 0, false
	}
	whole, fraction, _ := strings.Cut(value, ".")
	n, err := strconv.ParseInt(whole+fraction+strings.Repeat("0", 6-len(fraction)), 10, 64)
	return n, err == nil && n > 0
}

func RegisterStandardOrdinaryTreasuryAdmin(mux *http.ServeMux, admin *AdminServer, cfg StandardOrdinaryTreasuryAdminConfig) error {
	if mux == nil || admin == nil {
		return errors.New("invalid ordinary Treasury admin server")
	}
	scope, err := repo.ParseOrdinaryClearingAdminScope(cfg.SymbolsCSV)
	allowed := make(map[string]bool, len(scope))
	for _, symbol := range scope {
		allowed[symbol] = true
	}
	var roles ordinaryAdminProfileLookup
	if admin.Admin != nil {
		roles = admin.Admin
	}
	var proxy netip.Addr
	proxyOK := cfg.TLSProxyIP == ""
	if !proxyOK && cfg.TLSProxyHeaderRewriteVerified && admin.Server != nil && admin.TrustedProxy == cfg.TLSProxyIP {
		if addr, err := netip.ParseAddr(cfg.TLSProxyIP); err == nil && addr.String() == cfg.TLSProxyIP &&
			addr.Zone() == "" && !addr.Is4In6() && (addr.IsPrivate() || addr.IsLoopback()) {
			proxy = addr
			proxyOK = true
		}
	}
	ready := err == nil && cfg.OperatorMaxRaw > 0 && StandardOrdinaryClearingAdminOrigin(cfg.Origin) && proxyOK &&
		admin.Server != nil && admin.JWT != nil && roles != nil && admin.AdminLoginID != "" && admin.AdminPassword != "" && cfg.Authority != nil
	mux.HandleFunc(StandardOrdinaryClearingTreasuryPath, standardOrdinaryTreasuryAdminHandler(admin.Server, roles, cfg, proxy, allowed, ready))
	return nil
}

func standardTreasurySecureTransport(r *http.Request, proxy netip.Addr) bool {
	if r.TLS != nil && r.TLS.HandshakeComplete && r.TLS.Version >= tls.VersionTLS12 {
		return true
	}
	if !proxy.IsValid() || len(r.Header.Values("Forwarded")) != 0 {
		return false
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return false
	}
	peer, err := netip.ParseAddr(host)
	fwd := r.Header.Values("X-Forwarded-Proto")
	return err == nil && peer == proxy && len(fwd) == 1 && fwd[0] == "https"
}

type standardTreasuryRequest struct{ RequestID, Symbol, Amount string }

func readStandardTreasuryRequest(w http.ResponseWriter, r *http.Request) (req standardTreasuryRequest, ok bool) {
	types := r.Header.Values("Content-Type")
	if len(types) != 1 {
		return req, false
	}
	content, _, err := mime.ParseMediaType(types[0])
	if err != nil || content != "application/json" || len(r.Header.Values("Content-Encoding")) != 0 {
		return req, false
	}
	r.Body = http.MaxBytesReader(w, r.Body, 1024)
	defer r.Body.Close()
	d := json.NewDecoder(r.Body)
	if begin, err := d.Token(); err != nil || begin != json.Delim('{') {
		return req, false
	}
	for count := 0; d.More(); count++ {
		if count >= 3 {
			return req, false
		}
		key, err := d.Token()
		if err != nil {
			return req, false
		}
		var target *string
		switch key {
		case "requestId":
			target = &req.RequestID
		case "symbol":
			target = &req.Symbol
		case "amount":
			target = &req.Amount
		default:
			return req, false
		}
		value, err := d.Token()
		s, isString := value.(string)
		if err != nil || !isString || s == "" || *target != "" {
			return req, false
		}
		*target = s
	}
	closeToken, err := d.Token()
	return req, err == nil && closeToken == json.Delim('}') && d.Decode(new(any)) == io.EOF &&
		standardTreasuryUUID.MatchString(req.RequestID) && req.Symbol != "" && req.Amount != ""
}

type standardTreasuryMarket struct {
	Symbol        string `json:"symbol"`
	MaximumAmount string `json:"maximumAmount"`
}

type standardTreasuryStatus struct {
	Currency       string                   `json:"currency"`
	Available      bool                     `json:"available"`
	Markets        []standardTreasuryMarket `json:"markets"`
	RetryAvailable bool                     `json:"retryAvailable"`
	RetryMarkets   []string                 `json:"retryMarkets"`
}

func standardOrdinaryTreasuryAdminHandler(session *Server, roles ordinaryAdminProfileLookup, cfg StandardOrdinaryTreasuryAdminConfig,
	proxy netip.Addr, scope map[string]bool, ready bool) http.HandlerFunc {
	return ordinaryTreasuryAdminWithAuth(func(w http.ResponseWriter, r *http.Request) (string, bool) {
		return authenticateOrdinaryClearingSuperAdmin(w, r, session, roles)
	}, cfg, proxy, scope, ready)
}

func ordinaryTreasuryAdminWithAuth(authorize ordinaryAdminAuthorize, cfg StandardOrdinaryTreasuryAdminConfig, proxy netip.Addr, scope map[string]bool, ready bool) http.HandlerFunc {
	return func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		out.Header().Set("Vary", "Origin, Access-Control-Request-Method, Access-Control-Request-Headers")
		if !cfg.Enabled {
			writeError(out, http.StatusNotFound, "ordinary Treasury allocation disabled")
			return
		}
		if !ready {
			writeError(out, http.StatusServiceUnavailable, "ordinary Treasury allocation unavailable")
			return
		}
		origins := r.Header.Values("Origin")
		if len(origins) != 1 || origins[0] != cfg.Origin || !standardTreasurySecureTransport(r, proxy) {
			writeError(out, http.StatusForbidden, "secure approved origin required")
			return
		}
		out.Header().Set("Access-Control-Allow-Origin", cfg.Origin)
		if r.URL.RawQuery != "" || r.URL.ForceQuery || r.URL.EscapedPath() != StandardOrdinaryClearingTreasuryPath {
			writeError(out, http.StatusBadRequest, "parameters not allowed")
			return
		}
		if r.Method == http.MethodOptions {
			corsTreasuryPreflight(out, r)
			return
		}
		if r.Method != http.MethodGet && r.Method != http.MethodPost {
			out.Header().Set("Allow", "GET, POST, OPTIONS")
			writeError(out, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		actor, ok := authorize(out, r)
		if !ok {
			return
		}
		var req standardTreasuryRequest
		var amount int64
		if r.Method == http.MethodGet {
			if r.ContentLength != 0 || len(r.TransferEncoding) != 0 {
				writeError(out, http.StatusBadRequest, "request body not allowed")
				return
			}
		} else {
			req, ok = readStandardTreasuryRequest(out, r)
			if !ok {
				writeError(out, http.StatusBadRequest, "invalid Treasury allocation")
				return
			}
			amount, ok = ParseStandardOrdinaryTreasuryLimit(req.Amount)
			if !ok || !scope[req.Symbol] {
				writeError(out, http.StatusBadRequest, "invalid Treasury allocation scope or amount")
				return
			}
			if amount > cfg.OperatorMaxRaw {
				writeError(out, http.StatusConflict, "Treasury allocation exceeds the approved limit")
				return
			}
		}
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		status, err := cfg.Authority.TreasuryCapabilities(ctx, cfg.OperatorMaxRaw)
		if err != nil {
			writeError(out, http.StatusServiceUnavailable, "Treasury authority unavailable")
			return
		}
		retry := make(map[string]bool, len(status.RetrySymbols))
		retrySymbols := make([]string, 0, len(status.RetrySymbols))
		markets := make([]standardTreasuryMarket, 0, len(status.Markets))
		for _, symbol := range status.RetrySymbols {
			if !scope[symbol] || retry[symbol] {
				writeError(out, http.StatusServiceUnavailable, "Treasury authority unavailable")
				return
			}
			retry[symbol] = true
			retrySymbols = append(retrySymbols, symbol)
		}
		seen := make(map[string]bool, len(status.Markets))
		for _, value := range status.Markets {
			if !retry[value.Symbol] || seen[value.Symbol] || value.MaximumRaw <= 0 || value.MaximumRaw > cfg.OperatorMaxRaw {
				writeError(out, http.StatusServiceUnavailable, "Treasury authority unavailable")
				return
			}
			seen[value.Symbol] = true
			markets = append(markets, standardTreasuryMarket{value.Symbol, *ordinaryClearingWalletAmount(value.MaximumRaw)})
		}
		if r.Method == http.MethodGet {
			writeJSON(out, http.StatusOK, standardTreasuryStatus{
				Currency: "BI2XUSD", Available: len(markets) > 0, Markets: markets,
				RetryAvailable: len(retrySymbols) > 0, RetryMarkets: retrySymbols,
			})
			return
		}
		if !retry[req.Symbol] {
			writeError(out, http.StatusServiceUnavailable, "Treasury authority unavailable")
			return
		}
		// A completed first allocation removes GET's market capability so
		// exact replay uses the current grant, not an unconfigured pocket.
		// The writer revalidates grant, amount and receipt under its own fence.
		got, err := cfg.Authority.AllocateOrdinaryClearingFromTreasury(ctx, req.RequestID, actor, req.Symbol, amount)
		switch {
		case errors.Is(err, repo.ErrStandardV2WriteInvalid):
			writeError(out, http.StatusBadRequest, "invalid Treasury allocation")
		case errors.Is(err, repo.ErrStandardV2WriteConflict), errors.Is(err, repo.ErrStandardV2WriteUnfunded):
			writeError(out, http.StatusConflict, "Treasury allocation not approved, unavailable, or already configured")
		case err != nil || got.RequestID != req.RequestID || got.Symbol != req.Symbol || got.AmountRaw != amount:
			writeError(out, http.StatusServiceUnavailable, "Treasury allocation unavailable; reconcile or retry the same request")
		default:
			writeJSON(out, http.StatusOK, struct {
				RequestID string `json:"requestId"`
				Symbol    string `json:"symbol"`
				Amount    string `json:"amount"`
				Status    string `json:"status"`
				Replayed  bool   `json:"replayed"`
			}{got.RequestID, got.Symbol, *ordinaryClearingWalletAmount(got.AmountRaw), "allocated", got.Replayed})
		}
	}
}

func corsTreasuryPreflight(out http.ResponseWriter, r *http.Request) {
	methods := r.Header.Values("Access-Control-Request-Method")
	if len(methods) != 1 || (methods[0] != http.MethodGet && methods[0] != http.MethodPost) ||
		r.ContentLength != 0 || len(r.TransferEncoding) != 0 || len(r.Header.Values("Cookie")) != 0 {
		writeError(out, http.StatusForbidden, "preflight not allowed")
		return
	}
	for _, line := range r.Header.Values("Access-Control-Request-Headers") {
		for _, header := range strings.Split(line, ",") {
			switch strings.ToLower(strings.TrimSpace(header)) {
			case "", "authorization", "content-type":
			default:
				writeError(out, http.StatusForbidden, "preflight not allowed")
				return
			}
		}
	}
	out.Header().Set("Access-Control-Allow-Methods", "GET, POST")
	out.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type")
	out.WriteHeader(http.StatusNoContent)
}
