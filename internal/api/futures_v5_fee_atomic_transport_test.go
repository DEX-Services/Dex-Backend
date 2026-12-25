package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

type refuseFeeV5SignerFixture struct{}

func (refuseFeeV5SignerFixture) SignFeeOpening(context.Context, w.AtomicFeeV5IndependentOpenSignRequest) (w.AtomicFeeV5IndependentOpenSignReply, error) {
	return w.AtomicFeeV5IndependentOpenSignReply{}, repo.ErrStandardV2WriteUnavailable
}
func TestPrivateFeeV5CurrentFixedScopeSynthetic(t *testing.T) {
	k := func(b byte) repo.AtomicV3SignerPin {
		p := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{b}, 32))
		return repo.AtomicV3SignerPin{Ref: "fixture-" + string(b), PublicKey: p.Public().(ed25519.PublicKey)}
	}
	g := StandardV2SettlementEndpointGrant{Writer: "fixture-writer", Contract: "BTC-BI2XUSD", ReleaseRef: "fixture-release", ReleaseEpoch: 1, ClientURI: "spiffe://fixture/fee"}
	reads, opens := 0, 0
	original := []byte(`{"version":5,"lane":"STOCK_FEE_V1","fixture":true}`)
	a := AtomicFeeV5TransportAuthorities{Open: func(context.Context, repo.StandardV2WriteIdentity, []byte, repo.FeeAtomicPlanProofV1, []byte, []byte) (repo.AtomicFeeExecutionResultV1, error) {
		opens++
		return repo.AtomicFeeExecutionResultV1{}, repo.ErrStandardV2WriteUnavailable
	}, OpenRead: func(_ context.Context, id repo.StandardV2WriteIdentity, d string) ([]byte, error) {
		reads++
		if id.OrderMode != repo.StandardFeeAtomicOrderModeV1 || id.Symbol != g.Contract || id.WriterID != g.Writer || id.ReleaseEpoch != 1 || id.Generation != 2 || len(d) != 64 {
			t.Fatal("exact fee read scope changed")
		}
		return original, nil
	}, Checkpoint: k('c'), Recovery: k('r'), Recipient: k('p'), OriginalLeaseSHA256: strings.Repeat("a", 64), Signer: refuseFeeV5SignerFixture{}}
	h, e := NewAtomicFeeV5CurrentPrivateEndpoint(g, a)
	if e != nil {
		t.Fatal(e)
	}
	req := func(path string, body []byte, uri string) *http.Request {
		r := httptest.NewRequest("POST", path, bytes.NewReader(body))
		u, _ := url.Parse(uri)
		leaf := &x509.Certificate{Raw: []byte{1}, URIs: []*url.URL{u}}
		r.TLS = &tls.ConnectionState{Version: tls.VersionTLS13, PeerCertificates: []*x509.Certificate{leaf}, VerifiedChains: [][]*x509.Certificate{{leaf}}}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-BitDx-Writer", g.Writer)
		r.Header.Set("X-BitDx-Writer-Epoch", "2")
		r.Header.Set("X-BitDx-Lease-Token", strings.Repeat("x", 32))
		return r
	}
	rr := func(r *http.Request) *httptest.ResponseRecorder {
		q := httptest.NewRecorder()
		h.ServeHTTP(q, r)
		return q
	}
	body, _ := json.Marshal(w.AtomicFeeV5OriginalRequest{Symbol: g.Contract, PlanSHA256: strings.Repeat("b", 64)})
	if o := rr(req(w.AtomicFeeV5OpenOriginalPath, body, g.ClientURI)); o.Code != 200 || !bytes.Equal(o.Body.Bytes(), original) || reads != 1 {
		t.Fatal("exact original scope", o.Code, reads)
	}
	if o := rr(req(w.AtomicV3OpenOriginalPath, body, g.ClientURI)); o.Code != 404 || reads != 1 {
		t.Fatal("legacy fallback", o.Code)
	}
	if o := rr(req(w.AtomicFeeV5OpenOriginalPath, body, "spiffe://fixture/other")); o.Code != 401 || reads != 1 {
		t.Fatal("wrong private actor")
	}
	bad, _ := json.Marshal(w.AtomicFeeV5CurrentOpenRequest{Symbol: g.Contract, Plan: []byte("not approved")})
	if o := rr(req(w.AtomicFeeV5CurrentOpenPath, bad, g.ClientURI)); o.Code == 200 || opens != 0 {
		t.Fatal("invalid current plan dispatched")
	}
	a.Recipient = a.Recovery
	if _, e := NewAtomicFeeV5CurrentPrivateEndpoint(g, a); e == nil {
		t.Fatal("recipient signer also recovery signer")
	}
}
