//go:build bitdx_isolated_lab

package api

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/dex/dex-backend/internal/repo"
)

type v2RecoveryFixture struct{}

func (v2RecoveryFixture) LoadBookRecovery(context.Context, string) (repo.FuturesV2BookSnapshot, error) {
	return repo.FuturesV2BookSnapshot{Symbol: "REHEARSAL-BI2XUSD", ThroughSequence: 1, Orders: []repo.FuturesV2BookOrder{{OrderID: "cannot-leak-partial-fixture", UserID: "synthetic", Priority: 1}}}, nil
}
func TestFuturesV2ReleaseSnapshotAuthenticatedAndAllOrNothingBound(t *testing.T) {
	key := strings.Repeat("s", 40)
	for _, n := range []int{64, 4096} {
		mux := http.NewServeMux()
		if e := registerFuturesV2BookRecovery(mux, v2RecoveryFixture{}, key, n); e != nil {
			t.Fatal(e)
		}
		checks := []struct {
			path, token string
			status      int
		}{
			{"?symbol=REHEARSAL-BI2XUSD", "", 403},
			{"?symbol=REHEARSAL-BI2XUSD&symbol=REHEARSAL-BI2XUSD", key, 400},
			{"?symbol=REHEARSAL-BI2XUSD", key, 200},
		}
		if n < 256 {
			checks[2].status = 503
		}
		for _, x := range checks {
			r := httptest.NewRequest(http.MethodGet, FuturesV2BookRecoveryPath+x.path, nil)
			r.RemoteAddr = "127.0.0.1:1234"
			if x.token != "" {
				r.Header.Set("X-Engine-Secret", x.token)
			}
			w := httptest.NewRecorder()
			mux.ServeHTTP(w, r)
			text := w.Body.String()
			if w.Code != x.status {
				t.Fatalf("%d: got %d want %d", n, w.Code, x.status)
			}
			if x.status != 200 && (strings.Contains(text, "verified") || strings.Contains(text, "cannot-leak")) {
				t.Fatal("rejected recovery returned partial exposure")
			}
			if x.status == 200 && (!strings.Contains(text, `"verified":true`) || !strings.Contains(text, "cannot-leak")) {
				t.Fatal("verified test recovery omitted content")
			}
		}
	}
}
