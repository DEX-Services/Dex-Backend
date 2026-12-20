//go:build bitdx_isolated_lab

package api

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

// TestIsolatedLabFuturesV2SealNativeGapWindowSubprocess is the trusted test
// coordinator. It cannot add financial proof or set a loss. It only invokes
// the same guarded sealing logic on an already existing exact window.
func TestIsolatedLabFuturesV2SealNativeGapWindowSubprocess(t *testing.T) {
	if os.Getenv("BITDX_V2_GAP_SEAL_TEST") != "1" {
		t.Skip("explicit marked-gap native fixture required")
	}
	cfg, e := pgxpool.ParseConfig(os.Getenv("BITDX_V2_WALLET_DSN"))
	if e != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil {
		t.Fatal("disposable gap wallet required")
	}
	window, accounts := os.Getenv("BITDX_V2_GAP_WINDOW_TEST"), strings.Split(os.Getenv("BITDX_V2_WALLET_USERS"), ",")
	if window == "" || len(accounts) < 2 {
		t.Fatal("missing explicit native gap window or synthetic owners")
	}
	ctx, stop := context.WithTimeout(context.Background(), 10*time.Second)
	defer stop()
	pool, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		t.Fatal(e)
	}
	defer pool.Close()
	if e = repo.ValidateFuturesV2LabPool(ctx, pool); e != nil {
		t.Fatal(e)
	}
	wallet, e := repo.NewFuturesV2Store(ctx, pool, accounts)
	if e != nil {
		t.Fatal(e)
	}
	if e = wallet.SealWindow(ctx, window); e != nil {
		t.Fatalf("verified executed loss must seal: %v", e)
	}
}
