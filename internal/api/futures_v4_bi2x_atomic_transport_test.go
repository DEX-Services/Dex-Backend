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

type refusingBI2XV4SignerFixture struct{}

func (refusingBI2XV4SignerFixture) SignBI2XOpening(context.Context, w.AtomicBI2XV4IndependentSignRequest) (w.AtomicBI2XV4IndependentSignReply, error) {
	return w.AtomicBI2XV4IndependentSignReply{}, repo.ErrStandardV2WriteUnavailable
}
func TestPrivateBI2XV4TransportExactScopeSynthetic(t *testing.T) {
	k := func(b byte) repo.AtomicV3SignerPin {
		p := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{b}, 32))
		return repo.AtomicV3SignerPin{Ref: "fixture-" + string(b), PublicKey: p.Public().(ed25519.PublicKey)}
	}
	h := strings.Repeat("a", 64)
	calls, reads := 0, 0
	original := []byte(`{"version":4,"custodyLane":"BI2X_ONLY","fixture":true}`)
	ck := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{'c'}, 32))
	authority := AtomicBI2XV4TransportAuthorities{Open: func(_ context.Context, id repo.StandardV2WriteIdentity, p w.BI2XAtomicPlanV1, proof repo.BI2XAtomicPlanProofV4) (repo.BI2XAtomicExecutionResultV4, error) {
		calls++
		if id.OrderMode != repo.StandardBI2XAtomicOrderModeV4 || id.Symbol != "BI2X-BI2XUSD" || !bytes.Equal(proof.ReaderLeaseBytes, []byte("fixture-original-reader-lease")) {
			t.Fatal("exact BI2X scope and original lease lost")
		}
		return repo.BI2XAtomicExecutionResultV4{Original: original}, nil
	}, OpenRead: func(_ context.Context, id repo.StandardV2WriteIdentity, d string) ([]byte, error) {
		reads++
		if id.OrderMode != repo.StandardBI2XAtomicOrderModeV4 || len(d) != 64 {
			t.Fatal("read scope")
		}
		return original, nil
	},
		Checkpoint: k('c'), Recovery: k('r'), Mark: k('m'), ReaderIssuer: k('l'), MarkHostRef: "fixture-host", ReaderPolicySHA256: h, Signer: refusingBI2XV4SignerFixture{}}
	ep, e := NewAtomicBI2XV4PrivateEndpoint(StandardV2SettlementEndpointGrant{Contract: "BI2X-BI2XUSD", Writer: "fixture-writer", ClientURI: "spiffe://fixture/bi2x", ReleaseRef: "fixture-release", ReleaseEpoch: 7}, authority)
	if e != nil {
		t.Fatal(e)
	}
	req := func(path string, body []byte, uri string) *http.Request {
		q := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(body))
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("X-BitDx-Writer", "fixture-writer")
		q.Header.Set("X-BitDx-Writer-Epoch", "4")
		q.Header.Set("X-BitDx-Lease-Token", strings.Repeat("x", 32))
		if uri != "" {
			u, _ := url.Parse(uri)
			leaf := &x509.Certificate{Raw: []byte{1}, URIs: []*url.URL{u}}
			q.TLS = &tls.ConnectionState{Version: tls.VersionTLS13, PeerCertificates: []*x509.Certificate{leaf}, VerifiedChains: [][]*x509.Certificate{{leaf}}}
		}
		return q
	}
	rr := func(q *http.Request) *httptest.ResponseRecorder {
		r := httptest.NewRecorder()
		ep.ServeHTTP(r, q)
		return r
	}
	read, _ := json.Marshal(w.AtomicBI2XV4OriginalRequest{Symbol: "BI2X-BI2XUSD", PlanSHA256: h})
	if r := rr(req(w.AtomicBI2XV4OpenOriginalPath, read, "spiffe://fixture/bi2x")); r.Code != 200 || !bytes.Equal(r.Body.Bytes(), original) || reads != 1 {
		t.Fatal("original", r.Code)
	}
	if r := rr(req(w.AtomicBI2XV4OpenOriginalPath, read, "spiffe://fixture/foreign")); r.Code != 401 {
		t.Fatal("foreign peer", r.Code)
	}
	q := req(w.AtomicBI2XV4OpenOriginalPath, read, "spiffe://fixture/bi2x")
	q.Header.Add("X-BitDx-Writer", "fixture-writer")
	if r := rr(q); r.Code != 400 {
		t.Fatal("duplicate writer", r.Code)
	}
	if r := rr(req(w.AtomicV3OpenOriginalPath, read, "spiffe://fixture/bi2x")); r.Code != 404 {
		t.Fatal("stock path", r.Code)
	}
	if r := rr(req(w.AtomicBI2XV4OpenOriginalPath+"?x=1", read, "spiffe://fixture/bi2x")); r.Code != 404 {
		t.Fatal("query", r.Code)
	}
	now := time.Now().Unix()
	p := w.OwnerModePlanV3{Version: 4, PlanRef: "fixture-plan", ApprovalRef: "fixture-approval", ApprovalSHA256: h, WriterID: "fixture-writer", WriterGeneration: 4, CheckpointRef: "fixture-checkpoint", CheckpointSequence: 3, SourceHeadSHA256: h, BookHeadSHA256: h, BookSequence: 2, ObservedUnix: now, ExpiresUnix: now + 3, BestOpposingPriceRaw: 101,
		Intent: w.OwnerModeIntentV3{Version: 4, Symbol: "BI2X-BI2XUSD", ReleaseRef: "fixture-release", ReleaseEpoch: 7, OwnerID: "fixture-owner", ClientID: "fixture-client", IntentRef: "fixture-intent", PolicyRef: "fixture-policy", PolicySHA256: h, CustodyRef: "fixture-custody", CustodyVersion: 1, CustodySHA256: h, Side: "LONG", OrderType: "LIMIT", TimeInForce: "GTC", MarginMode: "ISOLATED", QtyRaw: 1, Leverage: 10, LimitPriceRaw: 100, MaxPriceRaw: 100, PostOnly: true, NotBeforeUnix: now - 1, ExpiresUnix: now + 4}, Reserve: &w.OwnerModeEffectV3{EffectID: "fixture-reserve", CommandSHA256: h}, Fills: []w.OwnerModeFillV3{}}
	p.Intent.OrderID = w.OwnerModeOrderIDV3(p.Intent.Symbol, p.Intent.ReleaseRef, p.Intent.OwnerID, p.Intent.ClientID)
	p.IntentSHA256, e = w.BI2XAtomicIntentDigestV1(p.Intent)
	if e != nil {
		t.Fatal(e)
	}
	m := w.BI2XAtomicNativeMarkV1{Version: 1, CustodyLane: w.BI2XAtomicCustodyLaneV1, Symbol: p.Intent.Symbol, Asset: "BI2X", Quote: "BI2XUSD", RedisKey: "v2mark:BI2X", Source: "bitdxfeed:BI2X", HostRef: "fixture-host", ReleaseRef: p.Intent.ReleaseRef, ReleaseEpoch: p.Intent.ReleaseEpoch, WriterID: p.WriterID, WriterGeneration: p.WriterGeneration, CheckpointRef: p.CheckpointRef, SourceSequence: p.CheckpointSequence, BookSequence: p.BookSequence, SourceHeadSHA256: h, BookHeadSHA256: h, PriceRaw: 100, OriginalTimestampMillis: now * 1000, ReadAtMillis: now*1000 + 100, ExpiresMillis: now*1000 + 3900, RawFrameSHA256: h, ReaderPolicySHA256: h, ReaderLeaseGeneration: 1, ReaderLeaseStartMillis: (now - 1) * 1000, ReaderLeaseEndMillis: (now + 10) * 1000, MarkSignerRef: "fixture-m"}
	markBytes, e := w.BI2XAtomicMarkSignBytesV1(m)
	if e != nil {
		t.Fatal(e)
	}
	mh := sha256.Sum256(markBytes)
	marked := w.BI2XAtomicPlanV1{Version: 1, CustodyLane: w.BI2XAtomicCustodyLaneV1, Plan: p, Mark: m, MarkSHA256: hex.EncodeToString(mh[:]), MarkSignature: ed25519.Sign(ed25519.NewKeyFromSeed(bytes.Repeat([]byte{'m'}, 32)), markBytes)}
	raw, e := w.EncodeBI2XAtomicPlanV1(marked)
	if e != nil {
		t.Fatal(e)
	}
	cm, _ := json.Marshal(w.AtomicBI2XV4TransportCheckpoint{Version: 4, CustodyLane: w.BI2XAtomicCustodyLaneV1, CheckpointRef: p.CheckpointRef, ReleaseRef: p.Intent.ReleaseRef, ReleaseEpoch: 7, Symbol: p.Intent.Symbol, WriterID: p.WriterID, WriterGeneration: 4, SourceSequence: p.CheckpointSequence, BookSequence: p.BookSequence, SourceSHA256: h, BookSHA256: h, ObservedUnix: now, ExpiresUnix: now + 60})
	cs := ed25519.Sign(ck, append([]byte(w.BI2XAtomicCheckpointDomainV1), cm...))
	body, _ := json.Marshal(w.AtomicBI2XV4OpenRequest{Symbol: p.Intent.Symbol, Plan: raw, OwnerSignature: bytes.Repeat([]byte{'o'}, 64), PolicySignature: bytes.Repeat([]byte{'p'}, 64), CheckpointManifest: cm, CheckpointSignature: cs, Makers: []w.AtomicBI2XV4MakerSignature{}, ReaderLeaseBytes: []byte("fixture-original-reader-lease")})
	if r := rr(req(w.AtomicBI2XV4OpenPath, body, "spiffe://fixture/bi2x")); r.Code != 200 || calls != 1 {
		t.Fatal("exact synthetic opening dispatch", r.Code)
	}
	obs, _ := json.Marshal(w.AtomicBI2XV4ObservationRequest{Symbol: p.Intent.Symbol, Plan: raw, CurrentCheckpointManifest: cm, CurrentCheckpointSignature: cs})
	if r := rr(req(w.AtomicBI2XV4OpenObservationPath, obs, "spiffe://fixture/bi2x")); r.Code != 503 || reads != 2 {
		t.Fatal("unsigned original cannot represent current signed image", r.Code)
	}
}
