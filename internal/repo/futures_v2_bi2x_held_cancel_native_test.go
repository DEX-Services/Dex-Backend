package repo

import (
	"context"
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
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

func runNativeBI2XHeldOwnedCancel(t *testing.T, ctx context.Context, admin *pgxpool.Pool, id StandardV2WriteIdentity, cp, runtime string, order ownedTransportLeg, work string) func(string) {
	t.Helper()
	p := BI2XHeldCancelPins{HeldOnly: true, CheckpointRef: cp, RuntimeDigest: runtime}
	scope := StandardV2WriteScope{ReleaseRef: id.ReleaseRef, Epoch: id.ReleaseEpoch, SymbolsCSV: id.Symbol}
	newRole := func(execute bool, pin BI2XHeldCancelPins) *StandardV2OwnedCancelAuthority {
		t.Helper()
		name := "DEX_BI2X_CANCEL_READ_DSN"
		if execute {
			name = "DEX_BI2X_CANCEL_WRITE_DSN"
		}
		dsn := os.Getenv(name)
		c, e := pgxpool.ParseConfig(dsn)
		if e != nil || c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.Database != admin.Config().ConnConfig.Database || c.ConnConfig.Port != admin.Config().ConnConfig.Port {
			t.Fatal("not the owned shared cancellation fixture")
		}
		a, e := NewBI2XHeldCancelAuthority(ctx, dsn, scope, pin, execute)
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(a.Close)
		if e := a.Check(ctx); e != nil {
			t.Fatal("cancellation role overbroad", e)
		}
		return a
	}
	r, x := newRole(false, p), newRole(true, p)
	const intent = "fixture-independent-bi2x-owner-cancel"
	c := sha256.Sum256([]byte("synthetic owner approved the exact BI2X remaining hold and order version"))
	consent := hex.EncodeToString(c[:])
	version := int64(2)
	makeRequest := func(acct string, v int64) StandardFuturesV2CancelInput {
		parts, _ := json.Marshal([]any{"futures-v2-cancel-v1", id.ReleaseRef, id.ReleaseEpoch, id.Symbol, acct, order.ID, v, intent, consent})
		d := sha256.Sum256(parts)
		command := w.Command{Version: 2, Kind: "cancel", Symbol: id.Symbol, UserID: acct, OrderID: order.ID, ExpectedVersion: v, EffectID: "cancel-v2-" + hex.EncodeToString(d[:])}
		wire, _ := json.Marshal(command)
		y := sha256.Sum256(wire)
		return StandardFuturesV2CancelInput{ReleaseRef: id.ReleaseRef, ReleaseEpoch: id.ReleaseEpoch, IntentID: intent, ConsentDigest: consent,
			Command: command, CommandDigest: hex.EncodeToString(y[:])}
	}
	input := makeRequest(order.Account, version)
	if _, e := x.Apply(ctx, id, input); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("cancel from session without independent consent accepted", e)
	}
	wire, _ := json.Marshal(input.Command)
	d := sha256.Sum256(wire)
	withMatcher := os.Getenv("BITDX_BI2X_HELD_CANCEL_MATCHER_PROBE") != ""
	stage := func() error {
		tx, e := admin.Begin(ctx)
		if e != nil {
			return e
		}
		defer tx.Rollback(ctx)
		if _, e = tx.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1(effect_id,release_ref,release_epoch,symbol,user_id,order_id,
	  action,expected_version,command_digest,expires_at,source_ref) VALUES($1,$2,$3,$4,$5,$6,'cancel',$7,$8,clock_timestamp()+interval '90 seconds',
    'fixture-independent-bi2x-cancel-source')`, input.Command.EffectID, id.ReleaseRef, id.ReleaseEpoch, id.Symbol, order.Account, order.ID, version, d[:]); e != nil {
			return e
		}
		if _, e = tx.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_owned_cancel_approvals_v1
    VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,'fixture-bi2x-owner-approval','fixture-bi2x-exact-consent',
    clock_timestamp()-interval '1 second',clock_timestamp()+interval '90 seconds',NULL)`, intent, c[:], input.Command.EffectID,
			id.ReleaseRef, id.ReleaseEpoch, id.Symbol, order.ID, order.Account, version, d[:]); e != nil {
			return e
		}
		if e = tx.Commit(ctx); e != nil {
			return e
		}
		return nil
	}
	if !withMatcher {
		if e := stage(); e != nil {
			t.Fatal("independent native fixture could not stage consent", e)
		}
	}

	wrong := makeRequest("fixture-bi2x-taker", version)
	if _, e := r.Apply(ctx, id, wrong); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("reader accepted wrong owner", e)
	}
	if _, e := x.Apply(ctx, id, wrong); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("executor accepted wrong owner", e)
	}
	if _, e := x.Apply(ctx, id, makeRequest(order.Account, version-1)); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("executor accepted changed order version", e)
	}
	badHash := sha256.Sum256([]byte("wrong synthetic runtime"))
	wrongPin := p
	wrongPin.RuntimeDigest = hex.EncodeToString(badHash[:])
	if _, e := newRole(true, wrongPin).Apply(ctx, id, input); !errors.Is(e, ErrStandardV2WriteConflict) {
		t.Fatal("executor accepted wrong runtime", e)
	}
	stock, e := pgxpool.New(ctx, os.Getenv("DEX_BI2X_STOCK_CANCEL_DSN"))
	if e != nil {
		t.Fatal(e)
	}
	defer stock.Close()
	txx, e := stock.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable, AccessMode: pgx.ReadOnly})
	if e != nil {
		t.Fatal(e)
	}
	defer txx.Rollback(ctx)
	token := sha256.Sum256([]byte(id.LeaseToken))
	_, e = txx.Exec(ctx, `SELECT bitdx_v2_authority.resolve_ordinary_owned_cancel_v1($1,$2,$3,$4,$5,$6,$7,$8,$9)`, id.ReleaseRef, id.ReleaseEpoch,
		id.Symbol, id.Generation, id.WriterID, token[:], intent, c[:], wire)
	var pe *pgconn.PgError
	if !errors.As(e, &pe) || pe.Code != "P8701" {
		t.Fatal("standard SQL resolver could read BI2X", e)
	}
	txx.Rollback(ctx)
	if !withMatcher {
		pending, e := r.Apply(ctx, id, input)
		if e != nil || pending.Receipt != (w.Receipt{}) || pending.ReleasedRaw != 0 || pending.OpenHoldBeforeRaw != 20_000_000 ||
			pending.FilledBeforeRaw != 100_000_000 || pending.PositionHoldBeforeRaw != 20_000_000 {
			t.Fatal("resolve changed money or incorrect original remainder", pending, e)
		}
	}

	nativeHTTP := func(pins BI2XHeldCancelPins, expectReplay bool) {
		t.Helper()
		probe := filepath.Join(work, "bi2x-shared-https-probe")
		f, err := os.Lstat(probe)
		if err != nil || !f.Mode().IsRegular() || f.Mode().Perm() != 0700 {
			t.Fatal("invalid owned cancellation HTTP fixture binary")
		}
		payload, err := json.Marshal(struct {
			ID           StandardV2WriteIdentity
			Pins         BI2XHeldCancelPins
			Input        StandardFuturesV2CancelInput
			ExpectReplay bool
		}{id, pins, input, expectReplay})
		if err != nil || os.WriteFile(filepath.Join(work, "bi2x-shared-cancel-evidence.json"), payload, 0600) != nil {
			t.Fatal("failed writing owned isolated cancellation input", err)
		}
		run := exec.CommandContext(ctx, probe, "-test.run", "^TestNativeBI2XSharedHeldPrivateCancel$", "-test.v")
		// Existing durable rules reject fresh recovery once an unexecuted
		// hold intent exists. In matcher rehearsal independently stage
		// the exact synthetic consent only after its signed recovery.
		wait, stop := context.WithCancel(ctx)
		defer stop()
		owner := make(chan error, 1)
		if withMatcher && !expectReplay {
			go func() {
				marker := filepath.Join(work, "fixture-matcher-recovered")
				ticker := time.NewTicker(15 * time.Millisecond)
				defer ticker.Stop()
				for {
					if info, e := os.Lstat(marker); e == nil {
						if !info.Mode().IsRegular() || info.Mode().Perm() != 0600 {
							owner <- errors.New("invalid fixture matcher-ready marker")
							return
						}
						b, e := os.ReadFile(marker)
						if e != nil || string(b) != "BI2X_MATCHER_RECOVERED_V1\n" {
							owner <- errors.New("mismatched fixture matcher-ready marker")
							return
						}
						if e = stage(); e != nil {
							owner <- e
							return
						}
						owner <- os.WriteFile(filepath.Join(work, "fixture-cancel-approved"), []byte("BI2X_CANCEL_APPROVED_V1\n"), 0600)
						return
					} else if !os.IsNotExist(e) {
						owner <- e
						return
					}
					select {
					case <-wait.Done():
						owner <- wait.Err()
						return
					case <-ticker.C:
					}
				}
			}()
		} else {
			owner <- nil
		}
		out, err := run.CombinedOutput()
		stop()
		authorityErr := <-owner
		if err == nil && authorityErr != nil {
			t.Fatal("independent cancelled approval fixture did not finish", authorityErr)
		}
		if err != nil {
			t.Fatalf("held private BI2X cancellation transport failed: %v %s", err, out)
		} else {
			t.Logf("%s", out)
		}
	}
	nativeHTTP(p, false)
	applied, e := x.Apply(ctx, id, input)
	if e != nil || !ValidOwnedCancelResult(input, applied) || !applied.Receipt.Replayed || applied.ReleasedRaw != 20_000_000 ||
		applied.PositionHoldBeforeRaw != 20_000_000 || applied.PositionHoldAfterRaw != 20_000_000 || applied.WalletTotalAfterRaw != 100_000_000 {
		t.Fatal("cancel did not release sole open hold; position funds must stay", applied, e)
	}
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		pg = "/Library/PostgreSQL/18/bin"
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
	if output, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("cold BI2X cancellation restart: %v %s", e, output)
	}
	admin.Reset()
	recovered, e := newRole(false, p).Apply(ctx, id, input)
	again, f := newRole(true, p).Apply(ctx, id, input)
	applied.Receipt.Replayed = true
	if e != nil || f != nil || recovered != applied || again != applied {
		t.Fatal("cold replay did not return exactly one native cancellation", e, f)
	}
	var receipt, audit int
	var cash, locked, position int64
	e = admin.QueryRow(ctx, `SELECT
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id=$1),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_owned_cancel_audit_v1 WHERE effect_id=$1),
	 (SELECT "BI2XUSD"::bigint FROM public.user_balances WHERE user_id=$2 AND market_type='FUTURES'),
	 (SELECT "BI2XUSD_locked"::bigint FROM public.user_balances WHERE user_id=$2 AND market_type='FUTURES'),
	 (SELECT sum(position_locked_raw)::bigint FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id=$2)`,
		input.Command.EffectID, order.Account).Scan(&receipt, &audit, &cash, &locked, &position)
	if e != nil || receipt != 1 || audit != 1 || cash != 100_000_000 || locked != 20_000_000 || position != 20_000_000 {
		t.Fatal("BI2X cancel repeated or lost position collateral", e)
	}
	t.Log("BI2X same-ledger cancellation: one partial remainder refund 20, position collateral 20 unchanged, stock/wrong-owner/wrong-runtime denied, cold exact replay")
	return func(checkpoint string) {
		p.CheckpointRef = checkpoint
		nativeHTTP(p, true)
	}

}
