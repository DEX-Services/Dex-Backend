package api

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"time"
)

type tradeAmendRequest struct {
	Symbol    string `json:"symbol"`
	Market    string `json:"market"`
	OrderID   string `json:"orderId"`
	Version   string `json:"version"`
	Price     string `json:"price"`
	Remaining string `json:"remaining"`
}

func (s *TradeServer) Amend(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	accountID, ok := s.claims(w, r)
	if !ok {
		return
	}
	var req tradeAmendRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&req); err != nil ||
		strings.TrimSpace(req.Symbol) == "" || strings.TrimSpace(req.OrderID) == "" ||
		req.Version == "" || req.Price == "" || req.Remaining == "" {
		writeError(w, http.StatusBadRequest, "symbol, market, orderId, version, price and remaining are required")
		return
	}
	market := strings.ToUpper(strings.TrimSpace(req.Market))
	if s.allFuturesV2Held(market) {
		w.Header().Set("Cache-Control", "no-store")
		s.tradeErrorFor(w, errStandardV2GatewayHeld, false)
		return
	}

	if market != "SPOT" {
		writeError(w, http.StatusBadRequest, "only Spot limit orders support this edit")
		return
	}
	// Do not let a concurrent placement reconcile from an intermediate
	// wallet-lock snapshot while this authenticated amendment is underway.
	release, ok := s.acquireAccountSlot(r.Context(), accountID)
	if !ok {
		writeError(w, http.StatusConflict, "another order operation is in progress")
		return
	}
	defer release()
	if r.Context().Err() != nil {
		return
	}
	// If the browser disappears, keep the gateway's account slot for the
	// engine's admitted mutation rather than allowing immediate reconcile.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), 20*time.Second)
	defer cancel()
	out, err := s.Engine.AmendOrder(ctx, accountID, req.Symbol, market, req.OrderID, req.Version, req.Price, req.Remaining)
	if err != nil {
		s.tradeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, out)
}
