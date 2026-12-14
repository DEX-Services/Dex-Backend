package api

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/engineclient"
)

func TestWalletTransferValidation(t *testing.T) {
	jwt := auth.NewJWTIssuer("transfer-test-secret", time.Hour)
	s := &WalletServer{Server: &Server{JWT: jwt, Log: slog.Default()}}
	engineCalls := 0
	engine := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { engineCalls++; w.WriteHeader(http.StatusOK) }))
	defer engine.Close()
	s.EngineClient = engineclient.NewForTest(engine.URL, "test-secret", engine.Client())
	for _, tc := range []struct {
		name, method, body string
		authenticated      bool
		want               int
	}{
		{"wrong method", http.MethodGet, `{}`, true, http.StatusMethodNotAllowed},
		{"missing session", http.MethodPost, `{}`, false, http.StatusUnauthorized},
		{"malformed json", http.MethodPost, `{`, true, http.StatusBadRequest},
		{"unknown source", http.MethodPost, `{"fromMarket":"INVALID","toMarket":"FUTURES"}`, true, http.StatusBadRequest},
		{"unknown destination", http.MethodPost, `{"fromMarket":"SPOT","toMarket":"UNKNOWN"}`, true, http.StatusBadRequest},
		{"same wallet", http.MethodPost, `{"fromMarket":" spot ","toMarket":"SPOT"}`, true, http.StatusBadRequest},
	} {
		t.Run(tc.name, func(t *testing.T) {
			req := httptest.NewRequest(tc.method, "/wallet/transfer", strings.NewReader(tc.body))
			if tc.authenticated {
				token, _, err := jwt.Issue("user-1", "0xabc", "")
				if err != nil {
					t.Fatal(err)
				}
				req.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
			}
			w := httptest.NewRecorder()
			s.Transfer(w, req)
			if w.Code != tc.want {
				t.Fatalf("got %d: %s; want %d", w.Code, w.Body.String(), tc.want)
			}
		})
	}
	if engineCalls != 0 {
		t.Fatalf("invalid requests reached engine %d times", engineCalls)
	}
}

func TestWalletTransferUsesAuthenticatedAccountAndNormalizesMarkets(t *testing.T) {
	jwt := auth.NewJWTIssuer("transfer-test-secret", time.Hour)
	var received map[string]string
	engine := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/internal/transfer" || r.Header.Get("X-Engine-Secret") != "test-secret" {
			t.Errorf("unexpected engine request")
		}
		if err := json.NewDecoder(r.Body).Decode(&received); err != nil {
			t.Error(err)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{}`))
	}))
	defer engine.Close()
	s := &WalletServer{Server: &Server{JWT: jwt, Log: slog.Default()}, EngineClient: engineclient.NewForTest(engine.URL, "test-secret", engine.Client())}
	token, _, err := jwt.Issue("real-user", "0xabc", "")
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodPost, "/wallet/transfer", strings.NewReader(`{"accountId":"other-user","fromMarket":" spot ","toMarket":" futures ","asset":"BI2XUSD","amount":"12.5"}`))
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	w := httptest.NewRecorder()
	s.Transfer(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("got %d: %s", w.Code, w.Body.String())
	}
	for key, want := range map[string]string{"accountId": "real-user", "fromMarket": "SPOT", "toMarket": "FUTURES", "asset": "BI2XUSD", "amount": "12.5"} {
		if received[key] != want {
			t.Errorf("%s = %q; want %q", key, received[key], want)
		}
	}
}

func TestWalletTransferReportsInsufficientFunds(t *testing.T) {
	jwt := auth.NewJWTIssuer("transfer-test-secret", time.Hour)
	calls := 0
	engine := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		http.Error(w, "insufficient available balance", http.StatusConflict)
	}))
	defer engine.Close()
	s := &WalletServer{Server: &Server{JWT: jwt, Log: slog.Default()}, EngineClient: engineclient.NewForTest(engine.URL, "test-secret", engine.Client())}
	token, _, err := jwt.Issue("user-1", "0xabc", "")
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodPost, "/wallet/transfer", strings.NewReader(`{"fromMarket":"FUTURES","toMarket":"SPOT","asset":"BI2XUSD","amount":"100"}`))
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	w := httptest.NewRecorder()
	s.Transfer(w, req)
	if w.Code != http.StatusConflict || !strings.Contains(w.Body.String(), "insufficient available balance") {
		t.Fatalf("got %d: %s", w.Code, w.Body.String())
	}
	if calls != 1 {
		t.Fatalf("rejected transfer retried %d times", calls)
	}
}
