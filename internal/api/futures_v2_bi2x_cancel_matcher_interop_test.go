//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
)

// This adapter exists only in the native test binary. The two listeners use
// separately generated CAs and leaf identities. The external binary is a
// matcher test probe from an owned temp directory, never a deployed matcher.
func runNativeBI2XCancelMatcher(t *testing.T, ctx context.Context, root string, id repo.StandardV2WriteIdentity, cancelFrame repo.StandardFuturesV2CancelInput, cancelOrigin string, cancelMat nativeSettlementInteropTLS, cold bool) bool {
	t.Helper()
	probe := os.Getenv("BITDX_BI2X_HELD_CANCEL_MATCHER_PROBE")
	if probe == "" {
		return false
	}
	path, e := filepath.EvalSymlinks(probe)
	fi, pe := os.Lstat(path)
	dir := filepath.Dir(path)
	di, de := os.Lstat(dir)
	if e != nil || pe != nil || de != nil || !fi.Mode().IsRegular() || fi.Mode().Perm() != 0700 || !di.IsDir() || di.Mode().Perm() != 0700 ||
		filepath.Base(path) != "matcher-bi2x-cancel-probe" || (filepath.Dir(dir) != "/tmp" && filepath.Dir(dir) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(dir), "bitdx-v2-match-probe-") {
		t.Fatal("matcher BI2X cancel probe not an owned temporary executable")
	}
	recoveryFile := filepath.Join(root, "bi2x-shared-probe-evidence.json")
	fr, e := os.Lstat(recoveryFile)
	if e != nil || !fr.Mode().IsRegular() || fr.Mode().Perm() != 0600 || fr.Size() > 1<<20 {
		t.Fatal("unsafe recovery fixture envelope")
	}
	raw, e := os.ReadFile(recoveryFile)
	var f struct {
		Phase    string
		Pins     repo.BI2XHeldRecoveryPins
		ID       repo.StandardV2WriteIdentity
		Req      repo.StandardV2RecoveryRequest
		Snapshot []byte
	}
	if e != nil || json.Unmarshal(raw, &f) != nil || f.ID != id || f.Req.Symbol != id.Symbol ||
		(!cold && (f.Phase != "postopening" || f.Req.MinimumSequence != 2)) ||
		(cold && (f.Phase != "postcancel" || f.Req.MinimumSequence != 3)) {
		t.Fatal("matcher fixture supplied stale recovery epoch")
	}
	r, e := repo.NewBI2XHeldRecovery(ctx, os.Getenv("DEX_BI2X_SHARED_READER_DSN"), id.ReleaseRef, id.ReleaseEpoch, f.Pins)
	if e != nil {
		t.Fatal(e)
	}
	defer r.Close()
	const uri = "spiffe://fixture.local/shared-held-bi2x-writer"
	recMat := newNativeSettlementInteropTLS(t, uri)
	h, e := NewBI2XHeldRecoveryEndpoint(StandardV2SettlementEndpointGrant{Contract: id.Symbol, Writer: id.WriterID, ClientURI: uri, ReleaseRef: id.ReleaseRef, ReleaseEpoch: id.ReleaseEpoch}, true, r.Read)
	if e != nil {
		t.Fatal(e)
	}
	s := httptest.NewUnstartedServer(h)
	s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: recMat.ca, Certificates: []tls.Certificate{recMat.server}}
	s.StartTLS()
	defer s.Close()
	get := s.Client()
	get.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{recMat.writer}
	wire, _ := json.Marshal(f.Req)
	q, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+BI2XHeldRecoveryPath, bytes.NewReader(wire))
	if e != nil {
		t.Fatal(e)
	}
	q.Header.Set("Content-Type", "application/json")
	q.Header.Set("X-BitDx-Writer", id.WriterID)
	q.Header.Set("X-BitDx-Writer-Epoch", strconv.FormatInt(id.Generation, 10))
	q.Header.Set("X-BitDx-Lease-Token", id.LeaseToken)
	resp, e := get.Do(q)
	if e != nil {
		t.Fatal(e)
	}
	defer resp.Body.Close()
	var proof repo.StandardV2RecoveryReply
	var manifest repo.RecoveryManifest
	if resp.StatusCode != 200 || json.NewDecoder(resp.Body).Decode(&proof) != nil || !bytes.Equal(proof.Snapshot, f.Snapshot) ||
		json.Unmarshal(proof.Manifest, &manifest) != nil || manifest.CheckpointRef != f.Req.CheckpointRef {
		t.Fatal("independent native recovery evidence unavailable for matcher")
	}
	tmp, e := os.MkdirTemp("/tmp", "bitdx-v2-wallet-interop-")
	if e != nil {
		t.Fatal(e)
	}
	defer os.RemoveAll(tmp)
	tmp, e = filepath.EvalSymlinks(tmp)
	if e != nil || (filepath.Dir(tmp) != "/tmp" && filepath.Dir(tmp) != "/private/tmp") {
		t.Fatal("matcher fixture temporary root not exact")
	}
	write := func(name string, value []byte) {
		t.Helper()
		if e := os.WriteFile(filepath.Join(tmp, name), value, 0600); e != nil {
			t.Fatal(e)
		}
	}
	cert := func(prefix string, m nativeSettlementInteropTLS) {
		t.Helper()
		write(prefix+"-ca.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: m.caDER}))
		write(prefix+"-cert.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: m.writer.Certificate[0]}))
		write(prefix+"-key.pem", pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: m.writerPK}))
	}
	digest := func(m nativeSettlementInteropTLS) string {
		t.Helper()
		cert, e := x509.ParseCertificate(m.server.Certificate[0])
		if e != nil {
			t.Fatal(e)
		}
		h := sha256.Sum256(cert.RawSubjectPublicKeyInfo)
		return hex.EncodeToString(h[:])
	}
	cert("recovery", recMat)
	cert("cancel", cancelMat)
	write("marker", []byte("BITDX_BI2X_CANCEL_MATCHER_V1\n"))
	phase := "warm"
	if cold {
		phase = "cold"
	}
	inputs, e := json.Marshal(map[string]any{
		"phase": phase, "recoveryOrigin": s.URL, "cancelOrigin": cancelOrigin, "recoverySPKI": digest(recMat), "cancelSPKI": digest(cancelMat),
		"release": id.ReleaseRef, "writer": id.WriterID, "token": id.LeaseToken, "checkpoint": manifest.CheckpointRef, "approval": manifest.ApprovalRef,
		"snapshotDigest": manifest.SnapshotSHA256, "signer": []byte(f.Pins.SignerKey), "releaseEpoch": id.ReleaseEpoch, "generation": id.Generation,
		"sequence": proof.Sequence, "loseExecuteReply": !cold && os.Getenv("BITDX_BI2X_HELD_CANCEL_PROBE_LOSE_REPLY") == "1", "input": cancelFrame,
	})
	if e != nil {
		t.Fatal(e)
	}
	write("inputs.json", inputs)
	run := exec.CommandContext(ctx, path, "-test.run", "^TestNativeBI2XHeldCancelUsesDedicatedWallet$", "-test.v")
	run.Env = []string{"BITDX_BI2X_HELD_CANCEL_PROBE_DIR=" + tmp}
	var out bytes.Buffer
	run.Stdout = &out
	run.Stderr = &out
	if e := run.Start(); e != nil {
		t.Fatal(e)
	}
	finished := make(chan error, 1)
	go func() { finished <- run.Wait() }()
	done := false
	defer func() {
		if !done {
			_ = run.Process.Kill()
			<-finished
		}
	}()
	if !cold {
		// This is a fixture-only signal, not a request or approval input.
		// The wallet owner has independently precomputed the exact consent.
		await := func(path, expected string) {
			t.Helper()
			timer := time.NewTicker(15 * time.Millisecond)
			defer timer.Stop()
			for {
				if info, e := os.Lstat(path); e == nil {
					if !info.Mode().IsRegular() || info.Mode().Perm() != 0600 {
						t.Fatal("invalid native rendezvous marker")
					}
					data, e := os.ReadFile(path)
					if e != nil || string(data) != expected {
						t.Fatal("invalid native rendezvous payload")
					}
					return
				} else if !errors.Is(e, os.ErrNotExist) {
					t.Fatal(e)
				}
				select {
				case e := <-finished:
					done = true
					t.Fatalf("matcher left before native fixture handoff: %v %s", e, out.Bytes())
				case <-ctx.Done():
					t.Fatal("timed out waiting for independent native cancel fixture")
				case <-timer.C:
				}
			}
		}
		await(filepath.Join(tmp, "matcher-recovered"), "BI2X_MATCHER_RECOVERED_V1\n")
		if e := os.WriteFile(filepath.Join(root, "fixture-matcher-recovered"), []byte("BI2X_MATCHER_RECOVERED_V1\n"), 0600); e != nil {
			t.Fatal(e)
		}
		await(filepath.Join(root, "fixture-cancel-approved"), "BI2X_CANCEL_APPROVED_V1\n")
		write("cancel-approved", []byte("BI2X_CANCEL_APPROVED_V1\n"))
	}
	e = <-finished
	done = true
	if e != nil {
		t.Fatalf("actual BI2X matcher held cancel %s: %v %s", phase, e, out.Bytes())
	} else {
		t.Logf("%s", out.Bytes())
	}
	return true
}
