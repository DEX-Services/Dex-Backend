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
