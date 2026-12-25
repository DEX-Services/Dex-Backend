package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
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
	"time"
)

type refuseFeeV5ExitSignerFixture struct{}

func (refuseFeeV5ExitSignerFixture) SignFeeExit(context.Context, w.AtomicFeeV5IndependentExitSignRequest) (w.AtomicFeeV5IndependentExitSignReply, error) {
	return w.AtomicFeeV5IndependentExitSignReply{}, repo.ErrStandardV2WriteUnavailable
}
func TestPrivateFeeV5ExitFixedScopeSynthetic(t *testing.T) {
	now := time.Now().Unix()
	hsh := strings.Repeat("a", 64)
	k := func(b byte) (repo.AtomicV3SignerPin, ed25519.PrivateKey) {
		p := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{b}, 32))
		return repo.AtomicV3SignerPin{Ref: "fixture-" + string(b), PublicKey: p.Public().(ed25519.PublicKey)}, p
	}
	cp, key := k('c')
	rec, _ := k('r')
	recipient, _ := k('p')
	g := StandardV2SettlementEndpointGrant{Writer: "fixture-writer", Contract: "BTC-BI2XUSD", ReleaseRef: "fixture-release", ReleaseEpoch: 3, ClientURI: "spiffe://fixture/fee-exit"}
	i := w.AtomicV3ExitPlan{Version: 3, ActionRef: "exit-fixture-action", EffectID: "exit-fixture-effect", Kind: "CANCEL", ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, Symbol: g.Contract, WriterID: g.Writer, WriterGeneration: 4, ApprovalRef: "fixture-approval", ApprovalSHA256: hsh, CheckpointRef: "fixture-checkpoint", SourceSequence: 6, BookSequence: 5, SourceSHA256: hsh, BookSHA256: hsh, ObservedUnix: now - 1, ExpiresUnix: now + 30, First: w.AtomicV3ExitLeg{OwnerID: "owner-a", OrderID: w.OwnerModeOrderIDV3(g.Contract, g.ReleaseRef, "owner-a", "client-a"), Side: "LONG", Version: 1, QtyRaw: 300000000, RiskRaw: 30000001, FeeRaw: 6000001, CustodyRef: "fixture-custody", CustodyVersion: 2, CustodySHA256: hsh, PolicyRef: "policy-a", PolicySHA256: hsh}}
	inner, e := w.EncodeAtomicV3ExitPlan(i)
	if e != nil {
		t.Fatal(e)
	}
	outer := w.OwnerFeeExitPlanV1{Version: 1, Lane: w.OwnerFeeLaneV1, InnerExitPlan: inner, InnerExitPlanSHA256: fixtureFeeExitSHA(inner), CancelOriginalTermsSHA256: hsh, CancelOpeningFeeRaw: 1000}
	plan, e := w.EncodeOwnerFeeExitPlanV1(outer)
	if e != nil {
		t.Fatal(e)
	}
	cm := w.OwnerFeeCheckpointManifestV5{Version: 5, Lane: w.OwnerFeeLaneV1, CheckpointRef: i.CheckpointRef, ReleaseRef: i.ReleaseRef, ReleaseEpoch: i.ReleaseEpoch, Symbol: i.Symbol, WriterID: i.WriterID, WriterGeneration: i.WriterGeneration, SourceSequence: i.SourceSequence, BookSequence: i.BookSequence, SourceSHA256: i.SourceSHA256, BookSHA256: i.BookSHA256, ObservedUnix: now - 1, ExpiresUnix: now + 30}
	cb, _ := json.Marshal(cm)
	cs := ed25519.Sign(key, append([]byte(w.OwnerFeeCheckpointDomainV5), cb...))
	dummy := bytes.Repeat([]byte{7}, 64)
	reqBody := w.AtomicFeeV5ExitRequest{Symbol: g.Contract, Plan: plan, InnerFirstSignature: dummy, InnerPolicySignature: dummy, CheckpointManifest: cb, CheckpointSignature: cs, OuterFirstSignature: dummy, OuterPolicySignature: dummy}
	exits, reads := 0, 0
	rawScope := map[string]any{"version": 5, "lane": w.OwnerFeeLaneV1, "kind": "CANCEL", "releaseRef": g.ReleaseRef, "releaseEpoch": g.ReleaseEpoch, "symbol": g.Contract, "writerId": g.Writer, "writerGeneration": 4, "outerPlanSha256": fixtureFeeExitSHA(plan)}
	original, _ := json.Marshal(rawScope)
	a := AtomicFeeV5ExitTransportAuthorities{Exit: func(_ context.Context, id repo.StandardV2WriteIdentity, p []byte, proof repo.FeeAtomicExitProofV1) (repo.AtomicFeeExitResultV1, error) {
		exits++
		if id.OrderMode != repo.StandardFeeExitModeV1 || !bytes.Equal(p, plan) || proof.CurrentRecipientBytes != nil || proof.Outer.SecondSignature != nil {
			t.Fatal("wrong cancel scope")
		}
		return repo.AtomicFeeExitResultV1{}, repo.ErrStandardV2WriteConflict
	}, ExitRead: func(_ context.Context, id repo.StandardV2WriteIdentity, d string) ([]byte, error) {
		reads++
		if id.OrderMode != repo.StandardFeeExitModeV1 || d != fixtureFeeExitSHA(plan) {
			t.Fatal("wrong original read")
		}
		return original, nil
	}, Checkpoint: cp, Recovery: rec, Signer: refuseFeeV5ExitSignerFixture{}}
	handler, e := NewAtomicFeeV5ExitPrivateEndpoint(g, a)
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
		r.Header.Set("X-BitDx-Writer-Epoch", "4")
		r.Header.Set("X-BitDx-Lease-Token", strings.Repeat("x", 32))
		return r
	}
	rr := func(r *http.Request) *httptest.ResponseRecorder {
		q := httptest.NewRecorder()
		handler.ServeHTTP(q, r)
		return q
	}
	ob, _ := json.Marshal(w.AtomicFeeV5ExitOriginalRequest{Symbol: g.Contract, PlanSHA256: fixtureFeeExitSHA(plan)})
	if out := rr(req(w.AtomicFeeV5ExitOriginalPath, ob, g.ClientURI)); out.Code != 200 || !bytes.Equal(out.Body.Bytes(), original) || reads != 1 {
		t.Fatal("raw original", out.Code)
	}
	rawScope["kind"] = "WHOLE_PAIRED_CLOSE"
	original, _ = json.Marshal(rawScope)
	if out := rr(req(w.AtomicFeeV5ExitOriginalPath, ob, g.ClientURI)); out.Code == 200 || reads != 2 {
		t.Fatal("cancel-only raw close disclosed")
	}
	rawScope["kind"] = "CANCEL"
	rawScope["outerPlanSha256"] = hsh
	original, _ = json.Marshal(rawScope)
	if out := rr(req(w.AtomicFeeV5ExitOriginalPath, ob, g.ClientURI)); out.Code == 200 || reads != 3 {
		t.Fatal("wrong raw plan digest disclosed")
	}
	rawScope["outerPlanSha256"] = fixtureFeeExitSHA(plan)
	original, _ = json.Marshal(rawScope)
	if out := rr(req(w.AtomicFeeV5ExitOriginalPath, ob, "spiffe://fixture/other")); out.Code != 401 || reads != 3 {
		t.Fatal("wrong URI")
	}
	if out := rr(req(w.AtomicFeeV5OpenOriginalPath, ob, g.ClientURI)); out.Code != 404 || reads != 3 {
		t.Fatal("opening fallback")
	}
	b, _ := json.Marshal(reqBody)
	if out := rr(req(w.AtomicFeeV5ExitPath, b, g.ClientURI)); out.Code == 200 || exits != 1 {
		t.Fatal("exact cancel did not reach mock refusal", out.Code, exits)
	}
	reqBody.CurrentRecipientProof = []byte{}
	b, _ = json.Marshal(reqBody)
	if out := rr(req(w.AtomicFeeV5ExitPath, b, g.ClientURI)); out.Code == 200 || exits != 1 {
		t.Fatal("cancel recipient proof")
	}
	reqBody.CurrentRecipientProof = nil
	reqBody.CheckpointSignature = dummy
	b, _ = json.Marshal(reqBody)
	if out := rr(req(w.AtomicFeeV5ExitPath, b, g.ClientURI)); out.Code == 200 || exits != 1 {
		t.Fatal("wrong cp signer")
	}
	a.CloseEnabled = true
	a.OriginalLeaseSHA256 = hsh
	a.Recipient = rec
	if _, e := NewAtomicFeeV5ExitPrivateEndpoint(g, a); e == nil {
		t.Fatal("close signer also recovery")
	}
	a.Recipient = recipient
	if _, e := NewAtomicFeeV5ExitPrivateEndpoint(g, a); e != nil {
		t.Fatal("exact close config", e)
	}
}
func fixtureFeeExitSHA(b []byte) string { h := sha256.Sum256(b); return hex.EncodeToString(h[:]) }
