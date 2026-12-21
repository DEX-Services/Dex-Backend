//go:build darwin || linux

package api

import (
	"context"
	"net/http"
	"os"
	"testing"

	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func nativeOwnedCancelAuthorityEndpoint(t *testing.T, admin *pgxpool.Pool, g StandardV2SettlementEndpointGrant, execute bool) http.Handler {
	t.Helper()
	role, key := repo.StandardV2OwnedCancelResolverRole, "DEX_CANONICAL_CANCEL_RESOLVER_DSN"
	if execute {
		role, key = repo.StandardV2OwnedCancelExecutorRole, "DEX_CANONICAL_CANCEL_EXECUTOR_DSN"
	}
	dsn := os.Getenv(key)
	cfg, e := pgxpool.ParseConfig(dsn)
	if e != nil || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Port != admin.Config().ConnConfig.Port ||
		cfg.ConnConfig.Database != admin.Config().ConnConfig.Database || cfg.ConnConfig.User != role ||
		cfg.ConnConfig.TLSConfig == nil || cfg.ConnConfig.TLSConfig.InsecureSkipVerify || len(cfg.ConnConfig.Fallbacks) != 0 {
		t.Fatal("not the disposable exact owned cancellation DB scope")
	}
	a, e := repo.NewStandardV2OwnedCancelAuthority(context.Background(), dsn, repo.StandardV2WriteScope{
		ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract,
	}, execute)
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(a.Close)
	if e = a.Check(context.Background()); e != nil {
		t.Fatal("owned cancellation native least-privilege role startup", e)
	}
	h, e := NewStandardV2OwnedCancelEndpoint([]StandardV2SettlementEndpointGrant{g}, execute, a.Apply)
	if e != nil {
		t.Fatal(e)
	}
	return h
}
