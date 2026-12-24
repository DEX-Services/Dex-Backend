package api

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/engineclient"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type standardV2GatewayProviderFunc func(context.Context, StandardFuturesV2GatewayRelease) (StandardFuturesV2GatewayBinding, error)

func (f standardV2GatewayProviderFunc) BindVerifiedHeldGateway(ctx context.Context, c StandardFuturesV2GatewayRelease) (StandardFuturesV2GatewayBinding, error) {
	return f(ctx, c)
}

func TestTradeStandardFuturesV2MainMutationRoutes(t *testing.T) {
	conf := StandardFuturesV2GatewayRelease{Version: 1, Mode: "held", ReleaseRef: testOpeningRelease,
		ReleaseEpoch: 11, SymbolsCSV: testOpeningSymbol, OperatorApprovalRef: "external-reviewed"}
	for _, mode := range []string{"off", "held", "missing provider", "incomplete provider", "verified transport fixture"} {
		t.Run(mode, func(t *testing.T) {
			v1 := 0
			s, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
				v1++
				if r.URL.Path != "/cancel" {
					t.Errorf("V2 touched legacy: %s", r.URL.Path)
				}
				w.Header().Set("Content-Type", "application/json")
				_, _ = w.Write([]byte("{\"orderId\":\"legacy-spot\",\"status\":\"CANCELLED\",\"filled\":\"0\"}"))
			})
			m := http.NewServeMux()
			s.RegisterMutationRoutes(m)
			c := conf
			var p StandardFuturesV2GatewayProvider
			binds, startedOpen, startedCancel := 0, 0, 0
			ticket := testOpeningTicket(time.Now().Add(30 * time.Second))
			openBody := "{\"symbol\":\"BTC-BI2XUSD\",\"market\":\"FUTURES\",\"type\":\"LIMIT\",\"side\":\"BUY\",\"price\":\"100\",\"qty\":\"2\",\"marginMode\":\"isolated\",\"leverage\":10,\"clientOrderId\":\"stable-client\",\"v2IntentId\":\"independent-intent\",\"v2ConsentDigest\":\"" + strings.Repeat("e", 64) + "\"}"
			cancelBody := "{\"symbol\":\"BTC-BI2XUSD\",\"market\":\"FUTURES\",\"orderId\":\"" + ticket.OrderID + "\",\"v2CancelIntentId\":\"approved-cancel\",\"v2CancelConsentDigest\":\"" + strings.Repeat("d", 64) + "\",\"v2ExpectedVersion\":2}"
			if mode == "off" {
				c = StandardFuturesV2GatewayRelease{}
			}
			if mode == "missing provider" || mode == "incomplete provider" || mode == "verified transport fixture" {
				c.Mode = "wired"
			}
			if mode == "incomplete provider" || mode == "verified transport fixture" {
				p = standardV2GatewayProviderFunc(func(_ context.Context, request StandardFuturesV2GatewayRelease) (StandardFuturesV2GatewayBinding, error) {
					binds++
					if request != c {
						t.Fatal("registration altered exact reviewed context", request)
					}
					b := StandardFuturesV2GatewayBinding{
						Release: request,
						Close:   func() {},
						Issuer: testOpeningIssuer(func(_ context.Context, in repo.StandardV2GatewayIssueRequest) (repo.StandardV2GatewayIssuedTicket, error) {
							if in.Account != testOpeningAccount || in.IntentID != "independent-intent" {
								return repo.StandardV2GatewayIssuedTicket{}, repo.ErrStandardV2WriteConflict
							}
							return ticket, nil
						}),
						Opening: testOpeningSink(func(_ context.Context, in StandardFuturesV2OpeningInput) (engineclient.OrderResponse, error) {
							startedOpen++
							if in.ReleaseRef != conf.ReleaseRef || in.ReleaseEpoch != conf.ReleaseEpoch || in.Order.AccountID != testOpeningAccount {
								t.Fatal("opening scope mismatch")
							}
							return engineclient.OrderResponse{OrderID: ticket.OrderID, Status: "OPEN", Filled: "0"}, nil
						}),
					}
					if mode == "verified transport fixture" {
						b.Cancel = testCancelSink(func(_ context.Context, in StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error) {
							startedCancel++
							if in.Command.UserID != testOpeningAccount || in.ReleaseRef != conf.ReleaseRef || in.ReleaseEpoch != conf.ReleaseEpoch {
								t.Fatal("cancel scope mismatch")
							}
							return StandardFuturesV2CancelResult{ReleaseRef: in.ReleaseRef, ReleaseEpoch: in.ReleaseEpoch, Account: in.Command.UserID,
								OrderID: in.Command.OrderID, IntentID: in.IntentID, ConsentDigest: in.ConsentDigest, CommandDigest: in.CommandDigest, WriterGeneration: 7,
								Receipt: wallet.Receipt{EffectID: in.Command.EffectID, Kind: "cancel", Symbol: in.Command.Symbol, Status: "applied", Version: 3},
								QtyRaw:  200_000_000, OpenHoldBeforeRaw: 50, ReleasedRaw: 50, WalletTotalBeforeRaw: 100, WalletTotalAfterRaw: 100}, nil
						})
					}
					return b, nil
				})
			}
			err := ConfigureStandardFuturesV2Gateway(context.Background(), s, c, p)
			if (err != nil) != (mode == "missing provider" || mode == "incomplete provider") {
				t.Fatal("wrong registration result", err)
			}
			use := func(path, body string, want int) {
				t.Helper()
				reply := httptest.NewRecorder()
				m.ServeHTTP(reply, sessionRequest(t, jwt, testOpeningAccount, http.MethodPost, path, body))
				if reply.Code != want {
					t.Fatalf("%s response %d want %d: %s", path, reply.Code, want, reply.Body.String())
				}
			}
			status := http.StatusServiceUnavailable
			if mode == "verified transport fixture" {
				status = http.StatusOK
			}
			use("/trade/order", openBody, status)
			use("/trade/cancel", cancelBody, status)
			if mode != "off" {
				use("/trade/order", "{\"symbol\":\"btc-bi2xusd\",\"market\":\"FUTURES\",\"side\":\"BUY\",\"qty\":\"2\"}", http.StatusServiceUnavailable)
				use("/trade/cancel", "{\"symbol\":\"BTC-BI2XUSD\",\"market\":\"FUTURES\",\"orderId\":\"legacy-id\"}", map[bool]int{true: 400, false: 503}[mode == "verified transport fixture"])
				use("/trade/attached-order", "{\"parent\":{\"symbol\":\"OTHER-BI2XUSD\",\"market\":\"FUTURES\"},\"takeProfit\":{\"symbol\":\"BTC-BI2XUSD\",\"market\":\"FUTURES\"}}", http.StatusServiceUnavailable)
				if _, e := s.submitOrderReconciled(context.Background(), testOpeningAccount, engineclient.TradeOrder{Symbol: testOpeningSymbol, Market: "FUTURES"}); e != errStandardV2GatewayHeld {
					t.Fatal("background legacy gateway not fenced", e)
				}
			}
			use("/trade/cancel", "{\"symbol\":\"BTC-BI2XUSD\",\"market\":\"SPOT\",\"orderId\":\"legacy-spot\"}", http.StatusOK)
			wantCalls := 0
			if mode == "verified transport fixture" {
				wantCalls = 1
			}
			if v1 != 1 || startedOpen != wantCalls || startedCancel != wantCalls {
				t.Fatalf("calls legacy %d open %d cancel %d", v1, startedOpen, startedCancel)
			}
			if (mode == "verified transport fixture" || mode == "incomplete provider") && binds != 1 {
				t.Fatal("must bind complete exact dependency set once")
			}
		})
	}
}

func TestStandardFuturesV2GatewayRegistrationLifecycle(t *testing.T) {
	c := StandardFuturesV2GatewayRelease{Version: 1, Mode: "wired", ReleaseRef: testOpeningRelease,
		ReleaseEpoch: 11, SymbolsCSV: testOpeningSymbol, OperatorApprovalRef: "external-reviewed"}
	// Off is a final configuration for this instance; later admission is
	// never an implicit activation or a retry.
	off := &TradeServer{}
	if e := ConfigureStandardFuturesV2Gateway(context.Background(), off, StandardFuturesV2GatewayRelease{}, nil); e != nil {
		t.Fatal(e)
	}
	bindCalls := 0
	shouldNotBind := standardV2GatewayProviderFunc(func(context.Context, StandardFuturesV2GatewayRelease) (StandardFuturesV2GatewayBinding, error) {
		bindCalls++
		return StandardFuturesV2GatewayBinding{}, nil
	})
	if e := ConfigureStandardFuturesV2Gateway(context.Background(), off, c, shouldNotBind); e == nil || bindCalls != 0 {
		t.Fatal("off registration was not immutable")
	}

	for _, kind := range []string{"missing close", "wrong release", "typed nil", "provider error", "cancelled", "success"} {
		t.Run(kind, func(t *testing.T) {
			s := &TradeServer{}
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			closed := 0
			p := standardV2GatewayProviderFunc(func(_ context.Context, req StandardFuturesV2GatewayRelease) (StandardFuturesV2GatewayBinding, error) {
				b := StandardFuturesV2GatewayBinding{
					Release: req, Close: func() { closed++ },
					Issuer: testOpeningIssuer(func(context.Context, repo.StandardV2GatewayIssueRequest) (repo.StandardV2GatewayIssuedTicket, error) {
						t.Fatal("unexpected issue")
						return repo.StandardV2GatewayIssuedTicket{}, nil
					}),
					Opening: testOpeningSink(func(context.Context, StandardFuturesV2OpeningInput) (engineclient.OrderResponse, error) {
						t.Fatal("unexpected opening")
						return engineclient.OrderResponse{}, nil
					}),
					Cancel: testCancelSink(func(context.Context, StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error) {
						t.Fatal("unexpected cancel")
						return StandardFuturesV2CancelResult{}, nil
					}),
				}
				switch kind {
				case "missing close":
					b.Close = nil
				case "wrong release":
					b.Release.ReleaseEpoch--
				case "typed nil":
					b.Issuer = testOpeningIssuer(nil)
				case "provider error":
					return b, repo.ErrStandardV2WriteUnavailable
				case "cancelled":
					cancel()
				}
				return b, nil
			})
			e := ConfigureStandardFuturesV2Gateway(ctx, s, c, p)
			if (e == nil) != (kind == "success") {
				t.Fatal("incorrect registration outcome", e)
			}
			if !s.holdsStandardV2(testOpeningSymbol, "FUTURES") || s.holdsStandardV2(testOpeningSymbol, "SPOT") {
				t.Fatal("changed held scope")
			}
			if kind != "success" && (s.StandardOpeningV2 != nil || s.StandardCancelV2 != nil) {
				t.Fatal("mounted partial binding")
			}
			if kind != "success" && kind != "missing close" && closed != 1 {
				t.Fatal("failed preparation cleanup missing")
			}
			if kind == "success" && closed != 0 {
				t.Fatal("closed admitted binding prematurely")
			}
			if e = ConfigureStandardFuturesV2Gateway(context.Background(), s, c, shouldNotBind); e == nil || bindCalls != 0 {
				t.Fatal("allowed second registration")
			}
			s.CloseStandardFuturesV2Gateway()
			s.CloseStandardFuturesV2Gateway()
			if kind != "missing close" && closed != 1 {
				t.Fatal("cleanup was not exactly once")
			}
			if !s.standardV2Closed.Load() || !s.holdsStandardV2(testOpeningSymbol, "FUTURES") {
				t.Fatal("shutdown lost V2 hold")
			}
			r := httptest.NewRequest(http.MethodPost, "/trade/order", nil)
			w := httptest.NewRecorder()
			if !s.routeStandardFuturesV2Opening(w, r, testOpeningAccount, tradeOrderRequest{Symbol: testOpeningSymbol, Market: "FUTURES"}) || w.Code != http.StatusServiceUnavailable {
				t.Fatal("closed gateway no longer refused held opening", w.Code)
			}
			r = httptest.NewRequest(http.MethodPost, "/trade/cancel", nil)
			w = httptest.NewRecorder()
			if !s.routeStandardFuturesV2Cancel(w, r, testOpeningAccount, tradeCancelRequest{Symbol: testOpeningSymbol, Market: "FUTURES"}) || w.Code != http.StatusServiceUnavailable {
				t.Fatal("closed gateway no longer refused held cancellation", w.Code)
			}
		})
	}
}
