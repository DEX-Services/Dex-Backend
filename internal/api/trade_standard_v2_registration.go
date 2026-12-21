package api

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/dex/dex-backend/internal/repo"
)

var errStandardV2GatewayHeld = errors.New("Futures V2 market held without legacy fallback")

type StandardFuturesV2GatewayRelease struct {
	Version int `json:"version"`
	// off: unchanged legacy behavior; held: no write or fallback for named
	// markets; wired: requires independently verified complete dependencies.
	Mode                   string `json:"mode"`
	ReleaseRef             string `json:"releaseRef,omitempty"`
	ReleaseEpoch           int64  `json:"releaseEpoch,omitempty"`
	SymbolsCSV             string `json:"symbols,omitempty"`
	OperatorApprovalRef    string `json:"operatorApprovalRef,omitempty"`
	LegacyGeneration       int64  `json:"legacyGeneration,omitempty"`
	AllTenFenceSHA256      string `json:"allTenFenceSha256,omitempty"`
	BI2XSymbol             string `json:"bi2xSymbol,omitempty"`
	BI2XProviderKind       string `json:"bi2xProviderKind,omitempty"`
	BI2XApprovalRef        string `json:"bi2xApprovalRef,omitempty"`
	BI2XHeldEvidenceSHA256 string `json:"bi2xHeldEvidenceSha256,omitempty"`
}

type StandardFuturesV2GatewayBinding struct {
	Issuer  StandardFuturesV2OpeningIssuer
	Opening StandardFuturesV2OpeningSink
	Cancel  StandardFuturesV2CancelSink
}

// StandardFuturesV2GatewayProvider must verify independently approved exact
// release/scope, signer, remote held-only workload and usable authorities.
// Config fields, legacy service auth, and a TLS handshake alone are not
// independent approval. It must also establish verified position exits, complete
// recovery and publication, not simply one opening and one cancellation client.
// The returned sinks must enforce the exact held scope and current writer
// on every request. Standard main leaves this nil.
type StandardFuturesV2GatewayProvider interface {
	BindVerifiedHeldGateway(context.Context, StandardFuturesV2GatewayRelease) (StandardFuturesV2GatewayBinding, error)
}

func (c StandardFuturesV2GatewayRelease) Validate() ([]string, error) {
	reject := errors.New("invalid standard Futures V2 gateway release scope")
	if c.Version == 2 {
		return c.validateAllTenDenyOnly()
	}
	if !c.legacyFootprintOnly() {
		return nil, reject
	}
	if c.Mode == "off" || c == (StandardFuturesV2GatewayRelease{}) {
		if c.Mode == "off" && (c.Version != 1 || c.ReleaseRef != "" || c.ReleaseEpoch != 0 || c.SymbolsCSV != "" || c.OperatorApprovalRef != "") {
			return nil, reject
		}
		return nil, nil
	}
	if c.Version != 1 || (c.Mode != "held" && c.Mode != "wired") || !openingConsentRef.MatchString(c.ReleaseRef) ||
		c.ReleaseEpoch < 1 || !openingConsentRef.MatchString(c.OperatorApprovalRef) {
		return nil, reject
	}
	symbols, e := repo.ParseOrdinaryClearingAdminScope(c.SymbolsCSV)
	if e != nil || strings.Join(symbols, ",") != c.SymbolsCSV {
		return nil, reject
	}
	for _, symbol := range symbols {
		if symbol == "BI2X-BI2XUSD" {
			return nil, reject
		}
	}
	return symbols, nil
}

// ConfigureStandardFuturesV2Gateway runs once during standard server
// assembly, before the handlers accept any requests. A failure leaves the
// requested scope fenced rather than allowing legacy order/cancel. Never call
// this to dynamically unhold a live scope, or mutate its configuration.
func ConfigureStandardFuturesV2Gateway(ctx context.Context, s *TradeServer, c StandardFuturesV2GatewayRelease, p StandardFuturesV2GatewayProvider) error {
	if s == nil {
		return errors.New("missing routed trade service")
	}
	symbols, e := c.Validate()
	if e != nil {
		return e
	}
	if s.standardV2AllHeld || s.standardV2Held != nil || s.StandardOpeningV2 != nil || s.StandardCancelV2 != nil {
		return errors.New("standard Futures V2 trade registration is immutable")
	}
	if len(symbols) == 0 {
		return nil
	}
	s.standardV2Held = make(map[string]bool, len(symbols))
	for _, k := range symbols {
		s.standardV2Held[k] = true
	}
	if c.Mode == StandardFuturesV2AllTenHoldMode {
		s.standardV2AllHeld = true
		// Stock and BI2X never share a provider. Neither can be bound by the
		// all-ten fence format, even if passed a provider at this call site.
		return nil
	}
	if c.Mode == "held" {
		return nil
	}
	if p == nil {
		return errors.New("approved held Futures V2 gateway provider unavailable")
	}
	b, e := p.BindVerifiedHeldGateway(ctx, c)
	if e != nil || b.Issuer == nil || b.Opening == nil || b.Cancel == nil {
		return errors.New("approved held Futures V2 gateway binding unavailable")
	}
	open, e := NewStandardFuturesV2OpeningGateway(StandardFuturesV2OpeningConfig{Enabled: true, SymbolsCSV: c.SymbolsCSV, ReleaseRef: c.ReleaseRef, ReleaseEpoch: c.ReleaseEpoch}, b.Issuer, b.Opening)
	if e != nil {
		return e
	}
	cancel, e := NewStandardFuturesV2CancelGateway(StandardFuturesV2CancelConfig{Enabled: true, SymbolsCSV: c.SymbolsCSV, ReleaseRef: c.ReleaseRef, ReleaseEpoch: c.ReleaseEpoch}, b.Cancel)
	if e != nil {
		return e
	}
	s.StandardOpeningV2, s.StandardCancelV2 = open, cancel
	return nil
}

func (s *TradeServer) holdsStandardV2(symbol, market string) bool {
	return s.allFuturesV2Held(market) || (strings.EqualFold(strings.TrimSpace(market), "FUTURES") && s.standardV2Held[strings.ToUpper(strings.TrimSpace(symbol))])
}

func (s *TradeServer) denyHeldAttachedOrder(w http.ResponseWriter, r *http.Request, orders ...*tradeOrderRequest) bool {
	for _, order := range orders {
		if order == nil {
			continue
		}
		if s.holdsStandardV2(order.Symbol, order.Market) || order.V2IntentID != "" || order.V2ConsentDigest != "" ||
			len(r.Header.Values("X-BitDx-V2-Gateway-Proof")) != 0 {
			w.Header().Set("Cache-Control", "no-store")
			writeErrorCode(w, http.StatusServiceUnavailable, "futures_v2_held", "attached orders are unavailable for this Futures V2 contract")
			return true
		}
	}
	return false
}

// RegisterMutationRoutes is the standard server's user-facing mutation mount.
// The route implementation and config gates are exercised together in tests.
func (s *TradeServer) RegisterMutationRoutes(mux *http.ServeMux) {
	mux.HandleFunc("/trade/order", s.Order)
	mux.HandleFunc("/trade/attached-order", s.AttachedOrder)
	mux.HandleFunc("/trade/cancel", s.Cancel)
	mux.HandleFunc("/trade/amend", s.Amend)
}
