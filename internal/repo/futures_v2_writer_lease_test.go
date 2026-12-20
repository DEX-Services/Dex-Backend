//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"strings"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5/pgxpool"
)

func leaseRequest(symbol, owner string, ms int64) w.WriterLeaseRequest {
	return w.WriterLeaseRequest{Action: "acquire", Symbol: symbol, Owner: owner, TTLMillis: ms}
}
func leaseContext(ctx context.Context, g w.WriterLeaseGrant) context.Context {
	return w.WithWriterLeaseProof(ctx, w.WriterLeaseProof{Owner: g.Owner, LeaseToken: g.LeaseToken, Epoch: g.Epoch})
}

func TestFuturesV2NativeWriterLeaseContestTakeoverAndExactReplay(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	f2Assert.NoError(t, f.s.EnableWriterLease(f.ctx, v2TestSymbol))
	second, err := pgxpool.NewWithConfig(f.ctx, f.p.Config().Copy())
	f2Assert.NoError(t, err)
	defer second.Close()
	peer, err := NewFuturesV2Store(f.ctx, second, f.users)
	f2Assert.NoError(t, err)
	type acquired struct {
		g w.WriterLeaseGrant
		e error
	}
	wait := make(chan struct{})
	results := make(chan acquired, 2)
	go func() {
		<-wait
		g, e := f.s.UpdateWriterLease(f.ctx, leaseRequest(v2TestSymbol, "matcher-a", 2500))
		results <- acquired{g, e}
	}()
	go func() {
		<-wait
		g, e := peer.UpdateWriterLease(f.ctx, leaseRequest(v2TestSymbol, "matcher-b", 2500))
		results <- acquired{g, e}
	}()
	close(wait)
	x, y := <-results, <-results
	if x.e != nil {
		x, y = y, x
	}
	f2Assert.NoError(t, x.e)
	f2Assert.ErrorIs(t, y.e, w.ErrConflict)
	old := x.g
	f2Assert.Equal(t, int64(1), old.Epoch)
	f2Assert.Equal(t, 64, len(old.LeaseToken))
	_, err = peer.UpdateWriterLease(f.ctx, leaseRequest(v2TestSymbol, old.Owner, 4_000))
	f2Assert.ErrorIs(t, err, w.ErrConflict) // names alone cannot recover the token

	c := f.reserve(0, "lease-first", "LONG", 1)
	c.TimeInForce = "GTC"
	_, err = f.s.Apply(f.ctx, c)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	bad := old
	bad.LeaseToken = strings.Repeat("0", 64)
	_, err = f.s.Apply(leaseContext(f.ctx, bad), c)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	_, err = f.s.UpdateWriterLease(f.ctx, w.WriterLeaseRequest{Action: "renew", Symbol: v2TestSymbol, Owner: old.Owner, LeaseToken: bad.LeaseToken, Epoch: old.Epoch, TTLMillis: 2_000})
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	bad = old
	bad.Owner = "different-process"
	_, err = f.s.Apply(leaseContext(f.ctx, bad), c)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	bad = old
	bad.Epoch = 2
	_, err = f.s.Apply(leaseContext(f.ctx, bad), c)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	untouched, err := f.s.Apply(leaseContext(f.ctx, old), c)
	f2Assert.NoError(t, err)
	f2Assert.Equal(t, "applied", untouched.Status)
	f.balance(f.users[0], 100*rawUSD, 12_045_000)

	// A lease header cannot grant authority on a distinct ordinary scope.
	other := f.reserve(1, "other-unscoped", "LONG", 1)
	other.Symbol, other.PolicyID, other.TimeInForce = "ETH-TEST", f.id+"-otherv2policy", "GTC"
	_, err = f.p.Exec(f.ctx, `INSERT INTO futures_v2_policies(policy_id,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,
	  profit_enabled,maintenance_rate,symbol,max_leverage) VALUES($1,45000,45000,2000000,2000000,20000000,true,500000,$2,50)`, other.PolicyID, other.Symbol)
	f2Assert.NoError(t, err)
	_, err = f.s.Apply(leaseContext(f.ctx, old), other)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	f.commandOK(other)

	_, err = f.s.UpdateWriterLease(f.ctx, w.WriterLeaseRequest{Action: "renew", Symbol: v2TestSymbol, Owner: old.Owner, LeaseToken: old.LeaseToken, Epoch: old.Epoch, TTLMillis: 250})
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	var unchanged time.Time
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, "SELECT expires_at FROM futures_v2_writer_leases WHERE symbol=$1", v2TestSymbol).Scan(&unchanged))
	f2Assert.True(t, unchanged.Equal(old.ExpiresAt))
	renewed, err := f.s.UpdateWriterLease(f.ctx, w.WriterLeaseRequest{Action: "renew", Symbol: v2TestSymbol, Owner: old.Owner, LeaseToken: old.LeaseToken, Epoch: old.Epoch, TTLMillis: 2700})
	f2Assert.NoError(t, err)
	f2Assert.Equal(t, old.Epoch, renewed.Epoch)
	f2Assert.Equal(t, old.LeaseToken, renewed.LeaseToken)
	f2Assert.True(t, renewed.ExpiresAt.After(old.ExpiresAt))
	early := time.Until(renewed.ExpiresAt)
	if early > 0 {
		time.Sleep(early + 35*time.Millisecond)
	}
	successor, err := peer.UpdateWriterLease(f.ctx, leaseRequest(v2TestSymbol, "matcher-replacement", 5_000))
	f2Assert.NoError(t, err)
	f2Assert.Equal(t, int64(2), successor.Epoch)
	f2Assert.True(t, old.LeaseToken != successor.LeaseToken)
	_, err = f.s.UpdateWriterLease(f.ctx, w.WriterLeaseRequest{Action: "renew", Symbol: v2TestSymbol, Owner: old.Owner, LeaseToken: old.LeaseToken, Epoch: old.Epoch, TTLMillis: 750})
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	_, err = f.s.Apply(leaseContext(f.ctx, old), c)
	f2Assert.ErrorIs(t, err, w.ErrConflict) // stale writer cannot inspect preserved receipt
	replay, err := peer.Apply(leaseContext(f.ctx, successor), c)
	f2Assert.NoError(t, err)
	f2Assert.True(t, replay.Replayed)
	cancel := f.command("cancel", "leased-cancel")
	cancel.OrderID, cancel.UserID, cancel.ExpectedVersion = c.OrderID, c.UserID, 1
	_, err = f.s.Apply(leaseContext(f.ctx, old), cancel)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	f.balance(f.users[0], 100*rawUSD, 12_045_000)
	_, err = peer.Apply(leaseContext(f.ctx, successor), cancel)
	f2Assert.NoError(t, err)
	f.balance(f.users[0], 100*rawUSD, 0)
	var firstEpoch, lastEpoch int64
	var concealed bool
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT
	 (SELECT epoch FROM futures_v2_writer_fenced_effects WHERE effect_id=$1),
	 (SELECT epoch FROM futures_v2_writer_fenced_effects WHERE effect_id=$2),
	 (SELECT encode(token_hash,'hex')<>$3 FROM futures_v2_writer_leases WHERE symbol=$4)
	 AND NOT EXISTS(SELECT 1 FROM futures_v2_book_events WHERE command::text LIKE '%'||$3||'%')
	 AND NOT EXISTS(SELECT 1 FROM futures_v2_receipts WHERE receipt::text LIKE '%'||$3||'%')`,
		c.EffectID, cancel.EffectID, successor.LeaseToken, v2TestSymbol).Scan(&firstEpoch, &lastEpoch, &concealed))
	f2Assert.Equal(t, int64(1), firstEpoch)
	f2Assert.Equal(t, int64(2), lastEpoch)
	f2Assert.True(t, concealed)
}

func TestFuturesV2NativeWriterLeaseExpiresWhileWalletRowBlocked(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	f2Assert.NoError(t, f.s.EnableWriterLease(f.ctx, v2TestSymbol))
	a, e := f.s.UpdateWriterLease(f.ctx, leaseRequest(v2TestSymbol, "slow-matcher", 1800))
	f2Assert.NoError(t, e)
	block, e := f.p.Begin(f.ctx)
	f2Assert.NoError(t, e)
	defer block.Rollback(f.ctx)
	_, e = block.Exec(f.ctx, "SELECT 1 FROM user_balances WHERE market_type='FUTURES' AND user_id=$1 FOR UPDATE", f.users[0])
	f2Assert.NoError(t, e)
	cmd := f.reserve(0, "after-expiry", "LONG", 1)
	cmd.TimeInForce = "GTC"
	done := make(chan error, 1)
	go func() { _, err := f.s.Apply(leaseContext(f.ctx, a), cmd); done <- err }()
	deadline := time.Now().Add(time.Second)
	waiting := false
	for !waiting && time.Now().Before(deadline) {
		f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT EXISTS(SELECT 1 FROM pg_stat_activity
		  WHERE datname=current_database() AND wait_event_type='Lock' AND query LIKE 'UPDATE user_balances SET%')`).Scan(&waiting))
		if !waiting {
			time.Sleep(10 * time.Millisecond)
		}
	}
	f2Assert.True(t, waiting)
	if d := time.Until(a.ExpiresAt); d > 0 {
		time.Sleep(d + 30*time.Millisecond)
	}
	f2Assert.NoError(t, block.Rollback(f.ctx))
	e = <-done
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f.balance(f.users[0], 100*rawUSD, 0)
	var n int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT
	  (SELECT count(*) FROM futures_v2_receipts WHERE effect_id=$1)+
	  (SELECT count(*) FROM futures_v2_writer_fenced_effects WHERE effect_id=$1)+
	  (SELECT count(*) FROM futures_v2_orders WHERE order_id=$2)`, cmd.EffectID, cmd.OrderID).Scan(&n))
	f2Assert.Equal(t, int64(0), n)
}
