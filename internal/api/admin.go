package api

import (
	"encoding/json"
	"fmt"
	"math/big"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/engineclient"
	"github.com/dex/dex-backend/internal/models"
	"github.com/dex/dex-backend/internal/repo"
	"golang.org/x/crypto/bcrypt"
)

// balanceRawScale is the fixed-point scale user_balances stores every asset
// column in (NUMERIC(38,0) — raw integer units, amount × 10^balanceRawScale).
// Matches rawUnitScale in the bots service's backend client and the
// matching-engine's backendclient package; all three must agree since they
// write into the same columns.
const balanceRawScale = 6

// toRawUnits converts a human decimal amount (e.g. "0.5") into the raw
// integer string user_balances expects, truncating any precision beyond
// balanceRawScale. Returns an error for a non-numeric or non-positive input.
func toRawUnits(amount string) (string, error) {
	// Split on '.' by hand rather than pull in a decimal library for one
	// conversion: parse whole and fractional parts separately, then combine.
	neg := strings.HasPrefix(amount, "-")
	if neg {
		amount = amount[1:]
	}
	whole, frac, _ := strings.Cut(amount, ".")
	if whole == "" {
		whole = "0"
	}
	if len(frac) > balanceRawScale {
		frac = frac[:balanceRawScale]
	}
	for len(frac) < balanceRawScale {
		frac += "0"
	}
	combined := whole + frac
	n, ok := new(big.Int).SetString(combined, 10)
	if !ok {
		return "", fmt.Errorf("invalid amount %q", amount)
	}
	if n.Sign() <= 0 {
		return "", fmt.Errorf("amount must be positive")
	}
	if neg {
		n = n.Neg(n)
	}
	return n.String(), nil
}

// AdminServer authenticates administrators. Credentials are env-driven:
//   - ADMIN_LOGIN_ID  (default: disabled if unset)
//   - ADMIN_PASSWORD  (bcrypt hash of the password; must be set)
//
// If ADMIN_PASSWORD is unset, admin login is refused entirely so the old
// hardcoded "admin"/"admin" backdoor can never be reached.
type AdminServer struct {
	*Server
	Admin         *repo.AdminRepo
	Users         *repo.UserRepo
	Ledger        *repo.LedgerRepo
	P2P           *repo.P2PRepo
	Allocation    *repo.BI2XAllocationRepo
	EngineClient  *engineclient.Client
	AdminLoginID  string
	AdminPassword string
}

type adminP2PResolutionRequest struct {
	OrderID    string `json:"orderId"`
	Resolution string `json:"resolution"`
}

type adminP2PPriceRequest struct {
	FiatCurrency string   `json:"fiatCurrency"`
	Price        string   `json:"price"`
	Assets       []string `json:"assets"`
}

const adminLoginID = "admin"

type adminLoginRequest struct {
	LoginID  string `json:"loginId"`
	Password string `json:"password"`
}

func (s *AdminServer) Login(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if s.AdminLoginID == "" || s.AdminPassword == "" {
		writeError(w, http.StatusServiceUnavailable, "admin login not configured")
		return
	}
	var req adminLoginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	if strings.TrimSpace(req.LoginID) != s.AdminLoginID {
		writeError(w, http.StatusUnauthorized, "invalid admin credentials")
		return
	}
	if err := bcrypt.CompareHashAndPassword([]byte(s.AdminPassword), []byte(req.Password)); err != nil {
		writeError(w, http.StatusUnauthorized, "invalid admin credentials")
		return
	}
	profile, err := s.Admin.Profile(r.Context(), adminLoginID)
	if err != nil {
		s.Log.Error("admin profile lookup failed", "err", err)
		writeError(w, http.StatusInternalServerError, "could not load admin profile")
		return
	}
	token, _, err := s.JWT.Issue(adminLoginID, "admin", "")
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not issue admin session")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"token": token, "user": profile})
}

func (s *AdminServer) Dashboard(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	summary, err := s.Admin.Summary(r.Context())
	if err != nil {
		s.Log.Error("admin summary failed", "err", err)
		writeError(w, http.StatusInternalServerError, "could not load admin dashboard")
		return
	}
	writeJSON(w, http.StatusOK, summary)
}

func (s *AdminServer) P2PAppeals(w http.ResponseWriter, r *http.Request) {
	if !s.requireAdmin(w, r) {
		return
	}
	if r.Method == http.MethodGet {
		orderID := strings.TrimSpace(r.URL.Query().Get("orderId"))
		if orderID == "" {
			orders, err := s.P2P.AppealedOrders(r.Context())
			if err != nil {
				writeError(w, http.StatusInternalServerError, "could not load P2P appeals")
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"orders": orders})
			return
		}
		proofs, err := s.P2P.AdminOrderProofs(r.Context(), orderID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "could not load appeal proofs")
			return
		}
		messages, err := s.P2P.AdminOrderMessages(r.Context(), orderID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "could not load appeal messages")
			return
		}
		events, err := s.P2P.AdminOrderEvents(r.Context(), orderID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "could not load appeal events")
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"proofs": proofs, "messages": messages, "events": events})
		return
	}
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	var req adminP2PResolutionRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	order, err := s.P2P.ResolveAppeal(r.Context(), req.OrderID, req.Resolution)
	if err != nil {
		writeError(w, p2pErrorStatus(err), err.Error())
		return
	}
	s.P2PEvents.PublishOrder(order.ID, order)
	writeJSON(w, http.StatusOK, map[string]any{"order": order})
}

func (s *AdminServer) P2PProofDownload(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	file, err := s.P2P.AdminOrderProofFile(r.Context(), strings.TrimSpace(r.URL.Query().Get("proofId")))
	if err != nil {
		writeError(w, http.StatusNotFound, err.Error())
		return
	}
	w.Header().Set("Content-Type", file.MimeType)
	w.Header().Set("Content-Disposition", fmt.Sprintf("inline; filename=%q", filepath.Base(file.FileName)))
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(file.Data)
}

func (s *AdminServer) Profile(w http.ResponseWriter, r *http.Request) {
	if !s.requireAdmin(w, r) {
		return
	}
	switch r.Method {
	case http.MethodGet:
		profile, err := s.Admin.Profile(r.Context(), adminLoginID)
		if err != nil {
			s.Log.Error("admin profile lookup failed", "err", err)
			writeError(w, http.StatusInternalServerError, "could not load admin profile")
			return
		}
		writeJSON(w, http.StatusOK, profile)
	case http.MethodPut:
		var req models.AdminProfile
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid request body")
			return
		}
		if strings.TrimSpace(req.Name) == "" || strings.TrimSpace(req.Email) == "" || strings.TrimSpace(req.Phone) == "" {
			writeError(w, http.StatusBadRequest, "name, email and phone are required")
			return
		}
		req.LoginID = adminLoginID
		updated, err := s.Admin.UpdateProfile(r.Context(), req)
		if err != nil {
			s.Log.Error("admin profile update failed", "err", err)
			writeError(w, http.StatusInternalServerError, "could not update admin profile")
			return
		}
		writeJSON(w, http.StatusOK, updated)
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

// SearchUsers: GET /admin/users/search?q=...&limit=20
// Backs the admin balance-adjustment picker. q matches against user id or
// wallet address (substring, case-insensitive); empty q returns the most
// recently created users.
func (s *AdminServer) SearchUsers(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	limit := 20
	if v := r.URL.Query().Get("limit"); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			limit = n
		}
	}
	users, err := s.Users.Search(r.Context(), r.URL.Query().Get("q"), limit)
	if err != nil {
		s.Log.Error("admin user search failed", "err", err)
		writeError(w, http.StatusInternalServerError, "could not search users")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"users": users})
}

type adjustBalanceRequest struct {
	UserID    string `json:"userId"`
	Asset     string `json:"asset"`
	Amount    string `json:"amount"`    // human decimal, e.g. "0.5"
	Direction string `json:"direction"` // "credit" | "debit"
}

// AdjustUserBalance: POST /admin/users/balance {userId, asset, amount, direction}
//
// DEV/TESTING ONLY: manually credits or debits any user's balance for one
// asset, entirely outside the normal on-chain deposit / trade-settlement
// paths. There is no real asset movement backing this — it exists so an
// admin can set up test balances without needing an actual chain deposit or
// a counterparty to trade against. Writes both the durable Postgres balance
// and the engine's in-memory mirror, matching every other credit path here
// (see InternalCreditBalance, chain.Listener.handleDeposit).
func (s *AdminServer) AdjustUserBalance(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	var req adjustBalanceRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.UserID = strings.TrimSpace(req.UserID)
	if req.UserID == "" {
		writeError(w, http.StatusBadRequest, "userId is required")
		return
	}
	if req.Direction != "credit" && req.Direction != "debit" {
		writeError(w, http.StatusBadRequest, `direction must be "credit" or "debit"`)
		return
	}
	if _, err := s.Users.FindByID(r.Context(), req.UserID); err != nil {
		writeError(w, http.StatusNotFound, "user not found")
		return
	}
	raw, err := toRawUnits(req.Amount)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}

	if req.Direction == "credit" {
		err = s.Ledger.CreditBalance(r.Context(), req.UserID, req.Asset, raw)
	} else {
		err = s.Ledger.DebitBalance(r.Context(), req.UserID, req.Asset, raw)
	}
	if err != nil {
		writeError(w, http.StatusConflict, err.Error())
		return
	}

	// Best-effort mirror into the engine's in-memory ledger, matching every
	// other balance-adjusting path. Not fatal if the engine bridge is down —
	// the durable Postgres balance (checked by anything reading via the
	// normal wallet API) is already correct; the engine will pick it up on
	// its next restart backfill if this fails.
	if s.EngineClient != nil && s.EngineClient.Enabled() {
		engErr := s.EngineClient.Credit(r.Context(), req.UserID, req.Asset, req.Amount)
		if req.Direction == "debit" {
			engErr = s.EngineClient.Debit(r.Context(), req.UserID, req.Asset, req.Amount)
		}
		if engErr != nil {
			s.Log.Warn("admin balance adjust: engine ledger sync failed", "userId", req.UserID, "asset", req.Asset, "err", engErr)
		}
	}

	balances, err := s.Ledger.BalancesFor(r.Context(), req.UserID)
	if err != nil {
		s.Log.Error("balance lookup after admin adjust failed", "err", err)
		writeError(w, http.StatusInternalServerError, "adjusted but could not reload balance")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": req.UserID, "balances": balances})
}

// UserBalanceDetail: GET /admin/users/balance-detail?userId=...
//
// Read-only: total + locked balance per asset, plus available = total -
// locked. Exists so support/admin can tell "genuinely funded a losing trade"
// apart from "balance stuck behind an orphaned trading lock" before touching
// anything — see ReleaseStuckLocks below, which fixes the latter.
func (s *AdminServer) UserBalanceDetail(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	userID := strings.TrimSpace(r.URL.Query().Get("userId"))
	if userID == "" {
		writeError(w, http.StatusBadRequest, "userId is required")
		return
	}
	if _, err := s.Users.FindByID(r.Context(), userID); err != nil {
		writeError(w, http.StatusNotFound, "user not found")
		return
	}
	totals, err := s.Ledger.BalancesFor(r.Context(), userID)
	if err != nil {
		s.Log.Error("admin balance detail: totals lookup failed", "err", err)
		writeError(w, http.StatusInternalServerError, "could not load balances")
		return
	}
	locked, err := s.Ledger.LockedBalancesFor(r.Context(), userID)
	if err != nil {
		s.Log.Error("admin balance detail: locked lookup failed", "err", err)
		writeError(w, http.StatusInternalServerError, "could not load locked balances")
		return
	}
	detail := map[string]map[string]string{}
	for asset, totalRaw := range totals {
		lockedRaw := locked[asset]
		availableRaw := "0"
		if t, ok := new(big.Int).SetString(totalRaw, 10); ok {
			if l, ok := new(big.Int).SetString(lockedRaw, 10); ok {
				avail := new(big.Int).Sub(t, l)
				if avail.Sign() < 0 {
					avail.SetInt64(0)
				}
				availableRaw = avail.String()
			}
		}
		detail[asset] = map[string]string{"total": totalRaw, "locked": lockedRaw, "available": availableRaw}
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": userID, "balances": detail})
}

type releaseStuckLocksRequest struct {
	UserID string `json:"userId"`
	Asset  string `json:"asset"`
}

// ReleaseStuckLocks: POST /admin/users/release-locks {userId, asset}
//
// Zeroes out a user's trading-lock column for one asset via the same
// LedgerRepo.ReleaseLocksFor the matching-engine itself calls on restart to
// clear locks it knows it no longer holds a reservation for (see
// InternalReleaseLocks). Exposed here, admin-JWT-gated, for the case where a
// reservation was released engine-side (order cancelled/rejected) but the
// engine's best-effort POST /internal/balance/unlock callback to this
// service failed and was never retried — the durable "locked" column is
// then stuck non-zero forever with nothing that will self-heal it. This does
// NOT touch the user's real total balance (see UserBalanceDetail above to
// confirm total is untouched); it only releases a hold, so use it once
// you've confirmed via the engine's own state (or its logs) that no live
// order is actually still reserving this amount.
func (s *AdminServer) ReleaseStuckLocks(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	var req releaseStuckLocksRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.UserID = strings.TrimSpace(req.UserID)
	req.Asset = strings.TrimSpace(req.Asset)
	if req.UserID == "" || req.Asset == "" {
		writeError(w, http.StatusBadRequest, "userId and asset are required")
		return
	}
	if _, err := s.Users.FindByID(r.Context(), req.UserID); err != nil {
		writeError(w, http.StatusNotFound, "user not found")
		return
	}
	if err := s.Ledger.ReleaseLocksFor(r.Context(), req.UserID, req.Asset); err != nil {
		writeError(w, http.StatusConflict, err.Error())
		return
	}
	balances, err := s.Ledger.BalancesFor(r.Context(), req.UserID)
	if err != nil {
		s.Log.Error("balance lookup after release-locks failed", "err", err)
		writeJSON(w, http.StatusOK, map[string]string{"status": "locks released"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"status": "locks released", "userId": req.UserID, "balances": balances})
}

// HaltedSymbols lists the markets the engine is currently refusing orders on.
//
// A settlement failure halts a symbol for EVERY account trading it, and until
// this existed there was no way to see that had happened: the halt surfaced
// only as every order rejecting with "symbol X/Y is halted", and clearing it
// meant a manual curl carrying the engine's shared secret — which a browser
// must never hold. This proxies the engine's own endpoint behind the admin
// session so the admin UI can both show and clear halts.
func (s *AdminServer) HaltedSymbols(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	if s.EngineClient == nil || !s.EngineClient.Enabled() {
		writeError(w, http.StatusServiceUnavailable, "matching engine gateway is not configured")
		return
	}
	resp, err := s.EngineClient.HaltedSymbols(r.Context())
	if err != nil {
		s.Log.Error("admin halted-symbols lookup failed", "err", err)
		writeError(w, http.StatusBadGateway, "could not read halt state from the matching engine")
		return
	}
	// Normalize nil to an empty list so the client always gets an array.
	if resp.Halted == nil {
		resp.Halted = []engineclient.HaltedSymbol{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"halted": resp.Halted})
}

type resumeSymbolRequest struct {
	Symbol string `json:"symbol"`
	Market string `json:"market"`
}

// ResumeSymbol clears a halt so trading can continue on that market.
func (s *AdminServer) ResumeSymbol(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	if s.EngineClient == nil || !s.EngineClient.Enabled() {
		writeError(w, http.StatusServiceUnavailable, "matching engine gateway is not configured")
		return
	}
	var req resumeSymbolRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.Symbol = strings.TrimSpace(req.Symbol)
	req.Market = strings.ToUpper(strings.TrimSpace(req.Market))
	if req.Symbol == "" || req.Market == "" {
		writeError(w, http.StatusBadRequest, "symbol and market are required")
		return
	}
	if err := s.EngineClient.ResumeSymbol(r.Context(), req.Symbol, req.Market); err != nil {
		s.Log.Error("admin resume symbol failed", "symbol", req.Symbol, "market", req.Market, "err", err)
		writeError(w, http.StatusBadGateway, "could not resume the symbol on the matching engine")
		return
	}
	s.Log.Info("admin resumed halted symbol", "symbol", req.Symbol, "market", req.Market)
	writeJSON(w, http.StatusOK, map[string]any{"symbol": req.Symbol, "market": req.Market, "status": "resumed"})
}

// bi2xAllocationCategories are the only valid values for a history entry's
// category — matching exactly the rows seeded by db.ensureBI2XAllocationTables.
// Validated here (not just left to the DB's foreign key) so an unknown
// category comes back as a clear 400 instead of a raw constraint-violation
// error string.
var bi2xAllocationCategories = map[string]bool{
	"Initial Burn":      true,
	"Team Reserve":      true,
	"Community":         true,
	"Airdrop":           true,
	"Marketing":         true,
	"Treasury Reserve":  true,
	"Initial Liquidity": true,
	"Staking Reward":    true,
}

// BI2XAllocationTotals serves GET /admin/bi2x-allocation: every category's
// current remaining quantity.
func (s *AdminServer) BI2XAllocationTotals(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.requireAdmin(w, r) {
		return
	}
	totals, err := s.Allocation.CurrentTotals(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not load BI2X allocation totals")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"totals": totals})
}

type bi2xAllocationHistoryRequest struct {
	Category string `json:"category"`
	Amount   string `json:"amount"`
	Date     string `json:"date,omitempty"` // RFC3339; defaults to now if omitted
	Note     string `json:"note,omitempty"`
}

// BI2XAllocationHistory serves GET (list) and POST (record a new
// burn/distribution) on /admin/bi2x-allocation/history, mirroring
// P2PAppeals' GET/POST-in-one-handler shape. A successful POST also
// decrements the category's current remaining quantity (see
// repo.BI2XAllocationRepo.AddHistoryEntry) and returns the refreshed totals
// alongside the new entry, so the frontend doesn't need a second round trip.
func (s *AdminServer) BI2XAllocationHistory(w http.ResponseWriter, r *http.Request) {
	if !s.requireAdmin(w, r) {
		return
	}
	if r.Method == http.MethodGet {
		limit := 50
		if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
			if n, err := strconv.Atoi(raw); err == nil && n > 0 {
				limit = n
			}
		}
		history, err := s.Allocation.History(r.Context(), limit)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "could not load BI2X allocation history")
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"history": history})
		return
	}
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	var req bi2xAllocationHistoryRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.Category = strings.TrimSpace(req.Category)
	if !bi2xAllocationCategories[req.Category] {
		writeError(w, http.StatusBadRequest, "unknown category")
		return
	}
	amount, ok := new(big.Int).SetString(strings.TrimSpace(req.Amount), 10)
	if !ok || amount.Sign() <= 0 {
		writeError(w, http.StatusBadRequest, "amount must be a positive whole number of BI2X")
		return
	}
	eventDate := time.Now()
	if strings.TrimSpace(req.Date) != "" {
		parsed, err := time.Parse(time.RFC3339, req.Date)
		if err != nil {
			writeError(w, http.StatusBadRequest, "date must be RFC3339")
			return
		}
		eventDate = parsed
	}
	entry, err := s.Allocation.AddHistoryEntry(r.Context(), req.Category, amount.String(), req.Note, adminLoginID, eventDate)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	totals, err := s.Allocation.CurrentTotals(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not load refreshed BI2X allocation totals")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"entry": entry, "totals": totals})
}

func (s *AdminServer) requireAdmin(w http.ResponseWriter, r *http.Request) bool {
	claims, ok := s.authenticate(r)
	if !ok {
		writeError(w, http.StatusUnauthorized, "not authenticated")
		return false
	}
	if claims.UserID != adminLoginID {
		writeError(w, http.StatusForbidden, "not authorized")
		return false
	}
	return true
}

// P2PPrices: GET /admin/p2p/prices lists the price currently in force for every
// asset/currency (plus the supported assets and currencies); with ?asset= and
// ?currency= it returns that pair's change history instead.
// POST /admin/p2p/prices sets a new price for a currency (on the listed
// assets, or all of them). A price stays in force until a newer one is set.
func (s *AdminServer) P2PPrices(w http.ResponseWriter, r *http.Request) {
	if !s.requireAdmin(w, r) {
		return
	}
	switch r.Method {
	case http.MethodGet:
		asset, currency := r.URL.Query().Get("asset"), r.URL.Query().Get("currency")
		if asset != "" || currency != "" {
			limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
			history, err := s.P2P.PriceHistory(r.Context(), asset, currency, limit)
			if err != nil {
				writeError(w, http.StatusBadRequest, err.Error())
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"history": history})
			return
		}
		prices, err := s.P2P.CurrentPrices(r.Context())
		if err != nil {
			writeError(w, http.StatusInternalServerError, "could not load P2P prices")
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"prices": prices, "assets": repo.P2PAssets, "currencies": repo.P2PSupportedCurrencies()})
	case http.MethodPost:
		var req adminP2PPriceRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid request body")
			return
		}
		prices, err := s.P2P.SetPrices(r.Context(), req.FiatCurrency, req.Assets, req.Price)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.Log.Info("admin set p2p price", "currency", strings.ToUpper(strings.TrimSpace(req.FiatCurrency)), "price", req.Price, "assets", len(prices))
		writeJSON(w, http.StatusOK, map[string]any{"prices": prices})
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}
