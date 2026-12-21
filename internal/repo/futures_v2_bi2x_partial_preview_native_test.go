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

// An isolated preview proof on real demo lots and wallet rows. Only the
// append-only projection ledger may change; no economic mutation is legal.
func runNativeBI2XPartialPreview(t *testing.T, ctx context.Context, admin *pgxpool.Pool, id StandardV2WriteIdentity,
	cp, runtime, work, feePolicy string, signer [32]byte, long, short closeLeg) {
	t.Helper()
	const role = "bitdx_futures_v2_bi2x_partial_previewer"
	cfg, e := pgxpool.ParseConfig(os.Getenv("DEX_BI2X_PARTIAL_PREVIEW_DSN"))
	if e != nil || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Port != admin.Config().ConnConfig.Port ||
		cfg.ConnConfig.Database != admin.Config().ConnConfig.Database || cfg.ConnConfig.User != role ||
		cfg.ConnConfig.TLSConfig == nil || cfg.ConnConfig.TLSConfig.InsecureSkipVerify {
		t.Fatal("not the owned verify-full synthetic partial preview role", e)
	}
	pool, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		t.Fatal(e)
	}
	defer pool.Close()
	if _, e = pool.Exec(ctx, "SELECT 1 FROM public.user_balances LIMIT 0"); !partialPreviewState(e, "42501") {
		t.Fatal("partial preview role received raw wallet access", e)
	}
	token := sha256.Sum256([]byte(id.LeaseToken))
	runDigest, e := hex.DecodeString(runtime)
	if e != nil || len(runDigest) != 32 {
		t.Fatal("invalid scoped runtime fixture")
	}
	effectDigest := sha256.Sum256([]byte("independent-fixture-only-partial-preview:" + cp))
	effect := "partial-preview-" + hex.EncodeToString(effectDigest[:])
	cmd, e := json.Marshal(map[string]any{
		"kind": "paired-partial-preview-v2", "effectId": effect, "symbol": id.Symbol, "scope": "VOLUNTARY_ISOLATED_LIMIT_GTC_ZERO_EXACT",
		"longLot": long.LotID, "longVersion": long.Version, "shortLot": short.LotID, "shortVersion": short.Version,
		"quantityRaw": 50_000_000, "priceRaw": 11_000_000_000,
	})
	if e != nil {
		t.Fatal(e)
	}
	commandDigest := sha256.Sum256(cmd)
	// Real approvals must be checked by an independent intake. For this
	// disposable test generate two separate ephemeral owner signing keys;
	// only the digests are staged. The SQL preview does not mint approvals.
	stagedConsent := func(side string) [32]byte {
		pub, priv, e := ed25519.GenerateKey(rand.Reader)
		if e != nil {
			t.Fatal(e)
		}
		body := append([]byte("BITDX-NATIVE-FIXTURE-PREVIEW-"+side+"\n"), cmd...)
		sig := ed25519.Sign(priv, body)
		if !ed25519.Verify(pub, body, sig) {
			t.Fatal("fixture consent did not verify")
		}
		return sha256.Sum256(sig)
	}
	la, sa := stagedConsent("LONG"), stagedConsent("SHORT")
	tag, e := admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_partial_preview_approvals_v2
 (effect_id,release_ref,release_epoch,symbol,writer_id,generation,token_digest,checkpoint_ref,checkpoint_seq,
 manifest_digest,snapshot_digest,runtime_digest,fee_policy_ref,scope_signer_digest,command_digest,
 long_consent_ref,short_consent_ref,long_consent_digest,short_consent_digest,long_user_id,short_user_id,
 long_lot,short_lot,long_version,short_version,quantity_raw,long_limit_raw,short_limit_raw,price_raw,maker_side,approved_at,expires_at)
 SELECT $1,$2,$3,$4,$5,$6,$7,k.checkpoint_ref,k.seq,sha256(k.signed_manifest),
 sha256(convert_to(bitdx_v2_authority.build_ordinary_recovery_snapshot_v1($2,$3,$4),'UTF8')),
 $8,$9,$10,$11,'fixture-independent-preview-long','fixture-independent-preview-short',$12,$13,$14,$15,
 $16,$17,$18,$19,50000000,11000000000,11000000000,11000000000,'LONG',
 clock_timestamp()-interval '1 second',clock_timestamp()+interval '90 seconds'
 FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 k
 WHERE (k.release_ref,k.release_epoch,k.symbol,k.checkpoint_ref)=($2,$3,$4,$20)`,
		effect, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, token[:], runDigest, feePolicy, signer[:], commandDigest[:],
		la[:], sa[:], long.Account, short.Account, long.LotID, short.LotID, long.Version, short.Version, cp)
	if e != nil || tag.RowsAffected() != 1 {
		t.Fatal("synthetic independent preview approval not staged", e)
	}
	economic := func() string {
		t.Helper()
		var h string
		e := admin.QueryRow(ctx, `SELECT encode(sha256(convert_to(jsonb_build_object(
   'lots',(SELECT jsonb_agg(to_jsonb(l) ORDER BY lot_id) FROM bitdx_v2_authority.ordinary_position_holds_v1 l),
   'balances',(SELECT jsonb_agg(to_jsonb(b) ORDER BY user_id) FROM public.user_balances b WHERE market_type='FUTURES'),
   'pools',(SELECT jsonb_agg(to_jsonb(c) ORDER BY symbol) FROM bitdx_v2_authority.ordinary_close_pools_v1 c),
   'paid',(SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1),
   'outbox',(SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1))::text,'UTF8')),'hex')`).Scan(&h)
		if e != nil {
			t.Fatal("cannot verify unchanged disposable ledger", e)
		}
		return h
	}
	balanceBefore := economic()
	count := func(want int) {
		t.Helper()
		var n int
		e := admin.QueryRow(ctx, `SELECT count(*) FROM bitdx_v2_authority.ordinary_partial_preview_audit_v2 WHERE effect_id=$1`, effect).Scan(&n)
		if e != nil || n != want || economic() != balanceBefore {
			t.Fatal("partial preview mutated money or duplicate audit", n, e)
		}
	}
	invoke := func(book string, payload []byte, commit bool) (string, error) {
		tx, e := pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			return "", e
		}
		defer tx.Rollback(ctx)
		var raw string
		e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.propose_ordinary_partial_projection_v2($1,$2,$3,$4,$5,$6,$7,$8)::text`,
			effect, id.ReleaseRef, id.ReleaseEpoch, book, id.Generation, id.WriterID, token[:], payload).Scan(&raw)
		if e != nil {
			return "", e
		}
		if commit {
			e = tx.Commit(ctx)
		}
		return raw, e
	}
	first, e := invoke(id.Symbol, cmd, false)
	if e != nil {
		t.Fatal("exact positive native no-money preview did not compute", e)
	}
	count(0)
	type split struct {
		QuantityAfter, VersionAfter, BasisReleased, BasisAfter       int64
		RiskReleased, RiskAfter, FeeReserveReleased, FeeReserveAfter int64
		HoldBefore, HoldAfter, Pnl                                   int64
	}
	var projection struct {
		Status       string `json:"status"`
		NativeEffect string `json:"nativeEffect"`
		Long, Short  split
		Pool         struct{ PriorCash, ProjectedCash int64 }
	}
	if json.Unmarshal([]byte(first), &projection) != nil || projection.Status != "PROJECTION_ONLY" || projection.NativeEffect != "none" ||
		projection.Long.QuantityAfter != 50_000_000 || projection.Short.QuantityAfter != 50_000_000 ||
		projection.Long.VersionAfter != 2 || projection.Short.VersionAfter != 2 || projection.Long.BasisReleased != 40_000_000 ||
		projection.Short.BasisReleased != 50_000_000 || projection.Long.BasisAfter != 40_000_000 || projection.Short.BasisAfter != 50_000_000 ||
		projection.Long.RiskReleased != 8_000_000 || projection.Long.RiskAfter != 8_000_000 ||
		projection.Short.RiskReleased != 10_000_000 || projection.Short.RiskAfter != 10_000_000 ||
		projection.Long.FeeReserveReleased != 0 || projection.Long.FeeReserveAfter != 0 ||
		projection.Short.FeeReserveReleased != 0 || projection.Short.FeeReserveAfter != 0 ||
		projection.Long.HoldBefore-projection.Long.HoldAfter != 8_000_000 ||
		projection.Short.HoldBefore-projection.Short.HoldAfter != 10_000_000 ||
		projection.Long.Pnl != 15_000_000 || projection.Short.Pnl != -5_000_000 ||
		projection.Pool.PriorCash != 40_000_000 || projection.Pool.ProjectedCash != 30_000_000 {
		t.Fatal("exact canonical half-pair preview arithmetic diverged")
	}
	type outcome struct {
		raw string
		e   error
	}
	start := make(chan struct{})
	done := make(chan outcome, 2)
	for i := 0; i < 2; i++ {
		go func() { <-start; raw, e := invoke(id.Symbol, cmd, true); done <- outcome{raw, e} }()
	}
	close(start)
	success := 0
	for i := 0; i < 2; i++ {
		o := <-done
		if o.e == nil && o.raw == first {
			success++
			continue
		}
		if !partialPreviewState(o.e, "40001") {
			t.Fatal("concurrent identical projection drifted", o.e)
		}
	}
	if success == 0 {
		t.Fatal("both exact projection transactions failed")
	}
	count(1)
	if _, e := invoke("BTC-BI2XUSD", cmd, true); !partialPreviewState(e, "P8730") {
		t.Fatal("dedicated BI2X preview treated stock funds as eligible", e)
	}
	if _, e := invoke(id.Symbol, append(append([]byte(nil), cmd...), ' '), true); !partialPreviewState(e, "P8730") {
		t.Fatal("alternate command bytes replayed", e)
	}
	if _, e = admin.Exec(ctx, "SELECT bitdx_v2_authority.exact_partial_value_v2(1,1,2)"); !partialPreviewState(e, "P8731") {
		t.Fatal("native partial projection rounded dust", e)
	}
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		t.Fatal("portable PG test fixture required")
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
	if out, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("cold synthetic preview restart: %v %s", e, out)
	}
	admin.Reset()
	pool.Reset()
	cold, e := invoke(id.Symbol, cmd, true)
	if e != nil || cold != first {
		t.Fatal("cold preview did not return original non-economic proof", e)
	}
	count(1)
	if _, e = admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_partial_preview_revocations_v2
  VALUES($1,'fixture-independent-preview-revocation',clock_timestamp())`, effect); e != nil {
		t.Fatal("could not record isolated preview revocation", e)
	}
	if _, e = invoke(id.Symbol, cmd, true); !partialPreviewState(e, "P8730") {
		t.Fatal("revoked partial preview remained readable", e)
	}
	count(1)
	t.Log("NATIVE_BI2X_PARTIAL_PREVIEW_EXACT_RESIDUAL_NO_MONEY_RACE_ROLLBACK_COLD_REVOKE")
}

func partialPreviewState(err error, want string) bool {
	var p *pgconn.PgError
	return errors.As(err, &p) && p.Code == want
}
