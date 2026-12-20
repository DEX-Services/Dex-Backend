package repo

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestStandardOrdinaryClearingScopeAndConfig(t *testing.T) {
	scope, err := ParseOrdinaryClearingAdminScope("BTC-BI2XUSD, ETH-BI2XUSD")
	if err != nil || !reflect.DeepEqual(scope, []string{"BTC-BI2XUSD", "ETH-BI2XUSD"}) {
		t.Fatalf("scope %v %v", scope, err)
	}
	for _, s := range []string{"", "all", "BTC-USDT", "BTC-BI2XUSD,", "BTC-BI2XUSD,BTC-BI2XUSD", "BTC-BI2XUSD,bi2x-bi2xusd"} {
		if _, err = ParseOrdinaryClearingAdminScope(s); err == nil {
			t.Fatalf("unsafe scope %q accepted", s)
		}
	}
	for _, dsn := range []string{
		"", "postgres://admin@127.0.0.1/production?sslmode=disable",
		"postgres://" + ordinaryStandardRole + "@127.0.0.1/production?sslmode=require",
		"postgres://" + ordinaryStandardRole + "@127.0.0.1/bitdx_isolated_lab_fixture?sslmode=verify-full",
	} {
		p, e := NewStandardOrdinaryClearingReader(context.Background(), dsn, "BTC-BI2XUSD", "fixture-approved-standard-v1")
		if e == nil {
			p.Close()
			t.Fatalf("unsafe DSN passed validation %q", dsn)
		}
	}
}

func TestStandardOrdinaryClearingProjectionAmounts(t *testing.T) {
	ptr := func(s string) *string { return &s }
	r := OrdinaryClearingAdminSnapshot{}
	if !parseOrdinaryProjectionMoney(&r, ptr("40"), ptr("40"), ptr("10"), ptr("9223372036854775808"), ptr("9223372036854775808")) ||
		r.InitialRaw != 40 || r.SurplusRaw != 10 || r.TotalAdvancedRaw != "9223372036854775808" {
		t.Fatalf("overflow-safe parse %+v", r)
	}
	for _, bad := range [][5]string{
		{"0", "0", "0", "0", "0"}, {"40", "41", "0", "0", "0"}, {"40", "38", "10", "2", "0"},
		{"40", "38", "0", "20", "17"}, {"40", "40", "0", "01", "01"}, {"40", "40", "0", "0.0", "0"}, {"40", "40", "9223372036854775808", "0", "0"},
	} {
		if parseOrdinaryProjectionMoney(&r, ptr(bad[0]), ptr(bad[1]), ptr(bad[2]), ptr(bad[3]), ptr(bad[4])) {
			t.Fatalf("invalid projection accepted %+v", bad)
		}
	}
}

func TestNativeStandardOrdinaryClearingProjection(t *testing.T) {
	dsn := os.Getenv("DEX_ORDINARY_ADMIN_STANDARD_TEST_DSN")
	if dsn == "" {
		t.Skip("explicit TLS-authenticated disposable PostgreSQL fixture required")
	}
	cfg, e := pgxpool.ParseConfig(dsn)
	// Even this SELECT-only test refuses to point a fixture at a live
	// service or a production schema.
	if e != nil || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Database != "bitdx_standard_read_fixture" ||
		cfg.ConnConfig.TLSConfig == nil || !strings.HasPrefix(filepath.Base(os.Getenv("DEX_ORDINARY_ADMIN_STANDARD_TEST_DIR")), "bitdx-ordinary-standard-read-") {
		t.Fatal("not the authorized local fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	ok, e := NewStandardOrdinaryClearingReader(ctx, dsn, "BTC-BI2XUSD,ETH-BI2XUSD", "fixture-approved-standard-v1")
	if e != nil {
		t.Fatal(e)
	}
	defer ok.Close()
	s, e := ok.ReadOrdinaryClearingAdmin(ctx)
	if e != nil || len(s) != 2 || s[0].InitialRaw != 40_000_001 || s[0].RemainingRaw != 40_000_001 || s[0].SurplusRaw != 10_000_001 ||
		s[0].TotalAdvancedRaw != "9223372036854775808" || s[0].TotalRepaidRaw != "9223372036854775808" || s[0].LastActivityAt == nil ||
		s[1].Configured || s[1].LastActivityAt != nil {
		t.Fatalf("actual read mismatch: %+v %v", s, e)
	}
	for _, c := range []struct{ symbols, release string }{
		{"BTC-BI2XUSD", "wrong-release"}, {"DOGE-BI2XUSD", "fixture-approved-standard-v1"},
		{"TAO-BI2XUSD", "fixture-approved-standard-v1"}, {"AVAX-BI2XUSD", "fixture-approved-standard-v1"},
		{"SOL-BI2XUSD", "fixture-approved-standard-v1"}, {"LINK-BI2XUSD", "fixture-approved-standard-v1"},
		{"XRP-BI2XUSD", "fixture-approved-standard-v1"}, {"ADA-BI2XUSD", "fixture-approved-standard-v1"},
	} {
		x, e := NewStandardOrdinaryClearingReader(ctx, dsn, c.symbols, c.release)
		if e != nil {
			t.Fatal(e)
		}
		result, e := x.ReadOrdinaryClearingAdmin(ctx)
		x.Close()
		if result != nil || !errors.Is(e, ErrOrdinaryClearingAdminUnavailable) {
			t.Fatalf("unverified projection admitted: %s %+v %v", c.symbols, result, e)
		}
	}
}
