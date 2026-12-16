package api

import "net/http"

// InternalLockedBalances: GET /internal/balance/locked
// Read-only. Returns every pool with a positive locked amount so the matching
// engine can reconcile its restored reservations after a restart. Authorized
// by the engine shared secret.
func (s *WalletServer) InternalLockedBalances(w http.ResponseWriter, r *http.Request) {
	if !s.checkEngineSecret(w, r) {
		return
	}
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "GET required")
		return
	}
	locks, err := s.Ledger.AllLockedBalances(r.Context())
	if err != nil {
		s.Log.Error("locked balances: load failed", "err", err)
		writeError(w, http.StatusInternalServerError, "could not load locked balances")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"locks": locks})
}
