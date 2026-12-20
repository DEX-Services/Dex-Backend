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
	const treasuryOwner = "synthetic-ordinary-browser-treasury"
	const etherCustody = "synthetic-ordinary-browser-eth-custody"
	const allocatedSymbol = "ETH-BI2XUSD"
	enableTreasury := os.Getenv("BITDX_ORDINARY_ADMIN_BROWSER_TREASURY") == "1"
	walletUsers := []string{owner, "synthetic-ordinary-browser-counterparty"}
	if enableTreasury {
		walletUsers = append(walletUsers, treasuryOwner, etherCustody)
		if err = repo.NewLedgerRepo(p).CreditBalanceMarketIdempotent(ctx, treasuryOwner, "FUTURES", "BI2XUSD", "50000001", treasuryOwner); err != nil {
			t.Fatal(err)
		}
		if _, err = p.Exec(ctx, `UPDATE public.users SET wallet_type=$2 WHERE id=$1`, treasuryOwner, repo.OrdinaryTreasuryWalletRole); err != nil {
			t.Fatal(err)
		}
		if _, err = p.Exec(ctx, `INSERT INTO public.users(id,wallet_address,wallet_type) VALUES($1,$1,$2)`, etherCustody, repo.OrdinaryCustodyWalletRole); err != nil {
			t.Fatal(err)
		}
		if _, err = p.Exec(ctx, `INSERT INTO public.user_balances(user_id,market_type) VALUES($1,'FUTURES')`, etherCustody); err != nil {
			t.Fatal(err)
		}
	}
	store, err := repo.NewFuturesV2Store(ctx, p, walletUsers)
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
	if enableTreasury {
		allocator, e := repo.NewIsolatedOrdinaryTreasuryAllocator(store, treasuryOwner,
			[]repo.OrdinaryTreasuryGrant{{Symbol: allocatedSymbol, CustodyOwner: etherCustody, MaxRaw: 40_000_000}})
		if e != nil {
			t.Fatal(e)
		}
		if e = RegisterIsolatedLabFuturesV2OrdinaryTreasury(mux, &Server{JWT: jwt}, repo.NewAdminRepo(p), origin, allocator); e != nil {
			t.Fatal(e)
		}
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
	info := map[string]string{"apiOrigin": srv.URL, "appOrigin": origin,
		"adminToken": tokenFor(t, jwt, "admin", "admin"), "walletToken": tokenFor(t, jwt, "synthetic-wallet", "wallet")}
	if enableTreasury {
		info["symbol"], info["amount"] = allocatedSymbol, "20.000001"
	}
	err = json.NewEncoder(f).Encode(info)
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
			if enableTreasury {
				check, stop := context.WithTimeout(context.Background(), 5*time.Second)
				defer stop()
				var source, custody, locked, count, amount int64
				e = p.QueryRow(check, `SELECT
				 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id=$1 AND market_type='FUTURES'),
				 (SELECT "BI2XUSD" FROM public.user_balances WHERE user_id=$2 AND market_type='FUTURES'),
				 (SELECT "BI2XUSD_locked" FROM public.user_balances WHERE user_id=$2 AND market_type='FUTURES'),
				 (SELECT count(*) FROM public.futures_v2_ordinary_treasury_allocations),
				 (SELECT amount_raw FROM public.futures_v2_ordinary_treasury_allocations WHERE symbol=$3)`,
					treasuryOwner, etherCustody, allocatedSymbol).Scan(&source, &custody, &locked, &count, &amount)
				if e != nil || source != 30_000_000 || custody != 20_000_001 || locked != 20_000_001 || count != 1 || amount != 20_000_001 {
					t.Fatalf("synthetic Treasury reconciliation: source=%d custody=%d lock=%d receipts=%d amount=%d queryErr=%v", source, custody, locked, count, amount, e)
				}
				t.Log("Browser Treasury reconciled expected synthetic source, custody hold, and one receipt")
			}
			return
		}
	}
}
