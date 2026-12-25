package api

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func TestPrivateNativePrestateFixedReaderSynthetic(t *testing.T) {
	g := StandardV2SettlementEndpointGrant{Contract: "BTC-BI2XUSD", Writer: "fixture-writer", ReleaseRef: "fixture-release", ReleaseEpoch: 1, ClientURI: "spiffe://fixture/current-reader"}
	calls := 0
	original := []byte(`{"version":3,"fixture":true}`)
	h, e := NewStockPrestatePrivateEndpointV1(g, func(_ context.Context, id repo.StandardV2WriteIdentity) ([]byte, error) {
		calls++
		if id.Symbol != g.Contract || id.WriterID != g.Writer || id.ReleaseRef != g.ReleaseRef || id.ReleaseEpoch != 1 || id.Generation != 2 || id.OrderMode != repo.StandardV3AtomicOrderMode {
			t.Fatal("native current role scope changed")
		}
		return original, nil
	})
	if e != nil {
		t.Fatal(e)
	}
	req := func(path, body, uri string) *http.Request {
		r := httptest.NewRequest("POST", path, strings.NewReader(body))
		u, _ := url.Parse(uri)
		leaf := &x509.Certificate{Raw: []byte{1}, URIs: []*url.URL{u}}
		r.TLS = &tls.ConnectionState{Version: tls.VersionTLS13, PeerCertificates: []*x509.Certificate{leaf}, VerifiedChains: [][]*x509.Certificate{{leaf}}}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-BitDx-Writer", g.Writer)
		r.Header.Set("X-BitDx-Writer-Epoch", "2")
		r.Header.Set("X-BitDx-Lease-Token", strings.Repeat("a", 64))
		return r
	}
	rr := func(r *http.Request) *httptest.ResponseRecorder {
		o := httptest.NewRecorder()
		h.ServeHTTP(o, r)
		return o
	}
	if o := rr(req(w.NativeStockPrestatePathV1, `{"symbol":"BTC-BI2XUSD"}`, g.ClientURI)); o.Code != 200 || !bytes.Equal(o.Body.Bytes(), original) || calls != 1 {
		t.Fatal(o.Code, calls)
	}
	if o := rr(req(w.NativeFeePrestatePathV1, `{"symbol":"BTC-BI2XUSD"}`, g.ClientURI)); o.Code != 404 || calls != 1 {
		t.Fatal("cross-lane route", o.Code)
	}
	if o := rr(req(w.NativeStockPrestatePathV1, `{"symbol":"BI2X-BI2XUSD"}`, g.ClientURI)); o.Code == 200 || calls != 1 {
		t.Fatal("cross lane body accepted")
	}
	if o := rr(req(w.NativeStockPrestatePathV1, `{"symbol":"BTC-BI2XUSD"}`, "spiffe://fixture/unapproved")); o.Code != 401 || calls != 1 {
		t.Fatal("wrong actor accepted")
	}
}
