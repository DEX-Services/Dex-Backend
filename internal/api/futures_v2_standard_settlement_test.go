package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"math/big"
	"net/http"
	"net/http/httptest"
	"net/url"
	"sync"
	"testing"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
)

func standardSettlementTestClients(t *testing.T, identities ...string) (*x509.CertPool, []tls.Certificate) {
	t.Helper()
	now := time.Now()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	ca := &x509.Certificate{SerialNumber: big.NewInt(1), NotBefore: now.Add(-time.Hour), NotAfter: now.Add(time.Hour), IsCA: true,
		BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign}
	der, err := x509.CreateCertificate(rand.Reader, ca, ca, pub, priv)
	if err != nil {
		t.Fatal(err)
	}
	issuer, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	pool := x509.NewCertPool()
	pool.AddCert(issuer)
	certs := make([]tls.Certificate, 0, len(identities))
	for i, identity := range identities {
		clientPub, clientKey, e := ed25519.GenerateKey(rand.Reader)
		if e != nil {
			t.Fatal(e)
		}
		uri, e := url.Parse(identity)
		if e != nil {
			t.Fatal(e)
		}
		cert := &x509.Certificate{SerialNumber: big.NewInt(int64(i + 2)), NotBefore: now.Add(-time.Hour), NotAfter: now.Add(time.Hour),
			URIs: []*url.URL{uri}, KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth}}
		raw, e := x509.CreateCertificate(rand.Reader, cert, issuer, clientPub, priv)
		if e != nil {
			t.Fatal(e)
		}
		certs = append(certs, tls.Certificate{Certificate: [][]byte{raw, der}, PrivateKey: clientKey})
	}
	return pool, certs
}

func TestStandardFuturesV2SettlementPrivateTLSAndExactReceipt(t *testing.T) {
	const uri = "spiffe://bitdx.test/matcher/writer-a"
	const token = "PrivateTestLeaseToken01234567890ab"
	grant := StandardV2SettlementEndpointGrant{Contract: "BTC-BI2XUSD", Writer: "writer-a", ClientURI: uri, ReleaseRef: "release-2026-12", ReleaseEpoch: 5}
	var mu sync.Mutex
	var saved StandardV2SettlementEndpointResult
	var applications int
	handler, err := NewStandardV2SettlementEndpoint([]StandardV2SettlementEndpointGrant{grant}, func(_ context.Context, id StandardV2SettlementEndpointIdentity, c wallet.Command) (StandardV2SettlementEndpointResult, error) {
		mu.Lock()
		defer mu.Unlock()
		if id.Contract != grant.Contract || id.Writer != grant.Writer || id.WriterEpoch != 7 || id.LeaseToken != token ||
			id.OrderMode != "LIMIT_GTC" || id.ReleaseEpoch != grant.ReleaseEpoch || id.ReleaseRef != grant.ReleaseRef {
			return StandardV2SettlementEndpointResult{}, wallet.ErrInvalid
		}
		raw, _ := json.Marshal(c)
		sha := sha256.Sum256(raw)
		if c.EffectID == "ambiguous-commit" {
			return StandardV2SettlementEndpointResult{}, errors.New("test unsafe diagnostic")
		}
		if c.EffectID == "bad-receipt" {
			return StandardV2SettlementEndpointResult{Receipt: wallet.Receipt{EffectID: c.EffectID, Kind: c.Kind, Symbol: c.Symbol, EvidenceID: c.EvidenceID, Status: "applied", Version: 1}, CommandDigest: "bad", WriterEpoch: 7}, nil
		}
		if saved.EffectID != "" {
			if saved.CommandDigest != hex.EncodeToString(sha[:]) {
				return StandardV2SettlementEndpointResult{}, wallet.ErrConflict
			}
			result := saved
			result.Replayed = true
			return result, nil
		}
		applications++
		saved = StandardV2SettlementEndpointResult{Receipt: wallet.Receipt{EffectID: c.EffectID, Kind: c.Kind, Symbol: c.Symbol, EvidenceID: c.EvidenceID,
			Status: "applied", Version: 1}, CommandDigest: hex.EncodeToString(sha[:]), WriterEpoch: 7}
		return saved, nil
	})
	if err != nil {
		t.Fatal(err)
	}
	pool, certs := standardSettlementTestClients(t, uri, "spiffe://bitdx.test/matcher/other")
	server := httptest.NewUnstartedServer(handler)
	server.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: pool}
	server.StartTLS()
	defer server.Close()
	good := server.Client().Transport.(*http.Transport).Clone()
	good.TLSClientConfig.Certificates = []tls.Certificate{certs[0]}
	defer good.CloseIdleConnections()
	bad := server.Client().Transport.(*http.Transport).Clone()
	bad.TLSClientConfig.Certificates = []tls.Certificate{certs[1]}
	defer bad.CloseIdleConnections()
	cmd := wallet.Command{Version: wallet.Version, Kind: "execute", EffectID: "fill-one", Symbol: grant.Contract, EvidenceID: "proof-1"}
	call := func(transport http.RoundTripper, c wallet.Command, mutate func(*http.Request), rawSuffix string) (int, []byte, error) {
		t.Helper()
		raw, e := json.Marshal(c)
		if e != nil {
			t.Fatal(e)
		}
		req, e := http.NewRequest(http.MethodPost, server.URL+StandardFuturesV2SettlementPath, bytes.NewReader(append(raw, []byte(rawSuffix)...)))
		if e != nil {
			t.Fatal(e)
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Idempotency-Key", c.EffectID)
		req.Header.Set("X-BitDx-Writer", grant.Writer)
		req.Header.Set("X-BitDx-Writer-Epoch", "7")
		req.Header.Set("X-BitDx-Lease-Token", token)
		if mutate != nil {
			mutate(req)
		}
		resp, e := (&http.Client{Transport: transport, Timeout: time.Second}).Do(req)
		if e != nil {
			return 0, nil, e
		}
		defer resp.Body.Close()
		raw, e = io.ReadAll(resp.Body)
		return resp.StatusCode, raw, e
	}
	assert := func(transport http.RoundTripper, c wallet.Command, want int, mutate func(*http.Request), suffix string) []byte {
		t.Helper()
		code, raw, e := call(transport, c, mutate, suffix)
		if e != nil || code != want {
			t.Fatalf("want %d, got %d: %s %v", want, code, raw, e)
		}
		return raw
	}
	if _, _, e := call(server.Client().Transport, cmd, nil, ""); e == nil {
		t.Fatal("missing client certificate passed TLS")
	}
	assert(bad, cmd, 403, nil, "")
	assert(good, cmd, 400, func(r *http.Request) { r.Header.Add("Idempotency-Key", "second") }, "")
	assert(good, cmd, 400, nil, " ")
	assert(good, cmd, 401, func(r *http.Request) { r.Header.Set("Authorization", "Bearer old-engine-secret") }, "")
	unapproved := cmd
	unapproved.Symbol = "ETH-BI2XUSD"
	assert(good, unapproved, 403, nil, "")
	recovery := cmd
	recovery.IncidentID = "pending"
	assert(good, recovery, 400, nil, "")
	ambiguous := cmd
	ambiguous.EffectID = "ambiguous-commit"
	if raw := assert(good, ambiguous, 503, nil, ""); bytes.Contains(raw, []byte("unsafe diagnostic")) {
		t.Fatal("private wallet error disclosed")
	}
	malformed := cmd
	malformed.EffectID = "bad-receipt"
	assert(good, malformed, 503, nil, "")
	for i := 0; i < 2; i++ {
		var result StandardV2SettlementEndpointResult
		raw := assert(good, cmd, 200, nil, "")
		if e := json.Unmarshal(raw, &result); e != nil || result.EffectID != cmd.EffectID || result.WriterEpoch != 7 || len(result.CommandDigest) != 64 || result.Replayed != (i == 1) {
			t.Fatalf("receipt mismatch: %+v %v", result, e)
		}
	}
	changed := cmd
	changed.EvidenceID = "proof-2"
	assert(good, changed, 409, nil, "")
	mu.Lock()
	defer mu.Unlock()
	if applications != 1 {
		t.Fatalf("expected one application: %d", applications)
	}
}
