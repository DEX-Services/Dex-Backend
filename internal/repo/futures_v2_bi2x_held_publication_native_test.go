package repo

import (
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
	"testing"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

type nativeBI2XArchiveCheckpoint struct {
	Ref      string
	Sequence int64
	Digest   string
	Signer   []byte
}

func runNativeBI2XHeldPublication(t *testing.T, ctx context.Context, db *pgxpool.Pool, id StandardV2WriteIdentity, runtime, opening, work string, checkpoint *nativeBI2XArchiveCheckpoint) {
	t.Helper()
	const token = "fixture-bi2x-publication-token-long-enough"
	const grant int64 = 7
	pub, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	g := BI2XHeldPublicationPins{HeldOnly: true, Symbol: id.Symbol, Asset: "BI2XUSD", MarkKey: "v2mark:BI2X", MarkSource: "bitdxfeed:BI2X",
		ReleaseRef: id.ReleaseRef, ReleaseEpoch: id.ReleaseEpoch, Destination: "fixture-bi2x-secure-destination", ClusterID: "fixtureBI2Xcluster123",
		Topic: "bitdx-v2-execution-bi2x-held-demo", Verifier: "fixture-independent-bi2x-verifier", VerifierKey: pub}
	var closeEffect string
	var openHash, closeHash []byte
	if db.QueryRow(ctx, `SELECT command_digest FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 WHERE effect_id=$1 AND symbol=$2`, opening, id.Symbol).Scan(&openHash) != nil ||
		db.QueryRow(ctx, `SELECT effect_id,command_digest FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE symbol=$1`, id.Symbol).Scan(&closeEffect, &closeHash) != nil {
		t.Fatal("exact committed wallet effects unavailable")
	}
	hash := sha256.Sum256([]byte(token))
	vk := sha256.Sum256(pub)
	rt, _ := hex.DecodeString(runtime)
	if _, err = db.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1 VALUES(
 $1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,'fixture-independent-bi2x-publication-approval',clock_timestamp()+interval '2 minutes',true)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, g.Destination, BI2XHeldPublicationRole, BI2XHeldPublicationImporterRole, grant, rt, g.ClusterID, g.Topic, g.Verifier, vk[:], hash[:]); err != nil {
		t.Fatal(err)
	}
	before := func() string {
		var s string
		if db.QueryRow(ctx, `SELECT jsonb_build_object('balances',(SELECT jsonb_agg(to_jsonb(b) ORDER BY b.user_id,b.market_type) FROM public.user_balances b),
    'stock',(SELECT jsonb_agg(to_jsonb(c)) FROM bitdx_v2_authority.ordinary_publication_cursor_v1 c))::text`).Scan(&s) != nil {
			t.Fatal("fixture balance fingerprint unavailable")
		}
		return s
	}
	prior := before()
	reject := func(err error, code string) {
		t.Helper()
		var p *pgconn.PgError
		if !errors.As(err, &p) || p.Code != code {
			t.Fatalf("want %s rejection: %v", code, err)
		}
	}
	_, err = db.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_publication_grants_v1 VALUES($1,$2,$3,$4,'bitdx_futures_v2_publication_caller',7,$5,
 'fixture-stock-must-not-cover-bi2x',clock_timestamp()+interval '1 minute',true)`, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, g.Destination, hash[:])
	reject(err, "23514")
	for _, item := range []struct{ role, fn string }{
		{BI2XHeldPublicationRole, bi2xHeldPublicationImportProc}, {BI2XHeldPublicationImporterRole, bi2xHeldPublicationProc},
		{bi2xHeldWriterRole, bi2xHeldPublicationProc}, {bi2xHeldWriterRole, bi2xHeldPublicationImportProc},
	} {
		var allowed bool
		if db.QueryRow(ctx, `SELECT has_function_privilege($1,$2,'EXECUTE')`, item.role, item.fn).Scan(&allowed) != nil || allowed {
			t.Fatal("role inherited another boundary", item.role)
		}
	}
	if checkpoint != nil {
		for _, item := range []struct{ role, fn string }{
			{BI2XHeldPublicationObserverRole, bi2xHeldPublicationImportProc}, {BI2XHeldPublicationObserverRole, bi2xHeldPublicationProc},
			{BI2XHeldPublicationRole, bi2xHeldPublicationArchiveProc}, {BI2XHeldPublicationImporterRole, bi2xHeldPublicationArchiveProc},
			{bi2xHeldWriterRole, bi2xHeldPublicationArchiveProc}, {StandardV2RecoveryRole, bi2xHeldPublicationArchiveProc},
			{BI2XHeldPublicationObserverRole, BI2XHeldReadProcedure},
		} {
			var allowed bool
			if db.QueryRow(ctx, `SELECT has_function_privilege($1,$2,'EXECUTE')`, item.role, item.fn).Scan(&allowed) != nil || allowed {
				t.Fatal("observer overlaps another authority", item.role)
			}
		}
	}
	stage := func(symbol, effect string, h []byte, want int64, deny string) {
		t.Helper()
		tx, e := db.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		var no int64
		e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.stage_ordinary_bi2x_held_publication_v1($1,$2,$3,$4,$5)`, id.ReleaseRef, id.ReleaseEpoch, symbol, effect, h).Scan(&no)
		if deny != "" {
			reject(e, deny)
			return
		}
		if e != nil || no != want || tx.Commit(ctx) != nil {
			t.Fatal("held BI2X receipt not staged once", no, e)
		}
	}
	bad := sha256.Sum256([]byte("not-wallet-receipt"))
	stage("BTC-BI2XUSD", opening, openHash, 0, "P8703")
	stage(id.Symbol, opening, bad[:], 0, "P8701")
	stage(id.Symbol, "close-"+hex.EncodeToString(bad[:]), closeHash, 0, "P8701")
	stage(id.Symbol, opening, openHash, 1, "")
	stage(id.Symbol, opening, openHash, 1, "")
	stage(id.Symbol, closeEffect, closeHash, 2, "")
	type Input struct {
		Phase, Token     string
		Grant            int64
		Pins             BI2XHeldPublicationPins
		WitnessKey       []byte
		Opening, Closing string
		Archive          *nativeBI2XArchiveCheckpoint
		Runtime          string
	}
	run := func(phase string) {
		t.Helper()
		raw, _ := json.Marshal(Input{phase, token, grant, g, key, opening, closeEffect, checkpoint, runtime})
		if os.WriteFile(filepath.Join(work, "bi2x-publication-native.json"), raw, 0600) != nil {
			t.Fatal("could not save native witness fixture")
		}
		cmd := exec.CommandContext(ctx, filepath.Join(work, "bi2x-shared-https-probe"), "-test.run", "^TestNativeBI2XHeldPublicationPrivate$", "-test.v")
		if out, e := cmd.CombinedOutput(); e != nil {
			t.Fatalf("actual private BI2X journal: %v %s", e, out)
		} else {
			t.Logf("%s", out)
		}
	}
	run("warm")
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
	if out, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("isolated postgres restart: %v %s", e, out)
	}
	db.Reset()
	run("cold")
	var events, att, acks, cur int64
	err = db.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_bi2x_held_publication_events_v1),
  (SELECT count(*) FROM bitdx_v2_authority.ordinary_bi2x_held_publication_attestations_v1),
  (SELECT count(*) FROM bitdx_v2_authority.ordinary_bi2x_held_publication_acks_v1),
  (SELECT acknowledged FROM bitdx_v2_authority.ordinary_bi2x_held_publication_cursor_v1)`).Scan(&events, &att, &acks, &cur)
	if err != nil || events != 2 || att != 2 || acks != 2 || cur != 2 || before() != prior {
		t.Fatal("BI2X replay duplicated a receipt or mutated custody/stock", events, att, acks, cur, err)
	}
	if _, err = db.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_bi2x_held_publication_grants_v1 SET active=false WHERE symbol=$1`, id.Symbol); err != nil {
		t.Fatal(err)
	}
	run("revoked")
	t.Log("BI2X same-ledger opening/closing publication, signed independent receipts, exact cursor, role/scope denial and cold replay passed (synthetic receiver, no Kafka)")
}
