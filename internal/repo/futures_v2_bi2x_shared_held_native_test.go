package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const bi2xHeldWriterProc = "bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1(text,bigint,text,bigint,text,bytea,text,bytea,text,text,text,text,text,bigint,bytea,bytea)"
const bi2xHeldWriterRole = "bitdx_futures_v2_bi2x_held_writer"

func TestNativeBI2XHeldSharedCanonicalLedger(t *testing.T) {
	if os.Getenv("BITDX_BI2X_SHARED_NATIVE") != "1" {
		t.Skip("owned shared-ledger BI2X rehearsal only")
	}
	limit := 40 * time.Second
	if os.Getenv("BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE") == "1" {
		limit = 165 * time.Second
	}
	ctx, cancel := context.WithTimeout(context.Background(), limit)
	defer cancel()
	work, e := filepath.EvalSymlinks(os.Getenv("DEX_BI2X_SHARED_TEST_DIR"))
	info, ie := os.Lstat(work)
	const database = "bitdx_bi2x_shared_fixture"
	if e != nil || ie != nil || !info.IsDir() || info.Mode().Perm() != 0700 || (filepath.Dir(work) != "/tmp" && filepath.Dir(work) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(work), "bitdx-bi2x-shared-native-") {
		t.Fatal("unexpected shared native fixture")
	}
	parse := func(env, role string, owner bool) *pgxpool.Config {
		t.Helper()
		d, e := pgxpool.ParseConfig(os.Getenv(env))
		if e != nil {
			t.Fatal("invalid native fixture DSN")
		}
		host := d.ConnConfig.Host
		if owner {
			host, e = filepath.EvalSymlinks(host)
			if e != nil || host != work {
				t.Fatal("not the fixture socket")
			}
		} else if host != "127.0.0.1" || d.ConnConfig.TLSConfig == nil || d.ConnConfig.TLSConfig.InsecureSkipVerify {
			t.Fatal("not the fixture TLS connection")
		}
		if d.ConnConfig.Database != database || d.ConnConfig.User != role || len(d.ConnConfig.Fallbacks) != 0 {
			t.Fatal("unexpected native role or database")
		}
		return d
	}
	adminConfig := parse("DEX_BI2X_SHARED_OWNER_DSN", "bitdx_fixture_owner", true)
	link := func(c *pgxpool.Config) *pgxpool.Pool {
		t.Helper()
		if c.ConnConfig.Port != adminConfig.ConnConfig.Port {
			t.Fatal("fixture port differs")
		}
		p, e := pgxpool.NewWithConfig(ctx, c)
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(p.Close)
		return p
	}
	admin := link(adminConfig)
	writer := link(parse("DEX_BI2X_SHARED_WRITER_DSN", bi2xHeldWriterRole, false))
	_ = parse("DEX_BI2X_SHARED_READER_DSN", BI2XHeldRole, false)
	stock := parse("DEX_BI2X_SHARED_STOCK_DSN", StandardV2RecoveryRole, false)
	const rel, writerID, token = "canonical-fixture-release", "fixture-independent-bi2x-writer", "fixture-only-bi2x-held-lease-token"
	const ep, gen = 11, 15
	const anchor, next = "fixture-bi2x-independent-anchor", "fixture-bi2x-postfill-checkpoint"
	const btcWriter, btcToken = "wallet-fixture-writer", "fixture-current-owned-writer-token"
	const custodyAcct, custodyRef, fundRef = "fixture-bi2x-ordinary", "fixture-independent-bi2x-custody", "fixture-bi2x-funding-receipt"
	var rawDir string
	if e := admin.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&rawDir); e != nil {
		t.Fatal(e)
	}
	actual, e := filepath.EvalSymlinks(rawDir)
	if e != nil || actual != filepath.Join(work, "data") {
		t.Fatal("not owned fixture cluster")
	}
	checkNegative := func(e error, code string) {
		t.Helper()
		var pg *pgconn.PgError
		if !errors.As(e, &pg) || pg.Code != code {
			t.Fatalf("want PostgreSQL %s, got %v", code, e)
		}
	}
	do := func(sql string, args ...any) {
		t.Helper()
		if _, e := admin.Exec(ctx, sql, args...); e != nil {
			t.Fatal(e)
		}
	}
	prior := func() string {
		t.Helper()
		var s string
		e := admin.QueryRow(ctx, `SELECT jsonb_build_object('leases',(SELECT jsonb_agg(to_jsonb(l) ORDER BY symbol) FROM bitdx_v2_authority.ordinary_hold_leases_v1 l
		  WHERE symbol<>'BI2X-BI2XUSD'), 'receipts',(SELECT jsonb_agg(to_jsonb(r) ORDER BY effect_id) FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r
		  WHERE symbol<>'BI2X-BI2XUSD'),'cash',(SELECT jsonb_agg(to_jsonb(b) ORDER BY user_id) FROM public.user_balances b WHERE user_id IN
		  ('fixture-btc-ordinary','owned-maker-a','owned-maker-b','owned-taker-s','owned-no-funds')),'pool',(SELECT to_jsonb(c) FROM bitdx_v2_authority.ordinary_close_pools_v1 c WHERE symbol='BTC-BI2XUSD'))::text`).Scan(&s)
		if e != nil {
			t.Fatal(e)
		}
		return s
	}
	before := prior()
	pub, private, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	keyHash := sha256.Sum256(pub)
	runtime := sha256.Sum256([]byte("synthetic independent full BI2X hosted rehearsal, never production assent"))
	badRuntime := sha256.Sum256([]byte("not the independently approved runtime"))
	lease := sha256.Sum256([]byte(token))
	pins := BI2XHeldRecoveryPins{BI2XHeldSymbol, "BI2XUSD", "v2mark:BI2X", "bitdxfeed:BI2X", hex.EncodeToString(runtime[:]), true, pub}
	reader := func(p BI2XHeldRecoveryPins) *BI2XHeldRecovery {
		t.Helper()
		r, e := NewBI2XHeldRecovery(ctx, os.Getenv("DEX_BI2X_SHARED_READER_DSN"), rel, ep, p)
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(r.Close)
		return r
	}
	x := reader(pins)
	id := StandardV2WriteIdentity{Symbol: BI2XHeldSymbol, WriterID: writerID, LeaseToken: token, ReleaseRef: rel, ReleaseEpoch: ep, Generation: gen, OrderMode: "LIMIT_GTC"}
	btc := StandardV2WriteIdentity{Symbol: "BTC-BI2XUSD", WriterID: btcWriter, LeaseToken: btcToken, ReleaseRef: rel, ReleaseEpoch: ep, Generation: 14, OrderMode: "LIMIT_GTC"}
	fixtureAnchor := func(id StandardV2WriteIdentity, ref string, seq int64) string {
		t.Helper()
		var snap string
		if e := admin.QueryRow(ctx, `SELECT bitdx_v2_authority.build_ordinary_recovery_snapshot_v1($1,$2,$3)`, rel, ep, id.Symbol).Scan(&snap); e != nil {
			t.Fatal(e)
		}
		h := sha256.Sum256([]byte(snap))
		now := time.Now().UTC()
		m := RecoveryManifest{Version: 1, Symbol: id.Symbol, ReleaseRef: rel, ReleaseEpoch: ep, Writer: id.WriterID, Generation: id.Generation,
			CheckpointRef: ref, Sequence: seq, ApprovalRef: "fixture-independent-checkpoint-issuer", Product: "LIMIT_GTC", Currency: "BI2XUSD",
			IssuedAt: now.Add(-time.Second), ExpiresAt: now.Add(3 * time.Minute), SnapshotSHA256: hex.EncodeToString(h[:]), V1Drained: true}
		raw, _ := json.Marshal(m)
		do(`INSERT INTO bitdx_v2_authority.ordinary_recovery_checkpoints_v1 VALUES($1,$2,$3,$4,$5,$6,$7)`, rel, ep, id.Symbol, seq, ref, raw, ed25519.Sign(private, raw))
		return snap
	}
	fixtureAnchor(btc, "fixture-before-bi2x-btc-anchor", 2)
	stockReader, e := NewStandardV2RecoveryReader(ctx, os.Getenv("DEX_BI2X_SHARED_STOCK_DSN"),
		StandardV2WriteScope{ReleaseRef: rel, Epoch: ep, SymbolsCSV: "BTC-BI2XUSD"}, pub)
	if e != nil {
		t.Fatal(e)
	}
	defer stockReader.Close()
	btcReq := StandardV2RecoveryRequest{Symbol: btc.Symbol, CheckpointRef: "fixture-before-bi2x-btc-anchor", MinimumSequence: 2}
	old, e := stockReader.Read(ctx, btc, btcReq)
	if e != nil {
		t.Fatal("original nine-contract recovery broken", e)
	}
	stockPool := link(stock)
	standardDenied := func() {
		t.Helper()
		tx, e := stockPool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable, AccessMode: pgx.ReadOnly})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		_, e = tx.Exec(ctx, `SELECT * FROM bitdx_v2_authority.read_ordinary_recovery_snapshot_v1($1,$2,$3,$4,$5,$6,1,$7)`, rel, ep, id.Symbol, writerID, gen, lease[:], anchor)
		checkNegative(e, "P8701")
	}
	_, e = admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
	VALUES($1,$2,$3,$4,$5,$6,clock_timestamp()+interval '5 minutes',clock_timestamp()+interval '3 minutes',true)`, rel, ep, id.Symbol, writerID, gen, lease[:])
	checkNegative(e, "P8701")
	do(`INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
	VALUES($1,$2,$3,$4,14,sha256('fixture-earlier-bi2x-fence'::bytea),clock_timestamp()+interval '5 minutes',clock_timestamp()+interval '3 minutes',false)`, rel, ep, id.Symbol, writerID)
	fixtureAnchor(id, anchor, 1)
	do(`INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_approvals_v1(release_ref,release_epoch,symbol,asset,mark_key,source_id,writer_id,generation,writer_token_digest,
	 checkpoint_ref,checkpoint_pubkey_digest,runtime_digest,market_approval_ref,writer_approval_ref,custody_approval_ref,checkpoint_approval_ref,
	 custody_user_id,funding_receipt_ref,approved_at,expires_at)
	VALUES($1,$2,$3,'BI2XUSD','v2mark:BI2X','bitdxfeed:BI2X',$4,$5,$6,$7,$8,$9,'fixture-bi2x-market','fixture-bi2x-writer',
	 $10,'fixture-bi2x-signer',$11,$12,clock_timestamp()-interval '1 second',clock_timestamp()+interval '8 minutes')`,
		rel, ep, id.Symbol, writerID, gen, lease[:], anchor, keyHash[:], runtime[:], custodyRef, custodyAcct, fundRef)
	do(`UPDATE bitdx_v2_authority.ordinary_hold_leases_v1 SET generation=$2,token_digest=$3,active=true
	  WHERE symbol=$1`, id.Symbol, gen, lease[:])
	standardDenied()
	type input struct {
		op                                                 string
		approval, account, client, oid, ver, gate, payload any
	}
	call := func(book, checkpoint string, digest []byte, a input) ([]byte, error) {
		t.Helper()
		tx, e := beginStandardV2PrivateRole(ctx, writer, bi2xHeldWriterRole, bi2xHeldWriterProc, pgx.ReadWrite)
		if e != nil {
			return nil, e
		}
		defer tx.Rollback(ctx)
		var got []byte
		e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16)`,
			rel, ep, book, gen, writerID, lease[:], checkpoint, digest, a.op, a.approval, a.account, a.client, a.oid, a.ver, a.gate, a.payload).Scan(&got)
		if e != nil {
			return nil, e
		}
		return got, tx.Commit(ctx)
	}
	activeCheckpoint := anchor
	expect := func(a input) StandardV2OwnedReply {
		t.Helper()
		raw, e := call(id.Symbol, activeCheckpoint, runtime[:], a)
		if e != nil {
			t.Fatal(a.op, e)
		}
		var o StandardV2OwnedReply
		if !decodeCanonicalRecovery(raw, &o) {
			t.Fatal("bad held native reply")
		}
		return o
	}
	abs := StandardV2RecoveryRequest{Symbol: id.Symbol, CheckpointRef: anchor, MinimumSequence: 1}
	if _, e := x.Read(ctx, id, abs); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("BTC funding improperly backed BI2X recovery", e)
	}
	_, e = call(id.Symbol, anchor, runtime[:], input{op: "confirmOpening", oid: "book-" + strings.Repeat("a", 64)})
	checkNegative(e, "P8701")
	fundRaw := int64(40_000_000)
	if os.Getenv("BITDX_BI2X_COMPOUND_TEST_SHORTFALL") == "1" {
		if os.Getenv("BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE") != "1" {
			t.Fatal("shortfall reserved for the exact native combined demo checks")
		}
		fundRaw = 19_999_999
	}
	do(`INSERT INTO bitdx_v2_authority.ordinary_close_allocation_proofs_v1 VALUES($1,$2,$3,$4,'BI2XUSD',$7,$7,$5,$6,clock_timestamp()+interval '10 minutes',true)`, rel, ep, id.Symbol, custodyAcct, fundRef, custodyRef, fundRaw)
	tx, e := admin.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
	if e != nil {
		t.Fatal(e)
	}
	defer tx.Rollback(ctx)
	if _, e = tx.Exec(ctx, `SELECT bitdx_v2_authority.register_ordinary_close_pool_v1($1,$2,$3)`, rel, ep, id.Symbol); e != nil {
		t.Fatal(e)
	}
	if e = tx.Commit(ctx); e != nil {
		t.Fatal(e)
	}
	if _, e := x.Read(ctx, id, abs); e != nil {
		t.Fatal("scoped opening anchor denied", e)
	}
	_, e = call(id.Symbol, anchor, runtime[:], input{op: "cancel"})
	checkNegative(e, "P8703")
	_, e = call(id.Symbol, anchor, runtime[:], input{op: "close"})
	checkNegative(e, "P8703")
	do(`GRANT SELECT ON bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 TO bitdx_futures_v2_bi2x_held_recovery`)
	if _, e := x.Read(ctx, id, abs); !errors.Is(e, ErrStandardV2WriteUnavailable) {
		t.Fatal("overbroad role read allowed", e)
	}
	do(`REVOKE SELECT ON bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 FROM bitdx_futures_v2_bi2x_held_recovery`)
	_, e = call("ETH-BI2XUSD", anchor, runtime[:], input{op: "confirmOpening", oid: "book-" + strings.Repeat("a", 64)})
	checkNegative(e, "P8701")
	_, e = call(id.Symbol, anchor, badRuntime[:], input{op: "confirmOpening", oid: "book-" + strings.Repeat("a", 64)})
	checkNegative(e, "P8701")
	do(`INSERT INTO bitdx_v2_authority.owned_opening_release_v1 VALUES($1,$2,$3,'fixture-bi2x-exact-opening-release',
	  'fixture-bi2x-opening-custody','fixture-bi2x-cash-reconcile','fixture-bi2x-recovery','fixture-bi2x-proc-review',
	  clock_timestamp()-interval '1 second',clock_timestamp()+interval '5 minutes',true,true,true,true,true,true,true)`, rel, ep, id.Symbol)

	issue := func(acct, client, side string, qty, cash, px int64) (input, ownedTransportLeg) {
		t.Helper()
		const leverage = 5
		const policyID = "fixture-bi2x-independent-policy"
		do(`INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES($1,'FUTURES',$2,0)`, acct, cash)
		do(`SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1($1,$2,$3,'fixture-independently-drained-bi2x-demo-account')`, acct, rel, ep)
		oid := ownedOrderHex(id.Symbol, rel, acct, client)
		ap := "fixture-bi2x-approved-" + client
		b, _ := json.Marshal(w.Command{Version: 2, Kind: "reserve", EffectID: "reserve-" + oid, Symbol: id.Symbol, PolicyID: policyID, OrderID: oid, UserID: acct,
			RiskRaw: (qty / 100_000_000) * (px / 100_000_000) * 1_000_000 / 5, QtyRaw: qty, LimitPriceRaw: px, MaxPriceRaw: px, Leverage: leverage, Side: side, TimeInForce: "GTC"})
		d := sha256.Sum256(b)
		ticket := sha256.Sum256([]byte("fixture independently staged " + ap))
		do(`INSERT INTO bitdx_v2_authority.ordinary_owned_place_approvals_v1 VALUES
		 ($1,$2,$3,$4,$5,$6,$7,$8,'fixture-bi2x-independent-gateway','fixture-exact-custody-owner','fixture-alt-policy',
		  $9,$10,$11,$12,$13,$13,5,50,0,0,0,500000,clock_timestamp()-interval '1 second',clock_timestamp()+interval '3 minutes')`,
			ap, rel, ep, id.Symbol, activeCheckpoint, acct, client, ticket[:], d[:], policyID, side, qty, px)
		dir := "BUY"
		if side == "SHORT" {
			dir = "SELL"
		}
		return input{op: "admit", approval: ap, account: acct, client: client, oid: oid, gate: ticket[:], payload: b},
			ownedTransportLeg{ID: oid, Account: acct, ClientID: client, Side: dir, PriceRaw: px, QtyRaw: qty, Leverage: leverage}
	}
	maker, buy := issue("fixture-bi2x-maker", "bi2x-bid", "LONG", 200000000, 100000000, 10_000_000_000)
	taker, sell := issue("fixture-bi2x-taker", "bi2x-ask", "SHORT", 100000000, 100000000, 10_000_000_000)
	notFunded, _ := issue("fixture-bi2x-underfunded", "bi2x-poor", "LONG", 100000000, 1, 10_000_000_000)
	_, e = call(id.Symbol, anchor, runtime[:], notFunded)
	checkNegative(e, "P8702")
	if got := expect(maker); got.Receipt == nil {
		t.Fatal("canonical BI2X reserve absent")
	}
	if got := expect(input{op: "seal", account: maker.account, client: maker.client, oid: maker.oid, ver: int64(1)}); got.Outcome != "RESTING" {
		t.Fatal("unconfirmed BI2X maker")
	}
	if got := expect(taker); got.Receipt == nil {
		t.Fatal("canonical BI2X taker reserve absent")
	}
	c := ownedTransportCandidate{Scope: ownedTransportScope{Symbol: id.Symbol, Release: rel, Writer: writerID, Checkpoint: anchor, Epoch: ep},
		TradeID: "fixture-bi2x-one-fill", Currency: "BI2XUSD", Buyer: buy, Seller: sell, MakerOrderID: buy.ID, TakerOrderID: sell.ID, PriceRaw: buy.PriceRaw, QtyRaw: sell.QtyRaw,
		ExecutedAt: time.Now().UTC().Format(time.RFC3339Nano)}
	b, _ := json.Marshal(c)
	p := expect(input{op: "prepare", payload: b}).Preparation
	if p == nil {
		t.Fatal("canonical BI2X proof absent")
	}
	fill, _ := json.Marshal(w.Command{Version: 2, Kind: "execute", Symbol: id.Symbol, EffectID: p.EffectID, EvidenceID: p.EvidenceID})
	proof := expect(input{op: "execute", oid: p.EffectID, payload: fill}).OpeningConfirmation
	if proof == nil || proof.TradeID != c.TradeID || proof.EvidenceID != p.EvidenceID {
		t.Fatal("BI2X wallet proof mismatch")
	}
	_, e = call(id.Symbol, anchor, runtime[:], input{op: "execute", oid: p.EffectID, payload: fill})
	checkNegative(e, "P8701")
	if q := expect(input{op: "confirmOpening", oid: p.EffectID}).OpeningConfirmation; q == nil || *q != *proof {
		t.Fatal("opening receipt changed on exact confirmation")
	}
	if q := expect(input{op: "seal", account: taker.account, client: taker.client, oid: taker.oid, ver: int64(2)}); q.Outcome != "FILLED" {
		t.Fatal("unconfirmed BI2X taker")
	}
	after := fixtureAnchor(id, next, 2)
	req := StandardV2RecoveryRequest{Symbol: id.Symbol, CheckpointRef: next, MinimumSequence: 2}
	out, e := x.Read(ctx, id, req)
	if e != nil || string(out.Snapshot) != after {
		t.Fatal("real shared-ledger BI2X signed recovery failed", e)
	}
	var state canonicalRecoveryView
	if !decodeCanonicalRecovery(out.Snapshot, &state) || len(state.Orders) != 1 || len(state.Positions) != 2 || len(state.Outbox) != 1 || state.Outbox[0].EffectID != p.EffectID {
		t.Fatal("BI2X held state or event count differs")
	}
	if os.Getenv("BITDX_BI2X_RESTING_INSPECTION_NATIVE") == "1" {
		activeCheckpoint = next
		inspectorConfig := parse("DEX_BI2X_HELD_OPENING_INSPECTOR_DSN", BI2XHeldOpeningInspectorRole, false)
		ownRead := link(inspectorConfig)
		markPub, markSecret, e := ed25519.GenerateKey(rand.Reader)
		if e != nil {
			t.Fatal(e)
		}
		intentPub, intentSecret, e := ed25519.GenerateKey(rand.Reader)
		if e != nil {
			t.Fatal(e)
		}
		inspectorPins := BI2XHeldOpeningInspectionPins{HeldOnly: true, Release: rel, Epoch: int64(ep), RuntimeDigest: hex.EncodeToString(runtime[:]),
			RecoverySigner: pub, RecoverySignerDigest: bi2xInspectionSHA(pub), MarkSigner: markPub, MarkSignerDigest: bi2xInspectionSHA(markPub),
			IntentSigner: intentPub, IntentSignerDigest: bi2xInspectionSHA(intentPub)}
		i, e := NewBI2XHeldOpeningInspector(ctx, os.Getenv("DEX_BI2X_HELD_OPENING_INSPECTOR_DSN"), inspectorPins)
		if e != nil {
			t.Fatal(e)
		}
		defer i.Close()
		if _, e = NewBI2XHeldOpeningInspector(ctx, os.Getenv("DEX_BI2X_SHARED_WRITER_DSN"), inspectorPins); !errors.Is(e, ErrStandardV2WriteInvalid) {
			t.Fatal("writer DSN substituted", e)
		}
		checkAudit := func() string {
			t.Helper()
			var v string
			e := admin.QueryRow(ctx, `SELECT jsonb_build_array(
			 (SELECT count(*) FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE symbol='BI2X-BI2XUSD'),
			 (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE symbol='BI2X-BI2XUSD'),
			 (SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1 WHERE symbol='BI2X-BI2XUSD'),
			 (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 WHERE symbol='BI2X-BI2XUSD'),
			 (SELECT coalesce(sum("BI2XUSD_locked"),0) FROM public.user_balances))::text`).Scan(&v)
			if e != nil {
				t.Fatal(e)
			}
			return v
		}
		financeBefore := checkAudit()
		stageInputs := make(map[string]input)
		stage := func(tag, side string, px int64, delta time.Duration, badSignature bool, wrongSnap bool) BI2XHeldOpeningInspectionRequest {
			t.Helper()
			a, lane := issue("fixture-bi2x-inspect-"+tag, "inspect-"+tag, side, 100000000, 100000000, px)
			stamp := time.Now().UTC().Add(delta).UnixMilli()
			r := BI2XHeldOpeningInspectionRequest{Symbol: id.Symbol, ReleaseRef: rel, ReleaseEpoch: int64(ep), WriterGeneration: int64(gen),
				CheckpointRef: next, CheckpointSequence: 2, SnapshotDigest: bi2xInspectionSHA([]byte(after)),
				Account: lane.Account, ClientID: lane.ClientID, IntentID: "fixture-independent-inspect-" + tag, OrderID: lane.ID, Side: side, PriceRaw: px, QtyRaw: 100000000, Leverage: 5}
			if wrongSnap {
				r.SnapshotDigest = strings.Repeat("c", 64)
			}
			m := BI2XHeldInspectionMark{Version: 1, Symbol: r.Symbol, Asset: "BI2X", Quote: "BI2XUSD", RedisKey: "v2mark:BI2X", Source: "bitdxfeed:BI2X",
				Release: rel, Writer: writerID, Checkpoint: next, SnapshotDigest: r.SnapshotDigest, ReleaseEpoch: int64(ep), WriterGeneration: int64(gen),
				CheckpointSequence: 2, PriceRaw: 10000000000, ObservedMillis: stamp, ExpiresMillis: stamp + 3900}
			mb, _ := json.Marshal(m)
			marked := bi2xOpeningEvidenceMessage("native-mark", mb)
			r.MarkDigest = bi2xInspectionSHA(marked)
			r.CandidateDigest = r.Digest()
			in := BI2XHeldInspectionIntent{Version: 1, Purpose: "BI2X_HELD_RESTING_PREPARE_ONLY", IntentID: r.IntentID, Symbol: r.Symbol, Mode: "ISOLATED_LIMIT", TimeInForce: "GTC",
				Release: rel, Writer: writerID, Checkpoint: next, SnapshotDigest: r.SnapshotDigest, Account: r.Account, ClientID: r.ClientID, Side: r.Side, MarkDigest: r.MarkDigest,
				ReleaseEpoch: int64(ep), WriterGeneration: int64(gen), CheckpointSequence: 2, PriceRaw: px, QtyRaw: r.QtyRaw, Leverage: 5, ExpiresMillis: stamp + 3800}
			ib, _ := json.Marshal(in)
			raw, _ := json.Marshal(r)
			ms := ed25519.Sign(markSecret, marked)
			if badSignature {
				ms[0] ^= 1
			}
			is := ed25519.Sign(intentSecret, bi2xOpeningEvidenceMessage("resting-intent", ib))
			do(`INSERT INTO bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1 VALUES($1,$2,$3,$4::jsonb,$5,$6,$7,$8)`,
				r.IntentID, a.approval, next, raw, mb, ms, ib, is)
			stageInputs[r.IntentID] = a
			return r
		}
		okay := stage("safe", "LONG", 9900000000, 0, false, false)
		review, e := i.Inspect(ctx, id, okay)
		if e != nil || review.Request != okay || review.State != "ready" || review.OrderVersion != 0 || review.FilledRaw != 0 || review.PlacementDigest != "" {
			t.Fatal("exact native immutable inspection not ready", e)
		}
		again, e := i.Inspect(ctx, id, okay)
		if e != nil || again != review {
			t.Fatal("exact read-only review replay changed", e)
		}
		h, e := json.Marshal(struct {
			Marker  string
			Pins    BI2XHeldOpeningInspectionPins
			ID      StandardV2WriteIdentity
			Request BI2XHeldOpeningInspectionRequest
		}{"isolated-native-BI2X-inspector-no-order-writes", inspectorPins, id, okay})
		if e != nil || os.WriteFile(filepath.Join(work, "bi2x-resting-inspection-fixture.json"), h, 0600) != nil {
			t.Fatal("native HTTPS fixture not staged")
		}
		probe := exec.CommandContext(ctx, filepath.Join(work, "bi2x-shared-https-probe"), "-test.run", "^TestBI2XHeldOpeningNativeTLSInspection$", "-test.v", "-test.timeout", "7s")
		probe.Env = append(os.Environ(), "DEX_BI2X_RESTING_HTTP_FIXTURE="+work)
		if result, e := probe.CombinedOutput(); e != nil || !bytes.Contains(result, []byte("actual pinned TLS1.3 BI2X inspector")) {
			t.Fatalf("native mTLS inspection: %v %s", e, result)
		} else {
			t.Logf("%s", result)
		}
		bad := okay
		bad.IntentID = "unstaged-exact-identity"
		bad.CandidateDigest = bad.Digest()
		if _, e = i.Inspect(ctx, id, bad); !errors.Is(e, ErrStandardV2WriteConflict) {
			t.Fatal("unstaged review accepted", e)
		}
		for _, test := range []struct {
			tag, side     string
			px            int64
			delta         time.Duration
			broken, stale bool
		}{
			{"cross-equal", "SHORT", 10000000000, 0, false, false},
			{"bad-sig", "LONG", 9900000000, 0, true, false},
			{"stale", "LONG", 9900000000, -5 * time.Second, false, false},
			{"changed-snapshot", "LONG", 9900000000, 0, false, true},
		} {
			r := stage(test.tag, test.side, test.px, test.delta, test.broken, test.stale)
			if _, e = i.Inspect(ctx, id, r); !errors.Is(e, ErrStandardV2WriteConflict) {
				t.Fatalf("denial %s was not exact: %v", test.tag, e)
			}
		}
		_, e = ownRead.Exec(ctx, `SELECT * FROM bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1`)
		checkNegative(e, "42501")
		_, e = ownRead.Exec(ctx, `DELETE FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE false`)
		checkNegative(e, "42501")
		_, e = admin.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1 SET candidate=candidate WHERE intent_id=$1`, okay.IntentID)
		checkNegative(e, "P8701")
		if got := checkAudit(); got != financeBefore || before != prior() {
			t.Fatal("read-only BI2X inspection changed canonical finance or stock lanes", financeBefore, got)
		}
		t.Log("native held BI2X exact signed mark+intent+current snapshot review-only ready; equality crossing, forged/expired mark and changed head denied; zero new holds/fills/receipts")
		if os.Getenv("BITDX_BI2X_ATOMIC_RESTING_NATIVE") == "1" {
			authorityPub, authorityKey, e := ed25519.GenerateKey(rand.Reader)
			if e != nil {
				t.Fatal(e)
			}
			pin := BI2XHeldAtomicRestingPins{BI2XHeldOpeningInspectionPins: inspectorPins, PlacementSignerDigest: bi2xInspectionSHA(authorityPub), PlacementSigner: authorityPub}
			dsn := os.Getenv("DEX_BI2X_HELD_ATOMIC_RESTING_DSN")
			atomic, e := NewBI2XHeldAtomicResting(ctx, dsn, pin)
			if e != nil {
				t.Fatal(e)
			}
			defer atomic.Close()
			if _, e := NewBI2XHeldAtomicResting(ctx, os.Getenv("DEX_BI2X_SHARED_WRITER_DSN"), pin); !errors.Is(e, ErrStandardV2WriteInvalid) {
				t.Fatal("regular BI2X writer role admitted", e)
			}
			type packet struct {
				r        BI2XHeldOpeningInspectionRequest
				a        BI2XHeldAtomicRestingAuthority
				sig, cmd []byte
				ticket   [32]byte
			}
			stagePermit := func(r BI2XHeldOpeningInspectionRequest, observe, expires int64, persist bool) packet {
				t.Helper()
				input := stageInputs[r.IntentID]
				payload, payloadOK := input.payload.([]byte)
				gateway, gatewayOK := input.gate.([]byte)
				approved, approvalOK := input.approval.(string)
				if !payloadOK || !gatewayOK || len(gateway) != 32 || !approvalOK || approved == "" {
					t.Fatal("synthetic approval did not provide exact native primitive types")
				}
				markBytes, _ := hex.DecodeString(r.MarkDigest)
				candidateBytes, _ := hex.DecodeString(r.CandidateDigest)
				rc := sha256.Sum256(payload)
				a := BI2XHeldAtomicRestingAuthority{
					Version: 1, Purpose: "BI2X_HELD_RESTING_ATOMIC_PLACE_V1", PolicyRef: "independent-synthetic-wallet-policy",
					ApprovalID: approved, IntentID: r.IntentID, Account: r.Account, ClientID: r.ClientID, Release: rel, Writer: writerID,
					Checkpoint: r.CheckpointRef, CandidateDigest: r.CandidateDigest, ReserveDigest: hex.EncodeToString(rc[:]), MarkDigest: r.MarkDigest,
					ReleaseEpoch: int64(ep), WriterGeneration: int64(gen), CheckpointSequence: r.CheckpointSequence, ObservedMillis: observe, ExpiresMillis: expires,
				}
				signed := ed25519.Sign(authorityKey, a.SigningBytes())
				o := packet{r: r, a: a, sig: signed, cmd: payload, ticket: [32]byte(gateway)}
				d := a.Digest(signed)
				if persist {
					do("INSERT INTO bitdx_v2_authority.ordinary_bi2x_atomic_resting_permits_v1 VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)", r.IntentID, a.ApprovalID, d[:], rc[:], markBytes, candidateBytes, a.PolicyRef, observe, expires)
				}
				return o
			}
			times := func(r BI2XHeldOpeningInspectionRequest) (int64, int64) {
				t.Helper()
				var o int64
				e := admin.QueryRow(ctx, "SELECT (convert_from(native_mark,'UTF8')::jsonb->>'ObservedMillis')::bigint FROM bitdx_v2_authority.ordinary_bi2x_resting_inspection_reviews_v1 WHERE intent_id=$1", r.IntentID).Scan(&o)
				if e != nil {
					t.Fatal(e)
				}
				return o, o + 3800
			}
			place := func(p packet) (BI2XHeldOpeningInspectionReply, error) {
				return atomic.Place(ctx, id, p.r, p.a, p.sig, p.ticket, p.cmd)
			}
			negative := func(p packet, reason string) {
				t.Helper()
				if _, e := place(p); !errors.Is(e, ErrStandardV2WriteConflict) {
					t.Fatalf("%s did not fail closed: %v", reason, e)
				}
			}
			r := stage("atomic-only-read", "LONG", 9900000000, 0, false, false)
			o, v := times(r)
			negative(stagePermit(r, o, v, false), "PREPARE_ONLY review, no scoped wallet decision")
			r = stage("atomic-equality", "SHORT", 10000000000, 0, false, false)
			o, v = times(r)
			negative(stagePermit(r, o, v, true), "opposite equality cross")
			r = stage("atomic-expired", "LONG", 9900000000, -5*time.Second, false, false)
			o, v = times(r)
			negative(stagePermit(r, o, v, true), "expired signed mark")
			if got := checkAudit(); got != financeBefore {
				t.Fatalf("denied atomic scope changed custody: %s -> %s", financeBefore, got)
			}

			if os.Getenv("BITDX_BI2X_ATOMIC_TLS_NATIVE") == "1" {
				r := stage("atomic-tls-exact", "LONG", 11000000000, 0, false, false)
				o, v := times(r)
				p := stagePermit(r, o, v, true)
				scout, e := i.Inspect(ctx, id, r)
				if e != nil || scout.State != "ready" {
					t.Fatal("actual native immutable evidence unavailable to held TLS", e)
				}
				tb := hex.EncodeToString(p.ticket[:])
				packet, e := json.Marshal(struct {
					Request             BI2XHeldOpeningInspectionRequest `json:"request"`
					Authority           BI2XHeldAtomicRestingAuthority   `json:"authority"`
					AuthoritySignature  []byte                           `json:"authoritySignature"`
					GatewayTicketDigest string                           `json:"gatewayTicketDigest"`
					ReserveCommand      []byte                           `json:"reserveCommand"`
				}{r, p.a, p.sig, tb, p.cmd})
				if e != nil {
					t.Fatal(e)
				}
				runTLS := func(phase, ref string, reply StandardV2RecoveryReply) []byte {
					t.Helper()
					var marker = struct {
						Marker, Phase                                                             string
						Pins                                                                      BI2XHeldAtomicRestingPins
						Identity                                                                  StandardV2WriteIdentity
						Body                                                                      []byte
						RecoveredCheckpoint                                                       string
						RecoveredSequence                                                         int64
						RecoveredSigner, RecoveredSnapshot, RecoveredManifest, RecoveredSignature []byte
						LoseWarmReply                                                             bool
					}{"isolated-native-BI2X-atomic-placed-or-replayed", phase, pin, id, packet, ref, reply.Sequence,
						pub, reply.Snapshot, reply.Manifest, reply.Signature, phase == "warm"}
					body, e := json.Marshal(marker)
					if e != nil {
						t.Fatal(e)
					}
					fx := filepath.Join(work, "atomic-place-wallet-input.json")
					output := filepath.Join(work, "atomic-place-wallet-output.json")
					f, e := os.OpenFile(fx, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
					if e != nil {
						t.Fatal(e)
					}
					if _, e = f.Write(body); e != nil {
						f.Close()
						t.Fatal(e)
					}
					if e = f.Close(); e != nil {
						t.Fatal(e)
					}
					defer os.Remove(fx)
					defer os.Remove(output)
					probe := exec.CommandContext(ctx, filepath.Join(work, "bi2x-shared-https-probe"),
						"-test.run", "^TestBI2XHeldOpeningNativeAtomicTLS$", "-test.v", "-test.timeout", "12s")
					probe.Env = append(os.Environ(), "DEX_BI2X_ATOMIC_PLACE_HTTP_FIXTURE="+work)
					log, e := probe.CombinedOutput()
					if e != nil || !bytes.Contains(log, []byte("--- PASS: TestBI2XHeldOpeningNativeAtomicTLS")) {
						t.Fatalf("native atomic %s: %v %s", phase, e, log)
					}
					t.Logf("%s", log)
					if phase == "recovered" {
						return nil
					}
					stat, e := os.Lstat(output)
					if e != nil || !stat.Mode().IsRegular() || stat.Mode().Perm() != 0600 || stat.Size() > 12288 {
						t.Fatal("could not prove exact returned native TLS outcome", e)
					}
					out, e := os.ReadFile(output)
					if e != nil {
						t.Fatal(e)
					}
					return out
				}
				warm := runTLS("warm", "", StandardV2RecoveryReply{})
				pg := os.Getenv("BITDX_LAB_PG_BIN")
				if pg == "" {
					t.Fatal("explicit isolated PG location required for TLS cold verification")
				}
				restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
				if b, e := restart.CombinedOutput(); e != nil {
					t.Fatalf("disposable PG restart failed: %v %s", e, b)
				}
				admin.Reset()
				// The real matcher phase already waits through expiry.
				// Also enforce it for the native fallback fixture client.
				if d := time.Until(time.UnixMilli(p.a.ExpiresMillis)) + 25*time.Millisecond; d > 0 {
					timer := time.NewTimer(d)
					select {
					case <-timer.C:
					case <-ctx.Done():
						timer.Stop()
						t.Fatal("expiry not reached within scoped fixture")
					}
				}
				cold := runTLS("cold", "", StandardV2RecoveryReply{})
				if !bytes.Equal(warm, cold) {
					t.Fatal("TLS original sealed outcome changed after actual cold PG restart")
				}
				const afterTLS = "fixture-bi2x-post-atomic-tls-checkpoint"
				newState := fixtureAnchor(id, afterTLS, 3)
				fresh := reader(pins)
				rec, e := fresh.Read(ctx, id, StandardV2RecoveryRequest{Symbol: id.Symbol, CheckpointRef: afterTLS, MinimumSequence: 3})
				if e != nil || string(rec.Snapshot) != newState {
					t.Fatal("signed native checkpoint after TLS placement did not reconcile", e)
				}
				var snapshot canonicalRecoveryView
				if !decodeCanonicalRecovery(rec.Snapshot, &snapshot) || len(snapshot.Orders) != 2 || len(snapshot.Positions) != 2 || len(snapshot.Outbox) != 1 {
					t.Fatal("post-placement scoped recovery inventory is not exact")
				}
				var tuple int
				for _, o := range snapshot.Orders {
					if o.ID == r.OrderID && o.Account == r.Account && o.ClientID == r.ClientID && o.CreatedNS > 0 && o.Version == 1 &&
						o.FilledRaw == 0 && o.QtyRaw == r.QtyRaw && o.PriceRaw == r.PriceRaw && o.HeldRaw == 22000000 {
						tuple++
					}
				}
				var seals, holds, audits int64
				e = admin.QueryRow(ctx, "SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1 WHERE order_id=$1 AND outcome='RESTING'), (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE order_id=$1), (SELECT count(*) FROM bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1 WHERE order_id=$1)", r.OrderID).Scan(&seals, &holds, &audits)
				if tuple != 1 || e != nil || seals != 1 || holds != 1 || audits != 1 || prior() != before {
					t.Fatal("wrong native FIFO, receipt count, or stock lane changed", e)
				}
				runTLS("recovered", afterTLS, rec)
				t.Log("ATOMIC_BI2X_NATIVE_TLS_FULL_PASS: one lost ACK, one exact original receipt after expiry and PG restart, actual native FIFO present only in new signed recovery")
				return
			}
			// Each of these opposite orders is non-crossing against the original
			// signed checkpoint. Once one wins, the second must see stale head or
			// fail the native serialization/cross gate. Never two reservations.
			x1 := stage("atomic-race-long", "LONG", 11000000000, 0, false, false)
			o, v = times(x1)
			p1 := stagePermit(x1, o, v, true)
			x2 := stage("atomic-race-short", "SHORT", 11000000000, 0, false, false)
			o, v = times(x2)
			p2 := stagePermit(x2, o, v, true)
			for _, p := range []packet{p1, p2} {
				scout, e := i.Inspect(ctx, id, p.r)
				if e != nil || scout.State != "ready" {
					t.Fatal("contender not independently signed against the original PG book", e)
				}
			}
			broken := p1
			broken.sig = append([]byte(nil), p1.sig...)
			broken.sig[0] ^= 1
			negative(broken, "forged mutation permission")
			broken = p1
			broken.r.Account = "wrong-wallet"
			broken.r.OrderID = ownedOrderHex(id.Symbol, rel, broken.r.Account, broken.r.ClientID)
			broken.r.CandidateDigest = broken.r.Digest()
			negative(broken, "wrong authenticated owner")
			var result struct {
				out   BI2XHeldOpeningInspectionReply
				which packet
			}
			var blocked packet
			type completion struct {
				p packet
				r BI2XHeldOpeningInspectionReply
				e error
			}
			ready := make(chan struct{})
			done := make(chan completion, 2)
			for _, p := range []packet{p1, p2} {
				go func(p packet) { <-ready; reply, problem := place(p); done <- completion{p, reply, problem} }(p)
			}
			close(ready)
			for range 2 {
				c := <-done
				if c.e == nil {
					if result.which.r.IntentID != "" || c.r.State != "committed" || c.r.OrderVersion != 1 || c.r.FilledRaw != 0 {
						t.Fatal("two commits or wrong canonical result")
					}
					result.out = c.r
					result.which = c.p
				} else {
					if !errors.Is(c.e, ErrStandardV2WriteConflict) {
						t.Fatal("competing attempt not classified", c.e)
					}
					blocked = c.p
				}
			}
			if result.which.r.IntentID == "" || blocked.r.IntentID == "" {
				t.Fatal("expected exact one winner")
			}
			negative(blocked, "old head after winner")
			replay, e := place(result.which)
			if e != nil || replay != result.out {
				t.Fatal("atomic exact result replay changed", e)
			}

			slot := func() {
				t.Helper()
				var n, receipts, orders, available, held, fills, stock int64
				e := admin.QueryRow(ctx, "SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_bi2x_atomic_resting_audit_v1), (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE order_id=$1), (SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_place_outcomes_v1 WHERE order_id=$1 AND outcome='RESTING'), (SELECT \"BI2XUSD\" FROM public.user_balances WHERE user_id=$2), (SELECT \"BI2XUSD_locked\" FROM public.user_balances WHERE user_id=$2), (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 WHERE symbol='BI2X-BI2XUSD'), (SELECT \"BI2XUSD_locked\" FROM public.user_balances WHERE user_id=$3)", result.which.r.OrderID, result.which.r.Account, blocked.r.Account).Scan(&n, &receipts, &orders, &available, &held, &fills, &stock)
				if e != nil || n != 1 || receipts != 1 || orders != 1 || available != 100000000 || held != 22000000 || fills != 1 || stock != 0 || prior() != before {
					t.Fatalf("canonical audit, wallet, or unchanged stock custody differ: %v / %d %d %d %d %d %d %d", e, n, receipts, orders, available, held, fills, stock)
				}
			}
			slot()
			pg := os.Getenv("BITDX_LAB_PG_BIN")
			if pg == "" {
				t.Fatal("explicit isolated PG location required for cold verification")
			}
			restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
			if b, e := restart.CombinedOutput(); e != nil {
				t.Fatalf("disposable PG restart failed: %v %s", e, b)
			}
			atomic.pool.Reset()
			admin.Reset()
			cold, e := place(result.which)
			if e != nil || cold != result.out {
				t.Fatal("cold atomic outcome does not match", e)
			}
			slot()
			deny := link(parse("DEX_BI2X_HELD_ATOMIC_RESTING_DSN", BI2XHeldAtomicRestingRole, false))
			_, e = deny.Exec(ctx, "UPDATE bitdx_v2_authority.ordinary_bi2x_atomic_resting_permits_v1 SET policy_ref=policy_ref")
			checkNegative(e, "42501")
			_, e = deny.Exec(ctx, "SELECT bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1(NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL)")
			checkNegative(e, "42501")
			do("UPDATE bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 SET revoked=true WHERE symbol='BI2X-BI2XUSD'")
			negative(result.which, "revoked same writer refuses even terminal confirmation")
			slot()
			t.Log("ATOMIC_BI2X_NATIVE_PASS: two approved contenders on one signed head; one RESTING reserve and audit, no fill; same cold result, wrong owner/equal cross/stale/revoked denied")
		}
		return
	}
	stockAfter, e := stockReader.Read(ctx, btc, btcReq)
	if e != nil || !bytes.Equal(old.Snapshot, stockAfter.Snapshot) || before != prior() {
		t.Fatal("existing BTC ledger, ordinary clearing or nine contract leases changed", e)
	}
	if _, e := x.Read(ctx, id, abs); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("stale BI2X checkpoint accepted", e)
	}
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		pg = "/Library/PostgreSQL/18/bin"
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
	if output, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("disposable shared postgres restart: %v %s", e, output)
	}
	admin.Reset()
	writer.Reset()
	fresh := reader(pins)
	recovered, e := fresh.Read(ctx, id, req)
	if e != nil || !bytes.Equal(out.Snapshot, recovered.Snapshot) || !bytes.Equal(out.Manifest, recovered.Manifest) {
		t.Fatal("held BI2X cold evidence changed", e)
	}
	sealed, e := call(id.Symbol, next, runtime[:], input{op: "confirmOpening", oid: p.EffectID})
	var cold StandardV2OwnedReply
	if e != nil || !decodeCanonicalRecovery(sealed, &cold) || cold.OpeningConfirmation == nil || cold.OpeningConfirmation.TradeID != proof.TradeID ||
		cold.OpeningConfirmation.EvidenceID != proof.EvidenceID || cold.OpeningConfirmation.CandidateDigest != proof.CandidateDigest {
		t.Fatal("cold BI2X canonical wallet receipt changed", e)
	}
	var total, btcCash, bi2xCash int64
	e = admin.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_leases_v1),
	 (SELECT principal_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol='BTC-BI2XUSD'),
	 (SELECT principal_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol='BI2X-BI2XUSD')`).Scan(&total, &btcCash, &bi2xCash)
	if e != nil || total != 10 || btcCash != 70000000 || bi2xCash != fundRaw || before != prior() {
		t.Fatal("shared book identity or exact custody shifted", e)
	}
	runPrivateRecovery := func(phase string, req StandardV2RecoveryRequest, state []byte) {
		// Run the actual separate private listener against this same cold native
		// SQL cluster before revoking its original independently signed scope.
		underlay := filepath.Join(work, "bi2x-shared-https-probe")
		probeInfo, e := os.Lstat(underlay)
		if e != nil || !probeInfo.Mode().IsRegular() || probeInfo.Mode().Perm() != 0700 {
			t.Fatal("not an owned private API test executable")
		}
		cfg, e := json.Marshal(struct {
			Phase    string
			Pins     BI2XHeldRecoveryPins
			ID       StandardV2WriteIdentity
			Req      StandardV2RecoveryRequest
			Snapshot []byte
		}{phase, pins, id, req, state})
		if e != nil || os.WriteFile(filepath.Join(work, "bi2x-shared-probe-evidence.json"), cfg, 0600) != nil {
			t.Fatal("could not save temporary native proof input", e)
		}
		run := exec.CommandContext(ctx, underlay, "-test.run", "^TestNativeBI2XSharedHeldPrivateRecovery$", "-test.v")
		if output, e := run.CombinedOutput(); e != nil {
			t.Fatalf("actual held BI2X mTLS to same shared ledger: %v %s", e, output)
		} else {
			t.Logf("%s", output)
		}
	}
	runPrivateRecovery("postopening", req, recovered.Snapshot)

	if os.Getenv("BITDX_BI2X_HELD_CANCEL_NATIVE") == "1" {
		probeColdCancel := runNativeBI2XHeldOwnedCancel(t, ctx, admin, id, next, pins.RuntimeDigest, buy, work)
		writer.Reset()
		const afterCancel = "fixture-bi2x-postcancel-checkpoint"
		fixtureAnchor(id, afterCancel, 3)
		req.CheckpointRef, req.MinimumSequence = afterCancel, 3
		fresh = reader(pins)
		o, e := fresh.Read(ctx, id, req)
		if e != nil || !decodeCanonicalRecovery(o.Snapshot, &state) || len(state.Orders) != 0 || len(state.Positions) != 2 ||
			len(state.Outbox) != 1 || before != prior() {
			t.Fatal("BI2X partial cancellation changed a settled position, old book or outbox", e)
		}
		runPrivateRecovery("postcancel", req, o.Snapshot)
		probeColdCancel(afterCancel)
	}
	if os.Getenv("BITDX_BI2X_HELD_CLOSE_NATIVE") == "1" {
		activeCheckpoint = req.CheckpointRef
		open := func(tag string, price int64) {
			t.Helper()
			ma, b := issue("fixture-bi2x-"+tag+"-long", "bi2x-"+tag+"-bid", "LONG", 100_000_000, 100_000_000, price)
			tak, s := issue("fixture-bi2x-"+tag+"-short", "bi2x-"+tag+"-ask", "SHORT", 100_000_000, 100_000_000, price)
			if expect(ma).Receipt == nil || expect(input{op: "seal", account: ma.account, client: ma.client, oid: ma.oid, ver: int64(1)}).Outcome != "RESTING" ||
				expect(tak).Receipt == nil {
				t.Fatal("additional fully funded held BI2X pair did not reserve")
			}
			c := ownedTransportCandidate{Scope: ownedTransportScope{Symbol: id.Symbol, Release: rel, Writer: writerID, Checkpoint: activeCheckpoint, Epoch: ep},
				TradeID: "fixture-bi2x-" + tag + "-open", Currency: "BI2XUSD", Buyer: b, Seller: s, MakerOrderID: b.ID, TakerOrderID: s.ID, PriceRaw: price, QtyRaw: 100_000_000,
				ExecutedAt: time.Now().UTC().Format(time.RFC3339Nano)}
			data, _ := json.Marshal(c)
			result := expect(input{op: "prepare", payload: data}).Preparation
			if result == nil {
				t.Fatal("prepared exact opening missing")
			}
			command, _ := json.Marshal(w.Command{Version: 2, Kind: "execute", Symbol: id.Symbol, EffectID: result.EffectID, EvidenceID: result.EvidenceID})
			if expect(input{op: "execute", oid: result.EffectID, payload: command}).OpeningConfirmation == nil ||
				expect(input{op: "seal", account: tak.account, client: tak.client, oid: tak.oid, ver: int64(2)}).Outcome != "FILLED" {
				t.Fatal("additional BI2X pair not exactly settled")
			}
		}
		open("low", 8_000_000_000)
		open("high", 14_000_000_000)
		activeCheckpoint = "fixture-bi2x-preclose-checkpoint"
		beforeClose := fixtureAnchor(id, activeCheckpoint, 4)
		if os.Getenv("BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE") == "1" {
			runNativeBI2XCompoundDemo(t, ctx, admin, id, work, activeCheckpoint, pins.RuntimeDigest, private, prior)
			return
		}
		if os.Getenv("BITDX_BI2X_HELD_CLOSE_MATCHER_PROBE") != "" {
			runPrivateRecovery("preclose", StandardV2RecoveryRequest{Symbol: id.Symbol, CheckpointRef: activeCheckpoint, MinimumSequence: 4}, []byte(beforeClose))
		}
		const afterClose = "fixture-bi2x-postclose-checkpoint"
		runNativeBI2XHeldPairedClose(t, ctx, admin, id, activeCheckpoint, pins.RuntimeDigest, work,
			func() {
				fixtureAnchor(id, afterClose, 5)
				req.CheckpointRef, req.MinimumSequence = afterClose, 5
				fresh = reader(pins)
				recovered, e := fresh.Read(ctx, id, req)
				if e != nil || !decodeCanonicalRecovery(recovered.Snapshot, &state) || len(state.Orders) != 0 || len(state.Positions) != 4 || len(state.Outbox) != 4 ||
					before != prior() {
					t.Fatal("funded BI2X close changed another book or signed recovery did not reconcile", e)
				}
				if os.Getenv("BITDX_BI2X_HELD_CLOSE_MATCHER_PROBE") != "" {
					runPrivateRecovery("postclose", req, recovered.Snapshot)
				}
				if os.Getenv("BITDX_BI2X_HELD_ARCHIVE_NATIVE") == "1" {
					digest := sha256.Sum256(recovered.Snapshot)
					runNativeBI2XHeldPublication(t, ctx, admin, id, pins.RuntimeDigest, p.EffectID, work, &nativeBI2XArchiveCheckpoint{
						Ref: afterClose, Sequence: 5, Digest: hex.EncodeToString(digest[:]), Signer: pub,
					})
					writer.Reset()
					fresh = reader(pins)
				}
			}, afterClose)
		// The unfunded prepared close is unresolved; do not mint an empty
		// snapshot or reopen trading to make a positive check.
		if _, e := fresh.Read(ctx, id, req); !errors.Is(e, ErrStandardV2WriteConflict) {
			t.Fatal("unfunded prepared close did not halt recovery", e)
		}
	}
	if os.Getenv("BITDX_BI2X_HELD_PUBLICATION_NATIVE") == "1" && os.Getenv("BITDX_BI2X_HELD_ARCHIVE_NATIVE") != "1" {
		runNativeBI2XHeldPublication(t, ctx, admin, id, pins.RuntimeDigest, p.EffectID, work, nil)
		// The publication rehearsal performs another real cold restart.
		writer.Reset()
		fresh = reader(pins)
	}
	do(`UPDATE bitdx_v2_authority.ordinary_bi2x_held_approvals_v1 SET revoked=true WHERE symbol=$1`, id.Symbol)
	if _, e := fresh.Read(ctx, id, req); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("revoked BI2X evidence served", e)
	}
	_, e = call(id.Symbol, req.CheckpointRef, runtime[:], input{op: "confirmOpening", oid: p.EffectID})
	checkNegative(e, "P8701")
	t.Log("ten contracts on one canonical demo ledger: held BI2X made one owned fill; without its own prefund BTC cash could not qualify; signed recovery and receipt survive cold restart, other books unchanged")
}
