//go:build bitdx_isolated_lab

package repo

import (
	"encoding/hex"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestFuturesV2NativeWriterPublicationFenceAfterHandoff(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	f2Assert.NoError(t, f.s.EnableWriterLease(f.ctx, v2TestSymbol))
	first, e := f.s.UpdateWriterLease(f.ctx, leaseRequest(v2TestSymbol, "publisher-old", 2200))
	f2Assert.NoError(t, e)
	ctx := leaseContext(f.ctx, first)
	apply := func(c w.Command) w.Receipt {
		t.Helper()
		r, e := f.s.Apply(ctx, c)
		f2Assert.NoError(t, e)
		return r
	}
	b, s := f.reserve(0, "outbox-open-long", "LONG", 1), f.reserve(1, "outbox-open-short", "SHORT", 1)
	b.TimeInForce, s.TimeInForce = "GTC", "GTC"
	apply(b)
	apply(s)
	unused := f.reserve(2, "cancel-not-publishable", "SHORT", 1)
	unused.TimeInForce = "GTC"
	apply(unused)
	cancel := f.command("cancel", "outbox-cancel-check")
	cancel.OrderID, cancel.UserID, cancel.ExpectedVersion = unused.OrderID, unused.UserID, 1
	apply(cancel)
	open := f.match("outbox-real-execute", f2Match{BuyOrderID: b.OrderID, SellOrderID: s.OrderID, BuyLotID: f.id + "-outbox-long", SellLotID: f.id + "-outbox-short",
		QtyRaw: atom8, PriceRaw: 100 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1})
	req := w.WriterPublicationRequest{Symbol: v2TestSymbol, EffectID: open.EffectID, EvidenceID: open.EvidenceID}
	_, e = f.s.ConsumeWriterPublication(ctx, req)
	f2Assert.ErrorIs(t, e, w.ErrConflict) // proposed evidence is not a committed original
	for _, other := range []string{b.EffectID, s.EffectID, cancel.EffectID} {
		bad := req
		bad.EffectID = other
		_, e = f.s.ConsumeWriterPublication(ctx, bad)
		f2Assert.ErrorIs(t, e, w.ErrConflict)
	}
	r := apply(open)
	f2Assert.Equal(t, "applied", r.Status)
	f.balance(f.users[0], 99_955_000, 12*rawUSD)
	f.balance(f.users[1], 99_955_000, 12*rawUSD)
	// Simulate first process receiving that already committed receipt only
	// after a takeover; it must obtain no right to advance the outbox.
	if d := time.Until(first.ExpiresAt); d > 0 {
		time.Sleep(d + 35*time.Millisecond)
	}
	p2, e := pgxpool.NewWithConfig(f.ctx, f.p.Config().Copy())
	f2Assert.NoError(t, e)
	defer p2.Close()
	peer, e := NewFuturesV2Store(f.ctx, p2, f.users)
	f2Assert.NoError(t, e)
	next, e := peer.UpdateWriterLease(f.ctx, leaseRequest(v2TestSymbol, "publisher-successor", 5_000))
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, int64(2), next.Epoch)
	_, e = f.s.ConsumeWriterPublication(ctx, req)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	newCtx := leaseContext(f.ctx, next)
	counterfeit := req
	counterfeit.EvidenceID = f.id + "-bogus-proof"
	_, e = peer.ConsumeWriterPublication(newCtx, counterfeit)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	_, e = peer.ConsumeWriterPublication(f.ctx, req)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	var ready, posted int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT (SELECT count(*) FROM futures_v2_writer_publication_ready),
		(SELECT count(*) FROM futures_v2_writer_publication_published)`).Scan(&ready, &posted))
	f2Assert.Equal(t, int64(1), ready)
	f2Assert.Equal(t, int64(0), posted)
	replay, e := peer.Apply(newCtx, open)
	f2Assert.NoError(t, e)
	f2Assert.True(t, replay.Replayed)
	// Two independent data connections using the current scope contend for
	// precisely the same durable event; neither leg of the fill runs again.
	type outcome struct {
		o w.WriterPublicationOutcome
		e error
	}
	done, begin := make(chan outcome, 2), make(chan struct{})
	go func() { <-begin; o, e := peer.ConsumeWriterPublication(newCtx, req); done <- outcome{o, e} }()
	go func() { <-begin; o, e := f.s.ConsumeWriterPublication(newCtx, req); done <- outcome{o, e} }()
	close(begin)
	x, y := <-done, <-done
	f2Assert.NoError(t, x.e)
	f2Assert.NoError(t, y.e)
	f2Assert.True(t, x.o.Replayed != y.o.Replayed)
	canonical, e := f2MatchAttemptHash(open)
	f2Assert.NoError(t, e)
	f2Assert.Equal(t, hex.EncodeToString(canonical[:]), x.o.CommandHash)
	f2Assert.Equal(t, x.o.CommandHash, y.o.CommandHash)
	f2Assert.Equal(t, int64(1), x.o.CommittedEpoch)
	f2Assert.Equal(t, int64(2), x.o.PublishedEpoch)
	f2Assert.Equal(t, int64(2), y.o.PublishedEpoch)
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT (SELECT count(*) FROM futures_v2_writer_publication_ready),
		(SELECT count(*) FROM futures_v2_writer_publication_published)`).Scan(&ready, &posted))
	f2Assert.Equal(t, int64(1), ready)
	f2Assert.Equal(t, int64(1), posted)
	f.balance(f.users[0], 99_955_000, 12*rawUSD)
	f.balance(f.users[1], 99_955_000, 12*rawUSD)
}
