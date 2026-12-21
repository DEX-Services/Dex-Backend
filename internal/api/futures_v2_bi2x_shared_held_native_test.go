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
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
)

func TestNativeBI2XSharedHeldPrivateRecovery(t *testing.T) {
	if os.Getenv("BITDX_BI2X_SHARED_NATIVE") != "1" {
		t.Skip("owned shared-ledger BI2X private listener")
	}
	root, e := filepath.EvalSymlinks(os.Getenv("DEX_BI2X_SHARED_TEST_DIR"))
	info, ie := os.Lstat(root)
	if e != nil || ie != nil || !info.IsDir() || info.Mode().Perm() != 0700 || (filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(root), "bitdx-bi2x-shared-native-") {
		t.Fatal("unsafe held BI2X fixture directory")
	}
	path := filepath.Join(root, "bi2x-shared-probe-evidence.json")
	info, e = os.Lstat(path)
	if e != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0600 || info.Size() > 1<<20 {
		t.Fatal("unsafe held BI2X fixture")
	}
	raw, e := os.ReadFile(path)
	var f struct {
		Phase    string
		Pins     repo.BI2XHeldRecoveryPins
		ID       repo.StandardV2WriteIdentity
		Req      repo.StandardV2RecoveryRequest
		Snapshot []byte
	}
	if e != nil || json.Unmarshal(raw, &f) != nil || f.ID.Symbol != repo.BI2XHeldSymbol || f.Req.Symbol != f.ID.Symbol {
		t.Fatal("unexpected held BI2X fixture")
	}
	ctx, stop := context.WithTimeout(context.Background(), 12*time.Second)
	defer stop()
	r, e := repo.NewBI2XHeldRecovery(ctx, os.Getenv("DEX_BI2X_SHARED_READER_DSN"), f.ID.ReleaseRef, f.ID.ReleaseEpoch, f.Pins)
	if e != nil {
		t.Fatal(e)
	}
	defer r.Close()
	const uri = "spiffe://fixture.local/shared-held-bi2x-writer"
	g := StandardV2SettlementEndpointGrant{Contract: f.ID.Symbol, Writer: f.ID.WriterID, ClientURI: uri, ReleaseRef: f.ID.ReleaseRef, ReleaseEpoch: f.ID.ReleaseEpoch}
	if _, e := NewStandardV2RecoveryEndpoint([]StandardV2SettlementEndpointGrant{g}, r.Read); e == nil {
		t.Fatal("standard endpoint accepted BI2X")
	}
	if _, e := NewBI2XHeldRecoveryEndpoint(g, false, r.Read); e == nil {
		t.Fatal("default-off BI2X recovery mounted")
	}
	h, e := NewBI2XHeldRecoveryEndpoint(g, true, r.Read)
	if e != nil {
		t.Fatal(e)
	}
	mat := newNativeSettlementInteropTLS(t, uri)
	s := httptest.NewUnstartedServer(h)
	s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: mat.ca, Certificates: []tls.Certificate{mat.server}}
	s.StartTLS()
	defer s.Close()
	client := s.Client()
	client.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{mat.writer}
	call := func(path string, gen int64, req repo.StandardV2RecoveryRequest, want int) repo.StandardV2RecoveryReply {
		t.Helper()
		b, _ := json.Marshal(req)
		httpReq, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+path, bytes.NewReader(b))
		if e != nil {
			t.Fatal(e)
		}
		httpReq.Header.Set("Content-Type", "application/json")
		httpReq.Header.Set("X-BitDx-Writer", f.ID.WriterID)
		httpReq.Header.Set("X-BitDx-Writer-Epoch", strconv.FormatInt(gen, 10))
		httpReq.Header.Set("X-BitDx-Lease-Token", f.ID.LeaseToken)
		resp, e := client.Do(httpReq)
		if e != nil {
			t.Fatal(e)
		}
		defer resp.Body.Close()
		if resp.StatusCode != want {
			t.Fatalf("held BI2X got %d want %d", resp.StatusCode, want)
		}
		var o repo.StandardV2RecoveryReply
		if want == 200 && json.NewDecoder(resp.Body).Decode(&o) != nil {
			t.Fatal("bad native mTLS reply")
		}
		return o
	}
	o := call(BI2XHeldRecoveryPath, f.ID.Generation, f.Req, 200)
	call(BI2XHeldRecoveryPath, f.ID.Generation-1, f.Req, 409)
	call(StandardFuturesV2RecoveryPath, f.ID.Generation, f.Req, 404)
	foreign := f.Req
	foreign.Symbol = "BTC-BI2XUSD"
	call(BI2XHeldRecoveryPath, f.ID.Generation, foreign, 403)
	if o.Sequence != f.Req.MinimumSequence || len(o.Signature) != 64 || !bytes.Equal(o.Snapshot, f.Snapshot) {
		t.Fatal("private mTLS response changed signed same-ledger state")
	}
	t.Log("dedicated held BI2X private mTLS restored exact signed cold snapshot from same canonical ten-contract PostgreSQL database")
}
