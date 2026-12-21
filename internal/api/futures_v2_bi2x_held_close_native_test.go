//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeBI2XSharedHeldPrivateClose(t *testing.T) {
	if os.Getenv("BITDX_BI2X_SHARED_NATIVE") != "1" || os.Getenv("BITDX_BI2X_HELD_CLOSE_NATIVE") != "1" {
		t.Skip("owned shared-ledger BI2X private paired close")
	}
	root, e := filepath.EvalSymlinks(os.Getenv("DEX_BI2X_SHARED_TEST_DIR"))
	fi, fe := os.Lstat(root)
	if e != nil || fe != nil || !fi.IsDir() || fi.Mode().Perm() != 0700 || (filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(root), "bitdx-bi2x-shared-native-") {
		t.Fatal("unsafe fixture root")
	}
	path := filepath.Join(root, "bi2x-shared-close-evidence.json")
	fi, e = os.Lstat(path)
	if e != nil || !fi.Mode().IsRegular() || fi.Mode().Perm() != 0600 || fi.Size() > 48<<10 {
		t.Fatal("unsafe paired close fixture")
	}
	raw, e := os.ReadFile(path)
	var f struct {
		Phase   string
		ID      repo.StandardV2WriteIdentity
		Pins    repo.BI2XHeldClosePins
		Signer  []byte
		Prepare repo.StandardV2ClosePrepareRequest
		Confirm repo.StandardV2CloseConfirmRequest
		Command w.Command
	}
	if e != nil || json.Unmarshal(raw, &f) != nil || f.ID.Symbol != repo.BI2XHeldSymbol || f.Confirm.Symbol != f.ID.Symbol ||
		(f.Phase != "warm" && f.Phase != "cold" && f.Phase != "underfunded") {
		t.Fatal("invalid isolated close fixture")
	}
	ctx, stop := context.WithTimeout(context.Background(), 15*time.Second)
	defer stop()
	const uri = "spiffe://fixture.local/shared-held-bi2x-close-writer"
	g := StandardV2SettlementEndpointGrant{Contract: f.ID.Symbol, Writer: f.ID.WriterID, ClientURI: uri, ReleaseRef: f.ID.ReleaseRef, ReleaseEpoch: f.ID.ReleaseEpoch}
	scope := repo.StandardV2WriteScope{ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract}
	var a StandardV2CloseActions
	for _, c := range []struct{ mode, env, role string }{
		{"prepare", "DEX_BI2X_CLOSE_PREPARE_DSN", repo.BI2XHeldClosePrepareRole},
		{"execute", "DEX_BI2X_CLOSE_EXECUTE_DSN", repo.BI2XHeldCloseExecuteRole},
		{"confirm", "DEX_BI2X_CLOSE_CONFIRM_DSN", repo.BI2XHeldCloseConfirmRole},
	} {
		dsn := os.Getenv(c.env)
		pg, e := pgxpool.ParseConfig(dsn)
		if e != nil || pg.ConnConfig.Host != "127.0.0.1" || pg.ConnConfig.Database != "bitdx_bi2x_shared_fixture" ||
			pg.ConnConfig.User != c.role || pg.ConnConfig.TLSConfig == nil || pg.ConnConfig.TLSConfig.InsecureSkipVerify {
			t.Fatal("unsafe native paired close role")
		}
		r, e := repo.NewBI2XHeldApprovedCloseAuthority(ctx, dsn, scope, c.mode, f.Pins, ed25519.PublicKey(f.Signer))
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(r.Close)
		if e = r.Check(ctx); e != nil {
			t.Fatal("independent paired close role denied", e)
		}
		switch c.mode {
		case "prepare":
			a.Prepare = r.Prepare
		case "execute":
			a.Execute = r.Execute
		case "confirm":
			a.Confirm = r.Confirm
		}
	}
	if _, e := NewStandardV2OwnedCloseEndpoints([]StandardV2SettlementEndpointGrant{g}, a); e == nil {
		t.Fatal("stock paired-close path leaked BI2X")
	}
	if _, e := NewBI2XHeldOwnedCloseEndpoints(g, false, a); e == nil {
		t.Fatal("BI2X paired close enabled by default")
	}
	h, e := NewBI2XHeldOwnedCloseEndpoints(g, true, a)
	if e != nil {
		t.Fatal(e)
	}
	mat := newNativeSettlementInteropTLS(t, uri)
	s := httptest.NewUnstartedServer(h)
	s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: mat.ca, Certificates: []tls.Certificate{mat.server}}
	s.StartTLS()
	defer s.Close()
	client := s.Client()
	client.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{mat.writer}
	call := func(path string, gen int64, req any, want int, out any) {
		t.Helper()
		raw, _ := json.Marshal(req)
		h, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+path, bytes.NewReader(raw))
		if e != nil {
			t.Fatal(e)
		}
		h.Header.Set("Content-Type", "application/json")
		h.Header.Set("X-BitDx-Writer", f.ID.WriterID)
		h.Header.Set("X-BitDx-Writer-Epoch", strconv.FormatInt(gen, 10))
		h.Header.Set("X-BitDx-Lease-Token", f.ID.LeaseToken)
		resp, e := client.Do(h)
		if e != nil {
			t.Fatal(e)
		}
		defer resp.Body.Close()
		if resp.StatusCode != want {
			t.Fatalf("held close %s got %d want %d", path, resp.StatusCode, want)
		}
		if out != nil && json.NewDecoder(resp.Body).Decode(out) != nil {
			t.Fatal("invalid native close response")
		}
	}
	gen := f.ID.Generation
	call(StandardV2OwnedCloseConfirmPath, gen, f.Confirm, 404, nil)
	call(BI2XHeldCloseConfirmPath, gen-1, f.Confirm, 400, nil)
	call(BI2XHeldCloseConfirmPath, gen+1, f.Confirm, 409, nil)
	foreign := f.Confirm
	foreign.Symbol = "BTC-BI2XUSD"
	call(BI2XHeldCloseConfirmPath, gen, foreign, 403, nil)
	var checked repo.StandardV2CloseConfirmReply
	call(BI2XHeldCloseConfirmPath, gen, f.Confirm, 200, &checked)
	if f.Phase == "cold" {
		if checked.State != "committed" || checked.EffectID != f.Confirm.EffectID || checked.EvidenceID != f.Command.EvidenceID {
			t.Fatal("cold close lost original immutable receipt")
		}
		runNativeBI2XCloseMatcher(t, ctx, root, f.Phase, f.ID, f.Pins, s.URL, mat, f.Prepare, f.Signer)
		var replay repo.StandardV2CloseExecuteReply
		call(BI2XHeldCloseExecutePath, gen, f.Command, 200, &replay)
		if !replay.Receipt.Replayed || replay.Receipt.EffectID != f.Confirm.EffectID {
			t.Fatal("cold close would debit again")
		}
		t.Log("private mTLS BI2X paired close returned original cold receipt")
		return
	}
	if checked.State != "absent" || checked.EffectID != f.Confirm.EffectID {
		t.Fatal("close candidate did not start on independently confirmed absence")
	}
	if runNativeBI2XCloseMatcher(t, ctx, root, f.Phase, f.ID, f.Pins, s.URL, mat, f.Prepare, f.Signer) {
		if f.Phase == "underfunded" {
			call(BI2XHeldCloseConfirmPath, gen, f.Confirm, 409, nil)
		} else {
			call(BI2XHeldCloseConfirmPath, gen, f.Confirm, 200, &checked)
			if checked.State != "committed" || checked.EffectID != f.Confirm.EffectID || checked.TradeID == "" || checked.ExecutedAt == "" {
				t.Fatal("matcher completion did not reach an independently confirmed canonical receipt")
			}
		}
		return
	}
	// Test-only interop can substitute the actual matcher caller here.
	var p repo.StandardV2ClosePrepareReply
	call(BI2XHeldClosePreparePath, gen, f.Prepare, 200, &p)
	if p.EffectID != f.Confirm.EffectID || p.CandidateDigest != f.Prepare.CandidateDigest || p.EvidenceID != "approved-close-"+p.CandidateDigest {
		t.Fatal("prepared BI2X close/effect mismatch")
	}
	call(BI2XHeldCloseConfirmPath, gen, f.Confirm, 409, nil)
	cmd := w.Command{Version: 2, Kind: "execute", Symbol: f.ID.Symbol, EffectID: p.EffectID, EvidenceID: p.EvidenceID}
	if f.Phase == "underfunded" {
		call(BI2XHeldCloseExecutePath, gen, cmd, 409, nil)
		call(BI2XHeldCloseConfirmPath, gen, f.Confirm, 409, nil)
		t.Log("private mTLS BI2X paired close held exact underfunded effect")
		return
	}
	var first repo.StandardV2CloseExecuteReply
	call(BI2XHeldCloseExecutePath, gen, cmd, 200, &first)
	call(BI2XHeldCloseConfirmPath, gen, f.Confirm, 200, &checked)
	if first.Receipt.Replayed || first.Receipt.EffectID != p.EffectID || checked.State != "committed" || checked.TradeID != p.TradeID || checked.EvidenceID != p.EvidenceID {
		t.Fatal("first exact BI2X close did not settle once")
	}
	t.Log("private mTLS BI2X paired close committed exact funded pair")
}
