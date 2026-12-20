package api

import (
	"context"
	"fmt"
	"math"
	"net/http"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/models"
	"github.com/dex/dex-backend/internal/repo"
)

const OrdinaryClearingAdminPath = "/admin/futures-v2/ordinary-clearing"

type ordinaryAdminProfileLookup interface {
	Profile(context.Context, string) (models.AdminProfile, error)
}

type isolatedOrdinaryClearingAdminRow struct {
	Symbol             string  `json:"symbol"`
	Status             string  `json:"status"`
	PrefundedPrincipal *string `json:"prefundedPrincipal"`
	RemainingPrincipal *string `json:"remainingPrincipal"`
	OutstandingAdvance *string `json:"outstandingAdvance"`
	HeldSurplus        *string `json:"heldSurplus"`
	TotalAvailable     *string `json:"totalAvailable"`
	TotalAdvanced      *string `json:"totalAdvanced"`
	TotalRepaid        *string `json:"totalRepaid"`
	LastActivityAt     *string `json:"lastActivityAt"`
}

type isolatedOrdinaryClearingAdminResponse struct {
	Currency string                             `json:"currency"`
	Rows     []isolatedOrdinaryClearingAdminRow `json:"rows"`
}

// authenticateOrdinaryClearingSuperAdmin requires a current verified admin role,
// not just a JWT with an administrator-like address. Ordinary clearing admin routes never
// accept cookie credentials.
func authenticateOrdinaryClearingSuperAdmin(w http.ResponseWriter, r *http.Request, session *Server, roles ordinaryAdminProfileLookup) (string, bool) {
	if len(r.Header.Values("Authorization")) != 1 || !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") ||
		len(r.Header.Values("Cookie")) != 0 {
		writeError(w, http.StatusUnauthorized, "bearer admin session required")
		return "", false
	}
	claims, ok := session.authenticate(r)
	if !ok || claims.ExpiresAt == nil {
		writeError(w, http.StatusUnauthorized, "invalid admin session")
		return "", false
	}
	if claims.UserID != adminLoginID || claims.WalletAddress != "admin" {
		writeError(w, http.StatusForbidden, "not authorized")
		return "", false
	}
	profile, err := roles.Profile(r.Context(), claims.UserID)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "admin access unavailable")
		return "", false
	}
	if profile.LoginID != claims.UserID || profile.Role != "Super Admin" {
		writeError(w, http.StatusForbidden, "not authorized")
		return "", false
	}
	return claims.UserID, true
}

func writeOrdinaryClearingAdminSnapshots(w http.ResponseWriter, scope []string, snapshots []repo.OrdinaryClearingAdminSnapshot) {
	if len(snapshots) != len(scope) {
		writeError(w, http.StatusServiceUnavailable, "ordinary clearing data unavailable")
		return
	}
	response := isolatedOrdinaryClearingAdminResponse{Currency: "BI2XUSD", Rows: make([]isolatedOrdinaryClearingAdminRow, len(scope))}
	for i, s := range snapshots {
		if s.Symbol != scope[i] || (s.Configured && (s.InitialRaw <= 0 || s.RemainingRaw < 0 || s.RemainingRaw > s.InitialRaw ||
			s.SurplusRaw < 0 || s.SurplusRaw > math.MaxInt64-s.RemainingRaw)) {
			writeError(w, http.StatusServiceUnavailable, "ordinary clearing data unavailable")
			return
		}
		row := isolatedOrdinaryClearingAdminRow{Symbol: s.Symbol, Status: "unconfigured"}
		if s.Configured {
			row.Status = "configured"
			row.PrefundedPrincipal = ordinaryClearingWalletAmount(s.InitialRaw)
			row.RemainingPrincipal = ordinaryClearingWalletAmount(s.RemainingRaw)
			row.OutstandingAdvance = ordinaryClearingWalletAmount(s.InitialRaw - s.RemainingRaw)
			row.HeldSurplus = ordinaryClearingWalletAmount(s.SurplusRaw)
			row.TotalAvailable = ordinaryClearingWalletAmount(s.RemainingRaw + s.SurplusRaw)
			row.TotalAdvanced = ordinaryClearingPostingTotal(s.TotalAdvancedRaw)
			row.TotalRepaid = ordinaryClearingPostingTotal(s.TotalRepaidRaw)
			if row.TotalAdvanced == nil || row.TotalRepaid == nil {
				writeError(w, http.StatusServiceUnavailable, "ordinary clearing data unavailable")
				return
			}
			if s.LastActivityAt != nil {
				stamp := s.LastActivityAt.UTC().Format(time.RFC3339Nano)
				row.LastActivityAt = &stamp
			}
		}
		response.Rows[i] = row
	}
	writeJSON(w, http.StatusOK, response)
}

func ordinaryClearingWalletAmount(raw int64) *string {
	const unit int64 = 1_000_000
	out := fmt.Sprintf("%d.%06d", raw/unit, raw%unit)
	return &out
}

// ordinaryClearingPostingTotal formats PostgreSQL NUMERIC sums without
// a float/JS number or a narrower integer conversion. With int64 per
// movement and versions bounded by int64, a real sum has at most 38 digits.
func ordinaryClearingPostingTotal(raw string) *string {
	if len(raw) == 0 || len(raw) > 38 || (len(raw) > 1 && raw[0] == '0') {
		return nil
	}
	for i := range raw {
		if raw[i] < '0' || raw[i] > '9' {
			return nil
		}
	}
	if len(raw) <= 6 {
		raw = strings.Repeat("0", 7-len(raw)) + raw
	}
	exact := raw[:len(raw)-6] + "." + raw[len(raw)-6:]
	return &exact
}
