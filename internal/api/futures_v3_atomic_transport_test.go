package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type refusingV3SignerFixture struct{}

func (refusingV3SignerFixture) SignOpening(context.Context, w.AtomicV3IndependentSignRequest) (w.AtomicV3IndependentSignReply, error) {
	return w.AtomicV3IndependentSignReply{}, repo.ErrStandardV2WriteUnavailable
}
func (refusingV3SignerFixture) SignExit(context.Context, w.AtomicV3IndependentSignRequest) (w.AtomicV3IndependentSignReply, error) {
	return w.AtomicV3IndependentSignReply{}, repo.ErrStandardV2WriteUnavailable
}
func TestPrivateAtomicV3ExactScopedTransportSynthetic(t *testing.T) {
	// Synthetic verified-connection metadata only. No listener/socket/native
	// role, keys, custody or actual independent approval.
	k := func(b byte) repo.AtomicV3SignerPin {
		p := ed25519.NewKeyFromSeed([]byte(strings.Repeat(string(b), 32)))
		return repo.AtomicV3SignerPin{Ref: "fixture-" + string(b), PublicKey: p.Public().(ed25519.PublicKey)}
	}
	h := strings.Repeat("a", 64)
	calls := 0
	reads := 0
	original := []byte("{ \"version\": 3, \"fixture\": true }")
	endpoint, e := NewAtomicV3PrivateEndpoint([]StandardV2SettlementEndpointGrant{{Contract: "BTC-BI2XUSD", Writer: "fixture-writer", ClientURI: "spiffe://fixture/matcher", ReleaseRef: "fixture-release", ReleaseEpoch: 7}}, AtomicV3TransportAuthorities{
		Open: func(_ context.Context, id repo.StandardV2WriteIdentity, p w.OwnerModePlanV3, proof repo.AtomicV3PlanProof) (repo.AtomicV3ExecutionResult, error) {
			calls++
			if id.OrderMode != repo.StandardV3AtomicOrderMode || id.Generation != 4 || p.Intent.Symbol != id.Symbol {
				t.Fatal("scope mismatch")
			}
			return repo.AtomicV3ExecutionResult{Original: original}, nil
		},
		Exit: func(context.Context, repo.StandardV2WriteIdentity, repo.AtomicV3ExitPlan, repo.AtomicV3ExitProof) (repo.AtomicV3ExitResult, error) {
			t.Fatal("unexpected exit")
			return repo.AtomicV3ExitResult{}, repo.ErrStandardV2WriteInvalid
		},
		OpenRead: func(_ context.Context, id repo.StandardV2WriteIdentity, d string) ([]byte, error) {
			reads++
			if id.OrderMode != repo.StandardV3AtomicOrderMode || d != h {
				t.Fatal("incorrect read scope")
			}
			return original, nil
		},
		ExitRead: func(context.Context, repo.StandardV2WriteIdentity, string) ([]byte, error) {
			t.Fatal("unexpected exit read")
			return nil, repo.ErrStandardV2WriteInvalid
		},
		Checkpoint: k('c'), Recovery: k('r'), Signer: refusingV3SignerFixture{}})
	if e != nil {
		t.Fatal(e)
	}
	req := func(path string, body []byte, uri string, auth bool) *http.Request {
		q := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(body))
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("X-BitDx-Writer", "fixture-writer")
		q.Header.Set("X-BitDx-Writer-Epoch", "4")
		q.Header.Set("X-BitDx-Lease-Token", strings.Repeat("x", 32))
		if auth {
			u, _ := url.Parse(uri)
			leaf := &x509.Certificate{Raw: []byte{1}, URIs: []*url.URL{u}}
			q.TLS = &tls.ConnectionState{Version: tls.VersionTLS13, PeerCertificates: []*x509.Certificate{leaf}, VerifiedChains: [][]*x509.Certificate{{leaf}}}
		}
		return q
	}
	rr := func(q *http.Request) *httptest.ResponseRecorder {
		r := httptest.NewRecorder()
		endpoint.ServeHTTP(r, q)
		return r
	}
	read, _ := json.Marshal(w.AtomicV3OriginalRequest{Symbol: "BTC-BI2XUSD", PlanSHA256: h})
	if r := rr(req(w.AtomicV3OpenOriginalPath, read, "spiffe://fixture/matcher", true)); r.Code != 200 || !bytes.Equal(r.Body.Bytes(), original) || reads != 1 {
		t.Fatal("raw original not retained", r.Code)
	}
	if r := rr(req(w.AtomicV3OpenOriginalPath, read, "spiffe://fixture/foreign", true)); r.Code != 403 {
		t.Fatal("foreign identity", r.Code)
	}
	if r := rr(req(w.AtomicV3OpenOriginalPath, read, "", false)); r.Code != 401 {
		t.Fatal("missing private identity", r.Code)
	}
	dup := []byte("{\"symbol\":\"BTC-BI2XUSD\",\"symbol\":\"BTC-BI2XUSD\",\"planSha256\":\"" + h + "\"}")
	if r := rr(req(w.AtomicV3OpenOriginalPath, dup, "spiffe://fixture/matcher", true)); r.Code != 400 {
		t.Fatal("duplicate body", r.Code)
	}
	q := req(w.AtomicV3OpenOriginalPath, read, "spiffe://fixture/matcher", true)
	q.Header.Add("X-BitDx-Writer", "fixture-writer")
	if r := rr(q); r.Code != 400 {
		t.Fatal("duplicate writer header", r.Code)
	}
	if r := rr(req("/internal/v2/futures/owned-authority", read, "spiffe://fixture/matcher", true)); r.Code != 404 {
		t.Fatal("legacy route exposed", r.Code)
	}
	if r := rr(req(w.AtomicV3BotOpenPath, read, "spiffe://fixture/matcher", true)); r.Code != 404 {
		t.Fatal("unconfigured bot route exposed", r.Code)
	}
	p := w.OwnerModePlanV3{Version: 3, PlanRef: "fixture-plan", ApprovalRef: "fixture-approval", ApprovalSHA256: h, WriterID: "fixture-writer", WriterGeneration: 4, CheckpointRef: "fixture-checkpoint", CheckpointSequence: 3, SourceHeadSHA256: h, BookHeadSHA256: h, BookSequence: 2, ObservedUnix: 100, ExpiresUnix: 120, BestOpposingPriceRaw: 101,
		Intent: w.OwnerModeIntentV3{Version: 3, Symbol: "BTC-BI2XUSD", ReleaseRef: "fixture-release", ReleaseEpoch: 7, OwnerID: "fixture-owner", ClientID: "fixture-client", IntentRef: "fixture-intent", PolicyRef: "fixture-policy", PolicySHA256: h, CustodyRef: "fixture-custody", CustodyVersion: 1, CustodySHA256: h, Side: "LONG", OrderType: "LIMIT", TimeInForce: "GTC", MarginMode: "ISOLATED", QtyRaw: 1, Leverage: 10, LimitPriceRaw: 100, MaxPriceRaw: 100, PostOnly: true, NotBeforeUnix: 99, ExpiresUnix: 130}, Reserve: &w.OwnerModeEffectV3{EffectID: "fixture-reserve", CommandSHA256: h}, Fills: []w.OwnerModeFillV3{}}
	p.Intent.OrderID = w.OwnerModeOrderIDV3(p.Intent.Symbol, p.Intent.ReleaseRef, p.Intent.OwnerID, p.Intent.ClientID)
	p.IntentSHA256, e = w.OwnerModeIntentDigestV3(p.Intent)
	if e != nil {
		t.Fatal(e)
	}
	plan, e := w.EncodeOwnerModePlanV3(p)
	if e != nil {
		t.Fatal(e)
	}
	sig := make([]byte, 64)
	body, _ := json.Marshal(w.AtomicV3OpenRequest{Symbol: p.Intent.Symbol, Plan: plan, OwnerSignature: sig, PolicySignature: sig, CheckpointManifest: []byte("fixture"), CheckpointSignature: sig, Makers: []w.AtomicV3MakerSignature{}})
	if r := rr(req(w.AtomicV3OpenPath, body, "spiffe://fixture/matcher", true)); r.Code != 200 || !bytes.Equal(r.Body.Bytes(), original) || calls != 1 {
		t.Fatal("exact fixture open dispatch", r.Code)
	}
	if r := rr(req(w.AtomicV3OpenObservationPath, []byte("{}"), "spiffe://fixture/matcher", true)); r.Code == 200 {
		t.Fatal("unsigned current authority")
	}
	if reads != 1 || calls != 1 {
		t.Fatal("invalid requests dispatched")
	}
}
