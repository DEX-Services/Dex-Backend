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
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/dex/dex-backend/internal/repo"
)

func runNativeBI2XCloseMatcher(t *testing.T, ctx context.Context, root, phase string, id repo.StandardV2WriteIdentity,
	pins repo.BI2XHeldClosePins, closeOrigin string, closeMat nativeSettlementInteropTLS, pair repo.StandardV2ClosePrepareRequest, pairKey []byte) bool {
	t.Helper()
	probe := os.Getenv("BITDX_BI2X_HELD_CLOSE_MATCHER_PROBE")
	if probe == "" {
		return false
	}
	path, e := filepath.EvalSymlinks(probe)
	fi, pe := os.Lstat(path)
	dir := filepath.Dir(path)
	di, de := os.Lstat(dir)
	if e != nil || pe != nil || de != nil || !fi.Mode().IsRegular() || fi.Mode().Perm() != 0700 || !di.IsDir() || di.Mode().Perm() != 0700 ||
		filepath.Base(path) != "matcher-bi2x-close-probe" || (filepath.Dir(dir) != "/tmp" && filepath.Dir(dir) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(dir), "bitdx-v2-match-probe-") {
		t.Fatal("not an owned private BI2X close matcher probe")
	}
	tmp, e := os.MkdirTemp("/tmp", "bitdx-v2-wallet-interop-")
	if e != nil {
		t.Fatal(e)
	}
	defer os.RemoveAll(tmp)
	tmp, e = filepath.EvalSymlinks(tmp)
	if e != nil || (filepath.Dir(tmp) != "/tmp" && filepath.Dir(tmp) != "/private/tmp") {
		t.Fatal("unsafe resolved probe dir")
	}
	write := func(dir, name string, data []byte) {
		t.Helper()
		if e := os.WriteFile(filepath.Join(dir, name), data, 0600); e != nil {
			t.Fatal(e)
		}
	}
	read := func(dir, name string, limit int64) []byte {
		t.Helper()
		path := filepath.Join(dir, name)
		fi, e := os.Lstat(path)
		if e != nil || !fi.Mode().IsRegular() || fi.Mode().Perm() != 0600 || fi.Size() < 1 || fi.Size() > limit {
			t.Fatal("unsafe owned close fixture", name)
		}
		data, e := os.ReadFile(path)
		if e != nil {
			t.Fatal(e)
		}
		return data
	}
	cert := func(prefix string, m nativeSettlementInteropTLS) string {
		t.Helper()
		write(tmp, prefix+"-ca.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: m.caDER}))
		write(tmp, prefix+"-cert.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: m.writer.Certificate[0]}))
		write(tmp, prefix+"-key.pem", pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: m.writerPK}))
		parsed, e := x509.ParseCertificate(m.server.Certificate[0])
		if e != nil {
			t.Fatal(e)
		}
		h := sha256.Sum256(parsed.RawSubjectPublicKeyInfo)
		return hex.EncodeToString(h[:])
	}
	args := map[string]any{
		"phase": phase, "closeOrigin": closeOrigin, "closeSPKI": cert("close", closeMat),
		"release": id.ReleaseRef, "writer": id.WriterID, "token": id.LeaseToken, "checkpoint": pins.CheckpointRef,
		"releaseEpoch": id.ReleaseEpoch, "generation": id.Generation, "pairSigner": pairKey,
		"signedPair": struct {
			Approval  json.RawMessage
			Signature []byte
		}{pair.Approval, pair.ApprovalSignature},
	}
	if phase == "cold" {
		write(tmp, "matcher-close-proof.json", read(root, "matcher-close-proof.json", 8192))
	} else {
		raw := read(root, "bi2x-shared-probe-evidence.json", 1<<20)
		var f struct {
			Phase    string
			Pins     repo.BI2XHeldRecoveryPins
			ID       repo.StandardV2WriteIdentity
			Req      repo.StandardV2RecoveryRequest
			Snapshot []byte
		}
		if json.Unmarshal(raw, &f) != nil || f.ID != id || f.Req.Symbol != id.Symbol || f.Req.CheckpointRef != pins.CheckpointRef ||
			(phase == "warm" && (f.Phase != "preclose" || f.Req.MinimumSequence != 4)) ||
			(phase == "underfunded" && (f.Phase != "postclose" || f.Req.MinimumSequence != 5)) {
			t.Fatal("unmatched native recovery evidence for close probe")
		}
		r, e := repo.NewBI2XHeldRecovery(ctx, os.Getenv("DEX_BI2X_SHARED_READER_DSN"), id.ReleaseRef, id.ReleaseEpoch, f.Pins)
		if e != nil {
			t.Fatal(e)
		}
		defer r.Close()
		const uri = "spiffe://fixture.local/shared-held-bi2x-writer"
		mat := newNativeSettlementInteropTLS(t, uri)
		h, e := NewBI2XHeldRecoveryEndpoint(StandardV2SettlementEndpointGrant{Contract: id.Symbol, Writer: id.WriterID, ClientURI: uri, ReleaseRef: id.ReleaseRef, ReleaseEpoch: id.ReleaseEpoch}, true, r.Read)
		if e != nil {
			t.Fatal(e)
		}
		s := httptest.NewUnstartedServer(h)
		s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: mat.ca, Certificates: []tls.Certificate{mat.server}}
		s.StartTLS()
		defer s.Close()
		client := s.Client()
		client.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{mat.writer}
		wire, _ := json.Marshal(f.Req)
		q, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+BI2XHeldRecoveryPath, bytes.NewReader(wire))
		if e != nil {
			t.Fatal(e)
		}
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("X-BitDx-Writer", id.WriterID)
		q.Header.Set("X-BitDx-Writer-Epoch", strconv.FormatInt(id.Generation, 10))
		q.Header.Set("X-BitDx-Lease-Token", id.LeaseToken)
		resp, e := client.Do(q)
		if e != nil {
			t.Fatal(e)
		}
		defer resp.Body.Close()
		var proof repo.StandardV2RecoveryReply
		var manifest repo.RecoveryManifest
		if resp.StatusCode != 200 || json.NewDecoder(resp.Body).Decode(&proof) != nil || !bytes.Equal(proof.Snapshot, f.Snapshot) ||
			json.Unmarshal(proof.Manifest, &manifest) != nil || manifest.CheckpointRef != pins.CheckpointRef {
			t.Fatal("independent native recovery evidence unavailable to close matcher")
		}
		args["recoveryOrigin"] = s.URL
		args["recoverySPKI"] = cert("recovery", mat)
		args["approval"] = manifest.ApprovalRef
		args["snapshotDigest"] = manifest.SnapshotSHA256
		args["signer"] = []byte(f.Pins.SignerKey)
		args["sequence"] = proof.Sequence
	}
	wire, e := json.Marshal(args)
	if e != nil {
		t.Fatal(e)
	}
	write(tmp, "marker", []byte("BITDX_BI2X_CLOSE_MATCHER_V1\n"))
	write(tmp, "inputs.json", wire)
	cmd := exec.CommandContext(ctx, path, "-test.run", "^TestNativeBI2XHeldCloseUsesDedicatedWallet$", "-test.v")
	cmd.Env = []string{"BITDX_BI2X_HELD_CLOSE_PROBE_DIR=" + tmp}
	if out, e := cmd.CombinedOutput(); e != nil {
		t.Fatalf("actual native matcher held close %s: %v %s", phase, e, out)
	} else {
		t.Logf("%s", out)
	}
	switch phase {
	case "warm":
		write(root, "matcher-close-proof.json", read(tmp, "matcher-close-proof.json", 8192))
	case "cold":
		if !bytes.Equal(read(root, "matcher-close-proof.json", 8192), read(tmp, "matcher-close-proof.json", 8192)) {
			t.Fatal("matcher close cold replay returned different immutable trade/receipt proof")
		}
	case "underfunded":
		if _, e := os.Lstat(filepath.Join(tmp, "matcher-close-proof.json")); !os.IsNotExist(e) {
			t.Fatal("underfunded matcher produced terminal close proof")
		}
	default:
		t.Fatal("unexpected matcher close phase")
	}
	return true
}
