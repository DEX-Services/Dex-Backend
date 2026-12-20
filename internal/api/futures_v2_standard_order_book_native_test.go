//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	nativeBookSymbol    = "BTC-BI2XUSD"
	nativeBookRelease   = "fixture-release-write-v1"
	nativeBookWriter    = "wallet-fixture-writer-a"
	nativeBookWriterURI = "spiffe://fixture.local/wallet-fixture-writer-a"
	nativeBookLease     = "synthetic-wallet-lease-a-0123456789abcdef0123456789"
)

type nativeBookProof struct {
	Trade struct {
		ID, Symbol, Market, MakerOrderID, TakerOrderID, MakerSide, Price, Quantity string
		ExecutedAt                                                                 time.Time
	} `json:"trade"`
	Buyer, Seller string
	Command       wallet.Command
}

func nativeBookOwned(fi os.FileInfo) bool {
	st, ok := fi.Sys().(*syscall.Stat_t)
	return ok && int(st.Uid) == os.Getuid()
}

func nativeBookProofFor(dir, which string, body []byte) (nativeBookProof, int64, error) {
	var f nativeBookProof
	path := filepath.Join(dir, which+".json")
	fi, e := os.Lstat(path)
	if e != nil {
		return f, 0, e
	}
	if !fi.Mode().IsRegular() || !nativeBookOwned(fi) || fi.Mode().Perm() != 0600 || fi.Size() > 8192 {
		return f, 0, errors.New("not a private Book fixture record")
	}
	fd, e := os.Open(path)
	if e != nil {
		return f, 0, e
	}
	defer fd.Close()
	after, e := fd.Stat()
	if e != nil || !os.SameFile(fi, after) {
		return f, 0, errors.New("Book fixture record changed")
	}
	raw, e := io.ReadAll(io.LimitReader(fd, 8193))
	if e != nil || len(raw) > 8192 || json.Unmarshal(raw, &f) != nil {
		return f, 0, errors.New("invalid Book fixture record")
	}
	b, e := json.Marshal(f.Command)
	if e != nil || (body != nil && !bytes.Equal(body, b)) {
		return f, 0, errors.New("command differs from Book fixture record")
	}
	t := f.Trade
	id, e := uuid.Parse(t.ID)
	if e != nil || id.Version() != 4 || id.String() != t.ID || t.Symbol != nativeBookSymbol || t.Market != "FUTURES" ||
		t.MakerOrderID != "fixture-order-bid" || t.MakerSide != "BUY" || t.Price != "100" || t.ExecutedAt.IsZero() ||
		f.Buyer != "fixture-payer" || f.Seller != "fixture-payee" ||
		f.Command != (wallet.Command{Version: 2, Kind: "execute", Symbol: t.Symbol, EffectID: "book-" + t.ID, EvidenceID: "book-evidence-" + t.ID}) {
		return f, 0, errors.New("Book fixture terms not approved")
	}
	// Test-only custody amounts are chosen here, not submitted by the matcher.
	// They are synthetic fixture data, not a production P&L policy.
	switch {
	case which == "applied" && t.TakerOrderID == "fixture-order-ask" && t.Quantity == "0.25":
		return f, 20_000_001, nil
	case which == "unfunded" && t.TakerOrderID == "fixture-order-unfunded" && t.Quantity == "0.5":
		return f, 60_000_000, nil
	default:
		return f, 0, errors.New("unexpected Book fixture fill")
	}
}

func runNativeStandardBookWallet(t *testing.T, ctx context.Context, admin *pgxpool.Pool, dsn, binary string) {
	t.Helper()
	path, e := filepath.EvalSymlinks(binary)
	fi, se := os.Stat(path)
	parent, pe := os.Stat(filepath.Dir(path))
	if e != nil || se != nil || pe != nil || !fi.Mode().IsRegular() || !nativeBookOwned(fi) || fi.Mode().Perm() != 0700 ||
		!parent.IsDir() || !nativeBookOwned(parent) || parent.Mode().Perm() != 0700 ||
		(filepath.Dir(filepath.Dir(path)) != "/tmp" && filepath.Dir(filepath.Dir(path)) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(filepath.Dir(path)), "bitdx-v2-book-probe-") || filepath.Base(path) != "matcher-book-probe" {
		t.Fatal("not the owned temporary Book test binary")
	}
	replayProbe := os.Getenv("BITDX_STANDARD_MATCHER_INTEROP_BIN")
	if replayProbe == "" {
		t.Fatal("exact post-restart replay needs the matcher wallet client test binary")
	}
	dir, e := os.MkdirTemp("", "bitdx-v2-wallet-interop-")
	if e != nil {
		t.Fatal(e)
	}
	defer os.RemoveAll(dir)
	write := func(name string, raw []byte) {
		t.Helper()
		if e := os.WriteFile(filepath.Join(dir, name), raw, 0600); e != nil {
			t.Fatal(e)
		}
	}
	fixture := newNativeSettlementInteropTLS(t, nativeBookWriterURI)
	write("marker", []byte("BITDX_STANDARD_BOOK_WALLET_FIXTURE_V1\n"))
	write("wallet-ca.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: fixture.caDER}))
	write("writer-cert.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: fixture.writer.Certificate[0]}))
	write("writer-key.pem", pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: fixture.writerPK}))

	// The endpoint is real. Only the separately verified proof antecedent and
	// canonical wallet tables/procedures in this disposable database are mock.
	type middleware func(http.ResponseWriter, *http.Request, http.Handler)
	open := func(wrapper middleware) (*httptest.Server, *repo.StandardV2SettlementReleaseReader) {
		t.Helper()
		authority, e := repo.NewStandardV2SettlementReleaseReader(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: nativeBookRelease, Epoch: 31, SymbolsCSV: nativeBookSymbol})
		if e != nil {
			t.Fatal(e)
		}
		endpoint, e := NewStandardV2AuthoritativeWalletEndpoint([]StandardV2SettlementEndpointGrant{{Contract: nativeBookSymbol, Writer: nativeBookWriter, ClientURI: nativeBookWriterURI, ReleaseRef: nativeBookRelease, ReleaseEpoch: 31}}, authority)
		if e != nil {
			authority.Close()
			t.Fatal(e)
		}
		srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if wrapper == nil {
				endpoint.ServeHTTP(w, r)
				return
			}
			wrapper(w, r, endpoint)
		}))
		srv.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: fixture.ca, Certificates: []tls.Certificate{fixture.server}}
		srv.StartTLS()
		t.Cleanup(authority.Close)
		t.Cleanup(srv.Close)
		return srv, authority
	}

	var mu sync.Mutex
	var didDrop bool
	visits := map[string]int{}
	first, firstAuthority := open(func(w http.ResponseWriter, r *http.Request, endpoint http.Handler) {
		identity, ok := verifiedSettlementClientURI(r)
		if !ok || identity != nativeBookWriterURI || r.Method != http.MethodPost || r.URL.Path != StandardFuturesV2SettlementPath {
			http.Error(w, "unexpected Book fixture caller", http.StatusForbidden)
			return
		}
		raw, e := io.ReadAll(http.MaxBytesReader(w, r.Body, 8192))
		if e != nil || len(raw) == 0 {
			http.Error(w, "invalid Book fixture request", http.StatusBadRequest)
			return
		}
		mu.Lock()
		defer mu.Unlock()
		var which string
		var proof nativeBookProof
		var amount int64
		for _, name := range []string{"applied", "unfunded"} {
			if f, a, e := nativeBookProofFor(dir, name, raw); e == nil {
				which, proof, amount = name, f, a
				break
			}
		}
		if which == "" {
			http.Error(w, "no matching private fixture proof", http.StatusForbidden)
			return
		}
		digest := sha256.Sum256(raw)
		if visits[which] == 0 {
			if _, e := admin.Exec(r.Context(), `INSERT INTO bitdx_v2_authority.fixture_settlement_proofs(effect_id,evidence_id,symbol,command_sha256,raw,payer,payee)
				VALUES($1,$2,$3,$4,$5,'fixture-payer','fixture-payee')`, proof.Command.EffectID, proof.Command.EvidenceID, nativeBookSymbol, digest[:], amount); e != nil {
				t.Errorf("cannot attach independently accepted fixture proof: %v", e)
				http.Error(w, "fixture proof error", http.StatusInternalServerError)
				return
			}
		}
		visits[which]++
		r.Body = io.NopCloser(bytes.NewReader(raw))
		buf := httptest.NewRecorder()
		endpoint.ServeHTTP(buf, r)
		if which == "applied" && buf.Code == http.StatusOK && !didDrop {
			h, ok := w.(http.Hijacker)
			if !ok {
				t.Error("can't interrupt acknowledgement")
				http.Error(w, "fixture setup", http.StatusInternalServerError)
				return
			}
			conn, _, e := h.Hijack()
			if e != nil {
				t.Errorf("hijack fixture acknowledgement: %v", e)
				return
			}
			didDrop = true
			_ = conn.Close()
			return
		}
		for key, vals := range buf.Header() {
			for _, value := range vals {
				w.Header().Add(key, value)
			}
		}
		w.WriteHeader(buf.Code)
		_, _ = w.Write(buf.Body.Bytes())
	})
	runBook := func(origin, restartTradeID string) {
		t.Helper()
		cfg := map[string]any{"origin": origin, "walletUri": nativeSettlementWalletURI, "writerUri": nativeBookWriterURI,
			"symbol": nativeBookSymbol, "writer": nativeBookWriter, "epoch": 7, "leaseToken": nativeBookLease}
		if restartTradeID != "" {
			cfg["restartTradeId"] = restartTradeID
		}
		raw, e := json.Marshal(cfg)
		if e != nil {
			t.Fatal(e)
		}
		write("probe.json", raw)
		child := exec.CommandContext(ctx, path, "-test.run", "^TestStandardWalletBookInteropProbe$", "-test.v")
		child.Dir = dir
		child.Env = []string{"HOME=" + dir, "PATH=" + os.Getenv("PATH"), "BITDX_V2_BOOK_WALLET_INTEROP_DIR=" + dir}
		out, e := child.CombinedOutput()
		if e != nil || !strings.Contains(string(out), "--- PASS: TestStandardWalletBookInteropProbe") {
			t.Fatalf("native Book/mTLS/PG probe did not pass: %v\n%s", e, out)
		}
		t.Logf("matcher process: %s", out)
	}
	runBook(first.URL, "")
	func() {
		mu.Lock()
		defer mu.Unlock()
		if !didDrop || visits["applied"] != 2 || visits["unfunded"] != 1 {
			t.Fatalf("expected one deliberate lost response, its exact retry and one rejected fill; dropped=%v visits=%v", didDrop, visits)
		}
	}()
	applied, _, e := nativeBookProofFor(dir, "applied", nil)
	if e != nil {
		t.Fatal(e)
	}
	refused, _, e := nativeBookProofFor(dir, "unfunded", nil)
	if e != nil {
		t.Fatal(e)
	}
	assertLedger := func() {
		t.Helper()
		var payer, payee, debit, credit, deniedAmount int64
		var effects, audits, refusedEffects, refusedAudits int
		e := admin.QueryRow(ctx, `SELECT
			(SELECT total_raw FROM bitdx_v2_authority.fixture_settlement_wallet WHERE owner='fixture-payer'),
			(SELECT total_raw FROM bitdx_v2_authority.fixture_settlement_wallet WHERE owner='fixture-payee'),
			(SELECT payer_delta FROM bitdx_v2_authority.fixture_settlement_cash_audit WHERE effect_id=$1),
			(SELECT payee_delta FROM bitdx_v2_authority.fixture_settlement_cash_audit WHERE effect_id=$1),
			(SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_effects),
			(SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_cash_audit),
			(SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_effects WHERE effect_id=$2),
			(SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_cash_audit WHERE effect_id=$2),
			(SELECT raw FROM bitdx_v2_authority.fixture_settlement_proofs WHERE effect_id=$2)`,
			applied.Command.EffectID, refused.Command.EffectID).Scan(&payer, &payee, &debit, &credit, &effects, &audits, &refusedEffects, &refusedAudits, &deniedAmount)
		if e != nil || payer != 59_999_999 || payee != 40_000_001 || debit != -20_000_001 || credit != 20_000_001 ||
			effects != 1 || audits != 1 || refusedEffects != 0 || refusedAudits != 0 || deniedAmount != 60_000_000 {
			t.Fatalf("inconsistent fixture custody: payer=%d payee=%d debit=%d credit=%d rows=%d/%d refused=%d/%d refusedRaw=%d (%v)",
				payer, payee, debit, credit, effects, audits, refusedEffects, refusedAudits, deniedAmount, e)
		}
	}
	assertLedger()
	first.Close()
	firstAuthority.Close()
	second, _ := open(nil)
	runBook(second.URL, applied.Trade.ID)
	fixture.matcherReplay(t, ctx, replayProbe, second.URL, nativeBookWriterURI, nativeBookSymbol, nativeBookWriter, nativeBookLease, applied.Command)
	assertLedger()
	t.Log("actual Book crossing, lost response, cold wallet listener/pool and matcher-client exact replay; insufficient fixture funds produced no trade or payment")
}
