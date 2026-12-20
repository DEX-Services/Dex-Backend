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

// Isolated process bridge for the engine integration suite. It cannot run
// without the private disposable PostgreSQL guard and an explicit test signal.
func TestIsolatedLabFuturesV2ActivateManifestSubprocess(t *testing.T) {
	if os.Getenv("BITDX_V2_RELEASE_ACTIVATION_TEST") != "1" {
		t.Skip("explicit synthetic release activation fixture")
	}
	cfg, e := pgxpool.ParseConfig(os.Getenv("BITDX_V2_WALLET_DSN"))
	if e != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil {
		t.Fatal("disposable release fixture required")
	}
	ctx, stop := context.WithTimeout(context.Background(), 15*time.Second)
	defer stop()
	pool, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		t.Fatal("open disposable release fixture")
	}
	defer pool.Close()
	if e = repo.ValidateFuturesV2LabPool(ctx, pool); e != nil {
		t.Fatal("disposable PostgreSQL identity check failed")
	}
	result, e := repo.ActivateFuturesV2ReleaseRehearsal(ctx, pool, repo.FuturesV2ReleasePlan{
		Enabled: true, Mode: "ISOLATED_LIMIT", ManifestID: os.Getenv("BITDX_V2_RELEASE_MANIFEST_TEST"), Symbol: os.Getenv("BITDX_V2_RELEASE_SYMBOL_TEST"),
		PolicyID: os.Getenv("BITDX_V2_RELEASE_POLICY_TEST"), Operator: "isolated-fixture-operator", ApprovalRef: "synthetic-test-authority-only",
		LegacyGeneration: 7, PolicyEpoch: 1, ExpiresAt: time.Now().Add(3 * time.Minute), Accounts: strings.Split(os.Getenv("BITDX_V2_WALLET_USERS"), ","),
	})
	if e != nil {
		t.Fatal(e)
	}
	if len(result.Eligible) < 4 || len(result.Grandfathered) != 1 {
		t.Fatalf("unexpected synthetic scope: %d eligible, %d grandfathered", len(result.Eligible), len(result.Grandfathered))
	}
}

func TestIsolatedLabFuturesV2DrainManifestSubprocess(t *testing.T) {
	if os.Getenv("BITDX_V2_RELEASE_ACTIVATION_TEST") != "1" {
		t.Skip("explicit synthetic drain fixture")
	}
	cfg, e := pgxpool.ParseConfig(os.Getenv("BITDX_V2_WALLET_DSN"))
	if e != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil {
		t.Fatal("disposable drain required")
	}
	ctx, stop := context.WithTimeout(context.Background(), 15*time.Second)
	defer stop()
	pool, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		t.Fatal(e)
	}
	defer pool.Close()
	if e = repo.ValidateFuturesV2LabPool(ctx, pool); e != nil {
		t.Fatal(e)
	}
	if e = repo.AdvanceFuturesV2ReleaseRehearsal(ctx, pool, os.Getenv("BITDX_V2_RELEASE_MANIFEST_TEST"), 1,
		"isolated-fixture-operator", "synthetic stop intake and drain", false, nil); e != nil {
		t.Fatal(e)
	}
}
