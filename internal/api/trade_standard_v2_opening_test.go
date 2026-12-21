package api

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/engineclient"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type testOpeningIssuer func(context.Context, repo.StandardV2GatewayIssueRequest) (repo.StandardV2GatewayIssuedTicket, error)

func (f testOpeningIssuer) Issue(c context.Context, r repo.StandardV2GatewayIssueRequest) (repo.StandardV2GatewayIssuedTicket, error) {
	return f(c, r)
}

type testOpeningSink func(context.Context, StandardFuturesV2OpeningInput) (engineclient.OrderResponse, error)

func (f testOpeningSink) SubmitHeldOpening(c context.Context, r StandardFuturesV2OpeningInput) (engineclient.OrderResponse, error) {
	return f(c, r)
}

const testOpeningRelease = "approved-held-rel"
const testOpeningAccount = "owner"
const testOpeningClient = "stable-client"
const testOpeningSymbol = "BTC-BI2XUSD"

func testOpeningTicket(expiry time.Time) repo.StandardV2GatewayIssuedTicket {
	b, _ := json.Marshal([4]string{testOpeningSymbol, testOpeningRelease, testOpeningAccount, testOpeningClient})
	idHash := sha256.Sum256(b)
	order := "v2-" + hex.EncodeToString(idHash[:])
	approvalWire, _ := json.Marshal([]any{testOpeningRelease, 11, testOpeningSymbol, "independent-intent", testOpeningAccount, testOpeningClient})
	approval := sha256.Sum256(approvalWire)
	c := wallet.Command{Version: 2, Kind: "reserve", EffectID: "reserve-" + order, Symbol: testOpeningSymbol,
		OrderID: order, UserID: testOpeningAccount, PolicyID: "separate-policy", RiskRaw: 2_000_000, QtyRaw: 200_000_000,
		LimitPriceRaw: 10_000_000_000, MaxPriceRaw: 10_000_000_000, Leverage: 10, Side: "LONG", TimeInForce: "GTC"}
	w, _ := json.Marshal(c)
	h := sha256.Sum256(w)
	return repo.StandardV2GatewayIssuedTicket{
		OrderID: order, ApprovalID: "gwi-" + hex.EncodeToString(approval[:]), GatewayTicket: strings.Repeat("H", 43),
		Command: w, CommandDigest: hex.EncodeToString(h[:]), ExpiresAt: expiry, IssuerEpoch: 3}
}

func TestTradeStandardFuturesV2OpeningSessionAndExactConsent(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		t.Error("selected V2 scope touched legacy order or balance reconciliation")
	})
	ticket := testOpeningTicket(time.Now().Add(15 * time.Second))
	digest := strings.Repeat("e", 64)
	body := func(price, more string) string {
		return "{\"account\":\"spoof\",\"symbol\":\"BTC-BI2XUSD\",\"market\":\"FUTURES\",\"type\":\"LIMIT\",\"side\":\"BUY\",\"price\":\"" + price + "\",\"qty\":\"2.00000000\",\"marginMode\":\"isolated\",\"leverage\":10,\"clientOrderId\":\"stable-client\",\"v2IntentId\":\"independent-intent\",\"v2ConsentDigest\":\"" + digest + "\"" + more + "}"
	}
	next := ticket
	var issueErr error
	var sinkErr error
	var badReply bool
	issues, calls := 0, 0
	issuer := testOpeningIssuer(func(_ context.Context, r repo.StandardV2GatewayIssueRequest) (repo.StandardV2GatewayIssuedTicket, error) {
		issues++
		if r.Symbol != testOpeningSymbol || r.ClientID != testOpeningClient || r.IntentID != "independent-intent" || r.ConsentDigest != digest {
			t.Fatalf("unexpected issuer scope: %#v", r)
		}
		if r.Account != testOpeningAccount {
			return repo.StandardV2GatewayIssuedTicket{}, repo.ErrStandardV2WriteConflict
		}
		return next, issueErr
	})
	sink := testOpeningSink(func(_ context.Context, r StandardFuturesV2OpeningInput) (engineclient.OrderResponse, error) {
		calls++
		if r.ReleaseRef != testOpeningRelease || r.ReleaseEpoch != 11 || r.Order.AccountID != testOpeningAccount ||
			r.Authorization.OrderID != ticket.OrderID || r.Authorization.GatewayTicket != ticket.GatewayTicket ||
			r.Order.ClientOrderID != testOpeningClient || r.Order.MarginMode != "isolated" {
			t.Fatal("bridge lost exact approved scope")
		}
		if badReply {
			return engineclient.OrderResponse{OrderID: ticket.OrderID, Status: "FILLED", Filled: "1", Trades: 1}, nil
		}
		return engineclient.OrderResponse{OrderID: ticket.OrderID, Status: "OPEN", Filled: "0"}, sinkErr
	})
	use := func(account, payload string, proof bool, want int) {
		t.Helper()
		r := sessionRequest(t, jwt, account, http.MethodPost, "/trade/order?account=spoof", payload)
		if proof {
			r.Header.Set("X-BitDx-V2-Gateway-Proof", ticket.GatewayTicket)
		}
		out := httptest.NewRecorder()
		ts.Order(out, r)
		if out.Code != want || strings.Contains(out.Body.String(), ticket.GatewayTicket) || strings.Contains(out.Body.String(), "private failure") {
			t.Fatalf("unexpected response %d want %d; body=%s", out.Code, want, out.Body.String())
		}
	}
	use(testOpeningAccount, body("100", ""), false, http.StatusServiceUnavailable)
	conf := StandardFuturesV2OpeningConfig{Enabled: true, SymbolsCSV: testOpeningSymbol, ReleaseRef: testOpeningRelease, ReleaseEpoch: 11}
	if _, err := NewStandardFuturesV2OpeningGateway(conf, issuer, nil); err == nil {
		t.Fatal("configured route missing held sink accepted")
	}
	if g, err := NewStandardFuturesV2OpeningGateway(StandardFuturesV2OpeningConfig{}, issuer, sink); err != nil || g != nil {
		t.Fatal("default-off bridge activated")
	}
	var err error
	ts.StandardOpeningV2, err = NewStandardFuturesV2OpeningGateway(conf, issuer, sink)
	if err != nil {
		t.Fatal(err)
	}
	out := httptest.NewRecorder()
	ts.Order(out, httptest.NewRequest(http.MethodPost, "/trade/order", strings.NewReader(body("100", ""))))
	if out.Code != 401 {
		t.Fatal("missing session accepted")
	}
	use(testOpeningAccount, body("100", ""), true, 400)
	use(testOpeningAccount, body("100", ",\"reduceOnly\":true"), false, 400)
	use(testOpeningAccount, body("100", ",\"spotQuoteBudget\":null"), false, 400)
	use(testOpeningAccount, strings.ReplaceAll(body("100", ""), "v2IntentId", "other"), false, 400)
	if calls != 0 || issues != 0 {
		t.Fatal("invalid inputs reached issuer or sink")
	}
	use("different-owner", body("100", ""), false, 409)
	use(testOpeningAccount, body("100.00000001", ""), false, 409)
	if calls != 0 || issues != 2 {
		t.Fatal("bad owner/term reached sink")
	}
	next = testOpeningTicket(time.Now().Add(-time.Second))
	use(testOpeningAccount, body("100", ""), false, 409)
	issueErr = errors.New("private failure")
	use(testOpeningAccount, body("100", ""), false, 503)
	issueErr = nil
	next = ticket
	use(testOpeningAccount, body("100.000", ""), false, 200)
	next.Replayed = true
	sinkErr = errors.New("private failure")
	use(testOpeningAccount, body("100", ""), false, 503)
	sinkErr = nil
	badReply = true
	use(testOpeningAccount, body("100", ""), false, 503)
	badReply = false
	use(testOpeningAccount, body("100", ""), false, 200)
	if calls != 4 || issues != 8 {
		t.Fatalf("wrong call counts: issuer %d sink %d", issues, calls)
	}
}
