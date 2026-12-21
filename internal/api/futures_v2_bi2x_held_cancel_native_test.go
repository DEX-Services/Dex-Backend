//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeBI2XSharedHeldPrivateCancel(t *testing.T) {
	if os.Getenv("BITDX_BI2X_SHARED_NATIVE") != "1" || os.Getenv("BITDX_BI2X_HELD_CANCEL_NATIVE") != "1" {
		t.Skip("owned shared-ledger BI2X TLS cancel only")
	}
	root, e := filepath.EvalSymlinks(os.Getenv("DEX_BI2X_SHARED_TEST_DIR"))
	info, ie := os.Lstat(root)
	if e != nil || ie != nil || !info.IsDir() || info.Mode().Perm() != 0700 || (filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(root), "bitdx-bi2x-shared-native-") {
		t.Fatal("unsafe held cancellation fixture directory")
	}
	path := filepath.Join(root, "bi2x-shared-cancel-evidence.json")
	info, e = os.Lstat(path)
	if e != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0600 || info.Size() > 16384 {
		t.Fatal("unsafe held cancel input")
	}
	raw, e := os.ReadFile(path)
	var f struct {
		ID           repo.StandardV2WriteIdentity
		Pins         repo.BI2XHeldCancelPins
		Input        repo.StandardFuturesV2CancelInput
		ExpectReplay bool
	}
	if e != nil || json.Unmarshal(raw, &f) != nil || f.ID.Symbol != repo.BI2XHeldSymbol || f.Input.Command.Symbol != f.ID.Symbol ||
		!repo.ValidOwnedCancelInput(f.Input) {
		t.Fatal("unexpected cancellation fixture")
	}
	ctx, stop := context.WithTimeout(context.Background(), 15*time.Second)
	defer stop()
	const uri = "spiffe://fixture.local/shared-held-bi2x-cancel-writer"
	g := StandardV2SettlementEndpointGrant{Contract: f.ID.Symbol, Writer: f.ID.WriterID, ClientURI: uri, ReleaseRef: f.ID.ReleaseRef, ReleaseEpoch: f.ID.ReleaseEpoch}
	scope := repo.StandardV2WriteScope{ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract}
	mux := http.NewServeMux()
	loseReply := !f.ExpectReplay && os.Getenv("BITDX_BI2X_HELD_CANCEL_MATCHER_PROBE") != "" &&
		os.Getenv("BITDX_BI2X_HELD_CANCEL_PROBE_LOSE_REPLY") == "1"
	var dropped atomic.Bool
	for _, mode := range []struct {
		path, env, role string
		execute         bool
	}{
		{BI2XHeldOwnedCancelResolvePath, "DEX_BI2X_CANCEL_READ_DSN", repo.BI2XHeldCancelResolverRole, false},
		{BI2XHeldOwnedCancelExecutePath, "DEX_BI2X_CANCEL_WRITE_DSN", repo.BI2XHeldCancelExecutorRole, true},
	} {
		dsn := os.Getenv(mode.env)
		cli, e := pgxpool.ParseConfig(dsn)
		if e != nil || cli.ConnConfig.Host != "127.0.0.1" || cli.ConnConfig.Database != "bitdx_bi2x_shared_fixture" ||
			cli.ConnConfig.User != mode.role || cli.ConnConfig.TLSConfig == nil || cli.ConnConfig.TLSConfig.InsecureSkipVerify {
			t.Fatal("not the owned TLS wallet")
		}
		a, e := repo.NewBI2XHeldCancelAuthority(ctx, dsn, scope, f.Pins, mode.execute)
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(a.Close)
		if e = a.Check(ctx); e != nil {
			t.Fatal("unapproved dedicated cancellation role", e)
		}
		if _, e = NewStandardV2OwnedCancelEndpoint([]StandardV2SettlementEndpointGrant{g}, mode.execute, a.Apply); e == nil {
			t.Fatal("standard route accepted BI2X")
		}
		if _, e = NewBI2XHeldOwnedCancelEndpoint(g, false, mode.execute, a.Apply); e == nil {
			t.Fatal("held route active by default")
		}
		h, e := NewBI2XHeldOwnedCancelEndpoint(g, true, mode.execute, a.Apply)
		if e != nil {
			t.Fatal(e)
		}
		if mode.execute && loseReply {
			real := h
			h = http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
				staged := httptest.NewRecorder()
				real.ServeHTTP(staged, q)
				// A successful handler returns only after the native wallet's
				// serializable COMMIT. Lose exactly this test reply.
				if staged.Code == http.StatusOK && dropped.CompareAndSwap(false, true) {
					stream, ok := w.(http.Hijacker)
					if !ok {
						t.Error("native lost-reply fixture requires HTTP/1")
						w.WriteHeader(500)
						return
					}
					c, _, e := stream.Hijack()
					if e != nil {
						t.Errorf("failed to simulate lost native wallet reply: %v", e)
						return
					}
					_ = c.Close()
					return
				}
				for k, vs := range staged.Header() {
					for _, v := range vs {
						w.Header().Add(k, v)
					}
				}
				w.WriteHeader(staged.Code)
				_, _ = w.Write(staged.Body.Bytes())
			})
		}
		mux.Handle(mode.path, h)
	}
	mat := newNativeSettlementInteropTLS(t, uri)
	s := httptest.NewUnstartedServer(mux)
	s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: mat.ca, Certificates: []tls.Certificate{mat.server}}
	s.StartTLS()
	defer s.Close()
	client := s.Client()
	client.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{mat.writer}
	call := func(path string, gen int64, extra string, input repo.StandardFuturesV2CancelInput, want int) repo.StandardFuturesV2CancelResult {
		t.Helper()
		b, _ := json.Marshal(input)
		q, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+path, bytes.NewReader(b))
		if e != nil {
			t.Fatal(e)
		}
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("X-BitDx-Writer", f.ID.WriterID)
		q.Header.Set("X-BitDx-Writer-Epoch", strconv.FormatInt(gen, 10))
		q.Header.Set("X-BitDx-Lease-Token", f.ID.LeaseToken)
		if extra != "" {
			q.Header.Set(extra, "fixture")
		}
		res, e := client.Do(q)
		if e != nil {
			t.Fatal(e)
		}
		defer res.Body.Close()
		if res.StatusCode != want {
			t.Fatalf("%s got %d want %d", path, res.StatusCode, want)
		}
		var o repo.StandardFuturesV2CancelResult
		if want == 200 && json.NewDecoder(res.Body).Decode(&o) != nil {
			t.Fatal("unexpected private cancellation response")
		}
		return o
	}
	call(StandardFuturesV2OwnedCancelResolvePath, f.ID.Generation, "", f.Input, 404)
	call(BI2XHeldOwnedCancelExecutePath, f.ID.Generation-1, "", f.Input, 409)
	call(BI2XHeldOwnedCancelExecutePath, f.ID.Generation, "X-BitDx-Gateway-Ticket", f.Input, 400)
	call(BI2XHeldOwnedCancelExecutePath, f.ID.Generation, "Authorization", f.Input, 401)
	wrong := f.Input
	wrong.Command.Symbol = "BTC-BI2XUSD"
	call(BI2XHeldOwnedCancelExecutePath, f.ID.Generation, "", wrong, 403)
	if f.ExpectReplay || os.Getenv("BITDX_BI2X_HELD_CANCEL_MATCHER_PROBE") == "" {
		read := call(BI2XHeldOwnedCancelResolvePath, f.ID.Generation, "", f.Input, 200)
		if f.ExpectReplay {
			if !read.Receipt.Replayed || read.ReleasedRaw != 20_000_000 {
				t.Fatal("cold resolution lost canonical cancellation receipt")
			}
		} else if read.Receipt.Kind != "" || read.ReleasedRaw != 0 || read.OpenHoldBeforeRaw != 20_000_000 || read.PositionHoldBeforeRaw != 20_000_000 {
			t.Fatal("first resolution mutated or misstated the partially filled order", read)
		}
	}

	// The optional native matcher must use the actual separate private TLS
	// listeners; when supplied it performs the first commit in the warm run.
	expectedReplay := f.ExpectReplay
	if runNativeBI2XCancelMatcher(t, ctx, root, f.ID, f.Input, s.URL, mat, f.ExpectReplay) {
		expectedReplay = true
	}
	if loseReply && !dropped.Load() {
		t.Fatal("warm matcher did not reach the actual lost reply after wallet commit")
	}
	applied := call(BI2XHeldOwnedCancelExecutePath, f.ID.Generation, "", f.Input, 200)
	if !repo.ValidOwnedCancelResult(f.Input, applied) || applied.Receipt.Replayed != expectedReplay ||
		applied.ReleasedRaw != 20_000_000 || applied.PositionHoldAfterRaw != 20_000_000 {
		t.Fatal("held BI2X mTLS cancellation not exact", applied)
	}
	t.Logf("actual private BI2X cancel to shared ledger native role: 20 released, position 20 unchanged, replay=%t", expectedReplay)
}
