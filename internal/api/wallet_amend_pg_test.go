package api

import (
	"context"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/models"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestAmendWalletPostgresExactDelta(t *testing.T) {
	dsn := os.Getenv("BITDX_AMEND_LOCAL_PG")
	if dsn == "" {
		t.Skip("requires isolated loopback PostgreSQL fixture")
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		t.Fatal("invalid local fixture DSN")
	}
	if cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Database != "amend_fixture" {
		t.Fatal("refusing any database except the isolated loopback amend fixture")
	}
	cfg.MaxConns = 1
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	p, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	schema := fmt.Sprintf("wallet_amend_%d", time.Now().UnixNano())
	if _, err = p.Exec(ctx, "CREATE SCHEMA "+schema+"; SET search_path TO "+schema); err != nil {
		t.Fatal(err)
	}
	defer p.Exec(context.Background(), "DROP SCHEMA "+schema+" CASCADE")
	ddl := `CREATE TABLE users(id text primary key,wallet_address text,wallet_type text);
        CREATE TABLE user_balances(user_id text,market_type text,"BI2X" numeric NOT NULL DEFAULT 0,"BI2X_locked" numeric NOT NULL DEFAULT 0,
            updated_at timestamptz, PRIMARY KEY(user_id,market_type));
        CREATE TABLE ledger_entries(user_id text,token text,kind text,status text,amount numeric);
        CREATE TABLE internal_idempotency_keys(endpoint text,key text,request text,PRIMARY KEY(endpoint,key));
        INSERT INTO users VALUES ('owner','local','testing');
        INSERT INTO user_balances(user_id,market_type,"BI2X","BI2X_locked") VALUES ('owner','SPOT',10000,4000),('owner','FUTURES',10000,9000);`
	if _, err = p.Exec(ctx, ddl); err != nil {
		t.Fatal(err)
	}
	if _, err = p.Exec(ctx, `INSERT INTO ledger_entries VALUES ('owner','BI2X',$1,$2,2000)`, models.LedgerKindWithdrawalRequest, models.LedgerStatusPending); err != nil {
		t.Fatal(err)
	}
	srv := WalletServer{Server: &Server{Log: slog.Default()}, Ledger: repo.NewLedgerRepo(p), EngineSecret: "only-a-local-fixture"}
	do := func(expected, delta, key string, want int) string {
		t.Helper()
		r := httptest.NewRequest(http.MethodPost, "/internal/balance/amend-reservation", strings.NewReader(
			fmt.Sprintf(`{"userId":"owner","asset":"BI2X","expectedLocked":"%s","delta":"%s"}`, expected, delta)))
		r.Header.Set("X-Engine-Secret", "only-a-local-fixture")
		r.Header.Set("Idempotency-Key", key)
		w := httptest.NewRecorder()
		srv.InternalAmendSpotReservation(w, r)
		if w.Code != want {
			t.Fatalf("status=%d, want %d: %s", w.Code, want, w.Body.String())
		}
		return w.Body.String()
	}
	amount := func(expectedSpot string) {
		t.Helper()
		var spot, future string
		if err := p.QueryRow(ctx, `SELECT "BI2X_locked"::text FROM user_balances WHERE user_id='owner' AND market_type='SPOT'`).Scan(&spot); err != nil {
			t.Fatal(err)
		}
		if err := p.QueryRow(ctx, `SELECT "BI2X_locked"::text FROM user_balances WHERE user_id='owner' AND market_type='FUTURES'`).Scan(&future); err != nil {
			t.Fatal(err)
		}
		if spot != expectedSpot || future != "9000" {
			t.Fatalf("locks: spot=%s want %s; futures=%s want 9000", spot, expectedSpot, future)
		}
	}
	if got := do("4000", "5000", "too-much", 409); !strings.Contains(got, "spot_amend_funds") {
		t.Fatal(got)
	}
	amount("4000")
	if got := do("3000", "-2000", "stale", 409); !strings.Contains(got, "spot_amend_mismatch") {
		t.Fatal(got)
	}
	if got := do("4000", "-5000", "underflow", 409); !strings.Contains(got, "spot_amend_mismatch") {
		t.Fatal(got)
	}
	amount("4000")
	do("4000", "3000", "grow", 200)
	do("4000", "3000", "grow", 200)
	amount("7000")
	do("7000", "-2500", "shrink", 200)
	do("7000", "-2500", "shrink", 200)
	amount("4500")
}
