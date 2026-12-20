//go:build darwin || linux

package repo

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeCanonicalTreasuryFirstAllocation(t *testing.T) {
	phase := os.Getenv("BITDX_NATIVE_CANONICAL_TREASURY")
	if phase != "initial" && phase != "reopen" {
		t.Skip("only use the owned canonical Treasury TLS fixture runner")
	}
	dsn := os.Getenv("DEX_CANONICAL_TREASURY_TEST_DSN")
	c, ce := pgxpool.ParseConfig(dsn)
	o, oe := pgxpool.ParseConfig(os.Getenv("DEX_CANONICAL_TREASURY_OWNER_DSN"))
	dir := os.Getenv("DEX_CANONICAL_TREASURY_TEST_DIR")
	fi, fe := os.Lstat(dir)
	root, re := filepath.EvalSymlinks(dir)
	const fixtureDB = "bitdx_canonical_treasury_fixture"
	if ce != nil || oe != nil || fe != nil || re != nil || !fi.IsDir() || fi.Mode().Perm() != 0700 ||
		(filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") ||
		!strings.HasPrefix(filepath.Base(root), "bitdx-canonical-treasury-native-") ||
		c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.Database != fixtureDB ||
		c.ConnConfig.User != standardTreasuryRole || c.ConnConfig.TLSConfig == nil ||
		c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 ||
		o.ConnConfig.Host != dir || o.ConnConfig.Database != fixtureDB || o.ConnConfig.User != "bitdx_fixture_owner" ||
		c.ConnConfig.Port != o.ConnConfig.Port || o.ConnConfig.TLSConfig != nil || len(o.ConnConfig.Fallbacks) != 0 {
		t.Fatal("not the owned loopback TLS Treasury fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	owner, err := pgxpool.NewWithConfig(ctx, o)
	if err != nil {
		t.Fatal("owned fixture database unavailable")
	}
	defer owner.Close()
	var data string
	if err := owner.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&data); err != nil {
		t.Fatal("cannot verify fixture data directory")
	}
	realData, err := filepath.EvalSymlinks(data)
	if err != nil || realData != filepath.Join(root, "data") {
		t.Fatal("not fixture-owned PostgreSQL data")
	}
	makeAuthority := func() *StandardOrdinaryTreasuryAuthority {
		t.Helper()
		a, err := NewStandardOrdinaryTreasuryAuthority(ctx, dsn, StandardV2WriteScope{
			ReleaseRef: "canonical-fixture-release", Epoch: 11, SymbolsCSV: "BTC-BI2XUSD,ETH-BI2XUSD,SOL-BI2XUSD",
		})
		if err != nil {
			t.Fatal("cannot configure standard fixture authority", err)
		}
		return a
	}
	assertLedger := func() {
		t.Helper()
		var source, quote, btc, lock, eth, sol, spot, stranger, count, pool, surplus, escrow int64
		var live int
		err := owner.QueryRow(ctx, `SELECT
		 (SELECT available_raw FROM public.platform_treasury_balances WHERE asset='BI2XUSD'),
		 (SELECT available_raw FROM public.platform_treasury_balances WHERE asset='USDT'),
		 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id='fixture-clearing-btc' AND market_type='FUTURES'),
		 (SELECT "BI2XUSD_locked" FROM public.user_balances WHERE user_id='fixture-clearing-btc' AND market_type='FUTURES'),
		 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id='fixture-clearing-eth' AND market_type='FUTURES'),
		 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id='fixture-clearing-sol' AND market_type='FUTURES'),
		 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id='fixture-clearing-btc' AND market_type='SPOT'),
		 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id='fixture-real-trader' AND market_type='FUTURES'),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_treasury_first_transfers_v1),
		 (SELECT principal_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol='BTC-BI2XUSD'),
		 (SELECT surplus_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol='BTC-BI2XUSD'),
		 (SELECT credited_raw FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1 WHERE symbol='BTC-BI2XUSD'),
		 (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_leases_v1 WHERE active)`).Scan(
			&source, &quote, &btc, &lock, &eth, &sol, &spot, &stranger, &count, &pool, &surplus, &escrow, &live)
		if err != nil || source != 49_999_999 || quote != 300_000_000 || btc != 20_000_001 || lock != btc ||
			eth != 0 || sol != 0 || spot != 400 || stranger != 47_000_000 || count != 1 || pool != btc ||
			surplus != 0 || escrow != 0 || live != 0 {
			t.Fatalf("unexpected cash/audit/scope reconciliation: source=%d quote=%d custody=%d/%d elsewhere=%d/%d/%d/%d receipts=%d pool=%d/%d fee=%d active=%d err=%v",
				source, quote, btc, lock, eth, sol, spot, stranger, count, pool, surplus, escrow, live, err)
		}
	}
	const id = "11111111-1111-4111-8111-111111111111"
	const other = "22222222-2222-4222-8222-222222222222"
	const third = "33333333-3333-4333-8333-333333333333"
	a := makeAuthority()
	defer a.Close()
	if phase == "reopen" {
		got, err := a.AllocateOrdinaryClearingFromTreasury(ctx, id, "admin", "BTC-BI2XUSD", 20_000_001)
		if err != nil || !got.Replayed || got.AmountRaw != 20_000_001 || got.RequestID != id {
			t.Fatalf("restart did not return original allocation: %+v %v", got, err)
		}
		assertLedger()
		t.Log("PostgreSQL restart replay returned the original receipt with one exact debit and unchanged unrelated balances")
		return
	}

	// The actual standard caller must not see fee escrow or general cash,
	// change either balance, or initialize any approval/caller grant.
	caller, err := pgxpool.NewWithConfig(ctx, c)
	if err != nil {
		t.Fatal("cannot construct fixture caller")
	}
	defer caller.Close()
	for _, q := range []string{
		`SELECT credited_raw FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1`,
		`SELECT credited_raw FROM bitdx_v2_authority.ordinary_opening_fee_escrows_v1 FOR UPDATE`,
		`UPDATE public.platform_treasury_balances SET available_raw=0 WHERE asset='BI2XUSD'`,
		`UPDATE bitdx_v2_authority.ordinary_treasury_release_grants_v1 SET active=true`,
		`INSERT INTO bitdx_v2_authority.ordinary_treasury_credit_permits_v1 DEFAULT VALUES`,
	} {
		_, err := caller.Exec(ctx, q)
		var denied *pgconn.PgError
		if !errors.As(err, &denied) || denied.Code != "42501" {
			t.Fatalf("fixture caller should not access raw custody: %v", err)
		}
	}
	// Two independent transactions compete for the identical admin request.
	// One can receive a serialization ambiguity, but never a second debit.
	type returned struct {
		receipt StandardOrdinaryTreasuryReceipt
		err     error
	}
	start := make(chan struct{})
	results := make(chan returned, 2)
	for i := 0; i < 2; i++ {
		go func() {
			<-start
			receipt, err := a.AllocateOrdinaryClearingFromTreasury(ctx, id, "admin", "BTC-BI2XUSD", 20_000_001)
			results <- returned{receipt, err}
		}()
	}
	close(start)
	fresh := 0
	for i := 0; i < 2; i++ {
		r := <-results
		if errors.Is(r.err, ErrStandardV2WriteUnavailable) {
			continue
		}
		if r.err != nil || r.receipt.AmountRaw != 20_000_001 || r.receipt.Symbol != "BTC-BI2XUSD" || r.receipt.RequestID != id {
			t.Fatalf("first native Treasury allocation failed: %+v %v", r.receipt, r.err)
		}
		if !r.receipt.Replayed {
			fresh++
		}
	}
	if fresh != 1 {
		t.Fatalf("expected one fresh allocation across two requests; got %d", fresh)
	}
	assertLedger()
	for _, tc := range []struct {
		name, id, actor, symbol string
		raw                     int64
		want                    error
	}{
		{"changed same ID", id, "admin", "BTC-BI2XUSD", 20_000_000, ErrStandardV2WriteConflict},
		{"changed contract same ID", id, "admin", "ETH-BI2XUSD", 20_000_001, ErrStandardV2WriteConflict},
		{"no second BTC allocation", other, "admin", "BTC-BI2XUSD", 1, ErrStandardV2WriteConflict},
		{"underfunded ETH", other, "admin", "ETH-BI2XUSD", 50_000_000, ErrStandardV2WriteUnfunded},
		{"above cap", third, "admin", "SOL-BI2XUSD", 50_000_001, ErrStandardV2WriteConflict},
		{"unverified actor", third, "not-admin", "SOL-BI2XUSD", 1, ErrStandardV2WriteInvalid},
		{"BI2X excluded", third, "admin", "BI2X-BI2XUSD", 1, ErrStandardV2WriteInvalid},
	} {
		if _, err := a.AllocateOrdinaryClearingFromTreasury(ctx, tc.id, tc.actor, tc.symbol, tc.raw); !errors.Is(err, tc.want) {
			t.Fatalf("%s not denied as expected: %v", tc.name, err)
		}
	}
	// A row increase does not extend the independently reconciled supply.
	if _, err := owner.Exec(ctx, `UPDATE public.platform_treasury_balances SET available_raw=70000001 WHERE asset='BI2XUSD'`); err != nil {
		t.Fatal(err)
	}
	if _, err := a.AllocateOrdinaryClearingFromTreasury(ctx, third, "admin", "SOL-BI2XUSD", 1); !errors.Is(err, ErrStandardV2WriteConflict) {
		t.Fatalf("unreconciled source cash accepted: %v", err)
	}
	if _, err := owner.Exec(ctx, `UPDATE public.platform_treasury_balances SET available_raw=49999999 WHERE asset='BI2XUSD'`); err != nil {
		t.Fatal(err)
	}
	if _, err := owner.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_treasury_release_grants_v1 SET active=false WHERE symbol='BTC-BI2XUSD'`); err != nil {
		t.Fatal(err)
	}
	if _, err := a.AllocateOrdinaryClearingFromTreasury(ctx, id, "admin", "BTC-BI2XUSD", 20_000_001); !errors.Is(err, ErrStandardV2WriteUnavailable) {
		t.Fatalf("revoked release allowed Treasury receipt or write: %v", err)
	}
	if _, err := owner.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_treasury_release_grants_v1 SET active=true WHERE symbol='BTC-BI2XUSD'`); err != nil {
		t.Fatal(err)
	}
	prior, err := a.AllocateOrdinaryClearingFromTreasury(ctx, id, "admin", "BTC-BI2XUSD", 20_000_001)
	if err != nil || !prior.Replayed || prior.RequestID != id || prior.AmountRaw != 20_000_001 {
		t.Fatalf("exact Treasury retry not reconciled: %+v %v", prior, err)
	}
	assertLedger()
	t.Log("native standard ABI: conserved 20.000001 BI2XUSD, one whole prefund, disabled trading, revoked scope and unrelated balances checked")
}
