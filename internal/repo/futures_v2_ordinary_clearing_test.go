//go:build bitdx_isolated_lab

package repo

import (
	"fmt"
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5/pgxpool"
)

func (f *v2Fixture) ordinaryPair(symbol, policy, key string, buyer, seller int, price int64) (string, string) {
	f.t.Helper()
	a, b := f.reserve(buyer, key+"-buy", "LONG", 1), f.reserve(seller, key+"-sell", "SHORT", 1)
	for _, c := range []*w.Command{&a, &b} {
		c.Symbol, c.PolicyID, c.TimeInForce = symbol, policy, "GTC"
		c.Leverage, c.LimitPriceRaw, c.MaxPriceRaw = 2, price*atom8, price*atom8
		c.RiskRaw, c.FeeRaw, c.OpeningRaw = price*rawUSD/2, price*rawUSD/50, price*450
		f.commandOK(*c)
	}
	l, s := f.id+"-"+key+"-long", f.id+"-"+key+"-short"
	c := f.command("execute", "ordinary-open-"+key)
	c.Symbol, c.EvidenceID = symbol, f.id+"-proof-open-"+key
	f.attest("matching", c.EvidenceID, f2Match{Symbol: symbol, BuyOrderID: a.OrderID, SellOrderID: b.OrderID,
		BuyLotID: l, SellLotID: s, QtyRaw: atom8, PriceRaw: price * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1})
	f.commandOK(c)
	return l, s
}

func (f *v2Fixture) ordinaryBothClose(symbol, key, long, short string, price int64) w.Command {
	f.t.Helper()
	c := f.command("execute", "ordinary-close-"+key)
	c.Symbol, c.EvidenceID = symbol, f.id+"-proof-close-"+key
	f.attest("matching", c.EvidenceID, f2Match{Symbol: symbol, BuyLotID: short, SellLotID: long,
		QtyRaw: atom8, PriceRaw: price * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1, BuyReduce: true, SellReduce: true})
	return c
}

func (f *v2Fixture) assertOrdinaryPocket(symbol string, raw, ver int64) {
	f.t.Helper()
	var val, revision int64
	f2Assert.NoError(f.t, f.p.QueryRow(f.ctx, "SELECT remaining_raw,version FROM futures_v2_ordinary_clearing WHERE symbol=$1", symbol).Scan(&val, &revision))
	f2Assert.Equal(f.t, raw, val)
	f2Assert.Equal(f.t, ver, revision)
}

func TestFuturesV2NativeOrdinaryClearingMatchedFourPartyFundedReplay(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{200 * rawUSD, 200 * rawUSD, 200 * rawUSD, 200 * rawUSD, 50 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	lA, sC := f.ordinaryPair(v2TestSymbol, f.policy, "A-C", 0, 2, 80)
	lD, sB := f.ordinaryPair(v2TestSymbol, f.policy, "D-B", 3, 1, 100)
	first := f.ordinaryBothClose(v2TestSymbol, "A-B", lA, sB, 110) // +$30 and -$10
	_, err := f.s.Apply(f.ctx, first)
	f2Assert.ErrorIs(t, err, w.ErrUnfunded)
	f.balance(f.users[0], 199_964_000, 41_600_000)
	f.balance(f.users[1], 199_955_000, 52*rawUSD)
	f.balance(f.users[4], 50*rawUSD, 0)
	var untouched int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*) FROM futures_v2_receipts WHERE effect_id=$1`, first.EffectID).Scan(&untouched))
	f2Assert.Equal(t, int64(0), untouched)

	// The reserve is cash already present in the standard FUTURES balance.
	f2Assert.ErrorIs(t, f.s.AllocateOrdinaryClearing(f.ctx, v2TestSymbol, f.users[0], f.id+"-not-dedicated", rawUSD, true), w.ErrConflict)
	f2Assert.NoError(t, f.s.AllocateOrdinaryClearing(f.ctx, v2TestSymbol, f.users[4], f.id+"-independent-cash", 40*rawUSD, true))
	f.balance(f.users[4], 50*rawUSD, 40*rawUSD)
	_, err = f.p.Exec(f.ctx, `INSERT INTO futures_v2_evidence (evidence_id,kind,payload)
	 VALUES ($1,'window-funding',jsonb_build_object('sourceRef',$2::text))`,
		f.id+"-cross-fund", f.id+"-independent-cash")
	f2Assert.Error(t, err)
	prohibited := f.reserve(4, "pocket-cannot-trade", "LONG", 1)
	prohibited.TimeInForce = "GTC"
	_, err = f.s.Apply(f.ctx, prohibited)
	f2Assert.ErrorIs(t, err, w.ErrConflict)

	f.commandOK(first)
	f.balance(f.users[0], 229_914_500, 0)
	f.balance(f.users[1], 189_905_500, 0)
	f.balance(f.users[4], 30*rawUSD, 20*rawUSD)
	f.assertOrdinaryPocket(v2TestSymbol, 20*rawUSD, 2)

	// Fresh pool and store reconstruct the real journal and custody; exact
	// authenticated effect replay does not repeat the contribution.
	fresh, err := pgxpool.NewWithConfig(f.ctx, f.p.Config().Copy())
	f2Assert.NoError(t, err)
	defer fresh.Close()
	restored, err := NewFuturesV2Store(f.ctx, fresh, f.users)
	f2Assert.NoError(t, err)
	snap, err := restored.LoadBookRecovery(f.ctx, v2TestSymbol)
	f2Assert.NoError(t, err)
	f2Assert.Equal(t, 2, len(snap.Lots))
	f2Assert.NoError(t, restored.CheckBookRecoveryWatermark(f.ctx, v2TestSymbol, snap.Watermark))
	replay, err := restored.Apply(f.ctx, first)
	f2Assert.NoError(t, err)
	f2Assert.True(t, replay.Replayed)
	mutated := first
	mutated.EvidenceID += "-mutated"
	_, err = restored.Apply(f.ctx, mutated)
	f2Assert.ErrorIs(t, err, w.ErrConflict)
	f.assertOrdinaryPocket(v2TestSymbol, 20*rawUSD, 2)

	second := f.ordinaryBothClose(v2TestSymbol, "D-C", lD, sC, 110) // +$10 and -$30
	f.commandOK(second)
	f.balance(f.users[2], 169_914_500, 0)
	f.balance(f.users[3], 209_905_500, 0)
	f.balance(f.users[4], 50*rawUSD, 40*rawUSD)
	f.assertOrdinaryPocket(v2TestSymbol, 40*rawUSD, 3)
	var posts, paired int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT
	 (SELECT count(*) FROM futures_v2_ordinary_clearing_postings WHERE symbol=$1),
	 (SELECT count(*) FROM futures_v2_ordinary_clearing_postings p JOIN futures_v2_cash_audit a USING(effect_id)
	  WHERE p.symbol=$1 AND a.user_id=$2 AND a.reason='ordinary-clearing-pnl'
	  AND p.delta_raw=a.total_delta_raw AND p.delta_raw=a.locked_delta_raw)`, v2TestSymbol, f.users[4]).Scan(&posts, &paired))
	f2Assert.Equal(t, int64(2), posts)
	f2Assert.Equal(t, posts, paired)
}

func TestFuturesV2NativeOrdinaryClearingUnderfundAndContractExclusion(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{200 * rawUSD, 200 * rawUSD, 200 * rawUSD, 200 * rawUSD, 80 * rawUSD, 80 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	eth, ethPolicy := "ETH-TEST", f.id+"-eth-policy"
	_, err := f.p.Exec(f.ctx, `INSERT INTO futures_v2_policies(policy_id,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,
	  profit_enabled,maintenance_rate,symbol,max_leverage) VALUES($1,45000,45000,2000000,2000000,20000000,true,500000,$2,50)`, ethPolicy, eth)
	f2Assert.NoError(t, err)
	lA, sC := f.ordinaryPair(v2TestSymbol, f.policy, "A-C", 0, 2, 80)
	lD, sB := f.ordinaryPair(v2TestSymbol, f.policy, "D-B", 3, 1, 100)
	f2Assert.NoError(t, f.s.AllocateOrdinaryClearing(f.ctx, eth, f.users[5], f.id+"-eth-excluded", 60*rawUSD, true))
	first := f.ordinaryBothClose(v2TestSymbol, "A-B", lA, sB, 110)
	_, err = f.s.Apply(f.ctx, first)
	f2Assert.ErrorIs(t, err, w.ErrUnfunded) // ETH's $60 isn't the source
	f2Assert.NoError(t, f.s.AllocateOrdinaryClearing(f.ctx, v2TestSymbol, f.users[4], f.id+"-short-one-atom", 20*rawUSD-1, false))
	_, err = f.s.Apply(f.ctx, first)
	f2Assert.ErrorIs(t, err, w.ErrUnfunded)
	f.balance(f.users[0], 199_964_000, 41_600_000)
	f.balance(f.users[1], 199_955_000, 52*rawUSD)
	f.balance(f.users[4], 80*rawUSD, 20*rawUSD-1)
	f.balance(f.users[5], 80*rawUSD, 60*rawUSD)
	f.assertOrdinaryPocket(v2TestSymbol, 20*rawUSD-1, 1)
	f.assertOrdinaryPocket(eth, 60*rawUSD, 1)
	second := f.ordinaryBothClose(v2TestSymbol, "D-C", lD, sC, 110)
	_, err = f.s.Apply(f.ctx, second)
	f2Assert.ErrorIs(t, err, w.ErrUnfunded) // no implicit surplus diversion
	var n int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT
	 (SELECT count(*) FROM futures_v2_receipts WHERE effect_id IN ($1,$2)) +
	 (SELECT count(*) FROM futures_v2_cash_audit WHERE effect_id IN ($1,$2)) +
	 (SELECT count(*) FROM futures_v2_ordinary_clearing_postings WHERE effect_id IN ($1,$2))`, first.EffectID, second.EffectID).Scan(&n))
	f2Assert.Equal(t, int64(0), n)
}

// Test the same independently funded custody rule for every listed Futures
// contract. Each command here is one real wallet fill, not a batch netter.
func TestFuturesV2NativeOrdinaryClearingAllMarketRepaymentMatrix(t *testing.T) {
	symbols := []string{"BTC-BI2XUSD", "BI2X-BI2XUSD", "ETH-BI2XUSD", "AVAX-BI2XUSD", "LINK-BI2XUSD",
		"SOL-BI2XUSD", "DOGE-BI2XUSD", "TAO-BI2XUSD", "ADA-BI2XUSD", "XRP-BI2XUSD"}
	funds := make([]int64, 4+len(symbols))
	for i := range funds {
		funds[i] = 5_000 * rawUSD
	}
	f := nativeV2BookFixture(t, funds)
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	for i, symbol := range symbols {
		policy := fmt.Sprintf("%s-market-%d", f.id, i)
		_, err := f.p.Exec(f.ctx, `INSERT INTO futures_v2_policies(policy_id,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,
		  profit_enabled,maintenance_rate,symbol,max_leverage) VALUES($1,45000,45000,2000000,2000000,20000000,true,500000,$2,50)`, policy, symbol)
		f2Assert.NoError(t, err)
		f2Assert.NoError(t, f.s.AllocateOrdinaryClearing(f.ctx, symbol, f.users[i+4], policy+"-funded", 40*rawUSD, true))
	}
	for i, symbol := range symbols {
		policy := fmt.Sprintf("%s-market-%d", f.id, i)
		for n := 0; n < 2; n++ {
			key := fmt.Sprintf("cycle-%d-%d", i, n)
			lA, sC := f.ordinaryPair(symbol, policy, key+"-A-C", 0, 2, 80)
			lD, sB := f.ordinaryPair(symbol, policy, key+"-D-B", 3, 1, 100)
			advance := f.ordinaryBothClose(symbol, key+"-A-B", lA, sB, 110)
			repay := f.ordinaryBothClose(symbol, key+"-D-C", lD, sC, 110)
			base := 1 + 2*int64(n)
			// A real negative P&L sum is not spendable to replenish a
			// custody pocket until there is an outstanding advance.
			f.assertUnfundedOrdinaryClearingNoPosts(repay)
			f.assertOrdinaryPocket(symbol, 40*rawUSD, base)
			f.commandOK(advance)
			f.assertOrdinaryPocket(symbol, 20*rawUSD, base+1)
			f.balance(f.users[i+4], 4_980*rawUSD, 20*rawUSD)
			for j, other := range symbols {
				if i != j {
					expected := int64(1)
					if j < i {
						expected = 5
					}
					f.assertOrdinaryPocket(other, 40*rawUSD, expected)
					f.balance(f.users[j+4], 5_000*rawUSD, 40*rawUSD)
				}
			}
			f.commandOK(repay)
			f.assertOrdinaryPocket(symbol, 40*rawUSD, base+2)
			f.balance(f.users[i+4], 5_000*rawUSD, 40*rawUSD)
			for _, c := range []w.Command{advance, repay} {
				got, err := f.s.Apply(f.ctx, c)
				f2Assert.NoError(t, err)
				f2Assert.True(t, got.Replayed)
			}
			f.assertOrdinaryPocket(symbol, 40*rawUSD, base+2)
		}
	}
	var posts int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*) FROM futures_v2_ordinary_clearing_postings`).Scan(&posts))
	f2Assert.Equal(t, int64(4*len(symbols)), posts)
}

func (f *v2Fixture) assertUnfundedOrdinaryClearingNoPosts(cmd w.Command) {
	f.t.Helper()
	_, err := f.s.Apply(f.ctx, cmd)
	f2Assert.ErrorIs(f.t, err, w.ErrUnfunded)
	var artifacts int64
	f2Assert.NoError(f.t, f.p.QueryRow(f.ctx, `SELECT
	 (SELECT count(*) FROM futures_v2_receipts WHERE effect_id=$1) +
	 (SELECT count(*) FROM futures_v2_cash_audit WHERE effect_id=$1) +
	 (SELECT count(*) FROM futures_v2_ordinary_clearing_postings WHERE effect_id=$1)`, cmd.EffectID).Scan(&artifacts))
	f2Assert.Equal(f.t, int64(0), artifacts)
}

func TestFuturesV2NativeOrdinaryClearingExcessSurplusLeavesAdvanceAndWalletsUnchanged(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{250 * rawUSD, 250 * rawUSD, 250 * rawUSD, 250 * rawUSD, 50 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	f2Assert.NoError(t, f.s.AllocateOrdinaryClearing(f.ctx, v2TestSymbol, f.users[4], f.id+"-funded", 40*rawUSD, true))
	lA, sC := f.ordinaryPair(v2TestSymbol, f.policy, "normal-A-C", 0, 2, 80)
	lD, sB := f.ordinaryPair(v2TestSymbol, f.policy, "normal-D-B", 3, 1, 100)
	_, sF := f.ordinaryPair(v2TestSymbol, f.policy, "extra-E-F", 0, 2, 70)
	lG, _ := f.ordinaryPair(v2TestSymbol, f.policy, "extra-G-H", 3, 1, 100)
	advance := f.ordinaryBothClose(v2TestSymbol, "normal-advance", lA, sB, 110)
	f.commandOK(advance) // post -20
	f.assertOrdinaryPocket(v2TestSymbol, 20*rawUSD, 2)

	// The $30 surplus from this independent close cannot be credited to
	// a pocket with only $20 of outstanding principal and no authorized
	// destination for the rest. It also cannot be partially swept.
	excess := f.ordinaryBothClose(v2TestSymbol, "excess-surplus", lG, sF, 110)
	f.assertUnfundedOrdinaryClearingNoPosts(excess)
	f.assertOrdinaryPocket(v2TestSymbol, 20*rawUSD, 2)
	f.balance(f.users[4], 30*rawUSD, 20*rawUSD)
	var qty int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT sum(qty_raw) FROM futures_v2_lots WHERE lot_id IN ($1,$2)`, lG, sF).Scan(&qty))
	f2Assert.Equal(t, int64(2*atom8), qty)
	f.commandOK(f.ordinaryBothClose(v2TestSymbol, "normal-repay", lD, sC, 110))
	f.assertOrdinaryPocket(v2TestSymbol, 40*rawUSD, 3)
	f.balance(f.users[4], 50*rawUSD, 40*rawUSD)
}

// The two fills race for a single ordinary advance. The independently
// funded bankruptcy window and the synthetic market-maker desk are real
// scoped wallet rows. This does not run a bot or waive its fees.
func TestFuturesV2NativeOrdinaryClearingConcurrentAdvanceAndMarketMakerRepayment(t *testing.T) {
	f := nativeV2BookFixture(t, []int64{250 * rawUSD, 250 * rawUSD, 0, 250 * rawUSD, 50 * rawUSD, 100 * rawUSD})
	f2Assert.NoError(t, InstallFuturesV2BookRecovery(f.ctx, f.p))
	desk := "mm:" + f.id + ":futures"
	f2Assert.NoError(t, NewLedgerRepo(f.p).CreditBalanceMarketIdempotent(f.ctx, desk, "FUTURES", "BI2XUSD", "200000000", f.id+"-seed-bot"))
	var kind string
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, "SELECT wallet_type FROM users WHERE id=$1", desk).Scan(&kind))
	f2Assert.Equal(t, "market-maker", kind)
	f.users[2] = desk
	var err error
	f.s, err = NewFuturesV2Store(f.ctx, f.p, f.users)
	f2Assert.NoError(t, err)

	f2Assert.NoError(t, f.s.EnableWindowScope(f.ctx, v2TestSymbol))
	win := f.id + "-bankruptcy"
	f2Assert.NoError(t, f.s.OpenWindow(f.ctx, win, v2TestSymbol, 1, 199))
	f.addWindowFund(v2TestSymbol, win, "bankruptcy-reserve", "treasury", "", 5, 80*rawUSD, 111, false)
	f2Assert.NoError(t, f.s.AllocateOrdinaryClearing(f.ctx, v2TestSymbol, f.users[4], f.id+"-ordinary", 20*rawUSD, true))

	type cohort struct{ advance, repay w.Command }
	var cs [2]cohort
	for i := range cs {
		key := fmt.Sprintf("race-%d", i)
		lA, sC := f.ordinaryPair(v2TestSymbol, f.policy, key+"-A-maker", 0, 2, 80)
		lD, sB := f.ordinaryPair(v2TestSymbol, f.policy, key+"-D-B", 3, 1, 100)
		cs[i] = cohort{
			f.ordinaryBothClose(v2TestSymbol, key+"-advance", lA, sB, 110),
			f.ordinaryBothClose(v2TestSymbol, key+"-repay-bot", lD, sC, 110),
		}
	}
	// The short maker positions are both open and losing on paper; no
	// amount has moved into ordinary clearing or out of the bankruptcy fund.
	f.balance(desk, 199_928_000, 83_200_000)
	f.balance(f.users[5], 100*rawUSD, 80*rawUSD)
	f.assertOrdinaryPocket(v2TestSymbol, 20*rawUSD, 1)

	type outcome struct {
		idx int
		err error
	}
	start := make(chan struct{})
	done := make(chan outcome, 2)
	for i := range cs {
		go func(i int) {
			<-start
			_, e := f.s.Apply(f.ctx, cs[i].advance)
			done <- outcome{i, e}
		}(i)
	}
	close(start)
	a, b := <-done, <-done
	if a.err != nil {
		a, b = b, a
	}
	f2Assert.NoError(t, a.err)
	f2Assert.ErrorIs(t, b.err, w.ErrUnfunded)
	f.assertUnfundedOrdinaryClearingNoPosts(cs[b.idx].advance)
	f.assertOrdinaryPocket(v2TestSymbol, 0, 2)
	f.balance(f.users[5], 100*rawUSD, 80*rawUSD)

	// Settling the desk's actual short loss replenishes the active
	// advance. Once funded again, the previous rejected effect can settle.
	f.commandOK(cs[a.idx].repay)
	f.assertOrdinaryPocket(v2TestSymbol, 20*rawUSD, 3)
	f.commandOK(cs[b.idx].advance)
	f.assertOrdinaryPocket(v2TestSymbol, 0, 4)
	f.commandOK(cs[b.idx].repay)
	f.assertOrdinaryPocket(v2TestSymbol, 20*rawUSD, 5)
	f.balance(desk, 139_829_000, 0)
	f.balance(f.users[5], 100*rawUSD, 80*rawUSD)
	var reserve, posts int64
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT
	 (SELECT remaining_raw FROM futures_v2_window_funds WHERE window_id=$1 AND kind='treasury'),
	 (SELECT count(*) FROM futures_v2_cash_audit WHERE user_id=$2)`, win, f.users[5]).Scan(&reserve, &posts))
	f2Assert.Equal(t, 80*rawUSD, reserve)
	f2Assert.Equal(t, int64(0), posts)
}
