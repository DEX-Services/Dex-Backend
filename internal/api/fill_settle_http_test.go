package api

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/dex/dex-backend/internal/repo"
)

// These tests cover the HTTP contract of POST /internal/settlement/fill without
// a database: authentication, the required Idempotency-Key, and request
// validation. Atomic settlement itself is covered by the repo live tests.
func TestInternalSettleFill_HTTPContract(t *testing.T) {
	const body = `{"legs":[{"userId":"u1","market":"FUTURES","asset":"BI2XUSD","op":"settle_locked","amount":"100"}]}`
	cases := []struct {
		name   string
		svc    *WalletServer
		secret string
		key    string
		body   string
		want   int
	}{
		{"unconfigured secret", &WalletServer{}, "x", "k", body, http.StatusServiceUnavailable},
		{"wrong secret", &WalletServer{EngineSecret: "s"}, "bad", "k", body, http.StatusForbidden},
		{"missing key", &WalletServer{EngineSecret: "s", Referrals: &repo.ReferralRepo{}}, "s", "", body, http.StatusBadRequest},
		{"malformed body", &WalletServer{EngineSecret: "s", Referrals: &repo.ReferralRepo{}}, "s", "k", `{"legs":[]}`, http.StatusBadRequest},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodPost, "/internal/settlement/fill", strings.NewReader(tc.body))
			req.Header.Set("X-Engine-Secret", tc.secret)
			if tc.key != "" {
				req.Header.Set("Idempotency-Key", tc.key)
			}
			w := httptest.NewRecorder()
			tc.svc.InternalSettleFill(w, req)
			if w.Code != tc.want {
				t.Fatalf("status = %d, want %d, body=%s", w.Code, tc.want, w.Body.String())
			}
		})
	}
}
