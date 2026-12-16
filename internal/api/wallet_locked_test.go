package api

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestInternalLockedBalances_Auth(t *testing.T) {
	cases := []struct {
		name   string
		svc    *WalletServer
		secret string
		method string
		want   int
	}{
		{"unconfigured secret", &WalletServer{}, "x", http.MethodGet, http.StatusServiceUnavailable},
		{"wrong secret", &WalletServer{EngineSecret: "s"}, "bad", http.MethodGet, http.StatusForbidden},
		{"wrong method", &WalletServer{EngineSecret: "s"}, "s", http.MethodPost, http.StatusMethodNotAllowed},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req := httptest.NewRequest(tc.method, "/internal/balance/locked", nil)
			req.Header.Set("X-Engine-Secret", tc.secret)
			w := httptest.NewRecorder()
			tc.svc.InternalLockedBalances(w, req)
			if w.Code != tc.want {
				t.Fatalf("status = %d, want %d, body=%s", w.Code, tc.want, w.Body.String())
			}
		})
	}
}
