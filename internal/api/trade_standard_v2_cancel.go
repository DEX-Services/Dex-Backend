package api

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"strconv"
	"strings"

	"github.com/dex/dex-backend/internal/engineclient"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type StandardFuturesV2CancelConfig struct {
	Enabled      bool
	SymbolsCSV   string
	ReleaseRef   string
	ReleaseEpoch int64
}

// StandardFuturesV2CancelInput is not authorization. The sink must match a
// separate verified cancellation intent to the authenticated owner, held
// order, exact version and candidate digest under the current V2 writer.
// It must wait for an immutable atomic custody receipt and reconcile the
// V2 order state; neither an older order response nor a legacy API is a sink.
type StandardFuturesV2CancelInput struct {
	ReleaseRef              string
	ReleaseEpoch            int64
	IntentID, ConsentDigest string
	Command                 wallet.Command
	CommandDigest           string
}

func (StandardFuturesV2CancelInput) String() string { return "private standard Futures cancellation" }

type StandardFuturesV2CancelResult struct {
	ReleaseRef, Account, OrderID, IntentID, ConsentDigest, CommandDigest string
	ReleaseEpoch, WriterGeneration                                       int64
	Receipt                                                              wallet.Receipt
	// Quantity fields are engine atoms. All hold, refund, and wallet amount
	// fields are quote-wallet atoms, and are not exposed in the HTTP response.
	QtyRaw, FilledBeforeRaw, FilledAfterRaw          int64
	OpenHoldBeforeRaw, OpenHoldAfterRaw, ReleasedRaw int64
	PositionHoldBeforeRaw, PositionHoldAfterRaw      int64
	WalletTotalBeforeRaw, WalletTotalAfterRaw        int64
}

type StandardFuturesV2CancelSink interface {
	CancelHeld(context.Context, StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error)
}

type StandardFuturesV2CancelGateway struct {
	config  StandardFuturesV2CancelConfig
	symbols map[string]bool
	sink    StandardFuturesV2CancelSink
}

// NewStandardFuturesV2CancelGateway selects only approved held markets;
// standard cmd/server supplies no production sink and leaves it off.
func NewStandardFuturesV2CancelGateway(config StandardFuturesV2CancelConfig, sink StandardFuturesV2CancelSink) (*StandardFuturesV2CancelGateway, error) {
	if !config.Enabled {
		return nil, nil
	}
	symbols, err := repo.ParseOrdinaryClearingAdminScope(config.SymbolsCSV)
	if err != nil || sink == nil || config.ReleaseEpoch < 1 || !openingConsentRef.MatchString(config.ReleaseRef) {
		return nil, errors.New("incomplete standard Futures cancel approval or route")
	}
	g := &StandardFuturesV2CancelGateway{config: config, symbols: make(map[string]bool, len(symbols)), sink: sink}
	for _, symbol := range symbols {
		if symbol == "BI2X-BI2XUSD" {
			return nil, errors.New("BI2X cancel is not approved by this route")
		}
		g.symbols[symbol] = true
	}
	return g, nil
}

func validOwnedCancelResult(in StandardFuturesV2CancelInput, out StandardFuturesV2CancelResult) bool {
	c, r := in.Command, out.Receipt
	return out.ReleaseRef == in.ReleaseRef && out.ReleaseEpoch == in.ReleaseEpoch && out.CommandDigest == in.CommandDigest &&
		out.Account == c.UserID && out.OrderID == c.OrderID && out.IntentID == in.IntentID && out.ConsentDigest == in.ConsentDigest &&
		out.WriterGeneration > 0 && r.EffectID == c.EffectID && r.Kind == "cancel" && r.Symbol == c.Symbol &&
		r.Status == "applied" && r.Version == c.ExpectedVersion+1 && r.EvidenceID == "" && r.WindowID == "" && r.IncidentID == "" &&
		r.TreasuryRaw == 0 && r.UnfundedRaw == 0 && r.RevenueRaw == 0 && r.RecoveredProfitRaw == 0 &&
		out.QtyRaw > 0 && out.FilledBeforeRaw >= 0 && out.FilledBeforeRaw < out.QtyRaw && out.FilledAfterRaw == out.FilledBeforeRaw &&
		out.OpenHoldBeforeRaw > 0 && out.OpenHoldAfterRaw == 0 && out.ReleasedRaw == out.OpenHoldBeforeRaw &&
		out.PositionHoldBeforeRaw >= 0 && out.PositionHoldAfterRaw == out.PositionHoldBeforeRaw &&
		out.WalletTotalBeforeRaw == out.WalletTotalAfterRaw && out.WalletTotalBeforeRaw >= out.OpenHoldBeforeRaw &&
		out.WalletTotalBeforeRaw-out.OpenHoldBeforeRaw >= out.PositionHoldBeforeRaw
}

func renderV2CancelFill(atoms int64) string {
	const scale = 100_000_000
	// Use the existing engine wire convention: fixed-point decimal, with
	// insignificant trailing zeros removed.
	whole := strconv.FormatInt(atoms/scale, 10)
	f := strings.TrimRight(fmt.Sprintf("%08d", atoms%scale), "0")
	if f == "" {
		return whole
	}
	return whole + "." + f
}

func (s *TradeServer) routeStandardFuturesV2Cancel(w http.ResponseWriter, r *http.Request, account string, req tradeCancelRequest) bool {
	g := s.StandardCancelV2
	market := strings.ToUpper(strings.TrimSpace(req.Market))
	symbol := strings.TrimSpace(req.Symbol)
	configured := g != nil && market == "FUTURES" && g.symbols[symbol]
	openingHeld := s.holdsStandardV2(symbol, market) || (s.StandardOpeningV2 != nil && market == "FUTURES" && s.StandardOpeningV2.symbols[symbol])
	explicit := strings.HasPrefix(strings.ToLower(strings.TrimSpace(req.OrderID)), "v2-") ||
		req.V2CancelIntentID != "" || req.V2CancelConsentDigest != "" || req.V2ExpectedVersion != 0 ||
		len(r.Header.Values("X-BitDx-V2-Gateway-Proof")) != 0
	if !configured && !openingHeld && !explicit {
		return false
	}
	w.Header().Set("Cache-Control", "no-store")
	if !configured {
		writeErrorCode(w, http.StatusServiceUnavailable, "futures_v2_cancel_unavailable", "this owned Futures cancellation route is unavailable")
		return true
	}
	if !strings.HasPrefix(req.OrderID, "v2-") || !openingConsentDigest.MatchString(strings.TrimPrefix(req.OrderID, "v2-")) ||
		!openingConsentRef.MatchString(req.V2CancelIntentID) || !openingConsentDigest.MatchString(req.V2CancelConsentDigest) ||
		req.V2ExpectedVersion < 1 || req.V2ExpectedVersion == math.MaxInt64 || len(r.Header.Values("X-BitDx-V2-Gateway-Proof")) != 0 {
		writeErrorCode(w, http.StatusBadRequest, "futures_v2_cancel_invalid", "exact independently authorized owned cancellation required")
		return true
	}
	identity, _ := json.Marshal([]any{"futures-v2-cancel-v1", g.config.ReleaseRef, g.config.ReleaseEpoch,
		symbol, account, req.OrderID, req.V2ExpectedVersion, req.V2CancelIntentID, req.V2CancelConsentDigest})
	identityHash := sha256.Sum256(identity)
	cmd := wallet.Command{Version: wallet.Version, Kind: "cancel", EffectID: "cancel-v2-" + hex.EncodeToString(identityHash[:]),
		Symbol: symbol, UserID: account, OrderID: req.OrderID, ExpectedVersion: req.V2ExpectedVersion}
	if cmd.ValidateEnvelope() != nil {
		writeErrorCode(w, http.StatusBadRequest, "futures_v2_cancel_invalid", "invalid owned cancellation identity")
		return true
	}
	wire, _ := json.Marshal(cmd)
	commandHash := sha256.Sum256(wire)
	in := StandardFuturesV2CancelInput{ReleaseRef: g.config.ReleaseRef, ReleaseEpoch: g.config.ReleaseEpoch,
		IntentID: req.V2CancelIntentID, ConsentDigest: req.V2CancelConsentDigest, Command: cmd, CommandDigest: hex.EncodeToString(commandHash[:])}
	out, err := g.sink.CancelHeld(r.Context(), in)
	if errors.Is(err, repo.ErrStandardV2WriteConflict) || errors.Is(err, repo.ErrStandardV2WriteInvalid) {
		writeErrorCode(w, http.StatusConflict, "futures_v2_cancel_not_approved", "the exact owned cancellation was not approved")
		return true
	}
	if err != nil || !validOwnedCancelResult(in, out) {
		writeErrorCode(w, http.StatusServiceUnavailable, "futures_v2_cancel_unconfirmed", "cancellation unconfirmed; reconcile or retry the same order and cancellation reference only")
		return true
	}
	writeJSON(w, http.StatusOK, engineclient.OrderResponse{OrderID: cmd.OrderID, Status: "CANCELLED", Filled: renderV2CancelFill(out.FilledAfterRaw)})
	return true
}
