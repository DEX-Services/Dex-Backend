//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

type nativeOwnedScope struct {
	Symbol, Release, Writer, Checkpoint string
	Epoch                               int64
	DrainOnly                           bool
}
type nativeOwnedPlace struct {
	Operation                     uint8
	Symbol, Account, ClientID, ID string
	Side, Price, Qty, QuoteBudget string
	Leverage                      int
	ReduceOnly                    bool
}
type nativeOwnedOrder struct {
	ID                 string
	Place              nativeOwnedPlace
	Version            int64
	Filled             string
	HeldRaw, CreatedNS int64
	Status             string
}
type nativeOwnedOutcome struct {
	Scope            nativeOwnedScope
	Request          nativeOwnedPlace
	OrderID, Status  string
	Found            bool
	Quantity, Filled string
	TradeIDs         []string
}
type nativeOwnedLeg struct {
	ID, Account, ClientID, Side string
	PriceRaw, QtyRaw, FillRaw   int64
	Leverage                    int
}
type nativeOwnedFill struct {
	Scope                      nativeOwnedScope
	TradeID, Currency          string
	Buyer, Seller              nativeOwnedLeg
	MakerOrderID, TakerOrderID string
	PriceRaw, QtyRaw           int64
	ExecutedAt                 string
}
type nativeOwnedRequest struct {
	Op, ID, Account, Proof, Digest string
	Scope                          nativeOwnedScope
	Place                          nativeOwnedPlace
	Outcome                        nativeOwnedOutcome
	Fill                           nativeOwnedFill
}
type nativeOwnedFixture struct {
	admin *pgxpool.Pool
	s     nativeOwnedScope
	fees  bool
}

// Independently chosen test policy, never derived from a matcher command.
// At the actual 25-BI2XUSD fill these rates both leave a quarter atom to
// round up, proving each leg is separately rounded.
const (
	nativeOwnedMakerRate   int64 = 25_001
	nativeOwnedTakerRate   int64 = 45_001
	nativeOwnedReserveRate int64 = 2_000_000
	nativeOwnedMakerFee    int64 = 6_251
	nativeOwnedTakerFee    int64 = 11_251
)

func (x nativeOwnedFixture) cancelRelease() int64 {
	if x.fees {
		return 9_033_751
	}
	return 7_500_000
}

func nativeOwnedDigest(v any) string {
	raw, _ := json.Marshal(v)
	h := sha256.Sum256(raw)
	return hex.EncodeToString(h[:])
}
func (x nativeOwnedFixture) id(p nativeOwnedPlace) string {
	return "v2-" + nativeOwnedDigest([4]string{x.s.Symbol, x.s.Release, p.Account, p.ClientID})
}

const nativeOwnedRead = `SELECT o.order_id,d.place,o.version,o.filled_qty,
	o.risk_raw+o.fee_raw+o.opening_raw,d.created_ns,
	CASE WHEN o.state='CANCELED' THEN 'CANCELLED' WHEN o.state='FILLED' THEN 'FILLED'
	     WHEN d.sealed IS NULL AND o.filled_qty=0 THEN 'PENDING'
	     WHEN o.filled_qty>0 THEN 'PARTIALLY_FILLED' ELSE 'OPEN' END
	FROM bitdx_v2_authority.ordinary_order_holds_v1 o
	JOIN bitdx_v2_authority.fixture_owned_dispatch d USING(order_id)`

type ownedScan interface{ Scan(...any) error }

func readNativeOwnedRow(row ownedScan) (nativeOwnedOrder, error) {
	var o nativeOwnedOrder
	var filled int64
	var place []byte
	e := row.Scan(&o.ID, &place, &o.Version, &filled, &o.HeldRaw, &o.CreatedNS, &o.Status)
	if e != nil {
		return o, e
	}
	if e = json.Unmarshal(place, &o.Place); e != nil {
		return o, e
	}
	switch filled {
	case 0:
		o.Filled = "0"
	case 25_000_000:
		o.Filled = "0.25"
	default:
		return o, errors.New("unexpected fixture fill quantity")
	}
	return o, nil
}
func (x nativeOwnedFixture) order(ctx context.Context, id, account string) (nativeOwnedOrder, error) {
	return readNativeOwnedRow(x.admin.QueryRow(ctx, nativeOwnedRead+" WHERE o.order_id=$1 AND o.user_id=$2", id, account))
}
func (x nativeOwnedFixture) snapshot(ctx context.Context) (out []nativeOwnedOrder, pending int64, e error) {
	if e = x.admin.QueryRow(ctx, `SELECT count(*) FROM bitdx_v2_authority.fixture_owned_dispatch d
		JOIN bitdx_v2_authority.ordinary_order_holds_v1 o USING(order_id) WHERE d.sealed IS NULL`).Scan(&pending); e != nil {
		return
	}
	rows, e := x.admin.Query(ctx, nativeOwnedRead+" WHERE o.state='OPEN' ORDER BY o.order_id")
	if e != nil {
		return
	}
	defer rows.Close()
	for rows.Next() {
		o, er := readNativeOwnedRow(rows)
		if er != nil {
			return out, pending, er
		}
		out = append(out, o)
	}
	return out, pending, rows.Err()
}
func (x nativeOwnedFixture) policy(ctx context.Context, p nativeOwnedPlace) (map[string]any, error) {
	valid := p.Operation == 1 && p.Symbol == nativeBookSymbol && p.ID == "" && p.Price == "100" && p.QuoteBudget == "0" && p.Leverage == 10 && !p.ReduceOnly
	var qty int64
	var side string
	switch {
	case p.Account == "fixture-payer" && p.ClientID == "owned-maker" && p.Qty == "1" && p.Side == "BUY":
		qty, side = 100_000_000, "LONG"
	case p.Account == "fixture-payee" && p.ClientID == "owned-taker" && p.Qty == "0.25" && p.Side == "SELL":
		qty, side = 25_000_000, "SHORT"
	}
	if !valid || qty == 0 {
		return nil, errors.New("unexpected fixture reserve terms")
	}
	id := x.id(p)
	cmd := wallet.Command{Version: 2, Kind: "reserve", EffectID: "reserve-" + id, Symbol: nativeBookSymbol, OrderID: id,
		UserID: p.Account, PolicyID: "fixture-owned-policy", QtyRaw: qty, LimitPriceRaw: 10_000_000_000, MaxPriceRaw: 10_000_000_000,
		RiskRaw: qty / 10, Leverage: 10, Side: side, TimeInForce: "GTC"}
	var maker, taker, reserve int64
	if x.fees {
		maker, taker, reserve = nativeOwnedMakerRate, nativeOwnedTakerRate, nativeOwnedReserveRate
		notional := qty // exact fixture price 100 BI2XUSD; qty/rates are 8 decimal, cash 6 decimal
		cmd.FeeRaw = (notional*reserve + 99_999_999) / 100_000_000
		cmd.OpeningRaw = (notional*taker + 99_999_999) / 100_000_000
	}
	canon, _ := json.Marshal(cmd)
	dig := sha256.Sum256(canon)
	place, _ := json.Marshal(p)
	tx, e := x.admin.Begin(ctx)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback(ctx)
	if _, e = tx.Exec(ctx, `INSERT INTO bitdx_v2_authority.fixture_owned_dispatch VALUES($1,$2,$3,$4,NULL)`, id, p.Account, place, time.Now().UnixNano()); e != nil {
		return nil, e
	}
	if _, e = tx.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
	(effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
	policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
	VALUES($1,$2,31,$3,$4,$5,'reserve',0,$6,clock_timestamp()+interval '5 minutes','fixture-signed-reserve',
	$7,$8,$9,$9,10,$10,50,$11,$12,$13,500000)`, cmd.EffectID, nativeBookRelease, nativeBookSymbol, p.Account, id, dig[:], cmd.PolicyID, qty, cmd.LimitPriceRaw, side, maker, taker, reserve); e != nil {
		return nil, e
	}
	if e = tx.Commit(ctx); e != nil {
		return nil, e
	}
	return map[string]any{"ID": cmd.PolicyID, "RiskRaw": cmd.RiskRaw, "MaxPriceRaw": cmd.MaxPriceRaw, "FeeRaw": cmd.FeeRaw, "OpeningRaw": cmd.OpeningRaw}, nil
}
func (x nativeOwnedFixture) prove(ctx context.Context, f nativeOwnedFill, digest string) (map[string]any, error) {
	if f.Scope != x.s || digest != nativeOwnedDigest(f) || f.Currency != "BI2XUSD" || f.PriceRaw != 10_000_000_000 || f.QtyRaw != 25_000_000 ||
		f.Buyer.Account != "fixture-payer" || f.Seller.Account != "fixture-payee" || f.MakerOrderID != f.Buyer.ID || f.TakerOrderID != f.Seller.ID ||
		f.Buyer.Side != "BUY" || f.Seller.Side != "SELL" || f.Buyer.FillRaw != 0 || f.Seller.FillRaw != 0 {
		return nil, errors.New("Book fill proof disagrees with independent fixture")
	}
	b, e := x.order(ctx, f.Buyer.ID, f.Buyer.Account)
	if e != nil {
		return nil, e
	}
	s, e := x.order(ctx, f.Seller.ID, f.Seller.Account)
	if e != nil {
		return nil, e
	}
	if b.Status != "OPEN" || s.Status != "PENDING" || b.Filled != "0" || s.Filled != "0" || b.Version != 1 || s.Version != 1 ||
		b.Place.ClientID != f.Buyer.ClientID || s.Place.ClientID != f.Seller.ClientID {
		return nil, errors.New("unowned Book fill")
	}
	effect := "book-" + nativeOwnedDigest(struct {
		Version                                  int
		Release, Symbol, BuyerOrder, SellerOrder string
		BuyerFilled, SellerFilled                int64
	}{1, x.s.Release, x.s.Symbol, b.ID, s.ID, 0, 0})
	evidence := "native-evidence-" + f.TradeID
	canon, _ := json.Marshal(wallet.Command{Version: 2, Kind: "execute", EffectID: effect, Symbol: x.s.Symbol, EvidenceID: evidence})
	h := sha256.Sum256(canon)
	candidate, e := hex.DecodeString(digest)
	if e != nil {
		return nil, e
	}
	_, e = x.admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_opening_fill_proofs_v1
	(evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,trade_id,candidate_digest,command_digest,
	buyer_order_id,buyer_user_id,buyer_version,buyer_filled_before,seller_order_id,seller_user_id,seller_version,seller_filled_before,
	maker_order_id,taker_order_id,qty_raw,price_raw,executed_at_rfc3339,expires_at,source_ref)
	VALUES($1,$2,$3,31,$4,$5,$6,$7,$8,$9,$10,$11,$12,0,$13,$14,$15,0,$16,$17,$18,$19,$20,clock_timestamp()+interval '5 minutes','fixture-independent-native-book')`,
		evidence, effect, x.s.Release, x.s.Symbol, x.s.Writer, x.s.Epoch, f.TradeID, candidate, h[:], b.ID, b.Place.Account, b.Version, s.ID, s.Place.Account, s.Version,
		f.MakerOrderID, f.TakerOrderID, f.QtyRaw, f.PriceRaw, f.ExecutedAt)
	return map[string]any{"Fence": x.s, "CandidateDigest": digest, "EffectID": effect, "EvidenceID": evidence}, e
}
func (x nativeOwnedFixture) cancelIntent(ctx context.Context, c wallet.Command, raw []byte) error {
	o, e := x.order(ctx, c.OrderID, c.UserID)
	if e != nil {
		return e
	}
	if o.Version != c.ExpectedVersion || o.Status != "PARTIALLY_FILLED" || o.HeldRaw != x.cancelRelease() || o.Filled != "0.25" || c.EffectID != "cancel-"+o.ID {
		return errors.New("unexpected ordinary cancel intent")
	}
	d := sha256.Sum256(raw)
	_, e = x.admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
	(effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref)
	VALUES($1,$2,31,$3,$4,$5,'cancel',$6,$7,clock_timestamp()+interval '5 minutes','fixture-signed-cancel')`,
		c.EffectID, x.s.Release, x.s.Symbol, c.UserID, c.OrderID, c.ExpectedVersion, d[:])
	return e
}
func (x nativeOwnedFixture) handle(ctx context.Context, q nativeOwnedRequest) (map[string]any, error) {
	m := map[string]any{}
	if q.Scope != x.s {
		return nil, errors.New("fixture scope mismatch")
	}
	switch q.Op {
	case "fence":
		var found bool
		e := x.admin.QueryRow(ctx, `SELECT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1
			WHERE symbol=$1 AND writer_id=$2 AND generation=$3 AND active AND lease_expires_at>clock_timestamp())`, x.s.Symbol, x.s.Writer, x.s.Epoch).Scan(&found)
		if !found {
			return nil, errors.New("fixture fence missing")
		}
		return m, e
	case "gateway":
		if q.Proof != "local-account:"+q.Place.Account {
			return nil, errors.New("fixture account not authorized")
		}
		return m, nil
	case "snapshot", "checkpoint":
		rows, p, e := x.snapshot(ctx)
		if e != nil {
			return nil, e
		}
		if q.Op == "snapshot" {
			return map[string]any{"Snapshot": map[string]any{"Scope": x.s, "Orders": rows, "UnresolvedEffects": p}}, nil
		}
		return map[string]any{"Checkpoint": map[string]any{"Scope": x.s, "ApprovalRef": "owned-fixture-cutover", "Product": "LIMIT_GTC", "Cash": "BI2XUSD",
			"CanonicalBookDigest": nativeOwnedDigest(rows), "V1Drained": true, "Sealed": true}}, nil
	case "policy":
		r, e := x.policy(ctx, q.Place)
		return map[string]any{"Policy": r}, e
	case "owned":
		r, e := x.order(ctx, q.ID, q.Account)
		if errors.Is(e, pgx.ErrNoRows) {
			return m, nil
		}
		return map[string]any{"Order": r, "Found": true}, e
	case "placement":
		var raw []byte
		e := x.admin.QueryRow(ctx, `SELECT sealed FROM bitdx_v2_authority.fixture_owned_dispatch WHERE order_id=$1 AND sealed IS NOT NULL`, q.ID).Scan(&raw)
		if errors.Is(e, pgx.ErrNoRows) {
			return m, nil
		}
		if e != nil {
			return nil, e
		}
		var r nativeOwnedOutcome
		if e = json.Unmarshal(raw, &r); e != nil {
			return nil, e
		}
		r.Scope = x.s
		return map[string]any{"Outcome": r, "Found": true}, nil
	case "seal":
		r := q.Outcome
		o, e := x.order(ctx, r.OrderID, r.Request.Account)
		if e != nil {
			return nil, e
		}
		if r.Request != o.Place || r.Filled != o.Filled || r.Quantity != o.Place.Qty ||
			(r.Status != o.Status && !(r.Status == "OPEN" && o.Status == "PENDING")) {
			return nil, errors.New("fixture refuses unverified placement seal")
		}
		for _, id := range r.TradeIDs {
			var n int
			if e = x.admin.QueryRow(ctx, `SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1 WHERE trade_id=$1`, id).Scan(&n); e != nil || n != 1 {
				return nil, errors.New("fixture placement trade not in outbox")
			}
		}
		raw, _ := json.Marshal(r)
		tag, e := x.admin.Exec(ctx, `UPDATE bitdx_v2_authority.fixture_owned_dispatch SET sealed=$2 WHERE order_id=$1 AND sealed IS NULL`, r.OrderID, raw)
		if e != nil || tag.RowsAffected() != 1 {
			return nil, errors.New("fixture refused duplicate seal")
		}
		return map[string]any{"Outcome": r}, nil
	case "proof":
		r, e := x.prove(ctx, q.Fill, q.Digest)
		return map[string]any{"Prepared": r}, e
	case "outbox":
		var candidate []byte
		var trial, ev string
		e := x.admin.QueryRow(ctx, `SELECT candidate_digest,trade_id,evidence_id FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1 WHERE effect_id=$1`, q.ID).Scan(&candidate, &trial, &ev)
		return map[string]any{"Applied": map[string]any{"Fence": x.s, "CandidateDigest": hex.EncodeToString(candidate), "EffectID": q.ID, "TradeID": trial, "EvidenceID": ev}}, e
	case "cancel-record":
		var user, id string
		var amount int64
		e := x.admin.QueryRow(ctx, `SELECT user_id,order_id,(locked_before-locked_after)::bigint FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id=$1`, q.ID).Scan(&user, &id, &amount)
		if e != nil {
			return nil, e
		}
		o, e := x.order(ctx, id, user)
		return map[string]any{"Cancel": map[string]any{"Order": o, "ReleasedRaw": amount}}, e
	default:
		return nil, errors.New("unknown synthetic authority operation")
	}
}

func nativeOwnedToken(g int64) string {
	if g == 7 {
		return nativeBookLease
	}
	return nativeBookLease + "-" + strconv.FormatInt(g, 10)
}

func runNativeStandardOwnedBookWallet(t *testing.T, ctx context.Context, admin *pgxpool.Pool, dsn, pgdir, binary string) {
	t.Helper()
	path, e := filepath.EvalSymlinks(binary)
	fi, se := os.Stat(path)
	parent, pe := os.Stat(filepath.Dir(path))
	if e != nil || se != nil || pe != nil || !fi.Mode().IsRegular() || !nativeBookOwned(fi) || fi.Mode().Perm() != 0700 ||
		!parent.IsDir() || !nativeBookOwned(parent) || parent.Mode().Perm() != 0700 ||
		(filepath.Dir(filepath.Dir(path)) != "/tmp" && filepath.Dir(filepath.Dir(path)) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(filepath.Dir(path)), "bitdx-v2-book-probe-") || filepath.Base(path) != "matcher-book-probe" {
		t.Fatal("not the owned temporary matcher probe")
	}
	fees := os.Getenv("BITDX_STANDARD_OWNED_WALLET_FEES") == "1"
	files := []string{"testdata/standard_owned_book_interop_fixture.sql", "sql/futures_v2_ordinary_order_holds_v1.sql",
		"sql/futures_v2_ordinary_opening_fill_v1.sql"}
	if fees {
		files = append(files, "sql/futures_v2_ordinary_opening_fees_v1.sql")
	}
	files = append(files, "testdata/standard_owned_book_interop_binding.sql")
	if fees {
		files = append(files, "testdata/standard_owned_book_interop_fee_scope.sql")
	}
	for _, name := range files {
		raw, e := os.ReadFile(filepath.Join("../repo", name))
		if e != nil {
			t.Fatal(e)
		}
		if _, e = admin.Exec(ctx, string(raw)); e != nil {
			t.Fatalf("owned fixture SQL %s: %v", name, e)
		}
	}
	dir, e := os.MkdirTemp("/tmp", "bitdx-v2-wallet-interop-")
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
	f := newNativeSettlementInteropTLS(t, nativeBookWriterURI)
	write("marker", []byte("BITDX_STANDARD_OWNED_WALLET_INTEROP_V1\n"))
	write("wallet-ca.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: f.caDER}))
	write("writer-cert.pem", pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: f.writer.Certificate[0]}))
	write("writer-key.pem", pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: f.writerPK}))
	runPhase := func(phase, trade string, generation int64) {
		t.Helper()
		s := nativeOwnedScope{Symbol: nativeBookSymbol, Release: nativeBookRelease, Writer: nativeBookWriter, Checkpoint: "native-owned-checkpoint", Epoch: generation}
		x := nativeOwnedFixture{admin: admin, s: s, fees: fees}
		a, e := repo.NewStandardV2SettlementReleaseReader(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: s.Release, Epoch: 31, SymbolsCSV: s.Symbol})
		if e != nil {
			t.Fatal(e)
		}
		defer a.Close()
		endpoint, e := NewStandardV2AuthoritativeWalletEndpoint([]StandardV2SettlementEndpointGrant{{Contract: s.Symbol, Writer: s.Writer, ClientURI: nativeBookWriterURI,
			ReleaseRef: s.Release, ReleaseEpoch: 31}}, a)
		if e != nil {
			t.Fatal(e)
		}
		var dropped atomic.Bool
		var cancels atomic.Int32
		srv := httptest.NewUnstartedServer(http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
			raw, e := io.ReadAll(http.MaxBytesReader(out, r.Body, 8192))
			if e != nil {
				http.Error(out, "fixture command too long", 400)
				return
			}
			r.Body = io.NopCloser(bytes.NewReader(raw))
			var cmd wallet.Command
			identity, ok := verifiedSettlementClientURI(r)
			if json.Unmarshal(raw, &cmd) != nil || !ok || identity != nativeBookWriterURI || r.URL.Path != StandardFuturesV2SettlementPath || r.Method != http.MethodPost {
				http.Error(out, "unexpected native owned wallet call", 403)
				return
			}
			if cmd.Kind != "cancel" {
				endpoint.ServeHTTP(out, r)
				return
			}
			if phase != "cancel" {
				t.Error("cancel replay attempted a second wallet request")
				http.Error(out, "unexpected wallet mutation", 409)
				return
			}
			attempt := cancels.Add(1)
			if attempt == 1 {
				if e = x.cancelIntent(r.Context(), cmd, raw); e != nil {
					t.Errorf("prepare owned cancel: %v", e)
					http.Error(out, "fixture has no independent cancel intent", 409)
					return
				}
			}
			buf := httptest.NewRecorder()
			endpoint.ServeHTTP(buf, r)
			if buf.Code == 200 && dropped.CompareAndSwap(false, true) {
				h, ok := out.(http.Hijacker)
				if !ok {
					t.Error("no acknowledgement hijacker")
					return
				}
				conn, _, e := h.Hijack()
				if e != nil {
					t.Errorf("lost cancel ack fixture: %v", e)
					return
				}
				_ = conn.Close()
				return
			}
			if buf.Code != 200 {
				t.Errorf("canonical cancellation HTTP %d: %s", buf.Code, buf.Body)
			}
			for key, vals := range buf.Header() {
				for _, v := range vals {
					out.Header().Add(key, v)
				}
			}
			out.WriteHeader(buf.Code)
			_, _ = out.Write(buf.Body.Bytes())
		}))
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
			var req nativeOwnedRequest
			b := http.MaxBytesReader(w, r.Body, 65536)
			defer b.Close()
			dec := json.NewDecoder(b)
			dec.DisallowUnknownFields()
			if r.Method != http.MethodPost || r.URL.Path != "/authority" || dec.Decode(&req) != nil || dec.Decode(new(any)) != io.EOF {
				http.Error(w, "invalid native fixture RPC", 400)
				return
			}
			res, e := x.handle(r.Context(), req)
			if e != nil {
				t.Errorf("fixture authority %s: %v", req.Op, e)
				http.Error(w, "fixture authority operation rejected", 409)
				return
			}
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(res)
		})}
		defer bridge.Close()
		go func() { _ = bridge.Serve(sock) }()

		cfg := map[string]any{"origin": srv.URL, "walletUri": nativeSettlementWalletURI, "writerUri": nativeBookWriterURI,
			"symbol": s.Symbol, "writer": s.Writer, "epoch": s.Epoch, "leaseToken": nativeOwnedToken(s.Epoch),
			"Phase": phase, "Release": s.Release, "Checkpoint": s.Checkpoint, "TradeID": trade}
		if phase == "recover" {
			var effect, evidence string
			if e := admin.QueryRow(ctx, `SELECT effect_id,evidence_id FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1 WHERE trade_id=$1`, trade).Scan(&effect, &evidence); e != nil {
				t.Fatal(e)
			}
			cfg["EffectID"], cfg["EvidenceID"] = effect, evidence
			cfg["FeeRaw"] = int64(0)
			if fees {
				cfg["FeeRaw"] = nativeOwnedMakerFee + nativeOwnedTakerFee
			}
		}
		raw, e := json.Marshal(cfg)
		if e != nil {
			t.Fatal(e)
		}
		write("owned-probe.json", raw)
		cmd := exec.CommandContext(ctx, path, "-test.run", "^TestStandardWalletOwnedBookInteropProbe$", "-test.v")
		cmd.Dir = dir
		cmd.Env = []string{"HOME=" + dir, "PATH=" + os.Getenv("PATH"), "BITDX_V2_OWNED_WALLET_INTEROP_DIR=" + dir}
		out, e := cmd.CombinedOutput()
		if e != nil || !strings.Contains(string(out), "--- PASS: TestStandardWalletOwnedBookInteropProbe") {
			t.Fatalf("owned native matcher phase %s failed: %v\n%s", phase, e, out)
		}
		if phase == "cancel" && (!dropped.Load() || cancels.Load() != 2) {
			t.Fatal("did not observe exact cancel retry after deliberate lost acknowledgement")
		}
		t.Logf("matcher phase %s: %s", phase, out)
	}
	verifyFees := func(checkSpending bool) {
		t.Helper()
		var maker, taker, escrow, revenue, treasury int64
		var count, clearing int
		e := admin.QueryRow(ctx, `SELECT
			(SELECT buyer_fee_raw FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1),
			(SELECT seller_fee_raw FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1),
			(SELECT credited_raw::bigint FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1),
			(SELECT (receipt->>'revenueRaw')::bigint FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1),
			(SELECT remaining FROM bitdx_v2_authority.fixture_treasury),
			(SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fee_receipts_v1),
			(SELECT count(*) FROM bitdx_v2_authority.fixture_pockets)`).Scan(&maker, &taker, &escrow, &revenue, &treasury, &count, &clearing)
		if e != nil || maker != nativeOwnedMakerFee || taker != nativeOwnedTakerFee ||
			escrow != maker+taker || revenue != escrow || count != 1 || treasury != 50_000_001 || clearing != 0 {
			t.Fatalf("fee escrow mismatch: maker=%d taker=%d escrow=%d revenue=%d treasury=%d feeReceipts=%d ordinaryClearing=%d (%v)",
				maker, taker, escrow, revenue, treasury, count, clearing, e)
		}
		if !checkSpending {
			return
		}
		assertDenied := func(role, sql, state string) {
			t.Helper()
			tx, e := admin.Begin(ctx)
			if e != nil {
				t.Fatal(e)
			}
			defer tx.Rollback(ctx)
			if _, e = tx.Exec(ctx, "SET LOCAL ROLE "+role); e != nil {
				t.Fatal(e)
			}
			var dbErr *pgconn.PgError
			if _, e = tx.Exec(ctx, sql); !errors.As(e, &dbErr) || dbErr.Code != state {
				t.Fatalf("escrow isolation expected %s for %s, got %v", state, role, e)
			}
		}
		draw := "UPDATE bitdx_v2_authority.ordinary_opening_fee_escrows_v1 SET credited_raw=credited_raw-1 WHERE symbol='BTC-BI2XUSD'"
		assertDenied("bitdx_futures_v2_settlement_caller", draw, "42501")
		assertDenied("bitdx_futures_v2_treasury_caller", draw, "42501")
		assertDenied("bitdx_futures_v2_wallet_authority", draw, "P8701")
		// A real fixture allocation requiring one more atom than the
		// Treasury holds still fails, although the separate escrow would
		// cover it. No ordinary clearing pocket/receipt is created.
		assertDenied("bitdx_futures_v2_treasury_caller", `SELECT bitdx_v2_authority.allocate_ordinary_treasury_v1(
			'04f4317a-0c83-44e7-bbd5-e46a7dd5c618'::uuid,'admin','BTC-BI2XUSD','fixture-release-write-v1',31,50000002)`, "P8702")
	}
	readLedger := func(wantCancel bool) string {
		t.Helper()
		var pTotal, sTotal, pLocked, sLocked, position, released int64
		var matched, holdReceipts, fillReceipts, cancels int
		var trade string
		e := admin.QueryRow(ctx, `SELECT
		(SELECT "BI2XUSD"::bigint FROM public.user_balances WHERE user_id='fixture-payer'),
		(SELECT "BI2XUSD"::bigint FROM public.user_balances WHERE user_id='fixture-payee'),
		(SELECT "BI2XUSD_locked"::bigint FROM public.user_balances WHERE user_id='fixture-payer'),
		(SELECT "BI2XUSD_locked"::bigint FROM public.user_balances WHERE user_id='fixture-payee'),
		(SELECT sum(position_locked_raw)::bigint FROM bitdx_v2_authority.ordinary_position_holds_v1),
		(SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1),
		(SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1),
		(SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1),
		(SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE (receipt->>'kind')='cancel'
		 ),
		(SELECT COALESCE(sum(locked_before-locked_after),0)::bigint FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE (receipt->>'kind')='cancel'),
		(SELECT trade_id FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1)`).Scan(&pTotal, &sTotal, &pLocked, &sLocked, &position, &matched, &holdReceipts, &fillReceipts, &cancels, &released, &trade)
		wantPTotal, wantSTotal := int64(80_000_000), int64(20_000_000)
		wantLocked, wantPosition, wantReleased := int64(10_000_000), int64(2_500_000), int64(0)
		wantHolds, wantCancelN := 2, 0
		if fees {
			wantPTotal -= nativeOwnedMakerFee
			wantSTotal -= nativeOwnedTakerFee
			wantLocked, wantPosition = 12_033_751, 3_000_000
		}
		if wantCancel {
			wantReleased = wantLocked - wantPosition
			wantLocked, wantHolds, wantCancelN = wantPosition, 3, 1
		}
		if e != nil || pTotal != wantPTotal || sTotal != wantSTotal || pLocked != wantLocked || sLocked != wantPosition ||
			position != 2*wantPosition || matched != 1 || trade == "" || holdReceipts != wantHolds || fillReceipts != 1 ||
			cancels != wantCancelN || released != wantReleased {
			t.Fatalf("native owned ledger mismatch total=%d/%d locked=%d/%d lots=%d counts=%d/%d/%d/%d released=%d trade=%q: %v",
				pTotal, sTotal, pLocked, sLocked, position, matched, holdReceipts, fillReceipts, cancels, released, trade, e)
		}
		if fees {
			verifyFees(false)
		}
		return trade
	}
	fence := func(g int64) {
		t.Helper()
		d := sha256.Sum256([]byte(nativeOwnedToken(g)))
		if _, e := admin.Exec(ctx, "UPDATE bitdx_v2_authority.fixture_writer_fences SET writer_generation=$1,lease_token_sha256=$2", g, d[:]); e != nil {
			t.Fatal(e)
		}
		if _, e := admin.Exec(ctx, "UPDATE bitdx_v2_authority.ordinary_hold_leases_v1 SET generation=$1,token_digest=$2", g, d[:]); e != nil {
			t.Fatal(e)
		}
	}
	runPhase("match", "", 7)
	trade := readLedger(false)
	fence(8)
	runPhase("cancel", trade, 8)
	if readLedger(true) != trade {
		t.Fatal("cancel changed the committed trade ID")
	}
	fence(9)

	// The caller already proved pgdir/data is the real fixture data_directory.
	// Restart only that disposable cluster, not any configured service.
	admin.Reset()
	pgBin := os.Getenv("BITDX_LAB_PG_BIN")
	if pgBin == "" {
		pgBin = "/Library/PostgreSQL/18/bin"
	}
	pg := exec.CommandContext(ctx, filepath.Join(pgBin, "pg_ctl"), "-D", filepath.Join(pgdir, "data"), "-l", filepath.Join(pgdir, "pg.log"), "-m", "fast", "-w", "restart")
	if raw, e := pg.CombinedOutput(); e != nil {
		t.Fatalf("disposable PostgreSQL restart: %v %s", e, raw)
	}
	runPhase("recover", trade, 9)
	if readLedger(true) != trade {
		t.Fatal("cold exact replay changed ledger")
	}
	if fees {
		verifyFees(true)
		verifyFees(false)
		t.Log("fee-bearing native partial: maker 0.006251, taker 0.011251, escrow 0.017502 BI2XUSD; exact cancel and cold replay; escrow debit and unfunded Treasury allocation denied")
	}
	t.Log("unseeded native /order → real PostgreSQL reserve and fill → exact owner cancel and lost ACK → PostgreSQL/matcher restart")
}
