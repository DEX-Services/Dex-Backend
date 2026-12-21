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
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5/pgxpool"
)

func runNativeBI2XHeldPairedClose(t *testing.T, ctx context.Context, admin *pgxpool.Pool, id StandardV2WriteIdentity, cp, runtime, work string, verifyFunded func(), newCP string) {
	t.Helper()
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	pin := sha256.Sum256(pub)
	const feePolicy = "fixture-bi2x-independently-zero-closing-fee"
	cfg := BI2XHeldClosePins{HeldOnly: true, CheckpointRef: cp, RuntimeDigest: runtime, PairSignerDigest: hex.EncodeToString(pin[:])}
	scope := StandardV2WriteScope{ReleaseRef: id.ReleaseRef, Epoch: id.ReleaseEpoch, SymbolsCSV: id.Symbol}
	newRole := func(mode string, p BI2XHeldClosePins) *StandardV2ApprovedCloseAuthority {
		t.Helper()
		env := ""
		switch mode {
		case "prepare":
			env = "DEX_BI2X_CLOSE_PREPARE_DSN"
		case "execute":
			env = "DEX_BI2X_CLOSE_EXECUTE_DSN"
		case "confirm":
			env = "DEX_BI2X_CLOSE_CONFIRM_DSN"
		}
		dsn := os.Getenv(env)
		c, e := pgxpool.ParseConfig(dsn)
		if e != nil || c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.Database != admin.Config().ConnConfig.Database || c.ConnConfig.Port != admin.Config().ConnConfig.Port {
			t.Fatal("not the owned shared BI2X paired close fixture")
		}
		s, e := NewBI2XHeldApprovedCloseAuthority(ctx, dsn, scope, mode, p, pub)
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(s.Close)
		if e = s.Check(ctx); e != nil {
			t.Fatal("invalid segregated BI2X close role", e)
		}
		return s
	}
	prepare, execute, confirm := newRole("prepare", cfg), newRole("execute", cfg), newRole("confirm", cfg)
	const px = 11_000_000_000
	const fullQty = 100_000_000
	nativeHTTP := func(phase string, pins BI2XHeldClosePins, prep StandardV2ClosePrepareRequest, confirm StandardV2CloseConfirmRequest, command w.Command) {
		t.Helper()
		path := filepath.Join(work, "bi2x-shared-https-probe")
		f, e := os.Lstat(path)
		if e != nil || !f.Mode().IsRegular() || f.Mode().Perm() != 0700 {
			t.Fatal("invalid owned private test executable")
		}
		raw, e := json.Marshal(struct {
			Phase   string
			ID      StandardV2WriteIdentity
			Pins    BI2XHeldClosePins
			Signer  []byte
			Prepare StandardV2ClosePrepareRequest
			Confirm StandardV2CloseConfirmRequest
			Command w.Command
		}{phase, id, pins, pub, prep, confirm, command})
		if e != nil || os.WriteFile(filepath.Join(work, "bi2x-shared-close-evidence.json"), raw, 0600) != nil {
			t.Fatal("can't stage private close fixture", e)
		}
		run := exec.CommandContext(ctx, path, "-test.run", "^TestNativeBI2XSharedHeldPrivateClose$", "-test.v")
		if out, e := run.CombinedOutput(); e != nil {
			t.Fatalf("actual BI2X held close private probe: %v %s", e, out)
		} else {
			t.Logf("%s", out)
		}
	}

	stage := func(chk, tag, longLot, longAccount, shortLot, shortAccount string, requested ...int64) (closeApproval, StandardV2ClosePrepareRequest, StandardV2CloseConfirmRequest) {
		t.Helper()
		qty := int64(fullQty)
		if len(requested) == 1 && requested[0] > 0 && requested[0] < fullQty {
			qty = requested[0]
		} else if len(requested) != 0 {
			t.Fatal("invalid staged partial-denial test size")
		}
		now := time.Now()
		p := closePair{Scope: closeScope{Symbol: id.Symbol, Release: id.ReleaseRef, Writer: id.WriterID, Checkpoint: chk, Epoch: id.Generation},
			Long:   closeLeg{LotID: longLot, Account: longAccount, OrderID: "fixture-bi2x-" + tag + "-long-close", Version: 1, LimitRaw: px},
			Short:  closeLeg{LotID: shortLot, Account: shortAccount, OrderID: "fixture-bi2x-" + tag + "-short-close", Version: 1, LimitRaw: px},
			QtyRaw: qty, LongMaker: true}
		a := closeApproval{Version: 1, Pair: p, ReleaseEpoch: id.ReleaseEpoch, ApprovalRef: "fixture-bi2x-" + tag + "-dual-approval",
			FeePolicyRef: feePolicy, LongConsentRef: "fixture-bi2x-" + tag + "-long-consent", ShortConsentRef: "fixture-bi2x-" + tag + "-short-consent",
			OrderType: "LIMIT", MarginMode: "ISOLATED", TIF: "GTC", Voluntary: true, FullLot: true, ReduceOnly: true,
			NotBefore: now.Add(-time.Second).Unix(), Expires: now.Add(75 * time.Second).Unix()}
		raw, _ := json.Marshal(a)
		sig := ed25519.Sign(priv, append([]byte(pairedCloseDomain), raw...))
		ah, sh := sha256.Sum256(raw), sha256.Sum256(sig)
		for _, leg := range []struct {
			ref, peer, side string
			l               closeLeg
		}{{a.LongConsentRef, a.ShortConsentRef, "LONG", p.Long}, {a.ShortConsentRef, a.LongConsentRef, "SHORT", p.Short}} {
			_, e := admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_voluntary_close_consents_v1
			  VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,to_timestamp($16::bigint),to_timestamp($17::bigint),NULL)`,
				leg.ref, a.ApprovalRef, leg.peer, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, leg.l.Account, leg.l.LotID, leg.l.Version,
				leg.l.OrderID, leg.side, p.QtyRaw, leg.l.LimitRaw, a.FeePolicyRef, "independent-fixture-"+leg.ref, a.NotBefore, a.Expires)
			if e != nil {
				t.Fatal("could not independently stage exact synthetic leg", e)
			}
		}
		_, e := admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_approved_close_pairs_v1
			 VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,to_timestamp($11::bigint),true)`,
			a.ApprovalRef, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, chk, a.FeePolicyRef, a.LongConsentRef, a.ShortConsentRef, ah[:], sh[:], a.Expires)
		if e != nil {
			t.Fatal("could not independently stage exact synthetic pair", e)
		}
		candidate := closeCandidate{Pair: p, TradeID: "fixture-bi2x-" + tag + "-close-trade", ExecutedAt: now.UTC().Format(time.RFC3339Nano), PriceRaw: px, QuantityRaw: p.QtyRaw}
		c, _ := json.Marshal(candidate)
		hash := sha256.Sum256(c)
		return a, StandardV2ClosePrepareRequest{Candidate: c, CandidateDigest: hex.EncodeToString(hash[:]), Approval: raw, ApprovalSignature: sig},
			StandardV2CloseConfirmRequest{Symbol: id.Symbol, EffectID: closeKey(p), Approval: raw, ApprovalSignature: sig}
	}
	a, in, read := stage(cp, "funded", "fixture-bi2x-low-open:LONG", "fixture-bi2x-low-long", "fixture-bi2x-one-fill:SHORT", "fixture-bi2x-taker")
	if _, e := prepare.Prepare(ctx, id, in); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("paired close did not require separate signed-policy approval", e)
	}
	_, e = admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_close_policies_v1
	  VALUES($1,$2,$3,$4,$5,'fixture-independent-bi2x-pair-signer','fixture-independent-bi2x-closing-policy-review',true,
	   clock_timestamp()-interval '1 second',clock_timestamp()+interval '5 minutes',false)`, id.ReleaseRef, id.ReleaseEpoch, id.Generation, feePolicy, pin[:])
	if e != nil {
		t.Fatal("synthetic separate close policy", e)
	}
	q, e := confirm.Confirm(ctx, id, read)
	if e != nil || q.State != "absent" {
		t.Fatal("correct signed pair prospect did not positively prove absence", q, e)
	}
	bad := in
	bad.ApprovalSignature = append([]byte(nil), bad.ApprovalSignature...)
	bad.ApprovalSignature[0] ^= 1
	if _, e := prepare.Prepare(ctx, id, bad); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("unapproved pair signature accepted", e)
	}
	var c closeCandidate
	if !decodeCanonicalRecovery(in.Candidate, &c) {
		t.Fatal("bad fixture")
	}
	c.QuantityRaw--
	bad = in
	bad.Candidate, _ = json.Marshal(c)
	digest := sha256.Sum256(bad.Candidate)
	bad.CandidateDigest = hex.EncodeToString(digest[:])
	if _, e := prepare.Prepare(ctx, id, bad); !errors.Is(e, ErrStandardV2WriteInvalid) {
		t.Fatal("partial close admitted", e)
	}
	changedModes := []closeApproval{a, a, a}
	changedModes[0].MakerClosingFee = 1
	changedModes[1].OrderType = "MARKET"
	changedModes[2].MarginMode = "CROSS"
	for _, wrong := range changedModes {
		bad = in
		bad.Approval, _ = json.Marshal(wrong)
		bad.ApprovalSignature = ed25519.Sign(priv, append([]byte(pairedCloseDomain), bad.Approval...))
		if _, e := prepare.Prepare(ctx, id, bad); !errors.Is(e, ErrStandardV2WriteInvalid) {
			t.Fatal("unsupported fee/market/cross close admitted", e)
		}
	}
	if os.Getenv("BITDX_BI2X_HELD_PARTIAL_PREVIEW_NATIVE") == "1" {
		runNativeBI2XPartialPreview(t, ctx, admin, id, cp, runtime, work, feePolicy, pin, a.Pair.Long, a.Pair.Short)
		// The preview intentionally cold-restarts PostgreSQL. Reopen all
		// pre-existing role sessions before the unchanged v1 assertions.
		prepare.client.pool.Reset()
		execute.client.pool.Reset()
		confirm.client.pool.Reset()
	}
	if os.Getenv("BITDX_BI2X_HELD_PARTIAL_DENIAL_NATIVE") == "1" {
		// The positive full-lot confirm already established current lease,
		// fee policy, checkpoint and empty book. The fixture owner now stages
		// independently signed half-lot consents for the same two real native
		// 1.0 lots. No custody/settlement procedure is changed to do this.
		// First prove a truthful partial assertion is blocked by the API
		// contract before PG. Then use the existing full-lot admission shape
		// with the exact half qty. This grants no authority: the independent
		// native DB must reject the declaration against canonical lot sizes.
		half, halfIn, _ := stage(cp, "partial-quantity-denial", a.Pair.Long.LotID, a.Pair.Long.Account, a.Pair.Short.LotID, a.Pair.Short.Account, fullQty/2)
		for _, leg := range []closeLeg{a.Pair.Long, a.Pair.Short} {
			var qty, version int64
			e := admin.QueryRow(ctx, `SELECT qty_raw,lot_version
			    FROM bitdx_v2_authority.ordinary_position_holds_v1
			    WHERE release_ref=$1 AND release_epoch=$2 AND symbol=$3 AND lot_id=$4 AND user_id=$5`,
				id.ReleaseRef, id.ReleaseEpoch, id.Symbol, leg.LotID, leg.Account).Scan(&qty, &version)
			if e != nil || qty != fullQty || version != 1 || half.Pair.QtyRaw*2 != qty {
				t.Fatal("two exact owned full native lots not established", e)
			}
		}
		economics := func() string {
			t.Helper()
			var h string
			e := admin.QueryRow(ctx, `SELECT encode(sha256(convert_to(jsonb_build_object(
			    'lots',(SELECT jsonb_agg(to_jsonb(x) ORDER BY lot_id) FROM bitdx_v2_authority.ordinary_position_holds_v1 x WHERE symbol=$1),
			    'pools',(SELECT jsonb_agg(to_jsonb(x) ORDER BY symbol) FROM bitdx_v2_authority.ordinary_close_pools_v1 x WHERE release_ref=$2 AND release_epoch=$3),
			    'balances',(SELECT jsonb_agg(to_jsonb(x) ORDER BY user_id) FROM public.user_balances x WHERE market_type='FUTURES'),
			    'proofs',(SELECT jsonb_agg(to_jsonb(x) ORDER BY effect_id) FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 x WHERE symbol=$1),
			    'preparations',(SELECT jsonb_agg(to_jsonb(x) ORDER BY effect_id) FROM bitdx_v2_authority.ordinary_approved_close_preparations_v1 x WHERE symbol=$1),
			    'receipts',(SELECT jsonb_agg(to_jsonb(x) ORDER BY effect_id) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 x WHERE symbol=$1),
			    'audits',(SELECT jsonb_agg(to_jsonb(x) ORDER BY effect_id) FROM bitdx_v2_authority.ordinary_approved_close_audit_v1 x WHERE symbol=$1),
			    'outbox',(SELECT jsonb_agg(to_jsonb(x) ORDER BY effect_id) FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1 x WHERE symbol=$1)
			)::text,'UTF8')),'hex')`, id.Symbol, id.ReleaseRef, id.ReleaseEpoch).Scan(&h)
			if e != nil || len(h) != 64 {
				t.Fatal("could not capture disposable exact economic projection", e)
			}
			return h
		}
		before := economics()
		truth := half
		truth.FullLot = false
		truthIn := halfIn
		truthIn.Approval, _ = json.Marshal(truth)
		truthIn.ApprovalSignature = ed25519.Sign(priv, append([]byte(pairedCloseDomain), truthIn.Approval...))
		if _, e := prepare.Prepare(ctx, id, truthIn); !errors.Is(e, ErrStandardV2WriteInvalid) {
			t.Fatal("truthful partial falsely accepted by full-lot API", e)
		}
		if _, e := prepare.checkApproval(id, halfIn.Approval, halfIn.ApprovalSignature); e != nil {
			t.Fatal("fixture must exercise native comparison, not signature/shape rejection", e)
		}
		var eligible bool
		e := admin.QueryRow(ctx, `SELECT bitdx_v2_authority.approved_close_lots_current_v1($1,$2,$3,l,s,'LONG',$4)
		    FROM bitdx_v2_authority.ordinary_voluntary_close_consents_v1 l, bitdx_v2_authority.ordinary_voluntary_close_consents_v1 s
		    WHERE l.consent_ref=$5 AND s.consent_ref=$6`,
			id.ReleaseRef, id.ReleaseEpoch, id.Symbol, closeKey(half.Pair), half.LongConsentRef, half.ShortConsentRef).Scan(&eligible)
		if e != nil || eligible {
			t.Fatal("canonical SQL incorrectly declares half of native lot a full lot", e)
		}
		if got, e := prepare.Prepare(ctx, id, halfIn); !errors.Is(e, ErrStandardV2WriteConflict) || got != (StandardV2ClosePrepareReply{}) {
			t.Fatal("independently signed half-lot assertion did not fail closed in scoped native DB", e)
		}
		if economics() != before {
			t.Fatal("denied partial close changed disposable custody, proofs, receipts or outbox")
		}
		t.Log("NATIVE_BI2X_SIGNED_HALF_LOT_DENIED_WITH_UNCHANGED_LOTS_CASH_AND_OUTBOX")
	}
	nativeHTTP("warm", cfg, in, read, w.Command{})
	already, e := confirm.Confirm(ctx, id, read)
	if e != nil || already.State != "committed" || already.EffectID != read.EffectID || already.ExecutedAt == "" {
		t.Fatal("funded mTLS close receipt not immutable", already, e)
	}
	cmd := w.Command{Version: 2, Kind: "execute", Symbol: id.Symbol, EffectID: already.EffectID, EvidenceID: already.EvidenceID}
	applied, e := execute.Execute(ctx, id, cmd)
	if e != nil || !applied.Receipt.Replayed || applied.Receipt.Status != "applied" {
		t.Fatal("correct funded BI2X close not exactly replayable", applied, e)
	}

	counts := func(want int) {
		t.Helper()
		var receipts, audit, outbox int
		var longPnl, shortPnl, bi2xPool, btcPool int64
		e := admin.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE symbol=$1),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_approved_close_audit_v1 WHERE symbol=$1),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_outbox_v1 WHERE symbol=$1),
		 (SELECT long_pnl_raw FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE effect_id=$2),
		 (SELECT short_pnl_raw FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE effect_id=$2),
		 (SELECT principal_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol=$1),
		 (SELECT principal_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol='BTC-BI2XUSD')`, id.Symbol, already.EffectID).
			Scan(&receipts, &audit, &outbox, &longPnl, &shortPnl, &bi2xPool, &btcPool)
		if e != nil || receipts != want || audit != want || outbox != want || longPnl != 30_000_000 || shortPnl != -10_000_000 || bi2xPool != 20_000_000 || btcPool != 70_000_000 {
			t.Fatal("same-contract close draw did not reconcile exactly", receipts, audit, outbox, longPnl, shortPnl, bi2xPool, btcPool, e)
		}
	}
	counts(1)
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		pg = "/Library/PostgreSQL/18/bin"
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
	if output, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("cold BI2X close restart: %v %s", e, output)
	}
	admin.Reset()
	nativeHTTP("cold", cfg, in, read, cmd)
	cold, e := newRole("confirm", cfg).Confirm(ctx, id, read)
	ret, f := newRole("execute", cfg).Execute(ctx, id, cmd)
	applied.Receipt.Replayed = true
	if e != nil || f != nil || cold != already || ret != applied {
		t.Fatal("close cold retry did not return original receipt/timestamp", e, f)
	}
	counts(1)
	verifyFunded()

	cfg.CheckpointRef = newCP
	prepare, execute, confirm = newRole("prepare", cfg), newRole("execute", cfg), newRole("confirm", cfg)
	_, unfunded, unfundedRead := stage(newCP, "underfunded", "fixture-bi2x-one-fill:LONG", "fixture-bi2x-maker", "fixture-bi2x-high-open:SHORT", "fixture-bi2x-high-short")
	snapshot := func() string {
		t.Helper()
		var snap string
		e := admin.QueryRow(ctx, `SELECT jsonb_build_object('lots',(SELECT jsonb_agg(to_jsonb(p) ORDER BY lot_id) FROM bitdx_v2_authority.ordinary_position_holds_v1 p WHERE symbol=$1),
		 'wallets',(SELECT jsonb_agg(to_jsonb(b) ORDER BY user_id) FROM public.user_balances b
		 WHERE user_id IN('fixture-bi2x-maker','fixture-bi2x-high-short','fixture-bi2x-ordinary','fixture-btc-ordinary')),
		 'closes',(SELECT jsonb_agg(to_jsonb(r) ORDER BY effect_id) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 r WHERE symbol=$1))::text`, id.Symbol).Scan(&snap)
		if e != nil {
			t.Fatal(e)
		}
		return snap
	}
	before := snapshot()
	nativeHTTP("underfunded", cfg, unfunded, unfundedRead, w.Command{})
	if snapshot() != before {
		t.Fatal("unfunded native private endpoint changed any owned balance or closing lot")
	}
	// Read the exact immutable preparation produced by the live test
	// endpoint (matcher may produce its own actual candidate bytes).
	var evidence string
	e = admin.QueryRow(ctx, `SELECT evidence_id FROM bitdx_v2_authority.ordinary_paired_close_proofs_v1 WHERE effect_id=$1 AND symbol=$2`,
		unfundedRead.EffectID, id.Symbol).Scan(&evidence)
	if e != nil || evidence == "" {
		t.Fatal("legitimate second pair did not create exact pending authority before funding check", e)
	}
	_, e = execute.Execute(ctx, id, w.Command{Version: 2, Kind: "execute", Symbol: id.Symbol, EffectID: unfundedRead.EffectID, EvidenceID: evidence})
	if !errors.Is(e, ErrStandardV2WriteUnfunded) || before != snapshot() {
		t.Fatal("BI2X borrowed BTC funding or changed its positions after unfunded close", e)
	}
	if _, e := confirm.Confirm(ctx, id, unfundedRead); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("unfunded prepared effect reported committed/absent", e)
	}
	counts(1)
	t.Log("BI2X same-ledger funded paired close: +30/-10, own pool 40→20, BTC 70 unchanged, cold exact replay; second required 40 and failed without a debit")
}
