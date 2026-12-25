package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func TestPrivateFeePrestateExplicitCumulativeSynthetic(t *testing.T) {
	g := StandardV2SettlementEndpointGrant{Contract: "BTC-BI2XUSD", Writer: "fixture-writer", ReleaseRef: "fixture-release", ReleaseEpoch: 1, ClientURI: "spiffe://fixture/fee-reader"}
	hash := func(b []byte) string { d := sha256.Sum256(b); return hex.EncodeToString(d[:]) }
	b64 := base64.StdEncoding.EncodeToString
	enc := func(x any) []byte {
		b, e := json.Marshal(x)
		if e != nil {
			t.Fatal(e)
		}
		return b
	}
	book := enc(map[string]any{"version": 5, "lane": w.OwnerFeeLaneV1, "releaseRef": g.ReleaseRef, "releaseEpoch": g.ReleaseEpoch, "symbol": g.Contract, "bookSequence": 2, "orders": []any{}})
	h, r, o := strings.Repeat("a", 64), strings.Repeat("b", 64), strings.Repeat("c", 64)
	src := map[string]any{"version": 5, "lane": w.OwnerFeeLaneV1, "releaseRef": g.ReleaseRef, "releaseEpoch": g.ReleaseEpoch, "symbol": g.Contract, "writerId": g.Writer, "writerGeneration": 2, "sourceSequence": 3, "bookSequence": 2, "bookSha256": hash(book), "custody": []any{}, "positions": []any{}, "feeRecipients": []any{}, "effects": []any{map[string]any{"effectId": "exit-fixture", "kind": "exit-cancel", "role": "", "outerPlanSha256": h, "receiptSha256": r}}, "feePostings": []any{}, "outcomes": []any{map[string]any{"outerPlanSha256": h, "outcomeSha256": r}}, "outbox": []any{map[string]any{"outerPlanSha256": h, "eventSha256": o}}}
	makeRaw := func() []byte {
		s := enc(src)
		return enc(map[string]any{"version": 5, "lane": w.OwnerFeeLaneV1, "releaseRef": g.ReleaseRef, "releaseEpoch": g.ReleaseEpoch, "symbol": g.Contract, "writerId": g.Writer, "writerGeneration": 2, "sourceSequence": 3, "bookSequence": 2, "sourceSha256": hash(s), "bookSha256": hash(book), "sourceBytes": b64(s), "bookBytes": b64(book)})
	}
	raw := makeRaw()
	read := func(_ context.Context, id repo.StandardV2WriteIdentity) ([]byte, error) {
		if id.OrderMode != repo.StandardFeeAtomicOrderModeV1 || id.Generation != 2 {
			t.Fatal("wrong role")
		}
		return raw, nil
	}
	strict, e := NewFeePrestatePrivateEndpointV1(g, read)
	if e != nil {
		t.Fatal(e)
	}
	cumulative, e := NewFeeCumulativePrestatePrivateEndpointV1(g, read)
	if e != nil {
		t.Fatal(e)
	}
	req := func() *httptest.ResponseRecorder { return httptest.NewRecorder() }
	run := func(handler interface {
		ServeHTTP(http.ResponseWriter, *http.Request)
	}) *httptest.ResponseRecorder {
		o := req()
		r := httptest.NewRequest("POST", w.NativeFeePrestatePathV1, strings.NewReader(`{"symbol":"BTC-BI2XUSD"}`))
		u, _ := url.Parse(g.ClientURI)
		leaf := &x509.Certificate{Raw: []byte{1}, URIs: []*url.URL{u}}
		r.TLS = &tls.ConnectionState{Version: tls.VersionTLS13, PeerCertificates: []*x509.Certificate{leaf}, VerifiedChains: [][]*x509.Certificate{{leaf}}}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-BitDx-Writer", g.Writer)
		r.Header.Set("X-BitDx-Writer-Epoch", "2")
		r.Header.Set("X-BitDx-Lease-Token", strings.Repeat("x", 32))
		handler.ServeHTTP(o, r)
		return o
	}
	if x := run(strict); x.Code == 200 {
		t.Fatal("default strict returned cumulative")
	}
	if x := run(cumulative); x.Code != 200 || !bytes.Equal(x.Body.Bytes(), raw) {
		t.Fatal("explicit cumulative projection", x.Code)
	}
	src["effects"] = []any{}
	src["outcomes"] = []any{}
	src["outbox"] = []any{}
	raw = makeRaw()
	if x := run(strict); x.Code != 200 || !bytes.Equal(x.Body.Bytes(), raw) {
		t.Fatal("old fee raw shape", x.Code)
	}
}
