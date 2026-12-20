//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeStandardFuturesV2SettlementEndpoint(t *testing.T) {
	if os.Getenv("BITDX_STANDARD_SETTLEMENT_ENDPOINT_TEST") != "1" {
		t.Skip("owned native standard settlement endpoint fixture only")
	}
	dsn, owner, dir := os.Getenv("DEX_STANDARD_V2_SETTLEMENT_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_OWNER_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_TEST_DIR")
	o, e := pgxpool.ParseConfig(owner)
	c, ce := pgxpool.ParseConfig(dsn)
	fi, fe := os.Lstat(dir)
	root, e2 := filepath.EvalSymlinks(dir)
	if e != nil || ce != nil || fe != nil || e2 != nil || !fi.IsDir() || fi.Mode().Perm() != 0700 ||
		(filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") || !strings.HasPrefix(filepath.Base(root), "bitdx-ordinary-standard-read-") ||
		o.ConnConfig.Host != dir || o.ConnConfig.Database != "bitdx_standard_read_fixture" || o.ConnConfig.User != "bitdx_fixture_owner" ||
		o.ConnConfig.TLSConfig != nil || len(o.ConnConfig.Fallbacks) != 0 || c.ConnConfig.Host != "127.0.0.1" ||
		c.ConnConfig.Port != o.ConnConfig.Port || c.ConnConfig.Database != o.ConnConfig.Database ||
		c.ConnConfig.User != "bitdx_futures_v2_settlement_caller" || c.ConnConfig.TLSConfig == nil ||
		c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 {
		t.Fatal("not the owned TLS native wallet fixture")
	}
	timeout := 25 * time.Second
	if os.Getenv("BITDX_STANDARD_OWNED_WALLET_PROBE") != "" || os.Getenv("BITDX_STANDARD_PAIRED_CLOSE_PROBE") != "" {
		timeout = 70 * time.Second
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	admin, e := pgxpool.NewWithConfig(ctx, o)
	if e != nil {
		t.Fatal(e)
	}
	defer admin.Close()
	var data string
	if e = admin.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&data); e != nil {
		t.Fatal(e)
	}
	realData, e := filepath.EvalSymlinks(data)
	if e != nil || realData != filepath.Join(root, "data") {
		t.Fatal("wallet data directory is not owned by fixture")
	}
	if probe := os.Getenv("BITDX_STANDARD_PAIRED_CLOSE_PROBE"); probe != "" {
		runNativeStandardPairedCloseBook(t, ctx, admin, dsn, dir, probe)
		return
	}
	if probe := os.Getenv("BITDX_STANDARD_OWNED_WALLET_PROBE"); probe != "" {
		runNativeStandardOwnedBookWallet(t, ctx, admin, dsn, dir, probe)
		return
	}
	if probe := os.Getenv("BITDX_STANDARD_BOOK_WALLET_PROBE"); probe != "" {
		runNativeStandardBookWallet(t, ctx, admin, dsn, probe)
		return
	}
	const symbol, release, writer, clientURI = "BTC-BI2XUSD", "fixture-release-write-v1", "wallet-fixture-writer-a", "spiffe://fixture.local/wallet-fixture-writer-a"
	const lease = "synthetic-wallet-lease-a-0123456789abcdef0123456789"
	cmd := wallet.Command{Version: 2, Kind: "execute", EffectID: "fixture-api-settlement", Symbol: symbol, EvidenceID: "fixture-api-settlement-evidence"}
	body, e := json.Marshal(cmd)
	if e != nil {
		t.Fatal(e)
	}
	digest := sha256.Sum256(body)
	if _, e = admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.fixture_settlement_proofs(effect_id,evidence_id,symbol,command_sha256,raw,payer,payee)
	  VALUES($1,$2,$3,$4,20000001,'fixture-payer','fixture-payee')`, cmd.EffectID, cmd.EvidenceID, symbol, digest[:]); e != nil {
		t.Fatal(e)
	}
	fixture := newNativeSettlementInteropTLS(t, clientURI)
	clientCA, certs := fixture.ca, []tls.Certificate{fixture.writer}
	open := func(drop *atomic.Bool) (*httptest.Server, *repo.StandardV2SettlementReleaseReader, *http.Client) {
		t.Helper()
		authority, e := repo.NewStandardV2SettlementReleaseReader(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: release, Epoch: 31, SymbolsCSV: symbol})
		if e != nil {
			t.Fatal(e)
		}
		endpoint, e := NewStandardV2AuthoritativeWalletEndpoint([]StandardV2SettlementEndpointGrant{{Contract: symbol, Writer: writer, ClientURI: clientURI, ReleaseRef: release, ReleaseEpoch: 31}}, authority)
		if e != nil {
			authority.Close()
			t.Fatal(e)
		}
		srv := httptest.NewUnstartedServer(http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
			if drop == nil {
				endpoint.ServeHTTP(out, r)
				return
			}
			buffer := httptest.NewRecorder()
			endpoint.ServeHTTP(buffer, r)
			if buffer.Code == http.StatusOK && drop.CompareAndSwap(false, true) {
				h, ok := out.(http.Hijacker)
				if !ok {
					http.Error(out, "test fixture cannot drop acknowledgement", 500)
					return
				}
				conn, _, e := h.Hijack()
				if e == nil {
					_ = conn.Close()
				}
				return
			}
			for key, values := range buffer.Header() {
				for _, v := range values {
					out.Header().Add(key, v)
				}
			}
			out.WriteHeader(buffer.Code)
			_, _ = out.Write(buffer.Body.Bytes())
		}))
		srv.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: clientCA, Certificates: []tls.Certificate{fixture.server}}
		srv.StartTLS()
		tr := srv.Client().Transport.(*http.Transport).Clone()
		tr.TLSClientConfig.Certificates = []tls.Certificate{certs[0]}
		tr.TLSClientConfig.RootCAs = fixture.ca
		return srv, authority, &http.Client{Transport: tr, Timeout: 6 * time.Second}
	}
	submit := func(c *http.Client, srv *httptest.Server, wire wallet.Command, presentedLease string) (int, []byte, error) {
		t.Helper()
		jsonBody, e := json.Marshal(wire)
		if e != nil {
			t.Fatal(e)
		}
		req, e := http.NewRequestWithContext(ctx, http.MethodPost, srv.URL+StandardFuturesV2SettlementPath, bytes.NewReader(jsonBody))
		if e != nil {
			t.Fatal(e)
		}
		// Even with Idempotency-Key, never have Go replay this test
		// request implicitly after the server cuts the acknowledged reply.
		req.GetBody = nil
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Idempotency-Key", wire.EffectID)
		req.Header.Set("X-BitDx-Writer", writer)
		req.Header.Set("X-BitDx-Writer-Epoch", "7")
		req.Header.Set("X-BitDx-Lease-Token", presentedLease)
		resp, e := c.Do(req)
		if e != nil {
			return 0, nil, e
		}
		defer resp.Body.Close()
		raw, e := io.ReadAll(resp.Body)
		return resp.StatusCode, raw, e
	}
	assertLedger := func(payer, payee int64, count int) {
		t.Helper()
		var p, q int64
		var effects, audits int
		if e := admin.QueryRow(ctx, `SELECT
		  (SELECT total_raw FROM bitdx_v2_authority.fixture_settlement_wallet WHERE owner='fixture-payer'),
		  (SELECT total_raw FROM bitdx_v2_authority.fixture_settlement_wallet WHERE owner='fixture-payee'),
		  (SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_effects WHERE effect_id=$1),
		  (SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_cash_audit WHERE effect_id=$1)`, cmd.EffectID).Scan(&p, &q, &effects, &audits); e != nil || p != payer || q != payee || effects != count || audits != count {
			t.Fatalf("ledger mismatch %d/%d/%d/%d: %v", p, q, effects, audits, e)
		}
	}
	firstDropped := new(atomic.Bool)
	first, firstAuthority, firstClient := open(firstDropped)
	t.Cleanup(first.Close)
	t.Cleanup(firstAuthority.Close)
	t.Cleanup(firstClient.CloseIdleConnections)
	code, _, e := submit(firstClient, first, cmd, "synthetic-wrong-lease-000000000000000000")
	if e != nil || code != 409 {
		t.Fatalf("stale lease not rejected: %d %v", code, e)
	}
	assertLedger(80_000_000, 20_000_000, 0)
	lostStatus, lostBody, lostErr := submit(firstClient, first, cmd, lease)
	if lostErr == nil || !firstDropped.Load() {
		t.Fatalf("did not lose actual committed reply (dropped=%v): %d %s %v", firstDropped.Load(), lostStatus, lostBody, lostErr)
	}
	assertLedger(59_999_999, 40_000_001, 1)
	firstClient.CloseIdleConnections()
	first.Close()
	firstAuthority.Close()
	second, secondAuthority, secondClient := open(nil)
	defer second.Close()
	defer secondAuthority.Close()
	defer secondClient.CloseIdleConnections()
	code, reply, e := submit(secondClient, second, cmd, lease)
	var got StandardV2SettlementEndpointResult
	if e != nil || code != 200 || json.Unmarshal(reply, &got) != nil || !got.Replayed || got.WriterEpoch != 7 || got.EffectID != cmd.EffectID {
		t.Fatalf("no exact replay after endpoint/wallet connection restart: %d %v %s", code, e, reply)
	}
	if probe := os.Getenv("BITDX_STANDARD_MATCHER_INTEROP_BIN"); probe != "" {
		u, err := url.Parse(second.URL)
		if err != nil || u.Hostname() != "127.0.0.1" {
			t.Fatal("non-loopback settlement fixture")
		}
		fixture.matcherReplay(t, ctx, probe, second.URL, clientURI, symbol, writer, lease, cmd)
		assertLedger(59_999_999, 40_000_001, 1)
	}
	changed := cmd
	changed.EvidenceID = "changed-evidence"
	code, _, e = submit(secondClient, second, changed, lease)
	if e != nil || code != 409 {
		t.Fatalf("changed replay did not fail closed: %d %v", code, e)
	}
	assertLedger(59_999_999, 40_000_001, 1)
}
