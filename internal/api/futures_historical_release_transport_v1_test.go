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

type refuseHistoricalReleaseSignerFixture struct{}

func (refuseHistoricalReleaseSignerFixture) SignHistoricalRelease(context.Context, w.HistoricalReleaseIndependentSignRequestV1) (w.HistoricalReleaseIndependentSignReplyV1, error) {
	return w.HistoricalReleaseIndependentSignReplyV1{}, repo.ErrStandardV2WriteUnavailable
}
func TestPrivateHistoricalReleaseTransportExactScope(t *testing.T) {
	now := time.Now().Unix()
	d := func(s string) string { q := sha256.Sum256([]byte(s)); return hex.EncodeToString(q[:]) }
	k := func(b byte) (repo.AtomicV3SignerPin, ed25519.PrivateKey) {
		p := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{b}, 32))
		return repo.AtomicV3SignerPin{Ref: "fixture-" + string(b), PublicKey: p.Public().(ed25519.PublicKey)}, p
	}
	owner, _ := k('o')
	release, _ := k('r')
	cp, _ := k('c')
	currentRelease, crkey := k('g')
	currentCP, cckey := k('h')
	recovery, _ := k('s')
	g := StandardV2SettlementEndpointGrant{Writer: "fixture-current-writer", Contract: "BTC-BI2XUSD", ReleaseRef: "fixture-release", ReleaseEpoch: 1, ClientURI: "spiffe://fixture/historical"}
	p := w.HistoricalReleasePlanV1{Version: 1, Lane: "STOCK_FEE_V1", ActionRef: "historical-action", EffectID: "historical-effect", ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, Symbol: g.Contract, OwnerID: "owner-a", ClientID: "client-a", OrderVersion: 8, OriginalPlanSHA256: d("old plan"), OriginalReserveReceiptSHA256: d("old reserve"), OriginalPolicyRef: "expired-policy", OriginalPolicySHA256: d("old terms"), OriginalFeeTermsSHA256: d("old escrow"), RemainingQtyRaw: 3000000, RiskRaw: 300, PositionFeeRaw: 51, OpeningFeeRaw: 17, Asset: "BI2XUSD", CustodyRef: "original-custody", CustodyVersion: 6, CustodySHA256: d("custody"), TotalRaw: "1000", HeldRaw: "468", OriginalWriterID: "old-writer", OriginalWriterGeneration: 10, SourceSequence: 22, BookSequence: 21, SourceSHA256: d("source"), BookSHA256: d("book"), ReleaseAuthorityRef: "old-release-only", ReleaseAuthoritySHA256: d("old authority"), CancelWriterID: "old-cancel-writer", CancelWriterGeneration: 2, CancelLeaseSHA256: d("old cancel lease"), CheckpointRef: "old-checkpoint", ObservedUnix: now - 60, ExpiresUnix: now - 30}
	id, _ := json.Marshal([4]string{p.Symbol, p.ReleaseRef, p.OwnerID, p.ClientID})
	p.OrderID = "v2-" + d(string(id))
	plan, e := w.EncodeHistoricalReleasePlanV1(p)
	if e != nil {
		t.Fatal(e)
	}
	lease := strings.Repeat("x", 32)
	current := w.HistoricalReleaseCurrentCheckpointV1{Version: 1, Lane: p.Lane, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch, Symbol: p.Symbol, AuthorityRef: "current-release-only", CancelWriterID: g.Writer, CancelWriterGeneration: 3, CancelLeaseSHA256: d(lease), CurrentCheckpointRef: "current-checkpoint", CurrentSourceSequence: 23, CurrentBookSequence: 22, CurrentSourceSHA256: d("new source"), CurrentBookSHA256: d("new book"), ObservedUnix: now - 1, ExpiresUnix: now + 20}
	currentRaw, _ := json.Marshal(current)
	sign := func(k ed25519.PrivateKey, role string, b []byte) []byte {
		return ed25519.Sign(k, append([]byte(w.HistoricalReleaseCurrentCheckpointDomainV1+role+"\n"), b...))
	}
	sigR, sigC := sign(crkey, "release", currentRaw), sign(cckey, "checkpoint", currentRaw)
	currentPin := w.HistoricalReleaseCurrentCheckpointPinV1{Lane: p.Lane, ReleaseRef: p.ReleaseRef, Symbol: p.Symbol, AuthorityRef: current.AuthorityRef, CancelWriterID: g.Writer, CancelLeaseSHA256: d(lease), ReleaseEpoch: p.ReleaseEpoch, CancelWriterGeneration: 3, LatestExpiryUnix: now + 30, Release: w.HistoricalReleaseSignerPinV1{Ref: currentRelease.Ref, Key: currentRelease.PublicKey}, Checkpoint: w.HistoricalReleaseSignerPinV1{Ref: currentCP.Ref, Key: currentCP.PublicKey}}
	if _, e := w.VerifyHistoricalReleaseCurrentCheckpointV1(currentRaw, sigR, sigC, currentPin, now); e != nil {
		t.Fatal("current exact signatures", e)
	}
	stale := currentPin
	stale.CancelLeaseSHA256 = d("other lease")
	if _, e := w.VerifyHistoricalReleaseCurrentCheckpointV1(currentRaw, sigR, sigC, stale, now); e == nil {
		t.Fatal("wrong lease accepted")
	}
	if _, e := w.VerifyHistoricalReleaseCurrentCheckpointV1(currentRaw, sigR, sigC, currentPin, now+20); e == nil {
		t.Fatal("expired checkpoint")
	}
	reads := 0
	original := []byte(`{"version":1,"fixture":true}`)
	a := HistoricalReleaseTransportAuthoritiesV1{OriginalPin: w.HistoricalReleasePinV1{OwnerID: p.OwnerID, OwnerSignerRef: owner.Ref, ReleaseSignerRef: release.Ref, CheckpointSignerRef: cp.Ref, Owner: owner.PublicKey, Release: release.PublicKey, Checkpoint: cp.PublicKey, Lane: p.Lane, ReleaseRef: p.ReleaseRef, Symbol: p.Symbol, AuthorityRef: p.ReleaseAuthorityRef, AuthoritySHA256: p.ReleaseAuthoritySHA256, WriterID: p.CancelWriterID, LeaseSHA256: p.CancelLeaseSHA256, CheckpointRef: p.CheckpointRef, ReleaseEpoch: p.ReleaseEpoch, WriterGeneration: p.CancelWriterGeneration, LatestExpiryUnix: p.ExpiresUnix}, OrderID: p.OrderID, ActionRef: p.ActionRef, CurrentAuthorityRef: current.AuthorityRef, CurrentLatestExpiryUnix: now + 30, CurrentRelease: currentRelease, CurrentCheckpoint: currentCP, Recovery: recovery, Signer: refuseHistoricalReleaseSignerFixture{}, ReadOriginal: func(_ context.Context, id repo.StandardV2WriteIdentity, raw []byte) ([]byte, error) {
		reads++
		if id.WriterID != g.Writer || id.Generation != 3 || id.OrderMode != repo.HistoricalReleaseModeV1 || !bytes.Equal(raw, plan) {
			t.Fatal("original scope changed")
		}
		return original, nil
	}}
	h, e := NewHistoricalReleasePrivateEndpointV1(g, a)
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
		r.Header.Set("X-BitDx-Writer-Epoch", "3")
		r.Header.Set("X-BitDx-Lease-Token", lease)
		return r
	}
	rr := func(r *http.Request) *httptest.ResponseRecorder {
		q := httptest.NewRecorder()
		h.ServeHTTP(q, r)
		return q
	}
	body, _ := json.Marshal(w.HistoricalReleaseOriginalRequestV1{Symbol: g.Contract, Plan: plan})
	if o := rr(req(w.HistoricalReleaseOriginalPathV1, body, g.ClientURI)); o.Code != 200 || !bytes.Equal(o.Body.Bytes(), original) || reads != 1 {
		t.Fatal("exact read", o.Code, reads)
	}
	if o := rr(req(w.HistoricalReleaseOriginalPathV1, body, "spiffe://fixture/other")); o.Code != 401 || reads != 1 {
		t.Fatal("other actor")
	}
	if o := rr(req(w.AtomicV3OpenOriginalPath, body, g.ClientURI)); o.Code != 404 || reads != 1 {
		t.Fatal("trading fallback")
	}
	if o := rr(req(w.HistoricalReleaseCancelPathV1, body, g.ClientURI)); o.Code == 200 || reads != 1 {
		t.Fatal("read-only execute")
	}
	wrongOrigin := p
	wrongOrigin.ReleaseAuthoritySHA256 = d("different authority digest")
	wrongBytes, err := w.EncodeHistoricalReleasePlanV1(wrongOrigin)
	if err != nil {
		t.Fatal(err)
	}
	wrongBody, _ := json.Marshal(w.HistoricalReleaseOriginalRequestV1{Symbol: g.Contract, Plan: wrongBytes})
	if o := rr(req(w.HistoricalReleaseOriginalPathV1, wrongBody, g.ClientURI)); o.Code == 200 || reads != 1 {
		t.Fatal("unrelated original authority read")
	}
	cumulative := a
	cumulative.FeeCumulativeExitAware = true
	if _, e := NewHistoricalReleasePrivateEndpointV1(g, cumulative); e != nil {
		t.Fatal("explicit fee cumulative config", e)
	}
	cumulative.OriginalPin.Lane = "STOCK_ZERO_V3"
	if _, e := NewHistoricalReleasePrivateEndpointV1(g, cumulative); e == nil {
		t.Fatal("cumulative flag on zero-fee historical route")
	}
	exec := a
	exec.ExecuteEnabled = true
	exec.Execute = func(context.Context, repo.StandardV2WriteIdentity, []byte, w.HistoricalReleaseProofV1) (repo.HistoricalReleaseResultV1, error) {
		t.Fatal("constructor must not execute")
		return repo.HistoricalReleaseResultV1{}, repo.ErrStandardV2WriteUnavailable
	}
	exec.OriginalPin.AuthorityRef = exec.CurrentAuthorityRef
	exec.OriginalPin.WriterID = g.Writer
	exec.OriginalPin.ReleaseSignerRef, exec.OriginalPin.Release = exec.CurrentRelease.Ref, exec.CurrentRelease.PublicKey
	exec.OriginalPin.CheckpointSignerRef, exec.OriginalPin.Checkpoint = exec.CurrentCheckpoint.Ref, exec.CurrentCheckpoint.PublicKey
	exec.OriginalPin.LatestExpiryUnix = exec.CurrentLatestExpiryUnix + 1
	if _, e := NewHistoricalReleasePrivateEndpointV1(g, exec); e == nil {
		t.Fatal("executable original horizon exceeds current authority")
	}
	exec.OriginalPin.LatestExpiryUnix = exec.CurrentLatestExpiryUnix
	if _, e := NewHistoricalReleasePrivateEndpointV1(g, exec); e != nil {
		t.Fatal("exact executable horizon", e)
	}
	a.CurrentCheckpoint = a.Recovery
	if _, e := NewHistoricalReleasePrivateEndpointV1(g, a); e == nil {
		t.Fatal("current checkpoint also recovery")
	}
}
