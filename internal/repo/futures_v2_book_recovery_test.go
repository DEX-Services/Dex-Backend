//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"fmt"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"os"
	"strings"
	"testing"
	"time"
)

func nativeV2BookFixture(t *testing.T, funds []int64) *v2Fixture {
	t.Helper()
	dsn := os.Getenv("DEX_FUTURES_V2_LAB_PG_URL")
	if dsn == "" {
		t.Skip("requires private disposable PostgreSQL")
	}
	ctx := context.Background()
	c, e := pgxpool.ParseConfig(dsn)
	f2Assert.NoError(t, e)
	f2Assert.NoError(t, ValidateFuturesV2LabDBConfig(c.ConnConfig))
	admin, e := pgxpool.NewWithConfig(ctx, c)
	f2Assert.NoError(t, e)
	t.Cleanup(admin.Close)
	f2Assert.NoError(t, ValidateFuturesV2LabPool(ctx, admin))
	name := fmt.Sprintf("bitdx_wallet_v2_book_%d", time.Now().UnixNano())
	quoted := pgx.Identifier{name}.Sanitize()
	_, e = admin.Exec(ctx, "CREATE DATABASE "+quoted)
	f2Assert.NoError(t, e)
	t.Cleanup(func() {
		_, e := admin.Exec(ctx, "DROP DATABASE "+quoted+" WITH (FORCE)")
		if e != nil {
			t.Error(e)
		}
	})
	t.Setenv("DEX_FUTURES_V2_LAB_PG_URL", fmt.Sprintf("host=%s port=%d dbname=%s user=%s sslmode=disable", c.ConnConfig.Host, c.ConnConfig.Port, name, c.ConnConfig.User))
	return nativeV2Fixture(t, funds)
}

func TestFuturesV2NativeBookRecoveryReplaysPriorityAndRemaining(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD, 100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	a, b, c, d := f.reserve(0, "long", "LONG", 4), f.reserve(1, "other", "LONG", 4), f.reserve(2, "first-fill", "SHORT", 1), f.reserve(3, "second-fill", "SHORT", 1)
	a.TimeInForce = "GTC"
	b.TimeInForce = "GTC"
	c.TimeInForce = "IOC"
	d.TimeInForce = "IOC"
	for _, v := range []w.Command{a, b, c, d} {
		f.commandOK(v)
	}
	fill1 := f.match("part1", f2Match{BuyOrderID: a.OrderID, SellOrderID: c.OrderID, BuyLotID: f.id + "-a1", SellLotID: f.id + "-c1", QtyRaw: atom8, PriceRaw: 100 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1})
	f.commandOK(fill1)
	// The second IOC still has a reserved remainder but must never be restored
	// as a resting order until it is filled or canceled.
	_, e := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	fill2 := f.match("part2", f2Match{BuyOrderID: a.OrderID, SellOrderID: d.OrderID, BuyLotID: f.id + "-a2", SellLotID: f.id + "-d1", QtyRaw: atom8, PriceRaw: 100 * atom8, MakerSide: "BUY", BuyVersion: 2, SellVersion: 1})
	f.commandOK(fill2)
	before, e := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, 2, len(before.Orders))
	f2Assert.Equal(t, a.OrderID, before.Orders[0].OrderID)
	f2Assert.Equal(t, b.OrderID, before.Orders[1].OrderID)
	f2Assert.True(t, before.Orders[0].Priority < before.Orders[1].Priority)
	f2Assert.Equal(t, int64(4*atom8), before.Orders[0].OriginalQuantityRaw)
	f2Assert.Equal(t, int64(2*atom8), before.Orders[0].QuantityRaw)
	f2Assert.Equal(t, int64(3), before.Orders[0].Version)
	f2Assert.Equal(t, 4, len(before.Lots))
	f2Assert.Equal(t, 6, len(before.Receipts))
	tooBig, e := f.s.loadBookRecovery(f.ctx, v2TestSymbol, 1)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f2Assert.Equal(t, FuturesV2BookSnapshot{}, tooBig)

	open, e := pgxpool.NewWithConfig(f.ctx, f.p.Config())
	f2Assert.NoError(t, e)
	defer open.Close()
	reboot, e := NewFuturesV2Store(f.ctx, open, f.users)
	f2Assert.NoError(t, e)
	after, e := reboot.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, before, after)
	replay, e := reboot.Apply(f.ctx, fill2)
	f2Assert.NoError(t, e)
	f2Assert.True(t, replay.Replayed)
	noDup, e := reboot.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, before, noDup)
	cancel := f.command("cancel", "cancel-remainder")
	cancel.UserID = a.UserID
	cancel.OrderID = a.OrderID
	cancel.ExpectedVersion = 3
	f.commandOK(cancel)
	after, e = reboot.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, 1, len(after.Orders))
	f2Assert.Equal(t, b.OrderID, after.Orders[0].OrderID)
	f2Assert.Equal(t, 4, len(after.Lots))
	f2Assert.Equal(t, 7, len(after.Receipts))
	// Tampering with the wallet metadata, even without changing locked amounts,
	// cannot be replayed as an authoritative current book.
	_, e = f.p.Exec(f.ctx, `UPDATE futures_v2_orders SET version=99 WHERE order_id=$1`, b.OrderID)
	f2Assert.NoError(t, e)
	_, e = reboot.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
}

func TestFuturesV2NativeBookRecoveryFencesPendingProof(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	a := f.reserve(0, "uncertified", "LONG", 1)
	_, e := f.s.Apply(f.ctx, a)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f.balance(a.UserID, 100*rawUSD, 0)
	f.attest("matching", f.id+"-pending", f2Match{Symbol: v2TestSymbol, QtyRaw: atom8, PriceRaw: 100 * atom8})
	_, e = f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
}

func TestFuturesV2NativeBookRecoveryRefusesRetrofit(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	a := f.reserve(0, "pre-journal", "LONG", 1)
	f.commandOK(a)
	e := InstallFuturesV2BookRecovery(f.ctx, f.p)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f.balance(a.UserID, 100*rawUSD, 12_045_000)
}

func TestFuturesV2NativeBookRecoveryKeepsLateEscrowReceipt(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 0, 100 * rawUSD, 60 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	incident := f.id + "-incident"
	_, e := f.p.Exec(f.ctx, `INSERT INTO futures_v2_incidents(incident_id,symbol,debtor_user_id,beneficiary_user_id,loss_raw,cap_rate_raw,cap_enabled,policy_id,state,version)
 VALUES($1,$2,$3,$4,20000000,20000000,true,$5,'PENDING',1)`, incident, v2TestSymbol, f.users[0], f.users[1], f.policy)
	f2Assert.NoError(t, e)
	for i, amt := range []int64{100 * rawUSD, 60 * rawUSD} {
		src := fmt.Sprintf("%s-donor%d", f.id, i)
		owner := f.users[i+2]
		f.attest("funding", src, f2FundingEvidence{IncidentID: incident, Symbol: v2TestSymbol, Account: owner, Kind: "profit", SourceRef: src, FundedRaw: amt, PendingPositiveRealized: true, NotYetCredited: true, IndependentlyExecuted: true})
		tx, e := f.p.Begin(f.ctx)
		f2Assert.NoError(t, e)
		_, e = tx.Exec(f.ctx, `UPDATE user_balances SET "BI2XUSD_locked"=$2 WHERE user_id=$1 AND market_type='FUTURES'`, owner, amt)
		f2Assert.NoError(t, e)
		_, e = tx.Exec(f.ctx, `INSERT INTO futures_v2_funding(source_id,incident_id,user_id,kind,remaining_raw,version,rank) VALUES($1,$2,$3,'profit',$4,1,$5)`, src, incident, owner, amt, i)
		f2Assert.NoError(t, e)
		f2Assert.NoError(t, tx.Commit(f.ctx))
	}
	_, e = f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	rec := f.command("recover", "recover")
	rec.IncidentID = incident
	rec.EvidenceID = f.id + "-archived"
	rec.ExpectedVersion = 1
	f.attest("historical-deficit", rec.EvidenceID, f2Historical{IncidentID: incident, Symbol: v2TestSymbol, Debtor: f.users[0], Beneficiary: f.users[1], Side: "LONG", ExecutedFillID: f.id + "-underwater", QtyRaw: 4 * atom8, PriceRaw: 85 * atom8, EntryNotionalRaw: 400 * rawUSD, RiskRaw: 40 * rawUSD, Committed: true})
	f.commandOK(rec)
	f.balance(f.users[2], 80*rawUSD, 0)
	f.balance(f.users[3], 60*rawUSD, 60*rawUSD)
	release := f.command("release-unused", "refund-tail")
	release.IncidentID = incident
	release.EvidenceID = f.id + "-donor1"
	release.ExpectedVersion = 1
	f.commandOK(release)
	f.balance(f.users[3], 60*rawUSD, 0)
	got, e := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, 2, len(got.Receipts))
	f2Assert.Equal(t, "release-unused", got.Receipts[1].Kind)
	f2Assert.Equal(t, 0, len(got.Lots))
}

func TestFuturesV2NativeBookWatermarkMarketIsolationAndLateMutation(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	a, e := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, int64(0), a.Watermark.ThroughSequence)
	f2Assert.Equal(t, int64(0), a.Watermark.EventCount)
	f2Assert.NoError(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, a.Watermark))
	f2Assert.ErrorIs(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, FuturesV2BookWatermark{}), w.ErrInvalid)

	other := "OTHER-PERP"
	f.attest("matching", f.id+"-unrelated", f2Match{Symbol: other})
	f2Assert.NoError(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, a.Watermark))
	emptyOther := a.Watermark
	f2Assert.ErrorIs(t, f.s.CheckBookRecoveryWatermark(f.ctx, other, emptyOther), w.ErrConflict)
	cmd := f.reserve(0, "owned-watermark", "LONG", 1)
	cmd.TimeInForce = "GTC"
	f.commandOK(cmd)
	f2Assert.ErrorIs(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, a.Watermark), w.ErrConflict)
	live, e := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	r, e := f.s.Apply(f.ctx, cmd)
	f2Assert.NoError(t, e)
	f2Assert.True(t, r.Replayed)
	f2Assert.NoError(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, live.Watermark))

	// Start a separate read transaction and pin its snapshot, then commit a
	// same-symbol metadata rewrite. The old transaction is coherent but stale;
	// a fresh check must reject a changed row without a new journal sequence.
	reader, e := f.p.BeginTx(f.ctx, pgx.TxOptions{IsoLevel: pgx.RepeatableRead, AccessMode: pgx.ReadOnly})
	f2Assert.NoError(t, e)
	defer reader.Rollback(f.ctx)
	before, e := f2ReadBookWatermark(f.ctx, reader, v2TestSymbol)
	f2Assert.NoError(t, e)
	_, e = f.p.Exec(f.ctx, `UPDATE futures_v2_orders SET version=version WHERE order_id=$1`, cmd.OrderID)
	f2Assert.NoError(t, e)
	observed, e := f2ReadBookWatermark(f.ctx, reader, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, before, observed)
	f2Assert.ErrorIs(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, live.Watermark), w.ErrConflict)
}

func TestFuturesV2NativeBookWatermarkDetectsOutOfOrderCommit(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	// Seed pending index entries through two independent authorized fixture
	// SQL transactions to simulate future per-symbol writers allocating
	// identity before committing. The actual Apply serializes its writers.
	low, e := f.p.Begin(f.ctx)
	f2Assert.NoError(t, e)
	defer low.Rollback(f.ctx)
	add := func(tx pgx.Tx, name string) {
		t.Helper()
		id := f.id + name
		_, err := tx.Exec(f.ctx, `INSERT INTO futures_v2_receipts(effect_id,request_hash,receipt) VALUES($1,decode(repeat('00',32),'hex'),jsonb_build_object('symbol',$2::text))`, id, v2TestSymbol)
		f2Assert.NoError(t, err)
		_, err = tx.Exec(f.ctx, `INSERT INTO futures_v2_book_events(effect_id,symbol,command) VALUES($1,$2,'{}')`, id, v2TestSymbol)
		f2Assert.NoError(t, err)
	}
	add(low, "-pending-low")
	high, e := f.p.Begin(f.ctx)
	f2Assert.NoError(t, e)
	defer high.Rollback(f.ctx)
	add(high, "-committed-high")
	f2Assert.NoError(t, high.Commit(f.ctx))
	tx, e := f.p.Begin(f.ctx)
	f2Assert.NoError(t, e)
	before, e := f2ReadBookWatermark(f.ctx, tx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.NoError(t, tx.Commit(f.ctx))
	f2Assert.Equal(t, int64(1), before.EventCount)
	f2Assert.NoError(t, low.Commit(f.ctx))
	tx, e = f.p.Begin(f.ctx)
	f2Assert.NoError(t, e)
	after, e := f2ReadBookWatermark(f.ctx, tx, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.NoError(t, tx.Commit(f.ctx))
	f2Assert.Equal(t, before.ThroughSequence, after.ThroughSequence)
	f2Assert.Equal(t, int64(2), after.EventCount)
	f2Assert.ErrorIs(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, before), w.ErrConflict)
}

func TestFuturesV2NativeBookWatermarkFencesIndependentEvidenceAndCustody(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	cmd := f.reserve(0, "owned-wallet", "LONG", 1)
	cmd.TimeInForce = "GTC"
	f.commandOK(cmd)
	initial, e := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	_, e = f.p.Exec(f.ctx, `UPDATE user_balances SET "BI2XUSD_locked"=0 WHERE user_id=$1 AND market_type='FUTURES'`, cmd.UserID)
	if e == nil || !strings.Contains(e.Error(), "not backed by the standard wallet lock") {
		t.Fatalf("custody guard did not reject invalid write: %v", e)
	}
	f2Assert.NoError(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, initial.Watermark))
	_, e = f.p.Exec(f.ctx, `INSERT INTO futures_v2_incidents(incident_id,symbol,debtor_user_id,beneficiary_user_id,loss_raw,cap_rate_raw,cap_enabled,policy_id,state,version) VALUES($1,$2,$3,$4,1,20000000,true,$5,'PENDING',1)`, f.id+"-wide", v2TestSymbol, f.users[0], f.users[1], f.policy)
	f2Assert.NoError(t, e)
	if err := f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, initial.Watermark); err == nil || !strings.Contains(err.Error(), "unresolved matching proof / incident") {
		t.Fatalf("unexpected fence result: %v", err)
	}
}

func TestFuturesV2NativeBookWatermarkRejectsOrphanMatchingClaim(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	cmd := f.reserve(0, "orphan-claim", "LONG", 1)
	cmd.TimeInForce = "GTC"
	f.commandOK(cmd)
	initial, e := f.s.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, e)
	_, e = f.p.Exec(f.ctx, `INSERT INTO futures_v2_executions(proof_id,effect_id,symbol) VALUES($1,$2,$3)`, "execution:"+f.id+"-unknown-proof", cmd.EffectID, v2TestSymbol)
	f2Assert.NoError(t, e)
	f2Assert.ErrorIs(t, f.s.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, initial.Watermark), w.ErrConflict)
}
