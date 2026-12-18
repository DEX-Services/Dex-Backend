package api

import (
	"encoding/json"
	"errors"
	"net/http"

	"github.com/dex/dex-backend/internal/repo"
)

func (s *WalletServer) InternalAmendSpotReservation(w http.ResponseWriter, r *http.Request) {
	if !s.checkEngineSecret(w, r) {
		return
	}
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	var req struct {
		UserID         string `json:"userId"`
		Asset          string `json:"asset"`
		ExpectedLocked string `json:"expectedLocked"`
		Delta          string `json:"delta"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&req); err != nil {
		writeErrorCode(w, http.StatusBadRequest, "spot_amend_invalid", "invalid request")
		return
	}
	if err := s.Ledger.AdjustSpotAmendReservation(r.Context(), req.UserID, req.Asset, req.ExpectedLocked, req.Delta, r.Header.Get("Idempotency-Key")); err != nil {
		switch {
		case errors.Is(err, repo.ErrSpotAmendInvalid):
			writeErrorCode(w, http.StatusBadRequest, "spot_amend_invalid", err.Error())
		case errors.Is(err, repo.ErrSpotAmendFunds):
			writeErrorCode(w, http.StatusConflict, "spot_amend_funds", err.Error())
		case errors.Is(err, repo.ErrSpotAmendMismatch):
			writeErrorCode(w, http.StatusConflict, "spot_amend_mismatch", err.Error())
		default:
			s.Log.Error("Spot reservation amendment outcome unproven", "error", err)
			writeError(w, http.StatusServiceUnavailable, "wallet adjustment outcome unproven")
		}
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "adjusted"})
}
