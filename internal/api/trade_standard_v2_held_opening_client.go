package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/engineclient"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const StandardFuturesV2HeldOpeningPath = "/internal/v2/futures/held/order"

type StandardV2HeldOpeningClientConfig struct {
	Origin, MatcherURI, MatcherServerName, MatcherPublicKeySHA256 string
	GatewayURI, GatewayPublicKeySHA256                            string
	ReleaseRef                                                    string
	ReleaseEpoch                                                  int64
	SymbolsCSV                                                    string
	Roots                                                         *x509.CertPool
	ClientCertificate                                             tls.Certificate
}

type StandardV2HeldOpeningClient struct {
	origin, release string
	epoch           int64
	symbols         map[string]bool
	client          *http.Client
	transport       *http.Transport
}

type standardV2HeldOpeningWire struct {
	Symbol       string `json:"symbol"`
	Account      string `json:"account"`
	ClientID     string `json:"clientId"`
	ReleaseRef   string `json:"releaseRef"`
	ReleaseEpoch int64  `json:"releaseEpoch"`
	Side         string `json:"side"`
	PriceRaw     int64  `json:"priceRaw"`
	QtyRaw       int64  `json:"qtyRaw"`
	Leverage     int64  `json:"leverage"`
}

type standardV2HeldOpeningOutcome struct {
	Symbol       string   `json:"symbol"`
	Account      string   `json:"account"`
	ClientID     string   `json:"clientId"`
	ReleaseRef   string   `json:"releaseRef"`
	ReleaseEpoch int64    `json:"releaseEpoch"`
	OrderID      string   `json:"orderId"`
	Status       string   `json:"status"`
	QuantityRaw  int64    `json:"quantityRaw"`
	FilledRaw    int64    `json:"filledRaw"`
	TradeIDs     []string `json:"tradeIds"`
}

func exactV2HeldPeer(c *x509.Certificate, uri, digest string) bool {
	if c == nil || len(c.URIs) != 1 || c.URIs[0].String() != uri {
		return false
	}
	h := sha256.Sum256(c.RawSubjectPublicKeyInfo)
	return hex.EncodeToString(h[:]) == digest
}

// NewStandardV2HeldOpeningClient uses one fixed private origin and a distinct
// held route, never generic /order, a redirect, a proxy, or legacy service
// auth. It performs no startup approval itself; standard main does not install
// it. The receiving matcher must independently resolve the opaque ticket,
// validate the exact held writer, and return a committed, sealed outcome.
func NewStandardV2HeldOpeningClient(c StandardV2HeldOpeningClientConfig) (*StandardV2HeldOpeningClient, error) {
	bad := errors.New("invalid approved held Futures matcher transport")
	u, e := url.Parse(c.Origin)
	if e != nil || u.Scheme != "https" || u.String() != c.Origin || u.User != nil || u.Path != "" || u.RawPath != "" || u.RawQuery != "" ||
		u.ForceQuery || u.Fragment != "" || u.Opaque != "" {
		return nil, bad
	}
	a, e := netip.ParseAddrPort(u.Host)
	if e != nil || !a.Addr().Is4() || (!a.Addr().IsLoopback() && !a.Addr().IsPrivate()) || a.Port() == 0 || a.String() != u.Host ||
		!validSettlementClientURI(c.MatcherURI) || !validSettlementClientURI(c.GatewayURI) || c.MatcherURI == c.GatewayURI ||
		!openingConsentDigest.MatchString(c.MatcherPublicKeySHA256) || !openingConsentDigest.MatchString(c.GatewayPublicKeySHA256) ||
		!openingConsentRef.MatchString(c.ReleaseRef) || c.ReleaseEpoch < 1 || c.MatcherServerName == "" || c.Roots == nil ||
		len(c.ClientCertificate.Certificate) == 0 || c.ClientCertificate.PrivateKey == nil {
		return nil, bad
	}
	leaf, e := x509.ParseCertificate(c.ClientCertificate.Certificate[0])
	if e != nil || !exactV2HeldPeer(leaf, c.GatewayURI, c.GatewayPublicKeySHA256) {
		return nil, bad
	}
	markets, e := repo.ParseOrdinaryClearingAdminScope(c.SymbolsCSV)
	if e != nil || strings.Join(markets, ",") != c.SymbolsCSV {
		return nil, bad
	}
	s := &StandardV2HeldOpeningClient{origin: c.Origin, release: c.ReleaseRef, epoch: c.ReleaseEpoch, symbols: make(map[string]bool, len(markets))}
	for _, m := range markets {
		if m == "BI2X-BI2XUSD" {
			return nil, bad
		}
		s.symbols[m] = true
	}
	dialer := &net.Dialer{Timeout: 2 * time.Second, KeepAlive: 15 * time.Second}
	tr := &http.Transport{
		DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
			if network != "tcp" || address != a.String() {
				return nil, bad
			}
			return dialer.DialContext(ctx, network, address)
		},
		TLSClientConfig: &tls.Config{MinVersion: tls.VersionTLS13, ServerName: c.MatcherServerName, RootCAs: c.Roots.Clone(),
			Certificates: []tls.Certificate{c.ClientCertificate}, VerifyConnection: func(cs tls.ConnectionState) error {
				if len(cs.VerifiedChains) == 0 || len(cs.PeerCertificates) == 0 ||
					!exactV2HeldPeer(cs.PeerCertificates[0], c.MatcherURI, c.MatcherPublicKeySHA256) {
					return bad
				}
				return nil
			}},
		TLSHandshakeTimeout: 2 * time.Second, ResponseHeaderTimeout: 4 * time.Second, IdleConnTimeout: 30 * time.Second,
		MaxIdleConns: 2, MaxConnsPerHost: 4, MaxResponseHeaderBytes: 8192, DisableCompression: true,
	}
	s.transport = tr
	s.client = &http.Client{Transport: tr, Timeout: 6 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	return s, nil
}

func (s *StandardV2HeldOpeningClient) Close() { s.transport.CloseIdleConnections() }

func (s *StandardV2HeldOpeningClient) SubmitHeldOpening(ctx context.Context, in StandardFuturesV2OpeningInput) (engineclient.OrderResponse, error) {
	var zero engineclient.OrderResponse
	order, t := in.Order, in.Authorization
	price, pok := parseOpeningAtoms(order.Price)
	qty, qok := parseOpeningAtoms(order.Qty)
	if s == nil || !s.symbols[order.Symbol] || in.ReleaseRef != s.release || in.ReleaseEpoch != s.epoch ||
		!openingConsentRef.MatchString(order.AccountID) || !validClientOrderID(order.ClientOrderID) ||
		order.Market != "FUTURES" || order.Type != "LIMIT" || order.MarginMode != "isolated" || order.ReduceOnly ||
		order.StopPrice != "" || order.SlippageBps != nil || order.OptionType != "" || order.Strike != "" || order.Expiry != "" ||
		order.Budget != "" || order.SpotMaxPrice != "" || order.SpotMaxSpend != "" || order.SpotQuoteBudget != "" ||
		(order.Side != "BUY" && order.Side != "SELL") || !pok || !qok || price <= 0 || qty <= 0 ||
		order.Leverage == nil || *order.Leverage < 1 || *order.Leverage > 100 ||
		!repo.StandardV2OpeningOpaqueTicket.MatchString(t.GatewayTicket) || !t.ExpiresAt.After(time.Now()) {
		return zero, repo.ErrStandardV2WriteInvalid
	}
	idWire, _ := json.Marshal([4]string{order.Symbol, s.release, order.AccountID, order.ClientOrderID})
	idSHA := sha256.Sum256(idWire)
	wantID := "v2-" + hex.EncodeToString(idSHA[:])
	var c wallet.Command
	if len(t.Command) == 0 || len(t.Command) > 4096 || json.Unmarshal(t.Command, &c) != nil || c.ValidateEnvelope() != nil {
		return zero, repo.ErrStandardV2WriteInvalid
	}
	doc, e := json.Marshal(c)
	hash := sha256.Sum256(t.Command)
	side := "LONG"
	if order.Side == "SELL" {
		side = "SHORT"
	}
	if e != nil || !bytes.Equal(doc, t.Command) || t.CommandDigest != hex.EncodeToString(hash[:]) ||
		t.OrderID != wantID || c.OrderID != wantID || c.EffectID != "reserve-"+wantID || c.Kind != "reserve" || c.TimeInForce != "GTC" ||
		c.Symbol != order.Symbol || c.UserID != order.AccountID || c.Side != side || c.QtyRaw != qty || c.LimitPriceRaw != price ||
		c.Leverage != int64(*order.Leverage) {
		return zero, repo.ErrStandardV2WriteInvalid
	}
	raw, _ := json.Marshal(standardV2HeldOpeningWire{Symbol: order.Symbol, Account: order.AccountID, ClientID: order.ClientOrderID,
		ReleaseRef: s.release, ReleaseEpoch: s.epoch, Side: order.Side, PriceRaw: price, QtyRaw: qty, Leverage: int64(*order.Leverage)})
	r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.origin+StandardFuturesV2HeldOpeningPath, bytes.NewReader(raw))
	if e != nil {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("X-BitDx-V2-Gateway-Proof", t.GatewayTicket)
	res, e := s.client.Do(r)
	if e != nil {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	ct, _, parseErr := mime.ParseMediaType(res.Header.Get("Content-Type"))
	if parseErr != nil || ct != "application/json" || len(res.Header.Values("Content-Type")) != 1 ||
		len(res.Header.Values("Content-Encoding")) != 0 {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	outRaw, e := io.ReadAll(io.LimitReader(res.Body, 8193))
	var out standardV2HeldOpeningOutcome
	outRaw = bytes.TrimSpace(outRaw)
	if e != nil || len(outRaw) > 8192 || json.Unmarshal(outRaw, &out) != nil {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	enc, _ := json.Marshal(out)
	if !bytes.Equal(enc, outRaw) || out.Symbol != order.Symbol || out.Account != order.AccountID || out.ClientID != order.ClientOrderID ||
		out.ReleaseRef != s.release || out.ReleaseEpoch != s.epoch || out.OrderID != wantID || out.QuantityRaw != qty ||
		out.FilledRaw < 0 || out.FilledRaw > qty || len(out.TradeIDs) > 64 {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	seen := make(map[string]bool, len(out.TradeIDs))
	for _, id := range out.TradeIDs {
		if !openingConsentRef.MatchString(id) || seen[id] {
			return zero, repo.ErrStandardV2WriteUnavailable
		}
		seen[id] = true
	}
	if !((out.Status == "OPEN" && out.FilledRaw == 0 && len(seen) == 0) ||
		(out.Status == "PARTIALLY_FILLED" && out.FilledRaw > 0 && out.FilledRaw < qty && len(seen) > 0) ||
		(out.Status == "FILLED" && out.FilledRaw == qty && len(seen) > 0)) {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	return engineclient.OrderResponse{OrderID: out.OrderID, Status: out.Status, Filled: renderV2CancelFill(out.FilledRaw), Trades: len(seen)}, nil
}
