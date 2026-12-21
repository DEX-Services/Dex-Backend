//go:build darwin || linux

package api

import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

type nativePairedLeg struct {
	LotID, Account, OrderID string
	Version                 int64
	LimitRaw                int64
}
type nativePairedPair struct {
	Scope       nativeOwnedScope
	Long, Short nativePairedLeg
	QtyRaw      int64
	LongMaker   bool
}
type nativePairedCandidate struct {
	Pair                  nativePairedPair
	TradeID, ExecutedAt   string
	PriceRaw, QuantityRaw int64
}
type nativePairedRequest struct {
	Op, ID, Digest string
	Case           int
	Scope          nativeOwnedScope
	Candidate      nativePairedCandidate
}
type nativePairedFixture struct {
	admin *pgxpool.Pool
	s     nativeOwnedScope
}

func (x nativePairedFixture) pair(ctx context.Context, i int) (out nativePairedPair, e error) {
	exits := []int64{110, 110, 104, 110}
	if i < 1 || i > len(exits) {
		return out, errors.New("unknown approved fixture pair")
	}
	out.Scope, out.QtyRaw, out.LongMaker = x.s, 100_000_000, true
	for _, v := range []struct {
		side string
		leg  *nativePairedLeg
	}{{"long", &out.Long}, {"short", &out.Short}} {
		account := fmt.Sprintf("pc-%d-%s", i, v.side)
		lot := fmt.Sprintf("pc-opening-trade-%d-%s:%s", i, v.side, strings.ToUpper(v.side))
		var qty int64
		e = x.admin.QueryRow(ctx, `SELECT lot_id,user_id,lot_version,qty_raw FROM bitdx_v2_authority.ordinary_position_holds_v1
		WHERE lot_id=$1 AND user_id=$2 AND symbol=$3 AND release_ref=$4 AND release_epoch=31`, lot, account, x.s.Symbol, x.s.Release).
			Scan(&v.leg.LotID, &v.leg.Account, &v.leg.Version, &qty)
		if e != nil || qty != out.QtyRaw {
			return out, errors.New("no authoritative wallet inventory for approved pair")
		}
		v.leg.OrderID = fmt.Sprintf("native-paired-%d-%s", i, v.side)
		v.leg.LimitRaw = exits[i-1] * 100_000_000
	}
	return out, nil
}
func nativePairedEffect(p nativePairedPair) string {
	return "close-" + nativeOwnedDigest(struct {
		Version                              int
		Release, Contract, LongLot, ShortLot string
		LongVersion, ShortVersion            int64
	}{1, p.Scope.Release, p.Scope.Symbol, p.Long.LotID, p.Short.LotID, p.Long.Version, p.Short.Version})
}
func (x nativePairedFixture) handle(ctx context.Context, q nativePairedRequest) (map[string]any, error) {
	if q.Scope != x.s {
		return nil, errors.New("wrong fixture authority scope")
	}
	switch q.Op {
	case "fence":
		return nativeOwnedFixture{admin: x.admin, s: x.s}.handle(ctx, nativeOwnedRequest{Op: "fence", Scope: x.s})
	case "pair":
		r, e := x.pair(ctx, q.Case)
		return map[string]any{"Pair": r}, e
	case "proof":
		f := q.Candidate
		if f.Pair.Scope != x.s || nativeOwnedDigest(f) != q.Digest || f.QuantityRaw != 100_000_000 || f.TradeID == "" {
			return nil, errors.New("invalid actual Book close candidate")
		}
		var expected nativePairedPair
		for n := 1; n <= 4; n++ {
			p, e := x.pair(ctx, n)
			if e == nil && p == f.Pair {
				expected = p
				break
			}
		}
		if expected != f.Pair || !f.Pair.LongMaker || f.PriceRaw != f.Pair.Long.LimitRaw {
			return nil, errors.New("actual Book candidate differs from independently admitted whole lots")
		}
		executed, e := time.Parse(time.RFC3339Nano, f.ExecutedAt)
		if e != nil {
			return nil, e
		}
		effect, evidence := nativePairedEffect(f.Pair), "test-paired-proof-"+f.TradeID
		raw, _ := json.Marshal(wallet.Command{Version: 2, Kind: "execute", EffectID: effect, Symbol: x.s.Symbol, EvidenceID: evidence})
		commandSHA := sha256.Sum256(raw)
		candidateSHA, e := hex.DecodeString(q.Digest)
		if e != nil {
			return nil, e
		}
		_, e = x.admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_paired_close_proofs_v1
		(evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,generation,command_digest,candidate_digest,trade_id,
		 long_lot_id,long_user_id,long_lot_version,short_lot_id,short_user_id,short_lot_version,long_close_order_ref,short_close_order_ref,
		 long_limit_raw,short_limit_raw,maker_position_side,qty_raw,price_raw,executed_at,expires_at,source_ref)
		VALUES($1,$2,$3,31,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,'LONG',$20,$21,$22,
		 clock_timestamp()+interval '10 minutes','native-independent-approved-whole-lot-pair')`,
			evidence, effect, x.s.Release, x.s.Symbol, x.s.Writer, x.s.Epoch, commandSHA[:], candidateSHA, f.TradeID,
			f.Pair.Long.LotID, f.Pair.Long.Account, f.Pair.Long.Version, f.Pair.Short.LotID, f.Pair.Short.Account, f.Pair.Short.Version,
			f.Pair.Long.OrderID, f.Pair.Short.OrderID, f.Pair.Long.LimitRaw, f.Pair.Short.LimitRaw, f.QuantityRaw, f.PriceRaw, executed)
		return map[string]any{"Prepared": map[string]any{"Fence": x.s, "CandidateDigest": q.Digest, "EffectID": effect, "EvidenceID": evidence}}, e
	case "outbox":
		var d []byte
		var trade, evidence string
		e := x.admin.QueryRow(ctx, `SELECT candidate_digest,trade_id,evidence_id
		 FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1 WHERE effect_id=$1`, q.ID).Scan(&d, &trade, &evidence)
		return map[string]any{"Applied": map[string]any{"Fence": x.s, "CandidateDigest": hex.EncodeToString(d), "EffectID": q.ID, "EvidenceID": evidence, "TradeID": trade}}, e
	default:
		return nil, errors.New("unexpected fixture paired operation")
	}
}

func runNativeStandardPairedCloseBook(t *testing.T, ctx context.Context, admin *pgxpool.Pool, dsn, pgdir, binary string) {
	t.Helper()
	path, e := filepath.EvalSymlinks(binary)
	fi, se := os.Stat(path)
	parent, pe := os.Stat(filepath.Dir(path))
	if e != nil || se != nil || pe != nil || !fi.Mode().IsRegular() || !nativeBookOwned(fi) || fi.Mode().Perm() != 0700 ||
		!parent.IsDir() || !nativeBookOwned(parent) || parent.Mode().Perm() != 0700 ||
		(filepath.Dir(filepath.Dir(path)) != "/tmp" && filepath.Dir(filepath.Dir(path)) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(filepath.Dir(path)), "bitdx-v2-book-probe-") || filepath.Base(path) != "matcher-book-probe" {
		t.Fatal("not the disposable paired close probe")
	}
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		pg = "/Library/PostgreSQL/18/bin"
	}
	// Already fenced by TestNativeStandardFuturesV2SettlementEndpoint:
	// current database/data_directory exactly match the owned temp fixture.
	port := strconv.FormatUint(uint64(admin.Config().ConnConfig.Port), 10)
	fromTreasury := os.Getenv("BITDX_STANDARD_PAIRED_TREASURY") == "1"
	directBTC, btcInitial := "true", "40000000"
	if fromTreasury {
		directBTC, btcInitial = "false", "0"
	}
	files := []string{"testdata/standard_owned_book_interop_fixture.sql", "sql/futures_v2_ordinary_order_holds_v1.sql",
		"sql/futures_v2_ordinary_opening_fill_v1.sql", "sql/futures_v2_ordinary_opening_fees_v1.sql",
		"sql/futures_v2_ordinary_paired_close_v1.sql", "testdata/standard_paired_book_interop_fixture.sql"}
	if fromTreasury {
		files = append(files, "testdata/standard_paired_book_treasury_pre.sql", "sql/futures_v2_ordinary_treasury_first_v1.sql",
			"testdata/standard_paired_book_treasury_binding.sql")
	}
	for _, name := range files {
		cmd := exec.CommandContext(ctx, filepath.Join(pg, "psql"), "-X", "-v", "ON_ERROR_STOP=1", "-v", "direct_btc_funding="+directBTC,
			"-v", "btc_initial="+btcInitial, "-h", pgdir, "-p", port, "-U", "bitdx_fixture_owner", "-d", "bitdx_standard_read_fixture",
			"-f", filepath.Join("../repo", name))
		cmd.Env = []string{"HOME=" + pgdir, "PATH=" + os.Getenv("PATH")}
		if raw, e := cmd.CombinedOutput(); e != nil {
			t.Fatalf("paired fixture %s: %v\n%s", name, e, raw)
		}
	}
	allocate := func(wantReplay bool) {
		t.Helper()
		const rid = "190bdffd-3d47-4d38-bf57-23bc0b6133fe"
		dsn := os.Getenv("DEX_STANDARD_V2_TREASURY_TEST_DSN")
		cfg, e := pgxpool.ParseConfig(dsn)
		if e != nil || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Port != admin.Config().ConnConfig.Port ||
			cfg.ConnConfig.Database != "bitdx_standard_read_fixture" || cfg.ConnConfig.User != "bitdx_futures_v2_treasury_caller" ||
			cfg.ConnConfig.TLSConfig == nil || cfg.ConnConfig.TLSConfig.InsecureSkipVerify || len(cfg.ConnConfig.Fallbacks) != 0 {
			t.Fatal("not the independently scoped disposable TLS Treasury authority")
		}
		s, e := repo.NewStandardOrdinaryTreasuryAuthority(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: nativeBookRelease, Epoch: 31, SymbolsCSV: nativeBookSymbol})
		if e != nil {
			t.Fatal(e)
		}
		defer s.Close()
		r, e := s.AllocateOrdinaryClearingFromTreasury(ctx, rid, "admin", nativeBookSymbol, 40_000_000)
		if e != nil || r.RequestID != rid || r.AmountRaw != 40_000_000 || r.Replayed != wantReplay {
			t.Fatalf("not the exact first Treasury allocation/replay: %+v %v", r, e)
		}
		var capital, cash, asset int64
		var receipts int
		e = admin.QueryRow(ctx, `SELECT
			(SELECT available_raw::bigint FROM public.platform_treasury_balances WHERE asset='BI2XUSD'),
			(SELECT "BI2XUSD_locked"::bigint FROM public.user_balances WHERE user_id='pc-clear-btc'),
			(SELECT available_raw::bigint FROM public.platform_treasury_balances WHERE asset='USDT'),
			(SELECT count(*) FROM bitdx_v2_authority.ordinary_treasury_first_transfers_v1
			 WHERE request_id=$1::uuid AND treasury_before=70000000 AND treasury_after=30000000 AND amount_raw=40000000)
		`, rid).Scan(&capital, &cash, &asset, &receipts)
		wantCash := int64(40_000_000)
		if wantReplay {
			wantCash = 38_000_000
		}
		if e != nil || capital != 30_000_000 || cash != wantCash || asset != 300_000_000 || receipts != 1 {
			t.Fatalf("Treasury replay altered cash/active clearing: source=%d correct BTC custody=%d unrelated asset=%d receipts=%d (%v)", capital, cash, asset, receipts, e)
		}
	}
	if fromTreasury {
		allocate(false)
	}
	if os.Getenv("BITDX_NATIVE_APPROVED_PAIRED_CLOSE") == "1" {
		runNativeApprovedPairedClose(t, ctx, admin, pgdir)
		return
	}
	dir, e := os.MkdirTemp("/tmp", "bitdx-v2-wallet-interop-")
	if e != nil {
		t.Fatal(e)
	}
	defer os.RemoveAll(dir)
	write := func(name string, raw []byte) {
		t.Helper()
		if e = os.WriteFile(filepath.Join(dir, name), raw, 0600); e != nil {
			t.Fatal(e)
		}
	}
	f := newNativeSettlementInteropTLS(t, nativeBookWriterURI)
	write("marker", []byte("BITDX_STANDARD_PAIRED_CLOSE_INTEROP_V1\n"))
	write("wallet-ca.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: f.caDER}))
	write("writer-cert.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: f.writer.Certificate[0]}))
	write("writer-key.pem", pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: f.writerPK}))
	type prior struct{ EffectID, EvidenceID string }
	run := func(phase string, generation int64, history []prior) {
		t.Helper()
		s := nativeOwnedScope{Symbol: nativeBookSymbol, Release: nativeBookRelease, Writer: nativeBookWriter,
			Checkpoint: "native-paired-close-checkpoint", Epoch: generation}
		x := nativePairedFixture{admin, s}
		a, e := repo.NewStandardV2SettlementReleaseReader(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: s.Release, Epoch: 31, SymbolsCSV: s.Symbol})
		if e != nil {
			t.Fatal(e)
		}
		defer a.Close()
		endpoint, e := NewStandardV2AuthoritativeWalletEndpoint([]StandardV2SettlementEndpointGrant{{Contract: s.Symbol, Writer: s.Writer,
			ClientURI: nativeBookWriterURI, ReleaseRef: s.Release, ReleaseEpoch: 31}}, a)
		if e != nil {
			t.Fatal(e)
		}
		srv := httptest.NewUnstartedServer(endpoint)
		srv.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: f.ca, Certificates: []tls.Certificate{f.server}}
		srv.StartTLS()
		defer srv.Close()
		socket := filepath.Join(dir, "authority.sock")
		sock, e := net.Listen("unix", socket)
		if e != nil {
			t.Fatal(e)
		}
		defer sock.Close()
		if e = os.Chmod(socket, 0600); e != nil {
			t.Fatal(e)
		}
		bridge := &http.Server{ReadHeaderTimeout: 2 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			var req nativePairedRequest
			b := http.MaxBytesReader(w, r.Body, 65536)
			defer b.Close()
			d := json.NewDecoder(b)
			d.DisallowUnknownFields()
			if r.Method != http.MethodPost || r.URL.Path != "/authority" || d.Decode(&req) != nil || d.Decode(new(any)) != io.EOF {
				http.Error(w, "fixture paired-close request invalid", 400)
				return
			}
			result, e := x.handle(r.Context(), req)
			if e != nil {
				t.Errorf("paired fixture %s: %v", req.Op, e)
				http.Error(w, "paired fixture authority denied", 409)
				return
			}
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(result)
		})}
		defer bridge.Close()
		go func() { _ = bridge.Serve(sock) }()
		raw, e := json.Marshal(map[string]any{"origin": srv.URL, "walletUri": nativeSettlementWalletURI, "writerUri": nativeBookWriterURI,
			"symbol": s.Symbol, "writer": s.Writer, "epoch": s.Epoch, "leaseToken": nativeOwnedToken(s.Epoch),
			"Phase": phase, "Release": s.Release, "Checkpoint": s.Checkpoint, "Replay": history})
		if e != nil {
			t.Fatal(e)
		}
		write("paired-probe.json", raw)
		cmd := exec.CommandContext(ctx, path, "-test.run", "^TestStandardWalletPairedCloseInteropProbe$", "-test.v")
		cmd.Dir = dir
		cmd.Env = []string{"HOME=" + dir, "PATH=" + os.Getenv("PATH"), "BITDX_V2_PAIRED_CLOSE_INTEROP_DIR=" + dir}
		out, e := cmd.CombinedOutput()
		if e != nil || !strings.Contains(string(out), "--- PASS: TestStandardWalletPairedCloseInteropProbe") {
			t.Fatalf("paired close native %s failed: %v\n%s", phase, e, out)
		}
		t.Logf("matcher paired close phase %s: %s", phase, out)
	}
	audit := func() []prior {
		t.Helper()
		type movement struct{ X, L, S, PB, PA, SB, SA int64 }
		want := []movement{
			{11_000_000_000, 30_000_000, -10_000_000, 40_000_000, 20_000_000, 0, 0},
			{11_000_000_000, -30_000_000, 0, 20_000_000, 40_000_000, 0, 10_000_000},
			{10_400_000_000, 4_000_000, 8_000_000, 40_000_000, 38_000_000, 10_000_000, 0},
		}
		rows, e := admin.Query(ctx, `SELECT effect_id,evidence_id,execution_price_raw,long_pnl_raw,short_pnl_raw,
		 principal_before,principal_after,surplus_before,surplus_after
		 FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 ORDER BY pool_version`)
		if e != nil {
			t.Fatal(e)
		}
		var out []prior
		for rows.Next() {
			var r prior
			var g movement
			if e := rows.Scan(&r.EffectID, &r.EvidenceID, &g.X, &g.L, &g.S, &g.PB, &g.PA, &g.SB, &g.SA); e != nil {
				rows.Close()
				t.Fatal(e)
			}
			if len(out) >= len(want) || g != want[len(out)] {
				rows.Close()
				t.Fatalf("wrong exact P&L/principal/surplus transfer %+v", g)
			}
			out = append(out, r)
		}
		e = rows.Err()
		rows.Close()
		var n, proofs, posts, lots int
		var poolLocked, ethLocked, v1Treasury int64
		if e != nil || len(out) != 3 {
			t.Fatalf("paired receipt count=%d err=%v", len(out), e)
		}
		e = admin.QueryRow(ctx, `SELECT
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_close_wallet_postings_v1),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id IN ('pc-4-long','pc-4-short')),
		 (SELECT "BI2XUSD_locked"::bigint FROM public.user_balances WHERE user_id='pc-clear-btc'),
		 (SELECT "BI2XUSD_locked"::bigint FROM public.user_balances WHERE user_id='pc-clear-eth'),
		 (SELECT remaining FROM bitdx_v2_authority.fixture_treasury)`).Scan(&n, &proofs, &posts, &lots, &poolLocked, &ethLocked, &v1Treasury)
		if e != nil || n != 3 || proofs != 4 || posts != 9 || lots != 2 || poolLocked != 38_000_000 || ethLocked != 100_000_000 || v1Treasury != 50_000_001 {
			t.Fatalf("wrong outbox=%d proofs=%d postings=%d denied lots=%d BTC=%d ETH=%d treasury=%d: %v", n, proofs, posts, lots, poolLocked, ethLocked, v1Treasury, e)
		}
		var unchanged, closed, openLots int
		e = admin.QueryRow(ctx, `SELECT
		 (SELECT count(*) FROM public.user_balances WHERE "BI2XUSD"=500000000 AND
		  ((user_id='pc-4-long' AND "BI2XUSD_locked"=52000000) OR
		   (user_id='pc-4-short' AND "BI2XUSD_locked"=72800000))),
		 (SELECT count(*) FROM public.user_balances WHERE "BI2XUSD_locked"=0 AND
		  ((user_id='pc-1-long' AND "BI2XUSD"=530000000) OR (user_id='pc-1-short' AND "BI2XUSD"=490000000) OR
		   (user_id='pc-2-long' AND "BI2XUSD"=470000000) OR (user_id='pc-2-short' AND "BI2XUSD"=500000000) OR
		   (user_id='pc-3-long' AND "BI2XUSD"=504000000) OR (user_id='pc-3-short' AND "BI2XUSD"=508000000))),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1)`).Scan(&unchanged, &closed, &openLots)
		if e != nil || unchanged != 2 || closed != 6 || openLots != 10 {
			t.Fatalf("wrong trader balances, lock release or remaining positions: denied unchanged=%d closed=%d open=%d err=%v", unchanged, closed, openLots, e)
		}
		return out
	}
	run("match", 7, nil)
	history := audit()
	// Ask the same independently approved denied candidate directly of its
	// canonical procedure once with rollback: prove P8702 (funding), rather
	// than merely conflating every private endpoint 409 with underfunding.
	func() {
		t.Helper()
		tx, e := admin.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		var r prior
		if e = tx.QueryRow(ctx, `SELECT effect_id,evidence_id FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 WHERE long_user_id='pc-4-long'`).Scan(&r.EffectID, &r.EvidenceID); e != nil {
			t.Fatal(e)
		}
		wire, _ := json.Marshal(wallet.Command{Version: 2, Kind: "execute", EffectID: r.EffectID, Symbol: nativeBookSymbol, EvidenceID: r.EvidenceID})
		token := sha256.Sum256([]byte(nativeOwnedToken(7)))
		var dbError *pgconn.PgError
		_, e = tx.Exec(ctx, `SELECT bitdx_v2_authority.apply_ordinary_paired_close_v1($1,31,$2,7,$3,$4,$5,$6)`,
			nativeBookRelease, nativeBookSymbol, nativeBookWriter, r.EffectID, wire, token[:])
		if !errors.As(e, &dbError) || dbError.Code != "P8702" {
			t.Fatalf("expected same-contract underfunding, got %v", e)
		}
	}()
	d := sha256.Sum256([]byte(nativeOwnedToken(8)))
	if _, e = admin.Exec(ctx, "UPDATE bitdx_v2_authority.fixture_writer_fences SET writer_generation=8,lease_token_sha256=$1", d[:]); e != nil {
		t.Fatal(e)
	}
	if _, e = admin.Exec(ctx, "UPDATE bitdx_v2_authority.ordinary_hold_leases_v1 SET generation=8,token_digest=$1 WHERE symbol=$2", d[:], nativeBookSymbol); e != nil {
		t.Fatal(e)
	}
	admin.Reset()
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(pgdir, "data"), "-l", filepath.Join(pgdir, "pg.log"), "-m", "fast", "-w", "restart")
	if out, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("owned paired close PostgreSQL restart: %v %s", e, out)
	}
	run("replay", 8, history)
	if fromTreasury {
		allocate(true)
		t.Log("the exact pre-funded Treasury-created BTC pocket funded all native closes; cold Treasury replay did not reset principal, create a pool or debit again")
	}
	if final := audit(); !slices.Equal(history, final) {
		t.Fatal("cold replay changed original P&L receipts")
	}
	t.Log("native matcher mTLS closes: +30/−10 drew 20; −30/0 repaid 20 and held 10; +4/+8 spent 10+2; BTC 38 could not borrow ETH 100")
}
