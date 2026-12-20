//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"io"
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
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeCanonicalFuturesV2OwnedTransport(t *testing.T) {
	if os.Getenv("BITDX_NATIVE_STANDARD_OWNED_HTTP") != "1" {
		t.Skip("owned disposable canonical transport only")
	}
	dsn, ownerDSN, dir := os.Getenv("DEX_CANONICAL_OWNED_HTTP_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_OWNER_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_TEST_DIR")
	c, ce := pgxpool.ParseConfig(dsn)
	o, oe := pgxpool.ParseConfig(ownerDSN)
	f, fe := os.Lstat(dir)
	root, re := filepath.EvalSymlinks(dir)
	const db = "bitdx_canonical_treasury_fixture"
	if ce != nil || oe != nil || fe != nil || re != nil || !f.IsDir() || f.Mode().Perm() != 0700 ||
		(filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") || !strings.HasPrefix(filepath.Base(root), "bitdx-canonical-treasury-native-") ||
		c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.User != repo.StandardV2OwnedRole || c.ConnConfig.Database != db ||
		c.ConnConfig.TLSConfig == nil || c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 ||
		o.ConnConfig.Host != dir || o.ConnConfig.User != "bitdx_fixture_owner" || o.ConnConfig.Database != db ||
		o.ConnConfig.TLSConfig != nil || len(o.ConnConfig.Fallbacks) != 0 || c.ConnConfig.Port != o.ConnConfig.Port {
		t.Fatal("not the owned loopback TLS fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 35*time.Second)
	defer cancel()
	admin, e := pgxpool.NewWithConfig(ctx, o)
	if e != nil {
		t.Fatal("owner fixture unavailable")
	}
	defer admin.Close()
	var data string
	if admin.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&data) != nil {
		t.Fatal("owned fixture unverified")
	}
	real, e := filepath.EvalSymlinks(data)
	if e != nil || real != filepath.Join(root, "data") {
		t.Fatal("not the fixture PostgreSQL data")
	}
	const symbol, release, writer, uri = "BTC-BI2XUSD", "canonical-fixture-release", "wallet-fixture-writer", "spiffe://fixture.local/owned-transport"
	const token, nextToken = "fixture-current-owned-writer-token", "fixture-next-owned-writer-token-0001"
	const ep, gen = 11, 14
	authority, e := repo.NewStandardV2OwnedAuthorityClient(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: release, Epoch: ep, SymbolsCSV: symbol})
	if e != nil {
		t.Fatal(e)
	}
	defer authority.Close()
	if e = authority.Check(ctx); e != nil {
		t.Fatal("private native SQL role not approved", e)
	}
	server := func(wantURI string) (*httptest.Server, *http.Client) {
		t.Helper()
		mx, e := NewStandardV2OwnedEndpoint([]StandardV2SettlementEndpointGrant{{Contract: symbol, Writer: writer, ClientURI: wantURI, ReleaseRef: release, ReleaseEpoch: ep}}, authority.Dispatch)
		if e != nil {
			t.Fatal(e)
		}
		if os.Getenv("BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF") == "1" {
			mx = nativeGatewayOwnedRoute(t, admin, mx, StandardV2SettlementEndpointGrant{
				Contract: symbol, Writer: writer, ClientURI: wantURI, ReleaseRef: release, ReleaseEpoch: ep,
			})
		}
		f := newNativeSettlementInteropTLS(t, uri)
		s := httptest.NewUnstartedServer(mx)
		s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: f.ca, Certificates: []tls.Certificate{f.server}}
		s.StartTLS()
		t.Cleanup(s.Close)
		cl := s.Client()
		cl.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{f.writer}
		return s, cl
	}
	srv, client := server(uri)
	use := func(s *httptest.Server, cl *http.Client, req repo.StandardV2OwnedRequest, ticket string, generation int, extra map[string]string, want int) repo.StandardV2OwnedReply {
		t.Helper()
		var out repo.StandardV2OwnedReply
		raw, _ := json.Marshal(req)
		r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+StandardFuturesV2OwnedPath, bytes.NewReader(raw))
		if e != nil {
			t.Fatal(e)
		}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-BitDx-Writer", writer)
		r.Header.Set("X-BitDx-Writer-Epoch", strconv.Itoa(generation))
		lease := token
		if generation == gen+1 {
			lease = nextToken
		}
		r.Header.Set("X-BitDx-Lease-Token", lease)
		if ticket != "" {
			r.Header.Set("X-BitDx-Gateway-Ticket", ticket)
		}
		for k, v := range extra {
			r.Header.Set(k, v)
		}
		resp, e := cl.Do(r)
		if e != nil {
			t.Fatal(e)
		}
		defer resp.Body.Close()
		if resp.StatusCode != want {
			raw, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
			t.Fatalf("%s got HTTP %d want %d: %s", req.Operation, resp.StatusCode, want, raw)
		}
		if want == 200 && json.NewDecoder(resp.Body).Decode(&out) != nil {
			t.Fatal("invalid owned authority response")
		}
		return out
	}
	get := func(id, cid string) repo.StandardV2OwnedRequest {
		t.Helper()
		r := repo.StandardV2OwnedRequest{Operation: "admit", Symbol: symbol, ApprovalID: id, ClientID: cid}
		if e := admin.QueryRow(ctx, `SELECT account,order_key,payload FROM fixture_owned.requests WHERE approval=$1`, id).
			Scan(&r.Account, &r.OrderID, &r.Payload); e != nil {
			t.Fatal(e)
		}
		return r
	}
	tickets := map[string]string{}
	tkt := func(id string) string {
		if ticket, ok := tickets[id]; ok {
			return ticket
		}
		return "native-owned-gateway-ticket-" + id
	}
	maker := get("approve-maker-a", "buyer-a-0001")
	taker := get("approve-taker", "seller-0001")
	var handoffCheckpoint nativeGatewaySignedSnapshot
	if os.Getenv("BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF") == "1" {
		maker, taker, tickets = nativeGatewaySignedHandoff(t, ctx, admin, o)
		handoffCheckpoint = nativeGatewayHandoffSnapshot(t, ctx, admin, StandardV2SettlementEndpointGrant{
			Contract: symbol, Writer: writer, ClientURI: uri, ReleaseRef: release, ReleaseEpoch: ep,
		}, gen)
		if len(handoffCheckpoint.Snapshot) == 0 || len(handoffCheckpoint.Manifest) == 0 || len(handoffCheckpoint.Signature) == 0 ||
			len(handoffCheckpoint.SignerPubKey) == 0 {
			t.Fatal("missing independent canonical signed state for native held-lane handoff")
		}
	}
	wrongScope := maker
	wrongScope.Symbol = "ETH-BI2XUSD"
	other, otherClient := server("spiffe://fixture.local/other-workload")
	use(other, otherClient, maker, tkt(maker.ApprovalID), gen, nil, 403)
	use(srv, client, wrongScope, tkt(maker.ApprovalID), gen, nil, 403)
	use(srv, client, maker, tkt(maker.ApprovalID), gen-1, nil, 409)
	use(srv, client, maker, "", gen, nil, 401)
	use(srv, client, maker, tkt(taker.ApprovalID), gen, nil, 409)
	use(srv, client, maker, tkt(maker.ApprovalID), gen, map[string]string{"Authorization": "Bearer public-fixture-login"}, 401)
	var count int
	if e := admin.QueryRow(ctx, `SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1`).Scan(&count); e != nil || count != 0 {
		t.Fatalf("denied owner transport altered funds/receipts: %d %v", count, e)
	}
	fresh := use(srv, client, maker, tkt(maker.ApprovalID), gen, nil, 200)
	retry := use(srv, client, maker, tkt(maker.ApprovalID), gen, nil, 200)
	makerDigest := sha256.Sum256(maker.Payload)
	if fresh.Receipt == nil || fresh.Receipt.Replayed || retry.Receipt == nil || !retry.Receipt.Replayed ||
		fresh.Receipt.EffectID != retry.Receipt.EffectID || fresh.Receipt.WriterEpoch != gen || retry.Receipt.WriterEpoch != gen ||
		fresh.Receipt.CommandDigest != hex.EncodeToString(makerDigest[:]) || retry.Receipt.CommandDigest != fresh.Receipt.CommandDigest {
		t.Fatal("native owned admission retry did not return same receipt")
	}
	seal := func(in repo.StandardV2OwnedRequest, v int64) repo.StandardV2OwnedRequest {
		return repo.StandardV2OwnedRequest{Operation: "seal", Symbol: symbol, OrderID: in.OrderID, Account: in.Account, ClientID: in.ClientID, Version: v}
	}
	if got := use(srv, client, seal(maker, 1), "", gen, nil, 200); got.Outcome != "RESTING" {
		t.Fatal("maker did not seal canonical resting")
	}
	if got := use(srv, client, taker, tkt(taker.ApprovalID), gen, nil, 200); got.Receipt == nil || got.Receipt.Replayed {
		t.Fatal("taker not independently admitted")
	}
	use(srv, client, seal(taker, 1), "", gen, nil, 409)

	type marketScope struct {
		Symbol, Release, Writer, Checkpoint string
		Epoch                               int64
		DrainOnly                           bool
	}
	type leg struct {
		ID, Account, ClientID, Side         string
		PriceRaw, QtyRaw, FillRaw, Leverage int64
	}
	type match struct {
		Scope                      marketScope
		TradeID, Currency          string
		Buyer, Seller              leg
		MakerOrderID, TakerOrderID string
		PriceRaw, QtyRaw           int64
		ExecutedAt                 string
	}
	m := match{Scope: marketScope{symbol, release, writer, "fixture-owned-checkpoint", ep, false},
		TradeID: "native-owned-http-trade", Currency: "BI2XUSD",
		Buyer:        leg{maker.OrderID, maker.Account, maker.ClientID, "BUY", 10000000000, 200000000, 0, 5},
		Seller:       leg{taker.OrderID, taker.Account, taker.ClientID, "SELL", 10000000000, 100000000, 0, 5},
		MakerOrderID: maker.OrderID, TakerOrderID: taker.OrderID, PriceRaw: 10000000000, QtyRaw: 100000000, ExecutedAt: time.Now().UTC().Format(time.RFC3339Nano)}
	body, _ := json.Marshal(m)
	req := repo.StandardV2OwnedRequest{Operation: "prepare", Symbol: symbol, Payload: body}
	p := use(srv, client, req, "", gen, nil, 200).Preparation
	q := use(srv, client, req, "", gen, nil, 200).Preparation
	s := sha256.Sum256(body)
	if p == nil || q == nil || p.Replayed || !q.Replayed || p.EffectID != q.EffectID || p.EvidenceID != q.EvidenceID ||
		p.CandidateDigest != hex.EncodeToString(s[:]) {
		t.Fatal("immutable native proof mismatch")
	}
	m.TradeID = "changed-native-proof-trade"
	req.Payload, _ = json.Marshal(m)
	use(srv, client, req, "", gen, nil, 409)
	// The role-guarded proof route did not execute the fill. Exercise the
	// existing canonical wallet as the fixture's independent effect owner.
	if os.Getenv("BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF") == "1" {
		cmd := w.Command{Version: 2, Kind: "execute", EffectID: p.EffectID, Symbol: symbol, EvidenceID: p.EvidenceID}
		initial := nativeGatewayFixtureExecute(t, ctx, client, srv.URL, writer, token, gen, cmd)
		exact := nativeGatewayFixtureExecute(t, ctx, client, srv.URL, writer, token, gen, cmd)
		if !exact.Replayed || exact.EffectID != initial.EffectID || exact.CommandDigest != initial.CommandDigest || exact.WriterEpoch != initial.WriterEpoch {
			t.Fatal("same native settlement did not return its original exact receipt")
		}
	} else {
		tx, e := admin.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		lease := sha256.Sum256([]byte(token))
		wire, _ := json.Marshal(w.Command{Version: 2, Kind: "execute", EffectID: p.EffectID, Symbol: symbol, EvidenceID: p.EvidenceID})
		if _, e = tx.Exec(ctx, `SELECT bitdx_v2_authority.apply_ordinary_opening_fill_v1($1,$2,$3,$4,$5,$6,$7,$8)`,
			release, ep, symbol, gen, writer, p.EffectID, wire, lease[:]); e != nil {
			t.Fatal(e)
		}
		if e = tx.Commit(ctx); e != nil {
			t.Fatal(e)
		}
	}
	if got := use(srv, client, seal(taker, 2), "", gen, nil, 200); got.Outcome != "FILLED" {
		t.Fatal("taker seal not canonical")
	}
	nextLease := sha256.Sum256([]byte(nextToken))
	if _, e = admin.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_hold_leases_v1 SET generation=$2,token_digest=$3 WHERE symbol=$1`, symbol, gen+1, nextLease[:]); e != nil {
		t.Fatal(e)
	}
	use(srv, client, maker, tkt(maker.ApprovalID), gen, nil, 409)
	// Rebuild the private endpoint and PostgreSQL client before retrying under
	// the new lease. The original reserve has already partially filled.
	nextAuthority, e := repo.NewStandardV2OwnedAuthorityClient(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: release, Epoch: ep, SymbolsCSV: symbol})
	if e != nil {
		t.Fatal(e)
	}
	defer nextAuthority.Close()
	originalAuthority := authority
	authority = nextAuthority
	restarted, restartedClient := server(uri)
	originalAuthority.Close()
	actual := use(restarted, restartedClient, maker, tkt(maker.ApprovalID), gen+1, nil, 200).Receipt
	if actual == nil || *actual != *retry.Receipt {
		t.Fatalf("next generation did not receive original reserve proof: %#v", actual)
	}
	var durableDigest string
	var durableGeneration int
	if e = admin.QueryRow(ctx, `SELECT encode(command_digest,'hex'),generation FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id=$1`, actual.EffectID).
		Scan(&durableDigest, &durableGeneration); e != nil || durableDigest != actual.CommandDigest || int64(durableGeneration) != actual.WriterEpoch {
		t.Fatal("transport metadata differs from its immutable custody receipt", e)
	}
	if _, e = admin.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_hold_leases_v1 SET active=false WHERE symbol=$1`, symbol); e != nil {
		t.Fatal(e)
	}
	use(restarted, restartedClient, maker, tkt(maker.ApprovalID), gen+1, nil, 409)
	use(restarted, restartedClient, seal(taker, 2), "", gen+1, nil, 409)
	var holds, proofs, receipts, events int
	if e = admin.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_opening_preparations_v1),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1)`).Scan(&holds, &proofs, &receipts, &events); e != nil || holds != 2 || proofs != 1 || receipts != 1 || events != 1 {
		t.Fatalf("unexpected native effects: %d/%d/%d/%d %v", holds, proofs, receipts, events, e)
	}
	t.Log("native private mTLS owned gateway/lease denied spoofing and stale scope; one exact opening proof and audit across authenticated retries")
}
