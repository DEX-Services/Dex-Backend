//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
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

	wire "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeCanonicalFuturesV2Recovery(t *testing.T) {
	phase := os.Getenv("BITDX_NATIVE_STANDARD_RECOVERY")
	if phase != "initial" && phase != "reopen" {
		t.Skip("owned native signed recovery fixture only")
	}
	dsn, ownerDSN, dir := os.Getenv("DEX_CANONICAL_RECOVERY_TEST_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_OWNER_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_TEST_DIR")
	c, ce := pgxpool.ParseConfig(dsn)
	o, oe := pgxpool.ParseConfig(ownerDSN)
	f, fe := os.Lstat(dir)
	root, re := filepath.EvalSymlinks(dir)
	const database = "bitdx_canonical_treasury_fixture"
	if ce != nil || oe != nil || fe != nil || re != nil || !f.IsDir() || f.Mode().Perm() != 0700 ||
		(filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") || !strings.HasPrefix(filepath.Base(root), "bitdx-canonical-treasury-native-") ||
		c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.User != repo.StandardV2RecoveryRole || c.ConnConfig.Database != database ||
		c.ConnConfig.TLSConfig == nil || c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 ||
		o.ConnConfig.Host != dir || o.ConnConfig.User != "bitdx_fixture_owner" || o.ConnConfig.Database != database ||
		o.ConnConfig.TLSConfig != nil || len(o.ConnConfig.Fallbacks) != 0 || c.ConnConfig.Port != o.ConnConfig.Port {
		t.Fatal("not the owned fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 35*time.Second)
	defer cancel()
	admin, err := pgxpool.NewWithConfig(ctx, o)
	if err != nil {
		t.Fatal("owner fixture unavailable")
	}
	defer admin.Close()
	var data string
	if admin.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&data) != nil {
		t.Fatal("owner fixture unverified")
	}
	realData, err := filepath.EvalSymlinks(data)
	if err != nil || realData != filepath.Join(root, "data") {
		t.Fatal("owned fixture mismatch")
	}
	const release, symbol, writer, clientURI = "canonical-fixture-release", "BTC-BI2XUSD", "wallet-fixture-writer", "spiffe://fixture.local/recovery-writer"
	const token = "fixture-recovery-token-0123456789abcdef0123456789"
	const trader, clientOrder = "fixture-recovery-trader", "native-order-007"
	const epoch, generation = 11, 14
	// Synthetic deterministic key confined to the isolated test corpus, so a
	// fresh Go process after DB restart can use the same public fixture pin.
	seed := sha256.Sum256([]byte("fixture-key-only:" + root))
	key := ed25519.NewKeyFromSeed(seed[:])
	reader, err := repo.NewStandardV2RecoveryReader(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: release, Epoch: epoch, SymbolsCSV: symbol}, key.Public().(ed25519.PublicKey))
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	if err = reader.Check(ctx); err != nil {
		t.Fatalf("canonical read role unavailable: %v", err)
	}
	makeServer := func(uri string) (*httptest.Server, *http.Client) {
		t.Helper()
		h, e := NewStandardV2RecoveryEndpoint([]StandardV2SettlementEndpointGrant{
			{Contract: symbol, Writer: writer, ClientURI: uri, ReleaseRef: release, ReleaseEpoch: epoch},
		}, reader.Read)
		if e != nil {
			t.Fatal(e)
		}
		fixture := newNativeSettlementInteropTLS(t, clientURI)
		srv := httptest.NewUnstartedServer(h)
		srv.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: fixture.ca, Certificates: []tls.Certificate{fixture.server}}
		srv.StartTLS()
		t.Cleanup(srv.Close)
		c := srv.Client()
		c.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{fixture.writer}
		return srv, c
	}
	srv, httpClient := makeServer(clientURI)
	call := func(server *httptest.Server, client *http.Client, market, checkpoint string, min, gen int64, lease string, want int) repo.StandardV2RecoveryReply {
		t.Helper()
		var out repo.StandardV2RecoveryReply
		payload, _ := json.Marshal(repo.StandardV2RecoveryRequest{Symbol: market, CheckpointRef: checkpoint, MinimumSequence: min})
		r, e := http.NewRequestWithContext(ctx, http.MethodPost, server.URL+StandardFuturesV2RecoveryPath, bytes.NewReader(payload))
		if e != nil {
			t.Fatal(e)
		}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-BitDx-Writer", writer)
		r.Header.Set("X-BitDx-Writer-Epoch", strconv.FormatInt(gen, 10))
		r.Header.Set("X-BitDx-Lease-Token", lease)
		resp, e := client.Do(r)
		if e != nil {
			t.Fatal(e)
		}
		defer resp.Body.Close()
		if resp.StatusCode != want {
			body, _ := io.ReadAll(io.LimitReader(resp.Body, 8192))
			t.Fatalf("recovery HTTP %d want %d: %s", resp.StatusCode, want, body)
		}
		if want == http.StatusOK && json.NewDecoder(resp.Body).Decode(&out) != nil {
			t.Fatal("malformed recovery response")
		}
		return out
	}
	sign := func(n int64, checkpoint string, signer ed25519.PrivateKey) {
		t.Helper()
		var raw string
		var dbNow time.Time
		err := admin.QueryRow(ctx, `SELECT bitdx_v2_authority.build_ordinary_recovery_snapshot_v1($1,$2,$3),clock_timestamp()`, release, epoch, symbol).Scan(&raw, &dbNow)
		if err != nil {
			t.Fatal(err)
		}
		d := sha256.Sum256([]byte(raw))
		m := repo.RecoveryManifest{Version: 1, Symbol: symbol, ReleaseRef: release, ReleaseEpoch: epoch, Writer: writer, Generation: generation,
			CheckpointRef: checkpoint, Sequence: n, ApprovalRef: "fixture-independent-cutover", Product: "LIMIT_GTC", Currency: "BI2XUSD",
			IssuedAt: dbNow.Add(-time.Second).UTC(), ExpiresAt: dbNow.Add(10 * time.Minute).UTC(), SnapshotSHA256: hex.EncodeToString(d[:]), V1Drained: true}
		msg, _ := json.Marshal(m)
		if _, err := admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_recovery_checkpoints_v1
		 VALUES($1,$2,$3,$4,$5,$6,$7)`, release, epoch, symbol, n, checkpoint, msg, ed25519.Sign(signer, msg)); err != nil {
			t.Fatal(err)
		}
	}
	if phase == "reopen" {
		r := call(srv, httpClient, symbol, "checkpoint-4", 4, generation, token, 200)
		if r.Sequence != 4 || !strings.Contains(string(r.Snapshot), `"orders": []`) ||
			!strings.Contains(string(r.Snapshot), "cancel-test") || !strings.Contains(string(r.Snapshot), "fixture-recovery-trade") {
			t.Fatalf("cold restart did not recover current checkpoint/cancel/outbox evidence: %s", r.Snapshot)
		}
		call(srv, httpClient, symbol, "checkpoint-3", 3, generation, token, 409)
		badSeed := sha256.Sum256([]byte("unauthorized fixture signing key"))
		sign(5, "checkpoint-5", ed25519.NewKeyFromSeed(badSeed[:]))
		call(srv, httpClient, symbol, "checkpoint-5", 5, generation, token, 409)
		call(srv, httpClient, symbol, "checkpoint-4", 4, generation, token, 409)
		t.Log("cold PostgreSQL restart kept monotonic home checkpoint; an invalid signed newer head neither admitted nor fell back")
		return
	}

	h := sha256.Sum256([]byte(token))
	if _, err := admin.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_hold_leases_v1
	 SET generation=$1,token_digest=$2,active=true WHERE symbol=$3`, generation, h[:], symbol); err != nil {
		t.Fatal(err)
	}
	if _, err := admin.Exec(ctx, `SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1($1,$2,$3,'fixture-drained-cohort')`, trader, release, epoch); err != nil {
		t.Fatal(err)
	}

	sign(1, "checkpoint-1", key)
	call(srv, httpClient, symbol, "checkpoint-1", 1, generation, token, 200)
	call(srv, httpClient, "ETH-BI2XUSD", "checkpoint-1", 1, generation, token, 403)
	call(srv, httpClient, symbol, "checkpoint-1", 1, 13, token, 409)
	call(srv, httpClient, symbol, "checkpoint-1", 1, generation, "synthetic-wrong-lease-0123456789abcdef0123456789", 409)
	otherServer, otherClient := makeServer("spiffe://fixture.local/different-writer")
	call(otherServer, otherClient, symbol, "checkpoint-1", 1, generation, token, 403)

	part, _ := json.Marshal([4]string{symbol, release, trader, clientOrder})
	x := sha256.Sum256(part)
	order := "v2-" + hex.EncodeToString(x[:])
	reserve := wire.Command{Version: 2, Kind: "reserve", EffectID: "reserve-test", Symbol: symbol, PolicyID: "read-policy", OrderID: order,
		UserID: trader, RiskRaw: 40_000_000, FeeRaw: 4_000_000, QtyRaw: 200_000_000, LimitPriceRaw: 10_000_000_000,
		MaxPriceRaw: 10_000_000_000, Leverage: 5, Side: "LONG", TimeInForce: "GTC"}
	apply := func(w wire.Command) {
		t.Helper()
		payload, _ := json.Marshal(w)
		sum := sha256.Sum256(payload)
		tx, e := admin.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		if w.Kind == "reserve" {
			_, e = tx.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
			 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref,
			  policy_id,qty_raw,limit_raw,ceiling_raw,leverage,side,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate)
			 VALUES($1,$2,$3,$4,$5,$6,'reserve',0,$7,clock_timestamp()+interval '10 minutes','fixture-verified-reserve',
			  $8,$9,$10,$11,$12,$13,50,0,0,2000000,500000)`, w.EffectID, release, epoch, symbol, w.UserID, w.OrderID, sum[:],
				w.PolicyID, w.QtyRaw, w.LimitPriceRaw, w.MaxPriceRaw, w.Leverage, w.Side)
		} else {
			_, e = tx.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1
			 (effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref)
			 VALUES($1,$2,$3,$4,$5,$6,'cancel',$8,$7,clock_timestamp()+interval '10 minutes','fixture-verified-cancel')`, w.EffectID, release, epoch, symbol, w.UserID, w.OrderID, sum[:], w.ExpectedVersion)
		}
		if e != nil {
			t.Fatal(e)
		}
		if _, e = tx.Exec(ctx, `SELECT bitdx_v2_authority.apply_ordinary_order_hold_v1($1,$2,$3,$4,$5,$6,$7,$8)`,
			release, epoch, symbol, generation, writer, w.EffectID, payload, h[:]); e != nil {
			t.Fatal(e)
		}
		if e = tx.Commit(ctx); e != nil {
			t.Fatal(e)
		}
	}
	apply(reserve)
	call(srv, httpClient, symbol, "checkpoint-1", 1, generation, token, 409) // a held, unsealed order is not an empty book
	if _, err := admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_recovery_placements_v1 VALUES($1,$2,$3,$4,$5,$6,$7,'fixture-verified-placement')`,
		order, release, epoch, symbol, trader, clientOrder, reserve.EffectID); err != nil {
		t.Fatal(err)
	}
	sign(2, "checkpoint-2", key)
	out := call(srv, httpClient, symbol, "checkpoint-2", 2, generation, token, 200)
	if out.Sequence != 2 || !strings.Contains(string(out.Snapshot), order) || !strings.Contains(string(out.Snapshot), clientOrder) ||
		!strings.Contains(string(out.Snapshot), `"heldRaw": 44000000`) || !strings.Contains(string(out.Snapshot), reserve.EffectID) {
		t.Fatalf("missing exact owned resting order/custody receipt: %s", out.Snapshot)
	}
	call(srv, httpClient, symbol, "checkpoint-1", 1, generation, token, 409)
	call(srv, httpClient, symbol, "checkpoint-2", 3, generation, token, 409)
	const seller, sellerClient = "fixture-recovery-seller", "native-sell-008"
	if _, err := admin.Exec(ctx, `SELECT bitdx_v2_authority.enroll_ordinary_hold_wallet_v1($1,$2,$3,'fixture-drained-cohort')`, seller, release, epoch); err != nil {
		t.Fatal(err)
	}
	sellerPart, _ := json.Marshal([4]string{symbol, release, seller, sellerClient})
	sellerID := sha256.Sum256(sellerPart)
	sellerOrder := "v2-" + hex.EncodeToString(sellerID[:])
	apply(wire.Command{Version: 2, Kind: "reserve", EffectID: "reserve-seller-test", Symbol: symbol, PolicyID: "read-policy",
		OrderID: sellerOrder, UserID: seller, RiskRaw: 20_000_000, FeeRaw: 2_000_000, QtyRaw: 100_000_000,
		LimitPriceRaw: 10_000_000_000, MaxPriceRaw: 10_000_000_000, Leverage: 5, Side: "SHORT", TimeInForce: "GTC"})
	ef := sha256.Sum256([]byte("approved native recovery joint fill"))
	exec := wire.Command{Version: 2, Kind: "execute", EffectID: "book-" + hex.EncodeToString(ef[:]), Symbol: symbol, EvidenceID: "native-recovery-fill-proof"}
	body, _ := json.Marshal(exec)
	digest := sha256.Sum256(body)
	fillTx, err := admin.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
	if err != nil {
		t.Fatal(err)
	}
	defer fillTx.Rollback(ctx)
	candidate := sha256.Sum256([]byte("native joint candidate"))
	if _, err := fillTx.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_opening_fill_proofs_v1
 (evidence_id,effect_id,release_ref,release_epoch,symbol,writer_id,writer_generation,trade_id,candidate_digest,command_digest,
  buyer_order_id,buyer_user_id,buyer_version,buyer_filled_before,seller_order_id,seller_user_id,seller_version,seller_filled_before,
  maker_order_id,taker_order_id,qty_raw,price_raw,executed_at_rfc3339,expires_at,source_ref)
 VALUES($1,$2,$3,$4,$5,$6,$7,'fixture-recovery-trade',$8,$9,$10,$11,1,0,$12,$13,1,0,$10,$12,100000000,10000000000,
 to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
 clock_timestamp()+interval '10 minutes','fixture-independent-joint-proof')`, exec.EvidenceID, exec.EffectID,
		release, epoch, symbol, writer, generation, candidate[:], digest[:], order, trader, sellerOrder, seller); err != nil {
		t.Fatal(err)
	}
	if _, err := fillTx.Exec(ctx, `SELECT bitdx_v2_authority.apply_ordinary_opening_fill_v1($1,$2,$3,$4,$5,$6,$7,$8)`,
		release, epoch, symbol, generation, writer, exec.EffectID, body, h[:]); err != nil {
		t.Fatal(err)
	}
	if err = fillTx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	call(srv, httpClient, symbol, "checkpoint-2", 2, generation, token, 409)
	sign(3, "checkpoint-3", key)
	filled := call(srv, httpClient, symbol, "checkpoint-3", 3, generation, token, 200)
	var snapshot struct{ Orders, Positions, Outbox []json.RawMessage }
	if json.Unmarshal(filled.Snapshot, &snapshot) != nil || len(snapshot.Orders) != 1 || len(snapshot.Positions) != 2 || len(snapshot.Outbox) != 1 ||
		!strings.Contains(string(snapshot.Orders[0]), `"filledRaw": 100000000`) ||
		!strings.Contains(string(snapshot.Orders[0]), `"heldRaw": 22000000`) ||
		!strings.Contains(string(snapshot.Outbox[0]), "fixture-recovery-trade") {
		t.Fatalf("partial order, two positions or owned outbox missing from current snapshot: %s", filled.Snapshot)
	}
	apply(wire.Command{Version: 2, Kind: "cancel", EffectID: "cancel-test", Symbol: symbol, OrderID: order, UserID: trader, ExpectedVersion: 2})
	call(srv, httpClient, symbol, "checkpoint-3", 3, generation, token, 409)
	sign(4, "checkpoint-4", key)
	call(srv, httpClient, symbol, "checkpoint-4", 4, generation, token, 200)

	if _, err := admin.Exec(ctx, `GRANT SELECT ON public.user_balances TO bitdx_futures_v2_recovery_caller`); err != nil {
		t.Fatal(err)
	}
	call(srv, httpClient, symbol, "checkpoint-4", 4, generation, token, 503)
	if _, err := admin.Exec(ctx, `REVOKE SELECT ON public.user_balances FROM bitdx_futures_v2_recovery_caller`); err != nil {
		t.Fatal(err)
	}
	call(srv, httpClient, symbol, "checkpoint-4", 4, generation, token, 200)
	t.Log("private mTLS plus read-only verified PG denied wrong scope/lease, unsealed order, stale checkpoint and broad role; exact fresh checkpoint restored partial order, two positions, one outbox and cancel evidence")
}
