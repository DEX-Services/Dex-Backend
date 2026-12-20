package repo

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestStandardV2WriteAuthorityRejectsUnsafeConfig(t *testing.T) {
	scope := StandardV2WriteScope{ReleaseRef: "wallet-release-a", Epoch: 1, SymbolsCSV: "BTC-BI2XUSD"}
	for _, dsn := range []string{"", "postgres://bitdx_futures_v2_treasury_caller@127.0.0.1/some?sslmode=disable",
		"postgres://bitdx_futures_v2_treasury_caller@127.0.0.1/some?sslmode=require",
		"postgres://bitdx_futures_v2_treasury_caller@127.0.0.1/bitdx_isolated_lab_example?sslmode=verify-full",
		"postgres://bitdx_futures_v2_ordinary_admin_reader@127.0.0.1/some?sslmode=verify-full"} {
		a, e := NewStandardOrdinaryTreasuryAuthority(context.Background(), dsn, scope)
		if e == nil {
			a.Close()
			t.Fatalf("unsafe DSN accepted %q", dsn)
		}
	}
	if !validStandardV2OrderModes([]string{"LIMIT_GTC"}) || !validStandardV2OrderModes([]string{"LIMIT_GTC", "LIMIT_GTC_REDUCE_ONLY"}) {
		t.Fatal("expected candidate lanes rejected")
	}
	for _, modes := range [][]string{nil, {"MARKET"}, {"LIMIT_GTC", "LIMIT_GTC"}, {"LIMIT_GTC_REDUCE_ONLY", "UNKNOWN"}} {
		if validStandardV2OrderModes(modes) {
			t.Fatal("unsafe candidate order mode")
		}
	}
}

func TestNativeStandardV2WriteAuthority(t *testing.T) {
	tdsn, sd, owner, dir := os.Getenv("DEX_STANDARD_V2_TREASURY_TEST_DSN"), os.Getenv("DEX_STANDARD_V2_SETTLEMENT_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_OWNER_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_TEST_DIR")
	if tdsn == "" || sd == "" || owner == "" || dir == "" {
		t.Skip("requires explicit disposable verified TLS authority fixture")
	}
	tc, te := pgxpool.ParseConfig(tdsn)
	sc, se := pgxpool.ParseConfig(sd)
	oc, oe := pgxpool.ParseConfig(owner)
	if te != nil || se != nil || oe != nil || filepath.Dir(dir) != "/tmp" || !strings.HasPrefix(filepath.Base(dir), "bitdx-ordinary-standard-read-") ||
		oc.ConnConfig.Host != dir || oc.ConnConfig.User != "bitdx_fixture_owner" || oc.ConnConfig.Database != "bitdx_standard_read_fixture" ||
		tc.ConnConfig.Host != "127.0.0.1" || sc.ConnConfig.Host != "127.0.0.1" || tc.ConnConfig.Database != oc.ConnConfig.Database ||
		sc.ConnConfig.Database != oc.ConnConfig.Database || tc.ConnConfig.Port != oc.ConnConfig.Port || sc.ConnConfig.Port != oc.ConnConfig.Port {
		t.Fatal("cannot verify disposable write authority fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	p, e := pgxpool.NewWithConfig(ctx, oc)
	if e != nil {
		t.Fatal(e)
	}
	defer p.Close()
	scope := StandardV2WriteScope{ReleaseRef: "fixture-release-write-v1", Epoch: 31,
		SymbolsCSV: "BTC-BI2XUSD,ETH-BI2XUSD,XRP-BI2XUSD,AVAX-BI2XUSD,LINK-BI2XUSD,TAO-BI2XUSD,SOL-BI2XUSD,ADA-BI2XUSD"}
	a, e := NewStandardOrdinaryTreasuryAuthority(ctx, tdsn, scope)
	if e != nil {
		t.Fatal(e)
	}
	defer a.Close()
	ordinaryCaller, e := pgxpool.NewWithConfig(ctx, tc)
	if e != nil {
		t.Fatal(e)
	}
	defer ordinaryCaller.Close()
	if _, e = ordinaryCaller.Exec(ctx, "CREATE TEMP TABLE prohibited_fixture_tmp(n int)"); e == nil {
		t.Fatal("ordinary caller was allowed to create temporary objects")
	}

	if _, e = ordinaryCaller.Exec(ctx, "UPDATE bitdx_v2_authority.fixture_treasury SET remaining=0"); e == nil {
		t.Fatal("ordinary Treasury caller had direct balance write capability")
	}
	if _, e = ordinaryCaller.Exec(ctx, "DELETE FROM bitdx_v2_authority.fixture_audit"); e == nil {
		t.Fatal("ordinary Treasury caller had direct receipt rewrite capability")
	}
	if _, e = ordinaryCaller.Exec(ctx, "SELECT remaining FROM bitdx_v2_authority.fixture_treasury"); e == nil {
		t.Fatal("ordinary Treasury caller had direct private Treasury-table SELECT")
	}
	const idA = "432a9100-11bb-4201-82aa-232000000001"
	const idX = "432a9100-11bb-4201-82aa-232000000002"
	const idY = "432a9100-11bb-4201-82aa-232000000003"
	expectBalance := func(wantFunds, wantPockets, wantReceipts int64) {
		t.Helper()
		var funds, pockets, receipts int64
		e := p.QueryRow(ctx, `SELECT (SELECT remaining FROM bitdx_v2_authority.fixture_treasury),
		  (SELECT count(*) FROM bitdx_v2_authority.fixture_pockets),(SELECT count(*) FROM bitdx_v2_authority.fixture_audit)`).Scan(&funds, &pockets, &receipts)
		if e != nil || funds != wantFunds || pockets != wantPockets || receipts != wantReceipts {
			t.Fatalf("synthetic balance/receipt mismatch: %d/%d/%d expected %d/%d/%d (%v)", funds, pockets, receipts, wantFunds, wantPockets, wantReceipts, e)
		}
	}
	fail := func(id, actor, symbol string, raw int64, want error) {
		t.Helper()
		rc, e := a.AllocateOrdinaryClearingFromTreasury(ctx, id, actor, symbol, raw)
		if !errors.Is(e, want) || rc != (StandardOrdinaryTreasuryReceipt{}) {
			t.Fatalf("%s got %+v %v want %v", symbol, rc, e, want)
		}
	}
	fail(idA, "wallet", "BTC-BI2XUSD", 1, ErrStandardV2WriteInvalid)
	fail(idA, "admin", "DOGE-BI2XUSD", 1, ErrStandardV2WriteInvalid)
	fail(idA, "admin", "BTC-BI2XUSD", 60000001, ErrStandardV2WriteConflict)
	for _, bad := range []string{"TAO-BI2XUSD", "SOL-BI2XUSD", "ADA-BI2XUSD"} {
		fail(idA, "admin", bad, 1, ErrStandardV2WriteUnavailable)
	}
	// Malformed receipt occurs after a real SQL transfer in the same tx;
	// deferred commit error occurs after a valid receipt. Both reconcile
	// to the original source with no money, custody or receipt left behind.
	fail(idA, "admin", "AVAX-BI2XUSD", 20_000_001, ErrStandardV2WriteUnavailable)
	expectBalance(50_000_001, 0, 0)
	fail(idA, "admin", "LINK-BI2XUSD", 20_000_001, ErrStandardV2WriteUnavailable)
	expectBalance(50_000_001, 0, 0)
	if _, e = p.Exec(ctx, `GRANT EXECUTE ON FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint) TO PUBLIC`); e != nil {
		t.Fatal(e)
	}
	fail(idA, "admin", "BTC-BI2XUSD", 20_000_001, ErrStandardV2WriteUnavailable)
	if _, e = p.Exec(ctx, `REVOKE ALL ON FUNCTION bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint) FROM PUBLIC`); e != nil {
		t.Fatal(e)
	}
	// Temporary extra DML grant must invalidate the gateway even if the
	// canonical procedure and release are otherwise healthy.
	if _, e = p.Exec(ctx, `GRANT UPDATE(remaining) ON bitdx_v2_authority.fixture_treasury TO bitdx_futures_v2_treasury_caller`); e != nil {
		t.Fatal(e)
	}
	fail(idA, "admin", "BTC-BI2XUSD", 20_000_001, ErrStandardV2WriteUnavailable)
	if _, e = p.Exec(ctx, `REVOKE UPDATE(remaining) ON bitdx_v2_authority.fixture_treasury FROM bitdx_futures_v2_treasury_caller`); e != nil {
		t.Fatal(e)
	}
	if _, e = p.Exec(ctx, `GRANT SELECT(remaining) ON bitdx_v2_authority.fixture_treasury TO bitdx_futures_v2_treasury_caller`); e != nil {
		t.Fatal(e)
	}
	fail(idA, "admin", "BTC-BI2XUSD", 20_000_001, ErrStandardV2WriteUnavailable)
	if _, e = p.Exec(ctx, `REVOKE SELECT(remaining) ON bitdx_v2_authority.fixture_treasury FROM bitdx_futures_v2_treasury_caller`); e != nil {
		t.Fatal(e)
	}
	rc, e := a.AllocateOrdinaryClearingFromTreasury(ctx, idA, "admin", "BTC-BI2XUSD", 20_000_001)
	if e != nil || rc != (StandardOrdinaryTreasuryReceipt{RequestID: idA, Symbol: "BTC-BI2XUSD", AmountRaw: 20_000_001}) {
		t.Fatalf("standard authority did not commit exact receipt %+v %v", rc, e)
	}
	expectBalance(30_000_000, 1, 1)
	replayed, e := a.AllocateOrdinaryClearingFromTreasury(ctx, idA, "admin", "BTC-BI2XUSD", 20_000_001)
	rc.Replayed = true
	if e != nil || replayed != rc {
		t.Fatalf("lost response replay mismatch %+v %v", replayed, e)
	}
	fail(idA, "admin", "BTC-BI2XUSD", 20_000_000, ErrStandardV2WriteConflict)
	fail(idA, "admin", "ETH-BI2XUSD", 20_000_001, ErrStandardV2WriteConflict)
	fail(idX, "admin", "BTC-BI2XUSD", 1, ErrStandardV2WriteConflict)
	expectBalance(30_000_000, 1, 1)

	choices := []struct{ id, symbol string }{{idX, "ETH-BI2XUSD"}, {idY, "XRP-BI2XUSD"}}
	type outcome struct {
		i int
		e error
	}
	start := make(chan struct{})
	results := make(chan outcome, 2)
	for i, c := range choices {
		go func(i int, c struct{ id, symbol string }) {
			<-start
			_, e := a.AllocateOrdinaryClearingFromTreasury(ctx, c.id, "admin", c.symbol, 20_000_000)
			results <- outcome{i, e}
		}(i, c)
	}
	close(start)
	l, r := <-results, <-results
	if l.e != nil {
		l, r = r, l
	}
	if l.e != nil || (!errors.Is(r.e, ErrStandardV2WriteUnavailable) && !errors.Is(r.e, ErrStandardV2WriteUnfunded)) {
		t.Fatalf("Treasury concurrency expected one commit, separate unavailable/unfunded result: %+v %+v", l, r)
	}
	expectBalance(10_000_000, 2, 2)
	fail(choices[r.i].id, "admin", choices[r.i].symbol, 20_000_000, ErrStandardV2WriteUnfunded)
	expectBalance(10_000_000, 2, 2)

	v, e := NewStandardV2SettlementReleaseReader(ctx, sd, scope)
	if e != nil {
		t.Fatal(e)
	}
	defer v.Close()
	proof, e := v.Verify(ctx, "BTC-BI2XUSD", []string{"LIMIT_GTC"})
	if e != nil || proof.Symbol != "BTC-BI2XUSD" || proof.Epoch != 31 || proof.ApprovalRef != "settlement-fixture-approved-a" {
		t.Fatalf("read-only release gate failed %+v %v", proof, e)
	}
	if _, e = v.Verify(ctx, "BTC-BI2XUSD", []string{"LIMIT_GTC_REDUCE_ONLY"}); !errors.Is(e, ErrStandardV2WriteUnavailable) {
		t.Fatal("unapproved order lane accepted")
	}
	if _, e = v.Verify(ctx, "BTC-BI2XUSD", []string{"MARKET"}); !errors.Is(e, ErrStandardV2WriteInvalid) {
		t.Fatal("unapproved market order mode accepted")
	}
	if _, e = v.Verify(ctx, "ETH-BI2XUSD", []string{"LIMIT_GTC"}); !errors.Is(e, ErrStandardV2WriteUnavailable) {
		t.Fatal("Treasury grant reused for settlement")
	}
}
