//go:build bitdx_isolated_lab

package api

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/db"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

// A test-binary-only bridge for the isolated frontend browser test. The
// credentials and fixture state are synthetic, private and short-lived.
func TestIsolatedOrdinaryClearingAdminBrowserFixture(t *testing.T) {
	if os.Getenv("BITDX_ORDINARY_ADMIN_BROWSER_RUN") != "1" {
		t.Skip("explicit local browser run only")
	}
	dsn, origin := os.Getenv("DEX_FUTURES_V2_LAB_PG_URL"), os.Getenv("BITDX_ORDINARY_ADMIN_BROWSER_ORIGIN")
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil || repo.ValidateFuturesV2LabDBConfig(cfg.ConnConfig) != nil || !localLabOrigin(origin) {
		t.Fatal("requires verified isolated PostgreSQL and local browser origin")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	p, err := db.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	if err = repo.ValidateFuturesV2LabPool(ctx, p); err != nil {
		t.Fatal(err)
	}
	const owner = "synthetic-ordinary-browser-prefund"
	if err = repo.NewLedgerRepo(p).CreditBalanceMarketIdempotent(ctx, owner, "FUTURES", "BI2XUSD", "50000001", owner); err != nil {
		t.Fatal(err)
	}
	store, err := repo.NewFuturesV2Store(ctx, p, []string{owner, "synthetic-ordinary-browser-counterparty"})
	if err != nil {
		t.Fatal(err)
	}
	if err = store.AllocateOrdinaryClearingWithSurplusLiability(ctx, "BTC-BI2XUSD", owner, owner+"-source", 40_000_001); err != nil {
		t.Fatal(err)
	}
	var key [32]byte
	if _, err = rand.Read(key[:]); err != nil {
		t.Fatal(err)
	}
	jwt := auth.NewJWTIssuer(hex.EncodeToString(key[:]), 4*time.Minute)
	mux := http.NewServeMux()
	if err = RegisterIsolatedLabFuturesV2OrdinaryClearingAdmin(mux, &Server{JWT: jwt}, repo.NewAdminRepo(p), origin,
		[]string{"BTC-BI2XUSD", "ETH-BI2XUSD", "AVAX-BI2XUSD", "LINK-BI2XUSD", "SOL-BI2XUSD", "DOGE-BI2XUSD", "TAO-BI2XUSD", "ADA-BI2XUSD", "XRP-BI2XUSD", "BI2X-BI2XUSD"}, store); err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(mux)
	defer srv.Close()
	dir := cfg.ConnConfig.Host
	fixture := filepath.Join(dir, "ordinary-admin-browser.json")
	pending := filepath.Join(dir, "ordinary-admin-browser.tmp")
	done := filepath.Join(dir, "ordinary-admin-browser-done")
	for _, name := range []string{fixture, pending, done} {
		if _, err = os.Lstat(name); !os.IsNotExist(err) {
			t.Fatal("browser handoff names are already in use")
		}
	}
	f, err := os.OpenFile(pending, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		t.Fatal("cannot prepare private browser handoff")
	}
	defer os.Remove(pending)
	err = json.NewEncoder(f).Encode(map[string]string{"apiOrigin": srv.URL, "appOrigin": origin,
		"adminToken": tokenFor(t, jwt, "admin", "admin"), "walletToken": tokenFor(t, jwt, "synthetic-wallet", "wallet")})
	closeErr := f.Close()
	if err != nil || closeErr != nil || os.Rename(pending, fixture) != nil {
		t.Fatal("cannot publish private browser handoff")
	}
	defer os.Remove(fixture)
	t.Logf("Private browser fixture ready at %s", fixture)
	timer := time.NewTimer(150 * time.Second)
	defer timer.Stop()
	ticker := time.NewTicker(125 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-timer.C:
			t.Fatal("isolated browser did not confirm completion")
		case <-ticker.C:
			info, e := os.Lstat(done)
			if os.IsNotExist(e) {
				continue
			}
			if e != nil || !info.Mode().IsRegular() || info.Size() > 16 {
				t.Fatal("invalid browser result marker")
			}
			result, e := os.ReadFile(done)
			if e != nil || strings.TrimSpace(string(result)) != "PASS" {
				t.Fatal("isolated browser assertions failed")
			}
			return
		}
	}
}
