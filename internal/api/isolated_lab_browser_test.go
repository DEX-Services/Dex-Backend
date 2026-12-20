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
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

// TestIsolatedLabBrowserBridgeFixture optionally lets a separate browser
// process visit a real, ephemeral, loopback-only synthetic gateway. Nothing
// in this test is part of the gateway binary or a live application route.
func TestIsolatedLabBrowserBridgeFixture(t *testing.T) {
	if os.Getenv("BITDX_LAB_BROWSER_RUN") != "1" {
		t.Skip("explicit browser lab run only")
	}
	socket, key, origin := os.Getenv("BITDX_BRIDGE_TEST_SOCKET"), os.Getenv("BITDX_BRIDGE_TEST_TOKEN"), os.Getenv("BITDX_LAB_BROWSER_ORIGIN")
	if !localLabSocket(socket) || !localLabOrigin(origin) {
		t.Fatal("requires dedicated Unix socket and explicit loopback app origin")
	}
	actor := os.Getenv("BITDX_FUTURES_TEST_ACTOR")
	if actor == "" {
		actor = "wallet-1"
	}
	if actor == adminLoginID || !isolatedLabWalletID.MatchString(actor) {
		t.Fatal("invalid synthetic wallet identity")
	}
	random := make([]byte, 32)
	if _, err := rand.Read(random); err != nil {
		t.Fatal(err)
	}
	session := &Server{JWT: auth.NewJWTIssuer(hex.EncodeToString(random), 3*time.Minute)}
	mux := http.NewServeMux()
	config := IsolatedLabProfitCapConfig{origin, socket, key}
	if err := RegisterIsolatedLabFuturesPreview(mux, session, config); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	var admin string
	if os.Getenv("BITDX_LAB_BROWSER_ADMIN") == "1" {
		pg, err := pgxpool.ParseConfig(os.Getenv("DEX_ISOLATED_LAB_PG_URL"))
		if err != nil {
			t.Fatal("requires disposable Postgres admin fixture")
		}
		dir, db := pg.ConnConfig.Host, pg.ConnConfig.Database
		if dir != filepath.Dir(socket) || len(pg.ConnConfig.Fallbacks) != 0 || !strings.HasPrefix(db, "bitdx_isolated_lab_") {
			t.Fatal("refusing a non-disposable database")
		}
		dbpool, err := pgxpool.NewWithConfig(ctx, pg)
		if err != nil {
			t.Fatal("cannot open disposable database")
		}
		defer dbpool.Close()
		var actual string
		if err = dbpool.QueryRow(ctx, "SELECT current_database()").Scan(&actual); err != nil || actual != db {
			t.Fatal("unexpected disposable database")
		}
		_, err = dbpool.Exec(ctx, `CREATE TABLE IF NOT EXISTS admin_profiles(login_id text PRIMARY KEY,name text NOT NULL,email text NOT NULL,phone text NOT NULL,role text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());`)
		if err != nil {
			t.Fatal("cannot create disposable admin role fixture")
		}
		_, err = dbpool.Exec(ctx, `INSERT INTO admin_profiles(login_id,name,email,phone,role) VALUES('admin','Synthetic browser lab','','','Super Admin') ON CONFLICT(login_id) DO UPDATE SET role='Super Admin'`)
		if err != nil {
			t.Fatal("cannot seed disposable admin role fixture")
		}
		if err = RegisterIsolatedLabProfitCap(mux, session, repo.NewAdminRepo(dbpool), config); err != nil {
			t.Fatal(err)
		}
		admin = tokenFor(t, session.JWT, adminLoginID, adminLoginID)
	}
	srv := httptest.NewServer(mux)
	defer srv.Close()
	dir := filepath.Dir(socket)
	file := filepath.Join(dir, "browser-fixture.json")
	tmp := filepath.Join(dir, "browser-fixture.pending")
	done := filepath.Join(dir, "browser-done")
	for _, n := range []string{file, tmp, done} {
		if _, err := os.Lstat(n); !os.IsNotExist(err) {
			t.Fatal("stale browser fixture; use a new lab directory")
		}
	}
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		t.Fatal("cannot create private browser fixture")
	}
	defer os.Remove(tmp)
	d := map[string]string{"apiOrigin": srv.URL, "appOrigin": origin, "accountId": actor, "walletToken": tokenFor(t, session.JWT, actor, labWalletAddress)}
	if admin != "" {
		d["adminToken"] = admin
	}
	if err = json.NewEncoder(f).Encode(d); err != nil {
		_ = f.Close()
		t.Fatal("cannot write private browser fixture")
	}
	if err = f.Close(); err != nil {
		t.Fatal("cannot close private browser fixture")
	}
	if err = os.Rename(tmp, file); err != nil {
		t.Fatal("cannot atomically publish private browser fixture")
	}
	defer os.Remove(file)
	deadline := time.After(120 * time.Second)
	ticker := time.NewTicker(150 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-deadline:
			t.Fatal("browser lab run did not report completion within 120 seconds")
		case <-ticker.C:
			if i, e := os.Lstat(done); e == nil {
				if !i.Mode().IsRegular() || i.Size() > 16 {
					t.Fatal("invalid browser completion marker")
				}
				body, err := os.ReadFile(done)
				if err != nil || strings.TrimSpace(string(body)) != "PASS" {
					t.Fatal("native browser assertions failed")
				}
				return
			}
		}
	}
}
