//go:build bitdx_isolated_lab

package api

import (
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
)

const labWalletAddress = "0x1111111111111111111111111111111111111111"
const labFuturesSymbol = "BI2X-BI2XUSD"
const labPreviewQuery = "?symbol=" + labFuturesSymbol + "&side=LONG&leverage=10&limitPrice=100&ceilingPrice=100"

func testFuturesWalletServer(t *testing.T, socket, key string) (string, *auth.JWTIssuer) {
	t.Helper()
	jwt := auth.NewJWTIssuer("local-futures-test-only-token-signing", time.Minute)
	mux := http.NewServeMux()
	if err := RegisterIsolatedLabFuturesPreview(mux, &Server{JWT: jwt}, IsolatedLabProfitCapConfig{testLabOrigin, socket, key}); err != nil {
		t.Fatal(err)
	}
	s := httptest.NewServer(mux)
	t.Cleanup(s.Close)
	return s.URL, jwt
}

func decodeWalletQuote(t *testing.T, body string) (string, string) {
	t.Helper()
	var q struct {
		AccountID string `json:"accountId"`
		Symbol    string `json:"symbol"`
	}
	if err := json.Unmarshal([]byte(body), &q); err != nil {
		t.Fatal(err)
	}
	return q.AccountID, q.Symbol
}

func TestIsolatedLabFuturesReadOnlyWalletGateway(t *testing.T) {
	dir, err := os.MkdirTemp("/tmp", "bitdx-isolated-lab-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(dir) })
	socket := filepath.Join(dir, "profit-cap.sock")
	listener, err := net.Listen("unix", socket)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	if err = os.Chmod(socket, 0600); err != nil {
		t.Fatal(err)
	}
	var requests atomic.Int32
	var misroute atomic.Bool
	unix := &http.Server{ReadHeaderTimeout: 2 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		if r.Method != http.MethodGet || r.Header.Get("Authorization") != "Lab-Service "+testLabServiceToken ||
			r.Header.Get("Origin") != "" || r.Header.Get("Cookie") != "" {
			http.Error(w, "unexpected private request", 500)
			return
		}
		switch r.URL.Path {
		case "/internal/isolated-lab/futures/fees":
			if r.URL.Query().Encode() != "symbol="+labFuturesSymbol {
				http.Error(w, "bad fee query", 500)
				return
			}
		case "/internal/isolated-lab/futures/preview":
			values, ok := isolatedLabTradeQuery(r.URL.RawQuery, true)
			if !ok || values.Get("leverage") != "10" || values.Get("limitPrice") != "100" || values.Get("ceilingPrice") != "100" || values.Get("side") != "LONG" {
				http.Error(w, "bad preview query", 500)
				return
			}
		default:
			http.Error(w, "unexpected route", 500)
			return
		}
		id := r.Header.Get("X-BitDx-Lab-Actor")
		if id != "wallet-1" && id != "wallet-2" {
			http.Error(w, "unexpected actor", 500)
			return
		}
		if misroute.Load() {
			id = "different-wallet"
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{"accountId": id, "symbol": labFuturesSymbol})
	})}
	go func() { _ = unix.Serve(listener) }()
	t.Cleanup(func() { _ = unix.Close() })
	base, jwt := testFuturesWalletServer(t, socket, testLabServiceToken)
	first := tokenFor(t, jwt, "wallet-1", labWalletAddress)
	second := tokenFor(t, jwt, "wallet-2", labWalletAddress)
	admin := tokenFor(t, jwt, "admin", "admin")
	fee := IsolatedLabFuturesFeesPath + "?symbol=" + labFuturesSymbol
	prev := IsolatedLabFuturesPreviewPath + labPreviewQuery
	for i, tc := range []struct {
		path, method, jwt, origin string
		code                      int
		extra                     map[string]string
	}{
		{fee, "GET", "", "", 401, nil}, {fee, "GET", "bad", "", 401, nil},
		{fee, "GET", admin, "", 403, nil}, {fee, "GET", first, "http://evil.invalid", 403, nil},
		{fee, "GET", first, testLabOrigin, 401, map[string]string{"Cookie": "dex_session=fake"}},
		{fee + "&accountId=wallet-2", "GET", first, "", 400, nil},
		{fee + "&symbol=BTC", "GET", first, "", 400, nil},
		{prev + "&qtyLimit=100", "GET", first, "", 400, nil},
		{strings.Replace(prev, "LONG", "OPEN", 1), "GET", first, "", 400, nil},
		{strings.Replace(prev, "limitPrice=100", "limitPrice=1e+2", 1), "GET", first, "", 400, nil},
		{prev, "PUT", first, testLabOrigin, 405, nil},
		{prev, "OPTIONS", "", testLabOrigin, 204, map[string]string{"Access-Control-Request-Method": "GET", "Access-Control-Request-Headers": "authorization"}},
		{prev, "OPTIONS", "", testLabOrigin, 403, map[string]string{"Access-Control-Request-Method": "PUT"}},
		{"/trade/order", "POST", first, testLabOrigin, 404, nil},
	} {
		status, _, _ := testLabCall(t, base+tc.path, tc.method, tc.jwt, tc.origin, "", tc.extra)
		if status != tc.code {
			t.Errorf("case %d got %d want %d", i, status, tc.code)
		}
	}
	if requests.Load() != 0 {
		t.Fatal("denied request crossed the bridge")
	}
	for i, key := range []string{first, second} {
		for _, route := range []string{fee, prev} {
			code, h, body := testLabCall(t, base+route, "GET", key, testLabOrigin, "", map[string]string{"X-BitDx-Lab-Actor": "spoofed-wallet"})
			if code != 200 || h.Get("Access-Control-Allow-Origin") != testLabOrigin || h.Get("Cache-Control") != "private, no-store" {
				t.Fatalf("failed actual lab GET %d %s", code, body)
			}
			a, s := decodeWalletQuote(t, body)
			if a != fmt.Sprintf("wallet-%d", i+1) || s != labFuturesSymbol {
				t.Fatalf("account scope %s/%s", a, s)
			}
		}
	}
	misroute.Store(true)
	code, _, body := testLabCall(t, base+fee, "GET", first, "", "", nil)
	if code != 503 || strings.Contains(body, "different-wallet") {
		t.Fatalf("did not fence wrong account: %d %s", code, body)
	}
}

func TestIsolatedLabFuturesExternalNativeFixture(t *testing.T) {
	socket, key := os.Getenv("BITDX_BRIDGE_TEST_SOCKET"), os.Getenv("BITDX_BRIDGE_TEST_TOKEN")
	if socket == "" || key == "" || os.Getenv("BITDX_FUTURES_NATIVE_RUN") != "1" {
		t.Skip("requires explicit isolated matching-engine Futures lab")
	}
	actor, symbol := os.Getenv("BITDX_FUTURES_TEST_ACTOR"), os.Getenv("BITDX_FUTURES_TEST_SYMBOL")
	if actor == "" {
		actor = "wallet-1"
	}
	if symbol == "" {
		symbol = labFuturesSymbol
	}
	ticket := os.Getenv("BITDX_FUTURES_TEST_QUERY")
	if ticket == "" {
		ticket = labPreviewQuery
	}
	ticket = strings.Replace(ticket, labFuturesSymbol, symbol, 1)
	base, jwt := testFuturesWalletServer(t, socket, key)
	token := tokenFor(t, jwt, actor, labWalletAddress)
	for _, route := range []string{IsolatedLabFuturesFeesPath + "?symbol=" + symbol, IsolatedLabFuturesPreviewPath + ticket} {
		code, _, _ := testLabCall(t, base+route, "GET", "", testLabOrigin, "", nil)
		if code != 401 {
			t.Fatalf("anonymous route accepted: %d", code)
		}
		code, _, _ = testLabCall(t, base+route+"&account=spoof", "GET", token, testLabOrigin, "", nil)
		if code != 400 {
			t.Fatalf("account injection accepted: %d", code)
		}
		code, h, body := testLabCall(t, base+route, "GET", token, testLabOrigin, "", nil)
		if code != 200 || h.Get("Cache-Control") != "private, no-store" {
			t.Fatalf("scoped native quote: %d %s", code, body)
		}
		id, s := decodeWalletQuote(t, body)
		if id != actor || s != symbol {
			t.Fatal("wallet route mismatched scoped identity")
		}
		if route == IsolatedLabFuturesPreviewPath+ticket {
			var result struct {
				Quantity           string `json:"quantity"`
				RiskMargin         string `json:"riskMargin"`
				ForcedCloseReserve string `json:"forcedCloseReserve"`
			}
			if err := json.Unmarshal([]byte(body), &result); err != nil {
				t.Fatal(err)
			}
			if result.Quantity != "8.302" || result.RiskMargin != "83.02" || result.ForcedCloseReserve != "16.604" {
				t.Fatalf("native expected bounded preview, got %+v", result)
			}
		}
	}
}
