//go:build bitdx_isolated_lab

package api

import (
	"context"
	"errors"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/db"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestIsolatedLabFuturesV2WalletSubprocess(t *testing.T) {
	if os.Getenv("BITDX_V2_WALLET_SUBPROCESS") != "1" {
		t.Skip("explicit isolated subprocess only")
	}
	dsn, dir, secret := os.Getenv("BITDX_V2_WALLET_DSN"), os.Getenv("BITDX_V2_WALLET_DIR"), os.Getenv("BITDX_V2_WALLET_SECRET")
	rawUsers := os.Getenv("BITDX_V2_WALLET_USERS")
	if dsn == "" || dir == "" || rawUsers == "" || !futuresV2Token.MatchString(secret) {
		t.Fatal("disposable configuration required")
	}
	cfg, e := pgxpool.ParseConfig(dsn)
	if e != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil {
		t.Fatal("disposable database configuration required")
	}
	dirReal, e := filepath.EvalSymlinks(dir)
	if e != nil {
		t.Fatal("invalid fixture directory")
	}
	socketDir, e := filepath.EvalSymlinks(cfg.ConnConfig.Host)
	if e != nil || dirReal != socketDir {
		t.Fatal("fixture and database socket must share one private directory")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 135*time.Second)
	defer cancel()
	verification, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		t.Fatal("cannot open verification connection")
	}
	e = repo.ValidateFuturesV2LabPool(ctx, verification)
	verification.Close()
	if e != nil {
		t.Fatal("disposable PostgreSQL identity check failed")
	}
	pool, e := db.New(ctx, dsn)
	if e != nil {
		t.Fatal("standard wallet migrations failed in disposable PostgreSQL")
	}
	defer pool.Close()
	service, e := repo.NewFuturesV2Store(ctx, pool, strings.Split(rawUsers, ","))
	if e != nil {
		t.Fatal("isolated native wallet service unavailable")
	}
	mux := http.NewServeMux()
	if e = RegisterFuturesV2Wallet(mux, service, secret); e != nil {
		t.Fatal("isolated native wallet registration failed")
	}
	if symbol := os.Getenv("BITDX_V2_WINDOW_RISK_SYMBOL"); symbol != "" {
		if e = RegisterFuturesV2WindowRisk(mux, service, secret, symbol); e != nil {
			t.Fatal("isolated window risk route registration failed")
		}
		if e = RegisterFuturesV2RestrictedWindow(mux, service, secret, symbol); e != nil {
			t.Fatal("isolated exact window route registration failed")
		}
	}
	if symbol := os.Getenv("BITDX_V2_WRITER_LEASE_SYMBOL"); symbol != "" {
		if e = service.EnableWriterLease(ctx, symbol); e != nil {
			t.Fatal("isolated writer lease scope provisioning failed")
		}
		if e = RegisterFuturesV2WriterLease(mux, service, secret, symbol); e != nil {
			t.Fatal("isolated writer lease registration failed")
		}
		if e = RegisterFuturesV2WriterPublication(mux, service, secret, symbol); e != nil {
			t.Fatal("isolated writer publication registration failed")
		}
	}
	if os.Getenv("BITDX_V2_RELEASE_REHEARSAL") == "1" {
		if e = repo.InstallFuturesV2BookRecovery(ctx, pool); e != nil {
			t.Fatal("isolated journal installation failed")
		}
		if e = repo.InstallFuturesV2ReleaseRehearsal(ctx, pool); e != nil {
			t.Fatal("isolated release manifest installation failed")
		}
		if e = RegisterFuturesV2BookRecoveryWithPageSize(mux, service, secret, 3); e != nil {
			t.Fatal("isolated recovery route registration failed")
		}
		if symbol := os.Getenv("BITDX_V2_WINDOW_RISK_SYMBOL"); symbol != "" {
			if e = RegisterFuturesV2RestrictedBookRecoveryWithPageSize(mux, service, secret, symbol, 3); e != nil {
				t.Fatal("isolated restricted cold recovery route registration failed")
			}
		}
	}
	listener, e := net.Listen("tcp4", "127.0.0.1:0")
	if e != nil {
		t.Fatal("failed to bind loopback fixture")
	}
	defer listener.Close()
	ready, tmp, done := filepath.Join(dirReal, "wallet-v2-ready"), filepath.Join(dirReal, "wallet-v2-ready.pending"), filepath.Join(dirReal, "wallet-v2-done")
	for _, p := range []string{ready, tmp, done} {
		if _, e = os.Lstat(p); !errors.Is(e, os.ErrNotExist) {
			t.Fatal("stale wallet fixture marker")
		}
	}
	srv := &http.Server{Handler: mux, ReadHeaderTimeout: 3 * time.Second, ReadTimeout: 8 * time.Second, WriteTimeout: 20 * time.Second, MaxHeaderBytes: 8192}
	defer srv.Close()
	failures := make(chan error, 1)
	go func() { failures <- srv.Serve(listener) }()
	file, e := os.OpenFile(tmp, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if e != nil {
		t.Fatal("cannot publish wallet fixture")
	}
	defer os.Remove(tmp)
	_, writeErr := file.WriteString("http://" + listener.Addr().String() + "\n")
	closeErr := file.Close()
	if writeErr != nil || closeErr != nil || os.Rename(tmp, ready) != nil {
		t.Fatal("cannot publish wallet fixture")
	}
	defer os.Remove(ready)
	check := time.NewTicker(100 * time.Millisecond)
	defer check.Stop()
	for {
		select {
		case e = <-failures:
			t.Fatalf("wallet fixture server stopped before completion: %T", e)
		case <-ctx.Done():
			t.Fatal("wallet fixture completion marker timeout")
		case <-check.C:
			info, e := os.Lstat(done)
			if errors.Is(e, os.ErrNotExist) {
				continue
			}
			if e != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0600 || info.Size() > 8 {
				t.Fatal("invalid local wallet fixture marker")
			}
			b, e := os.ReadFile(done)
			if e != nil || string(b) != "PASS\n" {
				t.Fatal("isolated wallet engine assertions failed")
			}
			return
		}
	}
}
