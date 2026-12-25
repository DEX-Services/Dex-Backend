package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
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

func TestPrivateCrossV6ReadOnlyScopeSynthetic(t *testing.T) {
	g := StandardV2SettlementEndpointGrant{Contract: "BTC-BI2XUSD", Writer: "fixture-writer", ReleaseRef: "fixture-release", ReleaseEpoch: 1, ClientURI: "spiffe://fixture/cross-reader"}
	s := w.CrossV6ReadScope{ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, Symbol: g.Contract, OwnerID: "fixture-owner", CustodyRef: "fixture-custody"}
	lease := strings.Repeat("x", 32)
	lh := sha256.Sum256([]byte(lease))
	hash := hex.EncodeToString(lh[:])
	h := strings.Repeat("a", 64)
	j := strings.Repeat("b", 64)
	enc := func(x any) []byte {
		r, e := json.Marshal(x)
		if e != nil {
			t.Fatal(e)
		}
		return r
	}
	scope := w.CrossScopeV1{ReleaseRef: s.ReleaseRef, ReleaseEpoch: s.ReleaseEpoch, Lane: "STOCK_NINE", Asset: "BI2XUSD", OwnerID: s.OwnerID, CustodyRef: s.CustodyRef, FundingEvidenceRef: "fixture-funding", FundingEvidenceSHA256: h, CustodySourceSHA256: h}
	roster := func(rev int64, digest, held string) []byte {
		return enc(map[string]any{"Version": 1, "Scope": scope, "CustodySHA256": digest, "CompleteRosterSHA256": h, "Revision": rev, "TotalRaw": "100", "HeldRaw": held, "Orders": []any{}, "Lots": []any{}, "FundingHolds": []any{}})
	}
	heads := []map[string]any{}
	for _, sym := range []string{"ADA-BI2XUSD", "AVAX-BI2XUSD", "BTC-BI2XUSD", "DOGE-BI2XUSD", "ETH-BI2XUSD", "LINK-BI2XUSD", "SOL-BI2XUSD", "TAO-BI2XUSD", "XRP-BI2XUSD"} {
		heads = append(heads, map[string]any{"Symbol": sym, "WriterID": g.Writer, "WriterGeneration": 2, "LeaseSHA256": hash, "SourceSequence": 2, "BookSequence": 2, "SourceSHA256": h, "BookSHA256": h})
	}
	headBytes := enc(heads)
	r := w.CrossV6CurrentReadReply{RosterBytes: roster(2, h, "20"), HeadBytes: headBytes}
	calls := 0
	hc, e := NewCrossV6CurrentPrivateEndpoint(g, s, func(_ context.Context, id repo.StandardV2WriteIdentity, owner string) (w.CrossV6CurrentReadReply, error) {
		calls++
		if id.OrderMode != repo.StandardCrossV6CurrentReadMode || id.Generation != 2 || owner != s.OwnerID {
			t.Fatal("wrong current role")
		}
		return r, nil
	})
	if e != nil {
		t.Fatal(e)
	}
	action := "fixture-action"
	plan := j
	rc := w.CrossReserveCancelReceiptV1{Version: 1, Lane: "STOCK_NINE", ReleaseRef: s.ReleaseRef, ReleaseEpoch: s.ReleaseEpoch, OwnerID: s.OwnerID, Asset: "BI2XUSD", CustodyRef: s.CustodyRef, ActionRef: action, PlanSHA256: plan, Kind: "CANCEL", Symbol: s.Symbol, OrderID: "fixture-order", OrderVersionBefore: 1, OrderVersionAfter: 2, CustodyVersionBefore: 2, CustodyVersionAfter: 3, CustodySHA256Before: h, CustodySHA256After: j, TotalBeforeRaw: "100", TotalAfterRaw: "100", HeldBeforeRaw: "20", HeldAfterRaw: "10", QuantityRaw: 1, RiskRaw: 10}
	o := w.CrossV6OriginalReadReply{OriginalBytes: enc(rc), BeforeRoster: roster(2, h, "20"), AfterRoster: roster(3, j, "10"), BeforeHeads: headBytes, AfterHeads: headBytes}
	oldCalls := 0
	ho, e := NewCrossV6OriginalPrivateEndpoint(g, s, action, plan, func(_ context.Context, id repo.StandardV2WriteIdentity, owner, a, d string) (w.CrossV6OriginalReadReply, error) {
		oldCalls++
		if id.OrderMode != repo.StandardCrossV6OriginalReadMode || owner != s.OwnerID || a != action || d != plan {
			t.Fatal("wrong old read role")
		}
		return o, nil
	})
	if e != nil {
		t.Fatal(e)
	}
	run := func(handler http.Handler, path string, body []byte, uri string) *httptest.ResponseRecorder {
		r := httptest.NewRequest("POST", path, bytes.NewReader(body))
		u, _ := url.Parse(uri)
		leaf := &x509.Certificate{Raw: []byte{1}, URIs: []*url.URL{u}}
		r.TLS = &tls.ConnectionState{Version: tls.VersionTLS13, PeerCertificates: []*x509.Certificate{leaf}, VerifiedChains: [][]*x509.Certificate{{leaf}}}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-BitDx-Writer", g.Writer)
		r.Header.Set("X-BitDx-Writer-Epoch", "2")
		r.Header.Set("X-BitDx-Lease-Token", lease)
		out := httptest.NewRecorder()
		handler.ServeHTTP(out, r)
		return out
	}
	current := enc(w.CrossV6CurrentReadRequest{Symbol: s.Symbol, OwnerID: s.OwnerID})
	out := run(hc, w.CrossV6CurrentReadPath, current, g.ClientURI)
	if out.Code != 200 || !bytes.Equal(out.Body.Bytes(), enc(r)) || calls != 1 {
		t.Fatal("current raw", out.Code, calls)
	}
	if out = run(hc, w.CrossV6OriginalReadPath, current, g.ClientURI); out.Code != 404 || calls != 1 {
		t.Fatal("role overlap")
	}
	if out = run(hc, w.CrossV6CurrentReadPath, enc(w.CrossV6CurrentReadRequest{Symbol: s.Symbol, OwnerID: "other"}), g.ClientURI); out.Code == 200 || calls != 1 {
		t.Fatal("arbitrary owner")
	}
	if out = run(hc, w.CrossV6CurrentReadPath, current, "spiffe://fixture/other"); out.Code != 401 || calls != 1 {
		t.Fatal("wrong private URI")
	}
	original := enc(w.CrossV6OriginalReadRequest{Symbol: s.Symbol, OwnerID: s.OwnerID, ActionRef: action, PlanSHA256: plan})
	if out = run(ho, w.CrossV6OriginalReadPath, original, g.ClientURI); out.Code != 200 || !bytes.Equal(out.Body.Bytes(), enc(o)) || oldCalls != 1 {
		t.Fatal("exact original", out.Code, oldCalls)
	}
	if out = run(ho, w.CrossV6OriginalReadPath, enc(w.CrossV6OriginalReadRequest{Symbol: s.Symbol, OwnerID: s.OwnerID, ActionRef: "other", PlanSHA256: plan}), g.ClientURI); out.Code == 200 || oldCalls != 1 {
		t.Fatal("arbitrary original")
	}
	rc.OwnerID = "other"
	o.OriginalBytes = enc(rc)
	if out = run(ho, w.CrossV6OriginalReadPath, original, g.ClientURI); out.Code == 200 || oldCalls != 2 {
		t.Fatal("wrong native receipt owner")
	}
}
