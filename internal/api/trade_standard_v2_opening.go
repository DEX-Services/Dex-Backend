package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/engineclient"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

var openingConsentRef = regexp.MustCompile("^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$")
var openingConsentDigest = regexp.MustCompile("^[a-f0-9]{64}$")
var openingDecimal = regexp.MustCompile("^(0|[1-9][0-9]{0,10})(\\.[0-9]{1,8})?$")
var openingTicket = regexp.MustCompile("^[A-Za-z0-9_-]{43}$")

// StandardFuturesV2OpeningInput combines exact, authenticated request terms
// with an existing independently verified canonical ticket. The ticket and
// command are for an explicitly held V2 sink only, never a browser response,
// a normal engine-client submission, or a log. Implementations must assert the
// pinned held deployment (no V1 routing), independently resolve/verify the
// ticket at the receiver and wait for an authoritative scoped outcome.
type StandardFuturesV2OpeningInput struct {
	Order         engineclient.TradeOrder
	ReleaseRef    string
	ReleaseEpoch  int64
	Authorization repo.StandardV2GatewayIssuedTicket
}

// String deliberately excludes account and credentials.
func (StandardFuturesV2OpeningInput) String() string { return "private standard Futures opening" }

type StandardFuturesV2OpeningSink interface {
	SubmitHeldOpening(context.Context, StandardFuturesV2OpeningInput) (engineclient.OrderResponse, error)
}

type StandardFuturesV2OpeningIssuer interface {
	Issue(context.Context, repo.StandardV2GatewayIssueRequest) (repo.StandardV2GatewayIssuedTicket, error)
}

type StandardFuturesV2OpeningConfig struct {
	Enabled      bool
	SymbolsCSV   string
	ReleaseRef   string
	ReleaseEpoch int64
}

type StandardFuturesV2OpeningGateway struct {
	config  StandardFuturesV2OpeningConfig
	symbols map[string]bool
	issuer  StandardFuturesV2OpeningIssuer
	sink    StandardFuturesV2OpeningSink
}

// NewStandardFuturesV2OpeningGateway is opt-in dependency wiring, not startup
// provisioning. Neither a JWT, browser-supplied ticket, legacy engine secret
// nor order parameters are independent consent. The issuer must be the
// separately role-scoped adapter whose SQL consumes pre-existing consent.
func NewStandardFuturesV2OpeningGateway(config StandardFuturesV2OpeningConfig, issuer StandardFuturesV2OpeningIssuer, sink StandardFuturesV2OpeningSink) (*StandardFuturesV2OpeningGateway, error) {
	if !config.Enabled {
		return nil, nil
	}
	symbols, err := repo.ParseOrdinaryClearingAdminScope(config.SymbolsCSV)
	if err != nil || issuer == nil || sink == nil || !openingConsentRef.MatchString(config.ReleaseRef) || config.ReleaseEpoch < 1 {
		return nil, errors.New("incomplete standard Futures opening approval or route")
	}
	g := &StandardFuturesV2OpeningGateway{config: config, symbols: make(map[string]bool, len(symbols)), issuer: issuer, sink: sink}
	for _, symbol := range symbols {
		if symbol == "BI2X-BI2XUSD" {
			return nil, errors.New("BI2X opening is not approved by this route")
		}
		g.symbols[symbol] = true
	}
	return g, nil
}

func parseOpeningAtoms(s string) (int64, bool) {
	if !openingDecimal.MatchString(s) {
		return 0, false
	}
	a, b, _ := strings.Cut(s, ".")
	raw, err := strconv.ParseInt(a+b+strings.Repeat("0", 8-len(b)), 10, 64)
	return raw, err == nil && raw >= 0
}

func issuedOpeningMatches(in repo.StandardV2GatewayIssuedTicket, account, release string, epoch int64, req tradeOrderRequest, p, q int64) bool {
	ownerWire, _ := json.Marshal([4]string{req.Symbol, release, account, req.ClientOrderID})
	owner := sha256.Sum256(ownerWire)
	expectedID := "v2-" + hex.EncodeToString(owner[:])
	approvalWire, _ := json.Marshal([]any{release, epoch, req.Symbol, req.V2IntentID, account, req.ClientOrderID})
	approval := sha256.Sum256(approvalWire)
	expectedApproval := "gwi-" + hex.EncodeToString(approval[:])
	if len(in.Command) == 0 || len(in.Command) > 4096 || !openingTicket.MatchString(in.GatewayTicket) ||
		in.ApprovalID != expectedApproval ||
		in.OrderID != expectedID ||
		in.IssuerEpoch <= 0 || !in.ExpiresAt.After(time.Now()) {
		return false
	}
	var c wallet.Command
	if json.Unmarshal(in.Command, &c) != nil || c.ValidateEnvelope() != nil {
		return false
	}
	raw, err := json.Marshal(c)
	digest := sha256.Sum256(raw)
	side := "LONG"
	if req.Side == "SELL" {
		side = "SHORT"
	}
	return err == nil && bytes.Equal(raw, in.Command) && in.CommandDigest == hex.EncodeToString(digest[:]) &&
		c.UserID == account && c.Symbol == req.Symbol && c.Kind == "reserve" && c.OrderID == in.OrderID &&
		c.EffectID == "reserve-"+in.OrderID && c.TimeInForce == "GTC" && c.Side == side &&
		c.QtyRaw == q && c.LimitPriceRaw == p && c.Leverage == int64(*req.Leverage)
}

// routeStandardFuturesV2Opening exclusively handles an enabled futures
// contract or a caller explicitly requesting the V2 route. It is intentionally
// before legacy reconcile+submit, which must not touch an owned V2 wallet.
func (s *TradeServer) routeStandardFuturesV2Opening(w http.ResponseWriter, r *http.Request, account string, req tradeOrderRequest) bool {
	if s.allFuturesV2Held(req.Market) {
		w.Header().Set("Cache-Control", "no-store")
		s.tradeErrorFor(w, errStandardV2GatewayHeld, false)
		return true
	}
	g := s.StandardOpeningV2
	held := s.holdsStandardV2(req.Symbol, req.Market)
	configured := !s.standardV2Closed.Load() && g != nil && req.Market == "FUTURES" && g.symbols[req.Symbol]
	optIn := req.V2IntentID != "" || req.V2ConsentDigest != "" || len(r.Header.Values("X-BitDx-V2-Gateway-Proof")) != 0
	if !held && !configured && !optIn {
		return false
	}
	w.Header().Set("Cache-Control", "no-store")
	if !configured {
		writeErrorCode(w, http.StatusServiceUnavailable, "futures_v2_unavailable", "this approved Futures order route is unavailable")
		return true
	}
	price, pok := parseOpeningAtoms(req.Price)
	qty, qok := parseOpeningAtoms(req.Qty)
	if !pok || !qok || price <= 0 || qty <= 0 || req.Type != "LIMIT" || !strings.EqualFold(req.MarginMode, "isolated") ||
		(req.Side != "BUY" && req.Side != "SELL") || req.Leverage == nil || *req.Leverage < 1 || *req.Leverage > 100 ||
		!validClientOrderID(req.ClientOrderID) || !openingConsentRef.MatchString(req.V2IntentID) ||
		!openingConsentDigest.MatchString(req.V2ConsentDigest) || len(r.Header.Values("X-BitDx-V2-Gateway-Proof")) != 0 ||
		req.ReduceOnly || req.StopPrice != "" || req.SlippageBps != nil || req.OptionType != "" || req.Strike != "" || req.Expiry != "" ||
		req.Budget != "" || req.SpotMaxPrice != "" || req.SpotMaxSpend != "" || len(req.SpotQuoteBudget) != 0 {
		writeErrorCode(w, http.StatusBadRequest, "futures_v2_invalid", "exact independently authorized isolated limit opening required")
		return true
	}
	ticket, err := g.issuer.Issue(r.Context(), repo.StandardV2GatewayIssueRequest{
		Symbol: req.Symbol, IntentID: req.V2IntentID, Account: account, ClientID: req.ClientOrderID, ConsentDigest: req.V2ConsentDigest,
	})
	if err != nil {
		if errors.Is(err, repo.ErrStandardV2WriteConflict) || errors.Is(err, repo.ErrStandardV2WriteInvalid) {
			writeErrorCode(w, http.StatusConflict, "futures_v2_not_approved", "the exact independent order consent was not approved")
		} else {
			writeErrorCode(w, http.StatusServiceUnavailable, "futures_v2_unavailable", "this approved Futures order route is unavailable")
		}
		return true
	}
	if !issuedOpeningMatches(ticket, account, g.config.ReleaseRef, g.config.ReleaseEpoch, req, price, qty) {
		writeErrorCode(w, http.StatusConflict, "futures_v2_not_approved", "the exact request does not match the independent order consent")
		return true
	}
	out, err := g.sink.SubmitHeldOpening(r.Context(), StandardFuturesV2OpeningInput{
		Order: engineclient.TradeOrder{AccountID: account, Symbol: req.Symbol, Market: "FUTURES", Side: req.Side, Type: "LIMIT",
			Price: req.Price, Qty: req.Qty, Leverage: req.Leverage, MarginMode: "isolated", ClientOrderID: req.ClientOrderID},
		ReleaseRef: g.config.ReleaseRef, ReleaseEpoch: g.config.ReleaseEpoch, Authorization: ticket,
	})
	filled, validFill := parseOpeningAtoms(out.Filled)
	validOutcome := validFill && out.Trades >= 0 && ((out.Status == "OPEN" && filled == 0 && out.Trades == 0) ||
		(out.Status == "PARTIALLY_FILLED" && filled > 0 && filled < qty && out.Trades > 0) ||
		(out.Status == "FILLED" && qty == filled && out.Trades > 0))
	if err != nil || out.OrderID != ticket.OrderID || !validOutcome {
		writeErrorCode(w, http.StatusServiceUnavailable, "futures_v2_order_unconfirmed", "order outcome unconfirmed; reconcile or retry the same order ID only")
		return true
	}
	writeJSON(w, http.StatusOK, out)
	return true
}
