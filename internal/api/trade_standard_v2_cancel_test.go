package api

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/dex/dex-backend/internal/engineclient"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type testCancelSink func(context.Context, StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error)

func (f testCancelSink) CancelHeld(ctx context.Context, in StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error) {
	return f(ctx, in)
}

func TestTradeStandardFuturesV2CancelOwnsPartialAndRetries(t *testing.T) {
	ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) {
		t.Error("held or explicit V2 cancellation reached legacy engine")
	})
	m := http.NewServeMux()
	m.HandleFunc("/trade/cancel", ts.Cancel)
	order := "v2-" + strings.Repeat("4", 64)
	digest := strings.Repeat("5", 64)
	body := "{\"symbol\":\"BTC-BI2XUSD\",\"market\":\"FUTURES\",\"orderId\":\"" + order + "\",\"account\":\"spoof\",\"v2CancelIntentId\":\"independent-cancel-2\",\"v2CancelConsentDigest\":\"" + digest + "\",\"v2ExpectedVersion\":2}"
	use := func(owner, payload string, proof bool, want int) {
		t.Helper()
		req := sessionRequest(t, jwt, owner, http.MethodPost, "/trade/cancel?account=spoof", payload)
		if proof {
			req.Header.Set("X-BitDx-V2-Gateway-Proof", "arbitrary-browser-ticket")
		}
		out := httptest.NewRecorder()
		m.ServeHTTP(out, req)
		if out.Code != want || strings.Contains(out.Body.String(), digest) || strings.Contains(out.Body.String(), "underlying details") {
			t.Fatalf("cancel status %d want %d: %s", out.Code, want, out.Body.String())
		}
		if want == 200 {
			var response engineclient.OrderResponse
			if err := json.Unmarshal(out.Body.Bytes(), &response); err != nil || response.OrderID != order || response.Status != "CANCELLED" || response.Filled != "0.25" {
				t.Fatal("not the committed partial cancellation", response, err)
			}
		}
	}
	use("owner", body, false, 503)
	use("owner", "{\"symbol\":\"BTC-BI2XUSD\",\"market\":\"FUTURES\",\"orderId\":\""+order+"\"}", false, 503)
	hits, applied := 0, 0
	var exact StandardFuturesV2CancelInput
	var committed StandardFuturesV2CancelResult
	mode := "ambiguous-after-commit"
	config := StandardFuturesV2CancelConfig{Enabled: true, SymbolsCSV: "BTC-BI2XUSD", ReleaseRef: "reviewed-crypto-release", ReleaseEpoch: 11}
	sink := testCancelSink(func(_ context.Context, in StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error) {
		hits++
		if in.Command.UserID != "owner" || in.Command.ExpectedVersion != 2 || in.Command.OrderID != order || in.IntentID != "independent-cancel-2" ||
			in.ConsentDigest != digest || in.ReleaseRef != config.ReleaseRef || in.ReleaseEpoch != 11 {
			return StandardFuturesV2CancelResult{}, repo.ErrStandardV2WriteConflict
		}
		if applied == 0 {
			exact = in
			committed = StandardFuturesV2CancelResult{ReleaseRef: in.ReleaseRef, ReleaseEpoch: in.ReleaseEpoch, Account: "owner", OrderID: order,
				IntentID: in.IntentID, ConsentDigest: in.ConsentDigest, CommandDigest: in.CommandDigest, WriterGeneration: 14,
				Receipt: wallet.Receipt{EffectID: in.Command.EffectID, Kind: "cancel", Symbol: in.Command.Symbol, Status: "applied", Version: 3},
				QtyRaw:  100_000_000, FilledBeforeRaw: 25_000_000, FilledAfterRaw: 25_000_000,
				OpenHoldBeforeRaw: 9_000_000, ReleasedRaw: 9_000_000, PositionHoldBeforeRaw: 3_000_000, PositionHoldAfterRaw: 3_000_000,
				WalletTotalBeforeRaw: 100_000_000, WalletTotalAfterRaw: 100_000_000}
			applied++
			if mode == "ambiguous-after-commit" {
				return StandardFuturesV2CancelResult{}, errors.New("underlying details")
			}
		}
		if exact != in {
			return StandardFuturesV2CancelResult{}, repo.ErrStandardV2WriteConflict
		}
		out := committed
		out.Receipt.Replayed = true
		switch mode {
		case "inflated-refund":
			out.ReleasedRaw++
		case "lost-position":
			out.PositionHoldAfterRaw--
		case "filled-changed":
			out.FilledAfterRaw = 0
		case "wrong-approval":
			out.ConsentDigest = strings.Repeat("8", 64)
		case "wrong-owner":
			out.Account = "other"
		}
		return out, nil
	})
	var err error
	ts.StandardCancelV2, err = NewStandardFuturesV2CancelGateway(config, sink)
	if err != nil {
		t.Fatal(err)
	}
	got := httptest.NewRecorder()
	m.ServeHTTP(got, httptest.NewRequest(http.MethodPost, "/trade/cancel", strings.NewReader(body)))
	if got.Code != 401 {
		t.Fatal("unauthenticated request accepted")
	}
	use("owner", body, true, 400)
	use("owner", strings.Replace(body, "\"v2ExpectedVersion\":2", "\"v2ExpectedVersion\":0", 1), false, 400)
	if hits != 0 {
		t.Fatal("invalid cancellation reached the sink")
	}
	use("other-owner", body, false, 409)
	use("owner", strings.Replace(body, "\"v2ExpectedVersion\":2", "\"v2ExpectedVersion\":1", 1), false, 409)
	use("owner", body, false, 503)
	// Reconstruct the gateway/sink wrapper after the simulated lost reply.
	// The fixture's immutable committed proof is retained independently.
	mode = "recovered"
	ts.StandardCancelV2, err = NewStandardFuturesV2CancelGateway(config, sink)
	if err != nil {
		t.Fatal(err)
	}
	use("owner", body, false, 200)
	use("owner", body, false, 200)
	for _, m := range []string{"inflated-refund", "lost-position", "filled-changed", "wrong-approval", "wrong-owner"} {
		mode = m
		use("owner", body, false, 503)
	}
	if applied != 1 || hits != 10 {
		t.Fatalf("wrong attempts %d durable effects %d", hits, applied)
	}
}
