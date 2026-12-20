//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"reflect"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/db"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type f2TestAssertions struct{}

var f2Assert f2TestAssertions

func (f2TestAssertions) NoError(t testing.TB, e error) {
	t.Helper()
	if e != nil {
		t.Fatalf("unexpected error: %v", e)
	}
}
func (f2TestAssertions) Error(t testing.TB, e error) {
	t.Helper()
	if e == nil {
		t.Fatal("expected an error")
	}
}
func (f2TestAssertions) ErrorIs(t testing.TB, e, w error) {
	t.Helper()
	if !errors.Is(e, w) {
		t.Fatalf("error %v, want %v", e, w)
	}
}
func (f2TestAssertions) Equal(t testing.TB, w, g any) {
	t.Helper()
	if !reflect.DeepEqual(w, g) {
		t.Fatalf("got %v (%T), want %v (%T)", g, g, w, w)
	}
}
func (f2TestAssertions) True(t testing.TB, c bool) {
	t.Helper()
	if !c {
		t.Fatal("expected true")
	}
}
func (f2TestAssertions) Zero(t testing.TB, c int) {
	t.Helper()
	if c != 0 {
		t.Fatalf("got %d, want zero", c)
	}
}

const v2TestSymbol = "BI2X-BI2XUSD"
const rawUSD int64 = 1_000_000
const atom8 int64 = 100_000_000

type v2Fixture struct {
	t          *testing.T
	ctx        context.Context
	p          *pgxpool.Pool
	s          *FuturesV2Store
	id, policy string
	users      []string
}

func nativeV2Fixture(t *testing.T, funds []int64) *v2Fixture {
	t.Helper()
	dsn := os.Getenv("DEX_FUTURES_V2_LAB_PG_URL")
	if dsn == "" {
		t.Skip("requires guarded disposable PostgreSQL")
	}
	ctx, stop := context.WithTimeout(context.Background(), 60*time.Second)
	t.Cleanup(stop)
	cfg, e := pgx.ParseConfig(dsn)
	f2Assert.NoError(t, e)
	f2Assert.NoError(t, ValidateFuturesV2LabDBConfig(cfg))
	probe, e := pgxpool.New(ctx, dsn)
	f2Assert.NoError(t, e)
	e = ValidateFuturesV2LabPool(ctx, probe)
	probe.Close()
	f2Assert.NoError(t, e)
	p, e := db.New(ctx, dsn)
	f2Assert.NoError(t, e)
	t.Cleanup(p.Close)
	id := fmt.Sprintf("native-v2-%d", time.Now().UnixNano())
	f := &v2Fixture{t: t, ctx: ctx, p: p, id: id, policy: id + "-policy"}
	ledger := NewLedgerRepo(p)
	for i, amount := range funds {
		a := fmt.Sprintf("%s-user%d", id, i)
		f.users = append(f.users, a)
		_, e = p.Exec(ctx, `INSERT INTO users(id,wallet_address,wallet_type) VALUES($1,$2,'test')`, a, "fixture-"+a)
		f2Assert.NoError(t, e)
		if amount > 0 {
			f2Assert.NoError(t, ledger.CreditBalanceMarketIdempotent(ctx, a, "FUTURES", "BI2XUSD", strconv.FormatInt(amount, 10), ""))
		} else {
			_, e = p.Exec(ctx, `INSERT INTO user_balances(user_id,market_type) VALUES($1,'FUTURES')`, a)
			f2Assert.NoError(t, e)
		}
	}
	f.s, e = NewFuturesV2Store(ctx, p, f.users)
	f2Assert.NoError(t, e)
	_, e = p.Exec(ctx, `INSERT INTO futures_v2_policies(policy_id,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,profit_enabled,maintenance_rate,symbol,max_leverage)
 VALUES($1,45000,45000,2000000,2000000,20000000,true,500000,'BI2X-BI2XUSD',50)`, f.policy)
	f2Assert.NoError(t, e)
	return f
}
func (f *v2Fixture) command(kind, id string) w.Command {
	return w.Command{Version: 2, Kind: kind, EffectID: f.id + "-" + id, Symbol: v2TestSymbol}
}
func (f *v2Fixture) balance(a string, total, locked int64) {
	f.t.Helper()
	realT, realL := fillBalances(f.t, f.p, a)
	f2Assert.Equal(f.t, strconv.FormatInt(total, 10), realT)
	f2Assert.Equal(f.t, strconv.FormatInt(locked, 10), realL)
}
func (f *v2Fixture) commandOK(c w.Command) w.Receipt {
	f.t.Helper()
	r, e := f.s.Apply(f.ctx, c)
	f2Assert.NoError(f.t, e)
	f2Assert.Equal(f.t, "applied", r.Status)
	return r
}
func (f *v2Fixture) attest(kind, id string, v any) {
	f.t.Helper()
	b, e := json.Marshal(v)
	f2Assert.NoError(f.t, e)
	_, e = f.p.Exec(f.ctx, `INSERT INTO futures_v2_evidence(evidence_id,kind,payload) VALUES($1,$2,$3)`, id, kind, b)
	f2Assert.NoError(f.t, e)
}
func (f *v2Fixture) reserve(userIdx int, order, side string, size int64) w.Command {
	f.t.Helper()
	c := f.command("reserve", "reserve-"+order)
	c.OrderID = f.id + "-" + order
	c.UserID = f.users[userIdx]
	c.PolicyID = f.policy
	c.Side = side
	c.QtyRaw = size * atom8
	c.Leverage = 10
	c.LimitPriceRaw = 100 * atom8
	c.MaxPriceRaw = c.LimitPriceRaw
	c.RiskRaw = size * 10 * rawUSD
	c.FeeRaw = size * 2 * rawUSD
	c.OpeningRaw = size * 45_000
	return c
}
func (f *v2Fixture) match(id string, m f2Match) w.Command {
	f.t.Helper()
	m.Symbol = v2TestSymbol
	c := f.command("execute", id)
	c.EvidenceID = f.id + "-proof-" + id
	c.IncidentID = m.IncidentID
	f.attest("matching", c.EvidenceID, m)
	return c
}

func TestFuturesV2NativeStandardWalletPartialAndProtectedLegacy(t *testing.T) {
	f := nativeV2Fixture(t, []int64{100 * rawUSD, 100 * rawUSD, 100 * rawUSD})
	a, b := f.reserve(0, "long", "LONG", 4), f.reserve(1, "short", "SHORT", 4)
	f.commandOK(a)
	f.commandOK(b)
	// A real V1 pooled unlock can touch legacy slack, but not owned V2 cash.
	real := NewLedgerRepo(f.p)
	f2Assert.NoError(t, real.LockBalanceMarketIdempotent(f.ctx, a.UserID, "FUTURES", "BI2XUSD", "1000000", f.id+"-v1-local"))
	f2Assert.NoError(t, real.UnlockBalanceMarketIdempotent(f.ctx, a.UserID, "FUTURES", "BI2XUSD", "1000000", f.id+"-v1-release"))
	f2Assert.Error(t, real.UnlockBalanceMarketIdempotent(f.ctx, a.UserID, "FUTURES", "BI2XUSD", "1", f.id+"-v1-protected"))
	f2Assert.Error(t, f.s.fee.SettleFillIdempotent(f.ctx, f.id+"-v1-locked-debit", []FillLeg{{UserID: a.UserID, Market: "FUTURES", Asset: "BI2XUSD", Op: "settle_locked", Amount: "1"}}, nil))
	f.balance(a.UserID, 100*rawUSD, 48_180_000)
	m := f2Match{BuyOrderID: a.OrderID, SellOrderID: b.OrderID, BuyLotID: f.id + "-long-part1", SellLotID: f.id + "-short-part1", QtyRaw: 2 * atom8, PriceRaw: 100 * atom8, MakerSide: "SELL", BuyVersion: 1, SellVersion: 1}
	first := f.match("part1", m)
	f.commandOK(first)
	var replay sync.WaitGroup
	for i := 0; i < 6; i++ {
		replay.Add(1)
		go func() {
			defer replay.Done()
			x, e := f.s.Apply(f.ctx, first)
			if e != nil || !x.Replayed {
				t.Errorf("exact retry: %+v %v", x, e)
			}
		}()
	}
	replay.Wait()
	stale := first
	stale.Symbol = "OTHER-TEST"
	_, e := f.s.Apply(f.ctx, stale)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	// The same working order has another fill and creates a separate immutable
	// lot ID, not a colliding position or a re-used financial revision.
	m.BuyVersion = 2
	m.SellVersion = 2
	m.BuyLotID = f.id + "-long-part2"
	m.SellLotID = f.id + "-short-part2"
	second := f.match("part2", m)
	f.commandOK(second)
	f.balance(a.UserID, 99_820_000, 48_000_000)
	f.balance(b.UserID, 99_820_000, 48_000_000)
	var count int
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*) FROM futures_v2_lots WHERE user_id IN($1,$2)`, a.UserID, b.UserID).Scan(&count))
	f2Assert.Equal(t, 4, count)
	// A distinct resting V2 reserve can be canceled by its owner only and only
	// at the expected epoch. Native wallet traces its exact owned release.
	c := f.reserve(2, "not-traded", "LONG", 2)
	f.commandOK(c)
	x := f.command("cancel", "cancel")
	x.OrderID = c.OrderID
	x.UserID = a.UserID
	x.ExpectedVersion = 1
	_, e = f.s.Apply(f.ctx, x)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	x.UserID = c.UserID
	f.commandOK(x)
	f2Assert.True(t, f.commandOK(x).Replayed)
	f.balance(c.UserID, 100*rawUSD, 0)
}

func TestFuturesV2NativeForceNoDoubleFeeAndRefuseAdverse(t *testing.T) {
	f := nativeV2Fixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	a, b := f.reserve(0, "debt", "LONG", 4), f.reserve(1, "opposite", "SHORT", 4)
	f.commandOK(a)
	f.commandOK(b)
	long, short := f.id+"-debt-lot", f.id+"-opp-lot"
	f.commandOK(f.match("entry", f2Match{BuyOrderID: a.OrderID, SellOrderID: b.OrderID, BuyLotID: long, SellLotID: short, QtyRaw: 4 * atom8, PriceRaw: 100 * atom8, MakerSide: "SELL", BuyVersion: 1, SellVersion: 1}))
	f.balance(a.UserID, 99_820_000, 48*rawUSD)
	f.balance(b.UserID, 99_820_000, 48*rawUSD)
	m := f2Match{BuyLotID: short, SellLotID: long, QtyRaw: 4 * atom8, PriceRaw: 85 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1, BuyReduce: true, SellReduce: true, Mode: "bankruptcy-adl", ForcedSide: "SELL", NormalExecutionExhausted: true, IncidentID: f.id + "-insolvency"}
	bad := f.match("adverse", m)
	for i := 0; i < 2; i++ {
		_, e := f.s.Apply(f.ctx, bad)
		f2Assert.ErrorIs(t, e, w.ErrUnfunded)
	}
	f.balance(a.UserID, 99_820_000, 48*rawUSD)
	f.balance(b.UserID, 99_820_000, 48*rawUSD)
	m.PriceRaw = 90 * atom8
	good := f.match("bankruptcy", m)
	mismatch := good
	mismatch.IncidentID = f.id + "-unbound-incident"
	_, e := f.s.Apply(f.ctx, mismatch)
	f2Assert.ErrorIs(t, e, w.ErrInvalid)
	receipt := f.commandOK(good)
	f2Assert.Equal(t, 8*rawUSD, receipt.RevenueRaw)
	f2Assert.True(t, f.commandOK(good).Replayed)
	// The actual realized negative PnL $40 is paid by the bankrupt side's
	// risk margin; only $8 comes out of its fee lock. The solvent ADL
	// counterparty receives no ordinary charge for this forced leg.
	f.balance(a.UserID, 51_820_000, 0)
	f.balance(b.UserID, 139_820_000, 0)
	var n int
	var fees string
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*), COALESCE(sum(amount_raw),0)::text FROM platform_treasury_entries WHERE trade_ref=$1 AND category='liquidation'`, good.EffectID).Scan(&n, &fees))
	f2Assert.Equal(t, 1, n)
	f2Assert.Equal(t, "8000000", fees)
}

func TestFuturesV2NativeRecoveryOwnsEveryCentAndLeavesUnfundedIntact(t *testing.T) {
	for _, caseSpec := range []struct {
		name              string
		profitA, treasury int64
		ready             bool
	}{
		{"8+12", 40, 0, true}, {"12+funded8", 0, 8, true}, {"12+zero", 0, 0, false}, {"12+funded5", 0, 5, false},
	} {
		t.Run(caseSpec.name, func(t *testing.T) {
			f := nativeV2Fixture(t, []int64{100 * rawUSD, 0, caseSpec.profitA * rawUSD, 60 * rawUSD, caseSpec.treasury * rawUSD})
			debt, beneficiary := f.users[0], f.users[1]
			a := f.reserve(0, "separate-debtor-lock", "LONG", 4)
			f.commandOK(a)
			incident := f.id + "-incident"
			_, e := f.p.Exec(f.ctx, `INSERT INTO futures_v2_incidents(incident_id,symbol,debtor_user_id,beneficiary_user_id,loss_raw,cap_rate_raw,cap_enabled,policy_id,state,version)
  VALUES($1,$2,$3,$4,20000000,20000000,true,$5,'PENDING',1)`, incident, v2TestSymbol, debt, beneficiary, f.policy)
			f2Assert.NoError(t, e)
			for i := 2; i < 5; i++ {
				raw := []int64{caseSpec.profitA, 60, caseSpec.treasury}[i-2] * rawUSD
				if raw == 0 {
					continue
				}
				id := fmt.Sprintf("%s-source%d", f.id, i)
				kind := "profit"
				if i == 4 {
					kind = "treasury"
				}
				// This test-only trusted registry writer proves escrow is already present
				// on the actual standard wallet; it is not a general funding API.
				f.attest("funding", id, f2FundingEvidence{IncidentID: incident, Symbol: v2TestSymbol, Account: f.users[i], Kind: kind,
					SourceRef: id + "-immutable-receipt", FundedRaw: raw, PendingPositiveRealized: i != 4, NotYetCredited: i != 4, IndependentlyExecuted: i != 4, TreasuryAllocation: i == 4})
				tx, e := f.p.Begin(f.ctx)
				f2Assert.NoError(t, e)
				_, e = tx.Exec(f.ctx, `UPDATE user_balances SET "BI2XUSD_locked"=$2 WHERE user_id=$1 AND market_type='FUTURES'`, f.users[i], raw)
				f2Assert.NoError(t, e)
				_, e = tx.Exec(f.ctx, `INSERT INTO futures_v2_funding(source_id,incident_id,user_id,kind,remaining_raw,version,rank) VALUES($1,$2,$3,$4,$5,1,$6)`, id, incident, f.users[i], kind, raw, i)
				f2Assert.NoError(t, e)
				f2Assert.NoError(t, tx.Commit(f.ctx))
			}
			c := f.command("recover", "settle-debt")
			c.IncidentID = incident
			c.ExpectedVersion = 1
			c.EvidenceID = f.id + "-already-executed-loss"
			f.attest("historical-deficit", c.EvidenceID, f2Historical{IncidentID: incident, Symbol: v2TestSymbol, Debtor: debt, Beneficiary: beneficiary, Side: "LONG",
				ExecutedFillID: f.id + "-actual-historical", QtyRaw: 4 * atom8, PriceRaw: 85 * atom8, EntryNotionalRaw: 400 * rawUSD, RiskRaw: 40 * rawUSD, Committed: true})
			r, e := f.s.Apply(f.ctx, c)
			if !caseSpec.ready {
				f2Assert.ErrorIs(t, e, w.ErrUnfunded)
				f2Assert.Equal(t, (8-caseSpec.treasury)*rawUSD, r.UnfundedRaw)
				f.balance(beneficiary, 0, 0)
				f.balance(f.users[3], 60*rawUSD, 60*rawUSD)
				f.balance(f.users[4], caseSpec.treasury*rawUSD, caseSpec.treasury*rawUSD)
				var count int
				f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*) FROM futures_v2_receipts WHERE effect_id=$1`, c.EffectID).Scan(&count))
				f2Assert.Zero(t, count)
			} else {
				f2Assert.NoError(t, e)
				f2Assert.Equal(t, (20-caseSpec.treasury)*rawUSD, r.RecoveredProfitRaw)
				f2Assert.Equal(t, caseSpec.treasury*rawUSD, r.TreasuryRaw)
				f.balance(beneficiary, 20*rawUSD, 0)
				f.balance(f.users[2], caseSpec.profitA*rawUSD*8/10, 0)
				f.balance(f.users[3], 48*rawUSD, 0)
				f.balance(f.users[4], 0, 0)
				// Independently attribute the actual standard-wallet deltas
				// to the immutable same-effect donor/treasury references.
				var debit, release string
				e = f.p.QueryRow(f.ctx, `SELECT COALESCE(sum(-total_delta_raw),0)::text,COALESCE(sum(-locked_delta_raw),0)::text
                  FROM futures_v2_cash_audit WHERE effect_id=$1 AND user_id=$2 AND reason='recovery-profit'`, c.EffectID, f.users[3]).Scan(&debit, &release)
				f2Assert.NoError(t, e)
				f2Assert.Equal(t, "12000000", debit)
				f2Assert.Equal(t, "60000000", release)
				e = f.p.QueryRow(f.ctx, `SELECT COALESCE(sum(-total_delta_raw),0)::text FROM futures_v2_cash_audit WHERE effect_id=$1 AND reason='recovery-treasury'`, c.EffectID).Scan(&debit)
				f2Assert.NoError(t, e)
				f2Assert.Equal(t, strconv.FormatInt(caseSpec.treasury*rawUSD, 10), debit)
				f2Assert.True(t, f.commandOK(c).Replayed)
			}
			// None of the recovery mechanisms spent the debtor's unrelated fee lock.
			f.balance(debt, 100*rawUSD, 48_180_000)
		})
	}
}

func TestFuturesV2NativeNoSpareVoluntaryFeeAfterOwnedRelease(t *testing.T) {
	f := nativeV2Fixture(t, []int64{48_180_000, 48_180_000})
	a, b := f.reserve(0, "long", "LONG", 4), f.reserve(1, "short", "SHORT", 4)
	f.commandOK(a)
	f.commandOK(b)
	long, short := f.id+"-long-lot", f.id+"-short-lot"
	f.commandOK(f.match("entry", f2Match{BuyOrderID: a.OrderID, SellOrderID: b.OrderID, BuyLotID: long, SellLotID: short, QtyRaw: 4 * atom8, PriceRaw: 100 * atom8, MakerSide: "SELL", BuyVersion: 1, SellVersion: 1}))
	f.balance(a.UserID, 48*rawUSD, 48*rawUSD)
	f.balance(b.UserID, 48*rawUSD, 48*rawUSD)
	close := f.match("voluntary", f2Match{BuyLotID: short, SellLotID: long, QtyRaw: 4 * atom8, PriceRaw: 90 * atom8, MakerSide: "BUY", BuyVersion: 1, SellVersion: 1, BuyReduce: true, SellReduce: true, Mode: "voluntary"})
	r := f.commandOK(close)
	f2Assert.Equal(t, int64(324000), r.RevenueRaw)
	// Risk PnL transfers $40 directly between these two executed positions;
	// released fee reserve belongs to each user. Only then can an ordinary fee
	// debit available cash. No other account's lock is read or drawn.
	f.balance(a.UserID, 7_838_000, 0)
	f.balance(b.UserID, 87_838_000, 0)
	f2Assert.True(t, f.commandOK(close).Replayed)
}

func TestFuturesV2NativeRaw6RoundingCannotReduceCollateral(t *testing.T) {
	f := nativeV2Fixture(t, []int64{rawUSD, rawUSD})
	a, b := f.reserve(0, "dust-a", "LONG", 1), f.reserve(1, "dust-b", "SHORT", 1)
	for _, c := range []*w.Command{&a, &b} {
		c.QtyRaw = 200002
		c.RiskRaw = 20001
		c.FeeRaw = 4001
		c.OpeningRaw = 91
		f.commandOK(*c)
	}
	// The first USD 0.100001 execution would require rounding up this lot and
	// rounding up its remaining order. A pooled reservation cannot fund both
	// rounding increments. Reject without debiting either participant.
	x := f.match("dust", f2Match{BuyOrderID: a.OrderID, SellOrderID: b.OrderID, BuyLotID: f.id + "-dust-lot-a", SellLotID: f.id + "-dust-lot-b", QtyRaw: 100001, PriceRaw: 100 * atom8, MakerSide: "SELL", BuyVersion: 1, SellVersion: 1})
	_, e := f.s.Apply(f.ctx, x)
	f2Assert.ErrorIs(t, e, w.ErrUnfunded)
	f.balance(a.UserID, rawUSD, 24093)
	f.balance(b.UserID, rawUSD, 24093)
	var n int
	f2Assert.NoError(t, f.p.QueryRow(f.ctx, `SELECT count(*) FROM futures_v2_cash_audit WHERE effect_id=$1`, x.EffectID).Scan(&n))
	f2Assert.Zero(t, n)
}

func TestFuturesV2NativeFrozenScopeAndLeverage(t *testing.T) {
	f := nativeV2Fixture(t, []int64{100 * rawUSD, 100 * rawUSD})
	wrongMarket := f.reserve(0, "market", "LONG", 4)
	wrongMarket.Symbol = "OTHER-BI2XUSD"
	_, e := f.s.Apply(f.ctx, wrongMarket)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	tooHigh := f.reserve(0, "max", "LONG", 4)
	tooHigh.Leverage = 51
	_, e = f.s.Apply(f.ctx, tooHigh)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	// Here 40x is exactly the selected synthetic 2.5% MMR. Even when
	// under the configured 50x cap, do not create an immediately unhealthy lot.
	strict := f.id + "-25mm"
	_, e = f.p.Exec(f.ctx, `INSERT INTO futures_v2_policies(policy_id,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,profit_enabled,maintenance_rate,symbol,max_leverage)
 VALUES($1,45000,45000,2000000,2000000,20000000,true,2500000,$2,50)`, strict, v2TestSymbol)
	f2Assert.NoError(t, e)
	boundary := f.reserve(0, "boundary", "LONG", 4)
	boundary.PolicyID = strict
	boundary.Leverage = 40
	_, e = f.s.Apply(f.ctx, boundary)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	personal := f.id + "-discounted"
	_, e = f.p.Exec(f.ctx, `INSERT INTO futures_v2_policies(policy_id,open_maker_rate,open_taker_rate,bankruptcy_rate,reserve_rate,profit_cap_rate,profit_enabled,maintenance_rate,symbol,max_leverage,account_id)
 VALUES($1,22500,22500,1000000,1000000,20000000,true,500000,$2,50,$3)`, personal, v2TestSymbol, f.users[0])
	f2Assert.NoError(t, e)
	typed := f.reserve(1, "foreign-discount", "LONG", 4)
	typed.PolicyID = personal
	typed.FeeRaw = 4 * rawUSD
	typed.OpeningRaw = 90_000
	_, e = f.s.Apply(f.ctx, typed)
	f2Assert.ErrorIs(t, e, w.ErrConflict)
	f.balance(f.users[0], 100*rawUSD, 0)
	f.balance(f.users[1], 100*rawUSD, 0)
	owned := f.reserve(0, "owned-discount", "LONG", 4)
	owned.PolicyID = personal
	owned.FeeRaw = 4 * rawUSD
	owned.OpeningRaw = 90_000
	f.commandOK(owned)
	f.balance(f.users[0], 100*rawUSD, 44_090_000)
}
