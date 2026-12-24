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

type StandardFuturesV2CancelInput = repo.StandardFuturesV2CancelInput
type StandardFuturesV2CancelResult = repo.StandardFuturesV2CancelResult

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
	if s.allFuturesV2Held(req.Market) {
		w.Header().Set("Cache-Control", "no-store")
		s.tradeErrorFor(w, errStandardV2GatewayHeld, false)
		return true
	}
	g := s.StandardCancelV2
	market := strings.ToUpper(strings.TrimSpace(req.Market))
	symbol := strings.TrimSpace(req.Symbol)
	configured := !s.standardV2Closed.Load() && g != nil && market == "FUTURES" && g.symbols[symbol]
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
	if err != nil || !repo.ValidOwnedCancelResult(in, out) {
		writeErrorCode(w, http.StatusServiceUnavailable, "futures_v2_cancel_unconfirmed", "cancellation unconfirmed; reconcile or retry the same order and cancellation reference only")
		return true
	}
	writeJSON(w, http.StatusOK, engineclient.OrderResponse{OrderID: cmd.OrderID, Status: "CANCELLED", Filled: renderV2CancelFill(out.FilledAfterRaw)})
	return true
}
