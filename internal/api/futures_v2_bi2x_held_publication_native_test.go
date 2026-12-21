//go:build darwin || linux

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
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeBI2XHeldPublicationPrivate(t *testing.T) {
	if os.Getenv("BITDX_BI2X_SHARED_NATIVE") != "1" || os.Getenv("BITDX_BI2X_HELD_PUBLICATION_NATIVE") != "1" {
		t.Skip("owned Sydney synthetic BI2X publication")
	}
	root, e := filepath.EvalSymlinks(os.Getenv("DEX_BI2X_SHARED_TEST_DIR"))
	st, se := os.Lstat(root)
	if e != nil || se != nil || !st.IsDir() || st.Mode().Perm() != 0700 || (filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(root), "bitdx-bi2x-shared-native-") {
		t.Fatal("unsafe native publication fixture")
	}
	read := func(name string, out any) {
		path := filepath.Join(root, name)
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0600 || info.Size() > 12<<10 {
			t.Fatal("unsafe synthetic publication proof file")
		}
		raw, err := os.ReadFile(path)
		if err != nil || json.Unmarshal(raw, out) != nil {
			t.Fatal("invalid synthetic publication proof")
		}
	}
	var f struct {
		Phase, Token     string
		Grant            int64
		Pins             repo.BI2XHeldPublicationPins
		WitnessKey       []byte
		Opening, Closing string
		Archive          *struct {
			Ref      string
			Sequence int64
			Digest   string
			Signer   []byte
		}
		Runtime string
	}
	read("bi2x-publication-native.json", &f)
	if len(f.WitnessKey) != ed25519.PrivateKeySize || !bytes.Equal(f.WitnessKey[32:], f.Pins.VerifierKey) || f.Pins.Symbol != repo.BI2XHeldSymbol {
		t.Fatal("invalid synthetic signing fixture")
	}
	safeDSN := func(name, role string) string {
		ds := os.Getenv(name)
		c, e := pgxpool.ParseConfig(ds)
		if e != nil || c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.Database != "bitdx_bi2x_shared_fixture" || c.ConnConfig.User != role ||
			c.ConnConfig.TLSConfig == nil || c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 {
			t.Fatal("unsafe synthetic publication DSN")
		}
		return ds
	}
	ctx, stop := context.WithTimeout(context.Background(), 12*time.Second)
	defer stop()
	a, e := repo.NewBI2XHeldPublicationAuthority(ctx, safeDSN("DEX_BI2X_HELD_PUBLISHER_DSN", repo.BI2XHeldPublicationRole), f.Pins)
	if e != nil {
		t.Fatal(e)
	}
	defer a.Close()
	w, e := repo.NewBI2XHeldPublicationImporter(ctx, safeDSN("DEX_BI2X_HELD_IMPORTER_DSN", repo.BI2XHeldPublicationImporterRole), f.Pins)
	if e != nil {
		t.Fatal(e)
	}
	defer w.Close()
	if a.Check(ctx) != nil || w.Check(ctx) != nil {
		t.Fatal("publication roles were not independently least privileged")
	}
	cert := func(uri string) (nativeSettlementInteropTLS, BI2XHeldPublicationPeer) {
		h := newNativeSettlementInteropTLS(t, uri)
		x, e := x509.ParseCertificate(h.writer.Certificate[0])
		if e != nil {
			t.Fatal(e)
		}
		d := sha256.Sum256(x.RawSubjectPublicKeyInfo)
		return h, BI2XHeldPublicationPeer{uri, hex.EncodeToString(d[:])}
	}
	pm, pi := cert("spiffe://fixture.local/bi2x-held-publisher")
	wm, wi := cert("spiffe://fixture.local/bi2x-held-receipt-witness")
	std := StandardV2PublicationGrant{Contract: f.Pins.Symbol, ClientURI: pi.ClientURI, ReleaseRef: f.Pins.ReleaseRef, ReleaseEpoch: f.Pins.ReleaseEpoch, Destination: f.Pins.Destination}
	if _, e := NewStandardV2PublicationEndpoint([]StandardV2PublicationGrant{std}, a.Dispatch); e == nil {
		t.Fatal("standard publisher accepted BI2X")
	}
	off := f.Pins
	off.HeldOnly = false
	if _, _, e := NewBI2XHeldPublicationEndpoints(off, pi, wi, a.Dispatch, w.Import); e == nil {
		t.Fatal("BI2X publication default was on")
	}
	if _, _, e := NewBI2XHeldPublicationEndpoints(f.Pins, pi, pi, a.Dispatch, w.Import); e == nil {
		t.Fatal("same publisher and witness identity accepted")
	}
	j, r, e := NewBI2XHeldPublicationEndpoints(f.Pins, pi, wi, a.Dispatch, w.Import)
	if e != nil {
		t.Fatal(e)
	}
	m := http.NewServeMux()
	m.Handle(BI2XHeldPublicationPath, j)
	m.Handle(BI2XHeldPublicationImportPath, r)
	var archiveReader *repo.BI2XHeldArchiveReader
	var archivePins repo.BI2XHeldArchivePins
	var observerMaterial nativeSettlementInteropTLS
	if f.Archive != nil {
		archivePins = repo.BI2XHeldArchivePins{Publication: f.Pins, RuntimeDigest: f.Runtime, CheckpointSigner: f.Archive.Signer}
		reader, err := repo.NewBI2XHeldArchiveReader(ctx, safeDSN("DEX_BI2X_HELD_OBSERVER_DSN", repo.BI2XHeldPublicationObserverRole), archivePins)
		if err != nil || reader.Check(ctx) != nil {
			t.Fatal("exact read-only observer SQL role unavailable", err)
		}
		t.Cleanup(reader.Close)
		archiveReader = reader
		om, op := cert("spiffe://fixture.local/bi2x-held-archive-observer")
		observerMaterial = om
		if _, err := NewBI2XHeldArchiveEndpoint(archivePins, pi, pi, wi, reader.Read); err == nil {
			t.Fatal("publisher shared independent observer identity")
		}
		heldOff := archivePins
		heldOff.Publication.HeldOnly = false
		if _, err := NewBI2XHeldArchiveEndpoint(heldOff, op, pi, wi, reader.Read); err == nil {
			t.Fatal("default-off archive observer mounted")
		}
		h, err := NewBI2XHeldArchiveEndpoint(archivePins, op, pi, wi, reader.Read)
		if err != nil {
			t.Fatal(err)
		}
		m.Handle(BI2XHeldPublicationArchivePath, h)
	}
	server := func(tlsFixture nativeSettlementInteropTLS) (*httptest.Server, *http.Client) {
		s := httptest.NewUnstartedServer(m)
		s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: tlsFixture.ca, Certificates: []tls.Certificate{tlsFixture.server}}
		s.StartTLS()
		t.Cleanup(s.Close)
		cl := s.Client()
		cl.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{tlsFixture.writer}
		return s, cl
	}
	ps, pc := server(pm)
	ws, wc := server(wm)
	var osrv *httptest.Server
	var ocl *http.Client
	if archiveReader != nil {
		osrv, ocl = server(observerMaterial)
	}
	send := func(s *httptest.Server, c *http.Client, path string, req any, token string, want int, out any) {
		t.Helper()
		payload, _ := json.Marshal(req)
		q, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+path, bytes.NewReader(payload))
		if e != nil {
			t.Fatal(e)
		}
		q.Header.Set("Content-Type", "application/json")
		if token != "" {
			q.Header.Set(StandardV2PublisherEpochHeader, strconv.FormatInt(f.Grant, 10))
			q.Header.Set(StandardV2PublisherTokenHeader, token)
		}
		a, e := c.Do(q)
		if e != nil {
			t.Fatal(e)
		}
		defer a.Body.Close()
		raw, _ := io.ReadAll(io.LimitReader(a.Body, 40000))
		if a.StatusCode != want {
			t.Fatalf("%s = %d, want %d: %s", path, a.StatusCode, want, raw)
		}
		if out != nil && json.Unmarshal(raw, out) != nil {
			t.Fatal("invalid native publication reply")
		}
	}
	type Proof struct {
		Signed   repo.BI2XHeldSignedDestinationEvidence
		Ack      repo.StandardV2PublicationRequest
		EventHex string
	}
	var proofs []Proof
	exactArchive := func(v repo.BI2XHeldDestinationEvidence) repo.BI2XHeldArchiveRequest {
		return repo.BI2XHeldArchiveRequest{Symbol: v.Stream.Symbol, ReleaseRef: v.Stream.ReleaseRef, ReleaseEpoch: v.Stream.ReleaseEpoch,
			CheckpointRef: f.Archive.Ref, CheckpointSequence: f.Archive.Sequence, SnapshotDigest: f.Archive.Digest,
			Destination: v.Destination, ClusterID: v.Location.ClusterID, Topic: v.Location.Topic, DispatchNo: v.DispatchNo, EffectID: v.EffectID, EventDigest: v.EventDigest}
	}
	checkArchive := func(v repo.BI2XHeldDestinationEvidence, eventHex string) {
		t.Helper()
		if archiveReader == nil {
			return
		}
		lookup := exactArchive(v)
		var got repo.BI2XHeldArchiveReply
		send(osrv, ocl, BI2XHeldPublicationArchivePath, lookup, "", 200, &got)
		if got != (repo.BI2XHeldArchiveReply{DispatchNo: v.DispatchNo, EffectID: v.EffectID, EventDigest: v.EventDigest, EventHex: eventHex}) {
			t.Fatal("observer did not receive exact canonical committed event bytes")
		}
		if f.Phase != "warm" {
			return
		}
		send(ps, pc, BI2XHeldPublicationArchivePath, lookup, "", 401, nil)
		send(ws, wc, BI2XHeldPublicationArchivePath, lookup, "", 401, nil)
		send(osrv, ocl, BI2XHeldPublicationArchivePath, lookup, f.Token, 401, nil)
		wrong := lookup
		wrong.Symbol = "BTC-BI2XUSD"
		send(osrv, ocl, BI2XHeldPublicationArchivePath, wrong, "", 403, nil)
		wrong = lookup
		wrong.Topic = "bitdx-v2-execution-bi2x-not-approved"
		send(osrv, ocl, BI2XHeldPublicationArchivePath, wrong, "", 403, nil)
		wrong = lookup
		wrong.CheckpointRef = "fixture-bi2x-preclose-checkpoint"
		wrong.CheckpointSequence--
		send(osrv, ocl, BI2XHeldPublicationArchivePath, wrong, "", 409, nil)
		wrong = lookup
		wrong.SnapshotDigest = strings.Repeat("f", 64)
		send(osrv, ocl, BI2XHeldPublicationArchivePath, wrong, "", 409, nil)
		wrong = lookup
		wrong.DispatchNo++
		send(osrv, ocl, BI2XHeldPublicationArchivePath, wrong, "", 409, nil)
		wrong = lookup
		wrong.EventDigest = strings.Repeat("f", 64)
		send(osrv, ocl, BI2XHeldPublicationArchivePath, wrong, "", 409, nil)
		pub, _, err := ed25519.GenerateKey(rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		pins := archivePins
		pins.CheckpointSigner = pub
		unpinned, err := repo.NewBI2XHeldArchiveReader(ctx, safeDSN("DEX_BI2X_HELD_OBSERVER_DSN", repo.BI2XHeldPublicationObserverRole), pins)
		if err != nil {
			t.Fatal(err)
		}
		defer unpinned.Close()
		if _, err := unpinned.Read(ctx, lookup); !errors.Is(err, repo.ErrStandardV2WriteConflict) {
			t.Fatal("wrong checkpoint key did not fail closed", err)
		}
	}
	get := repo.StandardV2PublicationRequest{Operation: "read", Symbol: f.Pins.Symbol}
	if f.Phase == "revoked" {
		send(ps, pc, BI2XHeldPublicationPath, get, f.Token, 409, nil)
		if archiveReader != nil {
			read("bi2x-publication-fixture-replay.json", &proofs)
			if len(proofs) != 2 {
				t.Fatal("missing synthetic revoked archive reference")
			}
			send(osrv, ocl, BI2XHeldPublicationArchivePath, exactArchive(proofs[0].Signed.Evidence), "", 409, nil)
		}
		return
	}
	send(ps, pc, StandardFuturesV2PublicationPath, get, f.Token, 404, nil)
	send(ws, wc, BI2XHeldPublicationPath, get, f.Token, 401, nil)
	send(ps, pc, BI2XHeldPublicationPath, get, "fixture-not-the-independent-publisher-token", 409, nil)
	foreign := get
	foreign.Symbol = "BTC-BI2XUSD"
	send(ps, pc, BI2XHeldPublicationPath, foreign, f.Token, 403, nil)
	sig := func(v repo.BI2XHeldDestinationEvidence) repo.BI2XHeldSignedDestinationEvidence {
		raw, _ := json.Marshal(v)
		return repo.BI2XHeldSignedDestinationEvidence{Evidence: v, Signature: ed25519.Sign(f.WitnessKey, append([]byte("BITDX_FUTURES_V2_KAFKA_DESTINATION_RECEIPT_V1\n"), raw...))}
	}
	for i, want := range []string{f.Opening, f.Closing} {
		if f.Phase == "cold" {
			break
		}
		var got repo.StandardV2PublicationReply
		send(ps, pc, BI2XHeldPublicationPath, get, f.Token, 200, &got)
		no := int64(i + 1)
		if got.Cursor == nil || *got.Cursor != no-1 || got.DispatchNo != no || got.EffectID != want {
			t.Fatal("publication cursor changed order")
		}
		exact, _ := hex.DecodeString(got.EventHex)
		var v struct{ Kind, Symbol, TradeID string }
		if json.Unmarshal(exact, &v) != nil || v.Symbol != f.Pins.Symbol || v.TradeID == "" || v.Kind != []string{"owned-opening-receipt", "owned-closing-receipt"}[i] {
			t.Fatal("native opening/close provenance invalid")
		}
		ev := repo.BI2XHeldDestinationEvidence{Version: 1, Stream: repo.BI2XHeldPublicationStream{Symbol: f.Pins.Symbol, ReleaseRef: f.Pins.ReleaseRef, ReleaseEpoch: f.Pins.ReleaseEpoch},
			EffectID: want, Destination: f.Pins.Destination, EventDigest: got.EventDigest, DispatchNo: no, Verifier: f.Pins.Verifier,
			Location: repo.BI2XHeldBrokerLocation{ClusterID: f.Pins.ClusterID, Topic: f.Pins.Topic, Partition: 0, Offset: no + 100}}
		checkArchive(ev, got.EventHex)
		signed := sig(ev)
		pending := repo.StandardV2PublicationRequest{Operation: "ack", Symbol: f.Pins.Symbol, DispatchNo: no, EffectID: want,
			EventDigest: got.EventDigest, DestinationReceiptRef: "kafka-receipt-not-witnessed", AttestationDigest: strings.Repeat("a", 64)}
		send(ps, pc, BI2XHeldPublicationPath, pending, f.Token, 409, nil)
		send(ps, pc, BI2XHeldPublicationImportPath, signed, "", 401, nil)
		bad := sig(ev)
		bad.Signature[0] ^= 1
		send(ws, wc, BI2XHeldPublicationImportPath, bad, "", 409, nil)
		badLocator := ev
		badLocator.Location.Topic = "bitdx-v2-execution-bi2x-not-approved"
		send(ws, wc, BI2XHeldPublicationImportPath, sig(badLocator), "", 400, nil)
		badOffset := ev
		badOffset.DispatchNo += 5
		send(ws, wc, BI2XHeldPublicationImportPath, sig(badOffset), "", 409, nil)
		wrongHash := ev
		wrongHash.EventDigest = strings.Repeat("f", 64)
		send(ws, wc, BI2XHeldPublicationImportPath, sig(wrongHash), "", 409, nil)
		var witness repo.BI2XHeldPublicationAttestation
		send(ws, wc, BI2XHeldPublicationImportPath, signed, "", 200, &witness)
		if witness.DestinationReceiptRef == "" || witness.AttestationDigest == "" {
			t.Fatal("witness was not durably confirmed")
		}
		changed := ev
		changed.Location.Offset++
		send(ws, wc, BI2XHeldPublicationImportPath, sig(changed), "", 409, nil)
		pending.DestinationReceiptRef, pending.AttestationDigest = witness.DestinationReceiptRef, witness.AttestationDigest
		var sealed repo.StandardV2PublicationReply
		send(ps, pc, BI2XHeldPublicationPath, pending, f.Token, 200, &sealed)
		if sealed.Replayed == nil || *sealed.Replayed || sealed.DispatchNo != no {
			t.Fatal("first acknowledgement must advance exactly once")
		}
		proofs = append(proofs, Proof{signed, pending, got.EventHex})
	}
	if f.Phase == "warm" {
		raw, _ := json.Marshal(proofs)
		if os.WriteFile(filepath.Join(root, "bi2x-publication-fixture-replay.json"), raw, 0600) != nil {
			t.Fatal("fixture persistence unavailable")
		}
	} else {
		if f.Phase != "cold" {
			t.Fatal("unrecognized proof phase")
		}
		read("bi2x-publication-fixture-replay.json", &proofs)
		if len(proofs) != 2 {
			t.Fatal("missing original two synthetic receipts")
		}
		for i, p := range proofs {
			checkArchive(p.Signed.Evidence, p.EventHex)
			var got repo.BI2XHeldPublicationAttestation
			send(ws, wc, BI2XHeldPublicationImportPath, p.Signed, "", 200, &got)
			if got.DestinationReceiptRef != p.Ack.DestinationReceiptRef || got.AttestationDigest != p.Ack.AttestationDigest {
				t.Fatal("changed cold witness")
			}
			var out repo.StandardV2PublicationReply
			send(ps, pc, BI2XHeldPublicationPath, p.Ack, f.Token, 200, &out)
			if out.Replayed == nil || !*out.Replayed || out.DispatchNo != int64(i+1) {
				t.Fatal("cold acknowledgement not original")
			}
		}
	}
	var tail repo.StandardV2PublicationReply
	send(ps, pc, BI2XHeldPublicationPath, get, f.Token, 200, &tail)
	if tail.Cursor == nil || *tail.Cursor != 2 || tail.DispatchNo != 0 {
		t.Fatal("published stream did not stop at contiguous cursor")
	}
	t.Log("private publisher and independently pinned witness held BI2X native publication boundary passed")
	if archiveReader != nil {
		t.Log("independent BI2X archive answered only exact immutable opening and closing under latest signed checkpoint; stale, cross-role and wrong event denial passed")
	}
}
