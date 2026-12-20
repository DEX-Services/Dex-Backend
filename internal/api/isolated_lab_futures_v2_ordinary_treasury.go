//go:build bitdx_isolated_lab

package api

import (
	"context"
	"errors"
	"io"
	"mime"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const IsolatedOrdinaryClearingTreasuryPath = "/admin/futures-v2/ordinary-clearing/treasury-allocations"

var (
	ordinaryTreasuryUUID   = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
	ordinaryTreasuryAmount = regexp.MustCompile(`^(0|[1-9][0-9]{0,12})(\.[0-9]{1,6})?$`)
)

type IsolatedOrdinaryTreasuryWriter interface {
	AllocateOrdinaryClearingFromTreasury(context.Context, string, string, string, int64) (repo.OrdinaryTreasuryAllocationReceipt, error)
}

// RegisterIsolatedLabFuturesV2OrdinaryTreasury explicitly mounts the write
// candidate on a private tagged test gateway, never via normal startup.
func RegisterIsolatedLabFuturesV2OrdinaryTreasury(mux *http.ServeMux, session *Server, roles IsolatedLabAdminProfileLookup, origin string, writer IsolatedOrdinaryTreasuryWriter) error {
	if mux == nil || session == nil || session.JWT == nil || roles == nil || writer == nil || !localLabOrigin(origin) {
		return errors.New("invalid isolated Treasury gateway configuration")
	}
	mux.HandleFunc(IsolatedOrdinaryClearingTreasuryPath, func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		out.Header().Set("Vary", "Origin")
		if r.Method != http.MethodPost && r.Method != http.MethodOptions {
			out.Header().Set("Allow", "POST, OPTIONS")
			writeError(out, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		origins := r.Header.Values("Origin")
		if len(origins) != 1 || origins[0] != origin {
			writeError(out, http.StatusForbidden, "origin not allowed")
			return
		}
		out.Header().Set("Access-Control-Allow-Origin", origin)
		if r.URL.RawQuery != "" || r.URL.ForceQuery {
			writeError(out, http.StatusBadRequest, "query parameters not allowed")
			return
		}
		if r.Method == http.MethodOptions {
			if r.Header.Get("Access-Control-Request-Method") != http.MethodPost || r.ContentLength != 0 || len(r.TransferEncoding) != 0 {
				writeError(out, http.StatusForbidden, "preflight not allowed")
				return
			}
			for _, line := range r.Header.Values("Access-Control-Request-Headers") {
				for _, header := range strings.Split(line, ",") {
					switch strings.ToLower(strings.TrimSpace(header)) {
					case "", "authorization", "content-type":
					default:
						writeError(out, http.StatusForbidden, "preflight not allowed")
						return
					}
				}
			}
			out.Header().Set("Access-Control-Allow-Methods", "POST")
			out.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type")
			out.WriteHeader(http.StatusNoContent)
			return
		}
		actor, ok := authenticateOrdinaryClearingSuperAdmin(out, r, session, roles)
		if !ok {
			return
		}
		content, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
		if err != nil || content != "application/json" {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(out, r.Body, 1024)
		defer r.Body.Close()
		buf, err := io.ReadAll(r.Body)
		req := struct {
			RequestID string `json:"requestId"`
			Symbol    string `json:"symbol"`
			Amount    string `json:"amount"`
		}{}
		if err != nil || decodeFuturesV2(buf, &req) != nil || !ordinaryTreasuryUUID.MatchString(req.RequestID) || !labWindowCapSymbol.MatchString(req.Symbol) {
			writeError(out, http.StatusBadRequest, "invalid Treasury allocation")
			return
		}
		amount, ok := parseOrdinaryTreasuryAmount(req.Amount)
		if !ok {
			writeError(out, http.StatusBadRequest, "invalid Treasury allocation amount")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 4*time.Second)
		defer cancel()
		receipt, err := writer.AllocateOrdinaryClearingFromTreasury(ctx, req.RequestID, actor, req.Symbol, amount)
		switch {
		case errors.Is(err, w.ErrInvalid):
			writeError(out, http.StatusBadRequest, "invalid Treasury allocation")
		case errors.Is(err, w.ErrConflict), errors.Is(err, w.ErrUnfunded):
			writeError(out, http.StatusConflict, "Treasury allocation not approved, unavailable, or already configured")
		case err != nil || receipt.RequestID != req.RequestID || receipt.Symbol != req.Symbol || receipt.AmountRaw != amount:
			writeError(out, http.StatusServiceUnavailable, "Treasury allocation unavailable")
		default:
			writeJSON(out, http.StatusOK, struct {
				RequestID string `json:"requestId"`
				Symbol    string `json:"symbol"`
				Amount    string `json:"amount"`
				Status    string `json:"status"`
				Replayed  bool   `json:"replayed"`
			}{receipt.RequestID, receipt.Symbol, *ordinaryClearingWalletAmount(receipt.AmountRaw), "allocated", receipt.Replayed})
		}
	})
	return nil
}

func parseOrdinaryTreasuryAmount(raw string) (int64, bool) {
	if !ordinaryTreasuryAmount.MatchString(raw) {
		return 0, false
	}
	whole, frac, _ := strings.Cut(raw, ".")
	atoms, err := strconv.ParseInt(whole+frac+strings.Repeat("0", 6-len(frac)), 10, 64)
	return atoms, err == nil && atoms > 0
}
