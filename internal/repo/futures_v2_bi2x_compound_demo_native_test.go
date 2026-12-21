package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// This test only runs as part of the one complete Sydney native bundle.
// Call after genuine native funds/opening lots, never against live custody.
func runNativeBI2XCompoundDemo(t *testing.T, ctx context.Context, admin *pgxpool.Pool, id StandardV2WriteIdentity,
	work, checkpoint, runtime string, recovery ed25519.PrivateKey, unrelated func() string) {
	t.Helper()
	const longLot, shortLot = "fixture-bi2x-low-open:LONG", "fixture-bi2x-one-fill:SHORT"
	const longAcct, shortAcct = "fixture-bi2x-low-long", "fixture-bi2x-taker"
	const custody, prefund = "fixture-independent-bi2x-custody", "fixture-bi2x-funding-receipt"
	const qty, price int64 = 50_000_000, 11_000_000_000
	const issuer, feePolicy = "fixture-compound-independent-approver", "fixture-compound-zero-closing-fee"
	const grantRef = "fixture-compound-only-batched-grant"
	stockBefore := unrelated()
	sql := func(q string, args ...any) {
		t.Helper()
		if _, e := admin.Exec(ctx, q, args...); e != nil {
			t.Fatal(e)
		}
	}
	key := func() ed25519.PrivateKey {
		t.Helper()
		_, p, e := ed25519.GenerateKey(rand.Reader)
		if e != nil {
			t.Fatal(e)
		}
		return p
	}
	issuerKey, longKey, shortKey, writerKey := key(), key(), key(), key()
	pub := func(k ed25519.PrivateKey) ed25519.PublicKey { return k.Public().(ed25519.PublicKey) }
	pins := w.BI2XCompoundDemoAuthorityPinsV2{ApproverRef: issuer, LongOwner: longAcct, ShortOwner: shortAcct,
		ApproverKey: pub(issuerKey), LongKey: pub(longKey), ShortKey: pub(shortKey), RecoveryKey: pub(recovery), WriterKey: pub(writerKey)}
	digest := func(b []byte) string { d := sha256.Sum256(b); return hex.EncodeToString(d[:]) }
	decode := func(h string) []byte {
		t.Helper()
		d, e := hex.DecodeString(h)
		if e != nil || len(d) != 32 {
			t.Fatal("bad fixture digest", e)
		}
		return d
	}
	encode := func(x any) []byte {
		t.Helper()
		b, e := json.Marshal(x)
		if e != nil {
			t.Fatal(e)
		}
		return b
	}
	sign := func(domain string, b []byte) w.BI2XCompoundDemoSignaturesV2 {
		p := append([]byte(domain), b...)
		return w.BI2XCompoundDemoSignaturesV2{Approver: ed25519.Sign(issuerKey, p), Long: ed25519.Sign(longKey, p), Short: ed25519.Sign(shortKey, p)}
	}
	token := sha256.Sum256([]byte(id.LeaseToken))
	scope := w.BI2XResidualScopeV2{ReleaseRef: id.ReleaseRef, ReleaseEpoch: id.ReleaseEpoch, Symbol: id.Symbol, Asset: "BI2XUSD",
		WriterID: id.WriterID, WriterGeneration: id.Generation, CheckpointRef: checkpoint, CheckpointSequence: 4}
	instruction := func(terminal bool) w.BI2XCompoundDemoInstructionV2 {
		i := w.BI2XCompoundDemoInstructionV2{Kind: w.BI2XResidualSliceV2, EffectID: "partial-posted-" + digest([]byte(grantRef+":slice")),
			ApprovalRef: "fixture-compound-slice-approval", TradeID: "fixture-compound-slice-trade", LongVersion: 1, ShortVersion: 1, QtyRaw: qty,
			PriceRaw: price, LongLimitRaw: price, ShortLimitRaw: price, MakerSide: "LONG"}
		if terminal {
			i.Kind, i.EffectID, i.ApprovalRef, i.TradeID = w.BI2XResidualTerminalV2, "residual-close-"+digest([]byte(grantRef+":terminal")),
				"fixture-compound-terminal-approval", "fixture-compound-terminal-trade"
			i.LongVersion, i.ShortVersion = 2, 2
		}
		return i
	}
	now := time.Now().UTC()
	grant := w.BI2XCompoundDemoGrantV2{Version: 2, Fixture: "bitdx_bi2x_shared_fixture", Policy: w.BI2XCompoundExactDemoPolicyV2,
		GrantRef: grantRef, Scope: scope, ApproverRef: issuer, LongAccount: longAcct, ShortAccount: shortAcct, LongLot: longLot, ShortLot: shortLot,
		CustodyApprovalRef: custody, FundingReceiptRef: prefund, RecoveryKeySHA256: digest(pub(recovery)), WriterKeySHA256: digest(pub(writerKey)),
		NotBeforeUnix: now.Add(-time.Second).Unix(), ExpiresUnix: now.Add(100 * time.Second).Unix(), Slice: instruction(false), Terminal: instruction(true)}
	rawGrant := encode(grant)
	grantSig := sign(w.BI2XCompoundDemoGrantDomainV2, rawGrant)
	sql(`INSERT INTO bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2
  (grant_ref,grant_sha256,slice_instruction_sha256,terminal_instruction_sha256,importer_role,release_ref,release_epoch,symbol,
   writer_id,writer_generation,token_sha256,checkpoint_ref,checkpoint_sequence,approver_ref,long_account,short_account,
   recovery_key_sha256,writer_key_sha256,custody_approval_ref,funding_receipt_ref,approved_until)
  VALUES($1,$2,$3,$4,'bitdx_fixture_compound_signed_importer',$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,to_timestamp($20::bigint))`,
		grantRef, decode(digest(rawGrant)), decode(w.BI2XCompoundDemoInstructionSHA256(grant.Slice)),
		decode(w.BI2XCompoundDemoInstructionSHA256(grant.Terminal)), id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, token[:],
		checkpoint, scope.CheckpointSequence, issuer, longAcct, shortAcct, decode(grant.RecoveryKeySHA256), decode(grant.WriterKeySHA256), custody, prefund, grant.ExpiresUnix)
	shortfall := os.Getenv("BITDX_BI2X_COMPOUND_TEST_SHORTFALL") == "1"
	expectedSlicePool := int64(30_000_000)
	if shortfall {
		expectedSlicePool = 9_999_999
	}
	port := admin.Config().ConnConfig.Port
	importDSN := os.Getenv("DEX_BI2X_COMPOUND_IMPORT_DSN")
	if _, e := ImportBI2XCompoundDemoGrantNative(ctx, importDSN, port, rawGrant, grantSig, pins, scope, id.LeaseToken, time.Now()); e != nil {
		t.Fatal(e)
	}
	openDemo := func(env, role string) *pgxpool.Pool {
		t.Helper()
		cfg, e := pgxpool.ParseConfig(os.Getenv(env))
		if e != nil || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Port != port || cfg.ConnConfig.Database != "bitdx_bi2x_shared_fixture" ||
			cfg.ConnConfig.User != role || len(cfg.ConnConfig.Fallbacks) != 0 || cfg.ConnConfig.TLSConfig == nil ||
			cfg.ConnConfig.TLSConfig.InsecureSkipVerify || cfg.ConnConfig.TLSConfig.RootCAs == nil {
			t.Fatal("bad dedicated native demo role", role, e)
		}
		p, e := pgxpool.NewWithConfig(ctx, cfg)
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(p.Close)
		return p
	}
	writer := openDemo("DEX_BI2X_COMPOUND_WRITE_DSN", "bitdx_fixture_compound_demo_writer")
	reader := openDemo("DEX_BI2X_COMPOUND_READ_DSN", "bitdx_fixture_compound_recovery_reader")
	previewer := openDemo("DEX_BI2X_PARTIAL_PREVIEW_DSN", "bitdx_futures_v2_bi2x_partial_previewer")
	for _, p := range []*pgxpool.Pool{writer, reader} {
		if _, e := p.Exec(ctx, "SELECT 1 FROM public.user_balances LIMIT 0"); !partialPreviewState(e, "42501") {
			t.Fatal("demo login got raw wallet access", e)
		}
	}
	var snapshotV1 string
	if e := admin.QueryRow(ctx, "SELECT bitdx_v2_authority.build_ordinary_recovery_snapshot_v1($1,$2,$3)", id.ReleaseRef, id.ReleaseEpoch, id.Symbol).Scan(&snapshotV1); e != nil {
		t.Fatal(e)
	}
	issuerDigest := sha256.Sum256(pub(issuerKey))
	sql(`INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_close_policies_v1 VALUES($1,$2,$3,$4,$5,$6,
	'fixture-compound-independent-zero-fee-review',true,clock_timestamp()-interval '1 second',clock_timestamp()+interval '3 minutes',false)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Generation, feePolicy, issuerDigest[:], issuer)
	preview := "partial-preview-" + digest([]byte(grantRef+":preview"))
	previewRaw := encode(map[string]any{"kind": "paired-partial-preview-v2", "effectId": preview, "symbol": id.Symbol,
		"scope": w.BI2XCompoundExactDemoPolicyV2, "longLot": longLot, "longVersion": 1, "shortLot": shortLot, "shortVersion": 1, "quantityRaw": qty, "priceRaw": price})
	previewSig := sign(w.BI2XCompoundDemoActionDomainV2, previewRaw)
	sql(`INSERT INTO bitdx_v2_authority.ordinary_partial_preview_approvals_v2
  (effect_id,release_ref,release_epoch,symbol,writer_id,generation,token_digest,checkpoint_ref,checkpoint_seq,
  manifest_digest,snapshot_digest,runtime_digest,fee_policy_ref,scope_signer_digest,command_digest,long_consent_ref,short_consent_ref,
  long_consent_digest,short_consent_digest,long_user_id,short_user_id,long_lot,short_lot,long_version,short_version,
  quantity_raw,long_limit_raw,short_limit_raw,price_raw,maker_side,approved_at,expires_at)
  SELECT $1,$2,$3,$4,$5,$6,$7,c.checkpoint_ref,c.seq,sha256(c.signed_manifest),$8,$9,$10,$11,$12,
  'fixture-compound-preview-long','fixture-compound-preview-short',$13,$14,$15,$16,$17,$18,1,1,$19,$20,$20,$20,'LONG',
  clock_timestamp()-interval '1 second',clock_timestamp()+interval '80 seconds'
  FROM bitdx_v2_authority.ordinary_recovery_checkpoints_v1 c WHERE (c.release_ref,c.release_epoch,c.symbol,c.checkpoint_ref)=($2,$3,$4,$21)`,
		preview, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, token[:], decode(digest([]byte(snapshotV1))), decode(runtime),
		feePolicy, issuerDigest[:], decode(digest(previewRaw)), decode(digest(previewSig.Long)), decode(digest(previewSig.Short)),
		longAcct, shortAcct, longLot, shortLot, qty, price, checkpoint)
	tx, e := previewer.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
	if e != nil {
		t.Fatal(e)
	}
	var previewResult []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.propose_ordinary_partial_projection_v2($1,$2,$3,$4,$5,$6,$7,$8)`,
		preview, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.Generation, id.WriterID, token[:], previewRaw).Scan(&previewResult)
	if e != nil {
		_ = tx.Rollback(ctx)
		t.Fatal(e)
	}
	if e = tx.Commit(ctx); e != nil {
		t.Fatal(e)
	}

	stageHeads := func() {
		t.Helper()
		tx, e := admin.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		for _, lot := range []string{longLot, shortLot} {
			if _, e = tx.Exec(ctx, `SELECT bitdx_v2_authority.stage_ordinary_native_residual_v2($1,$2,$3,$4)`,
				id.ReleaseRef, id.ReleaseEpoch, id.Symbol, lot); e != nil {
				t.Fatal(e)
			}
		}
		if e = tx.Commit(ctx); e != nil {
			t.Fatal(e)
		}
	}
	stageHeads()
	type head struct {
		Version, Qty, Basis, Risk, Fee int64
		State, HeadSHA256              string
	}
	headFor := func(lot string) head {
		t.Helper()
		var h head
		e := admin.QueryRow(ctx, `SELECT version,qty_raw,basis_raw,risk_raw,fee_raw,state,encode(chain_sha256,'hex')
		 FROM bitdx_v2_authority.ordinary_native_residual_heads_v2 WHERE lot_id=$1`, lot).
			Scan(&h.Version, &h.Qty, &h.Basis, &h.Risk, &h.Fee, &h.State, &h.HeadSHA256)
		if e != nil {
			t.Fatal(e)
		}
		return h
	}
	makeAction := func(i w.BI2XCompoundDemoInstructionV2, current w.BI2XResidualScopeV2, snapshot string) []byte {
		t.Helper()
		l, s := headFor(longLot), headFor(shortLot)
		command := encode(struct{ Kind, EffectID, TradeID, LongHead, ShortHead, Checkpoint string }{
			i.Kind, i.EffectID, i.TradeID, l.HeadSHA256, s.HeadSHA256, current.CheckpointRef})
		a := w.BI2XCompoundDemoActionV2{Version: 2, GrantSHA256: digest(rawGrant), InstructionSHA256: w.BI2XCompoundDemoInstructionSHA256(i),
			Scope: current, EffectID: i.EffectID, ApproverRef: issuer, CommandSHA256: digest(command), CandidateSHA256: digest(encode(i)),
			SnapshotSHA256: digest([]byte(snapshot)), LongHeadSHA256: l.HeadSHA256, ShortHeadSHA256: s.HeadSHA256,
			NotBeforeUnix: time.Now().Add(-time.Second).Unix(), ExpiresUnix: grant.ExpiresUnix}
		raw := encode(a)
		sql(`INSERT INTO bitdx_v2_authority.ordinary_compound_demo_action_pins_v2 VALUES($1,$2,$3,$4,to_timestamp($5::bigint))`,
			i.EffectID, grantRef, decode(digest(raw)), decode(a.SnapshotSHA256), a.ExpiresUnix)
		if _, e := ImportBI2XCompoundDemoActionNative(ctx, importDSN, port, rawGrant, raw, grantSig, sign(w.BI2XCompoundDemoActionDomainV2, raw),
			pins, scope, current, time.Now()); e != nil {
			t.Fatal(e)
		}
		return command
	}
	execute := func(i w.BI2XCompoundDemoInstructionV2, c []byte, pv any, discardReply bool) []byte {
		t.Helper()
		tx, e := writer.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		var raw []byte
		e = tx.QueryRow(ctx, "SELECT bitdx_v2_authority.execute_ordinary_compound_demo_v2($1,$2,$3,$4)", i.EffectID, c, token[:], pv).Scan(&raw)
		if e != nil {
			t.Fatal(e)
		}
		if e = tx.Commit(ctx); e != nil {
			t.Fatal(e)
		}
		if discardReply {
			return nil
		}
		return raw
	}
	assertReplay := func(first, again []byte) {
		t.Helper()
		var a, b map[string]any
		if json.Unmarshal(first, &a) != nil || json.Unmarshal(again, &b) != nil || a["replayed"] != true || b["replayed"] != true {
			t.Fatal("lost reply retry not recovered")
		}
		if !bytes.Equal(encode(a), encode(b)) {
			t.Fatal("retry changed immutable result")
		}
	}
	read := func() string {
		t.Helper()
		tx, e := reader.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable, AccessMode: pgx.ReadOnly})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		var snap string
		e = tx.QueryRow(ctx, "SELECT bitdx_v2_authority.read_ordinary_compound_demo_snapshot_v2($1,$2)", grantRef, token[:]).Scan(&snap)
		if e != nil {
			t.Fatal(e)
		}
		if e = tx.Commit(ctx); e != nil {
			t.Fatal(e)
		}
		return snap
	}
	checkCash := func(wantPool, l, s, lHeld, sHeld int64, wantN int) {
		t.Helper()
		var p, b, x, y, hx, hy int64
		var outs int
		e := admin.QueryRow(ctx, `SELECT
	 (SELECT principal_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol='BI2X-BI2XUSD'),
	 (SELECT principal_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol='BTC-BI2XUSD'),
	 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id=$1 AND market_type='FUTURES'),
	 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id=$2 AND market_type='FUTURES'),
	 (SELECT "BI2XUSD_locked" FROM public.user_balances WHERE user_id=$1 AND market_type='FUTURES'),
	 (SELECT "BI2XUSD_locked" FROM public.user_balances WHERE user_id=$2 AND market_type='FUTURES'),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_compound_demo_outbox_v2 WHERE grant_ref=$3)`, longAcct, shortAcct, grantRef).
			Scan(&p, &b, &x, &y, &hx, &hy, &outs)
		if e != nil || p != wantPool || b != 70_000_000 || x != l || y != s || hx != lHeld || hy != sHeld || outs != wantN || unrelated() != stockBefore {
			t.Fatal("wrong or duplicate compound physical custody", p, b, x, y, hx, hy, outs, e)
		}
	}
	slice := makeAction(grant.Slice, scope, snapshotV1)
	execute(grant.Slice, slice, preview, true)
	first := execute(grant.Slice, slice, preview, false)
	checkCash(expectedSlicePool, 115_000_000, 95_000_000, 8_000_000, 10_000_000, 1)
	beforeCold := read()
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		t.Fatal("missing verified portable PostgreSQL")
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
	if out, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("physical demo cold restart: %v %s", e, out)
	}
	admin.Reset()
	reader.Reset()
	writer.Reset()
	cold := read()
	if cold != beforeCold || headFor(longLot).Qty != qty || headFor(shortLot).Qty != qty || headFor(longLot).Version != 2 || headFor(shortLot).Version != 2 {
		t.Fatal("real two residuals/recovery changed through PostgreSQL restart")
	}
	assertReplay(first, execute(grant.Slice, slice, preview, false))
	checkCash(expectedSlicePool, 115_000_000, 95_000_000, 8_000_000, 10_000_000, 1)
	next := scope
	next.CheckpointSequence++
	next.CheckpointRef = "fixture-native-signed-cold-compound"
	// Independently signed canonical native bytes; use the already pinned
	// fixture recovery key, never the economic writer/approval key.
	d := append([]byte("BITDX_SYNTHETIC_COMPOUND_COLD_RECOVERY_V2\n"), []byte(cold)...)
	if !ed25519.Verify(pins.RecoveryKey, d, ed25519.Sign(recovery, d)) {
		t.Fatal("fresh cold recovery signature invalid")
	}
	term := makeAction(grant.Terminal, next, cold)
	if shortfall {
		beforeL, beforeS := headFor(longLot), headFor(shortLot)
		failTx, e := writer.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			t.Fatal(e)
		}
		_, e = failTx.Exec(ctx, "SELECT bitdx_v2_authority.execute_ordinary_compound_demo_v2($1,$2,$3,NULL)", grant.Terminal.EffectID, term, token[:])
		_ = failTx.Rollback(ctx)
		if !partialPreviewState(e, "P8732") {
			t.Fatal("insufficient same-contract pool must fail at the actual terminal transaction", e)
		}
		if read() != cold || headFor(longLot) != beforeL || headFor(shortLot) != beforeS {
			t.Fatal("refused terminal altered a residual version or economics")
		}
		checkCash(expectedSlicePool, 115_000_000, 95_000_000, 8_000_000, 10_000_000, 1)
		var n int
		if e = admin.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_terminal_cash_legs_v2)
            +(SELECT count(*) FROM bitdx_v2_authority.ordinary_terminal_wallet_permits_v2)
            +(SELECT count(*) FROM bitdx_v2_authority.ordinary_native_residual_terminal_receipts_v2)`).Scan(&n); e != nil || n != 0 {
			t.Fatal("refused terminal created a durable receipt or financial permit", n, e)
		}
		t.Log("SYDNEY_4D_REAL_TERMINAL_ONE_ATOM_SHORT_NO_CASH_RECEIPT_OR_HEAD_CHANGE")
		return
	}

	execute(grant.Terminal, term, nil, true)
	final := execute(grant.Terminal, term, nil, false)
	assertReplay(final, execute(grant.Terminal, term, nil, false))
	checkCash(20_000_000, 130_000_000, 90_000_000, 0, 0, 2)
	if headFor(longLot).State != "TERMINAL" || headFor(shortLot).State != "TERMINAL" {
		t.Fatal("both residual positions must be terminal")
	}
	t.Log("SYDNEY_4D_NATIVE_DEMO_SLICE_TERMINAL_CASH_AND_COLD_REPLAY_VERIFIED")
	runNativeBI2XCompoundDemoKafka(t, ctx, admin, openDemo("DEX_BI2X_COMPOUND_KAFKA_OBSERVER_DSN", "bitdx_fixture_compound_kafka_observer"), grantRef, scope, next, recovery, pins.RecoveryKey, beforeCold, read(), work)
}
