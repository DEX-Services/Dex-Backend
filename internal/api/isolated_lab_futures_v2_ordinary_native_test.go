//go:build bitdx_isolated_lab

package api

import (
	"context"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

// This trusted test binary is not a startup or HTTP path. The actual matcher
// fixture can call it against its private socket after seeding owned cash.
func TestIsolatedLabFuturesV2AllocateOrdinaryClearingSubprocess(t *testing.T) {
	if os.Getenv("BITDX_V2_ORDINARY_ALLOC_TEST") != "1" {
		t.Skip("explicit isolated ordinary-clearing subprocess only")
	}
	dsn, rawUsers := os.Getenv("BITDX_V2_WALLET_DSN"), os.Getenv("BITDX_V2_WALLET_USERS")
	symbol, owner := os.Getenv("BITDX_V2_ORDINARY_SYMBOL"), os.Getenv("BITDX_V2_ORDINARY_OWNER")
	raw := os.Getenv("BITDX_V2_ORDINARY_AMOUNT_RAW")
	amount, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || amount <= 0 || strconv.FormatInt(amount, 10) != raw || dsn == "" || rawUsers == "" || !labWindowCapSymbol.MatchString(symbol) || owner == "" {
		t.Fatal("explicit synthetic ordinary allocation required")
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil {
		t.Fatal("isolated ordinary allocation requires disposable native PostgreSQL")
	}
	ctx, stop := context.WithTimeout(context.Background(), 20*time.Second)
	defer stop()
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal("cannot open disposable ordinary allocation fixture")
	}
	defer pool.Close()
	if err = repo.ValidateFuturesV2LabPool(ctx, pool); err != nil {
		t.Fatal("isolated ordinary allocation socket identity mismatch")
	}
	store, err := repo.NewFuturesV2Store(ctx, pool, strings.Split(rawUsers, ","))
	if err != nil {
		t.Fatal("isolated ordinary allocation fixture unavailable")
	}
	if os.Getenv("BITDX_V2_WALLET_ORDINARY_HOLD_EXCESS") == "1" {
		err = store.AllocateOrdinaryClearingWithSurplusLiability(ctx, symbol, owner, "ordinary-native:"+symbol, amount)
	} else {
		err = store.AllocateOrdinaryClearing(ctx, symbol, owner, "ordinary-native:"+symbol, amount, true)
	}
	if err != nil {
		t.Fatal("prefunded ordinary allocation rejected")
	}
}
