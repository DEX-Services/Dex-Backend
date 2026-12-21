//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func nativeOpeningResolverEndpoint(t *testing.T, admin *pgxpool.Pool, g StandardV2SettlementEndpointGrant) http.Handler {
	t.Helper()
	dsn := os.Getenv("DEX_CANONICAL_OPENING_RESOLVER_DSN")
	cfg, e := pgxpool.ParseConfig(dsn)
	if e != nil || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Port != admin.Config().ConnConfig.Port ||
		cfg.ConnConfig.Database != admin.Config().ConnConfig.Database || cfg.ConnConfig.User != repo.StandardV2OpeningResolverRole ||
		cfg.ConnConfig.TLSConfig == nil || cfg.ConnConfig.TLSConfig.InsecureSkipVerify || len(cfg.ConnConfig.Fallbacks) != 0 {
		t.Fatal("not the disposable exact resolver database scope")
	}
	res, e := repo.NewStandardV2OpeningResolver(context.Background(), dsn, repo.StandardV2WriteScope{
		ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract,
	})
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(res.Close)
	if e = res.Check(context.Background()); e != nil {
		t.Fatal("resolver only role/procedure check", e)
	}
	h, e := NewStandardV2OpeningResolverEndpoint([]StandardV2SettlementEndpointGrant{g}, res.Resolve)
	if e != nil {
		t.Fatal(e)
	}
	return h
}

func nativeCheckOpeningResolver(t *testing.T, ctx context.Context, admin *pgxpool.Pool, srv *httptest.Server,
	cl *http.Client, other *httptest.Server, otherClient *http.Client, maker repo.StandardV2OwnedRequest, ticket, writer, token string, generation int, before bool) {
	t.Helper()
	var c w.Command
	if json.Unmarshal(maker.Payload, &c) != nil {
		t.Fatal("missing exact synthetic gateway intent")
	}
	digest := sha256.Sum256(maker.Payload)
	input := repo.StandardV2OpeningResolveRequest{Symbol: maker.Symbol, Account: maker.Account, ClientID: maker.ClientID,
		Side: c.Side, LimitPriceRaw: c.LimitPriceRaw, QtyRaw: c.QtyRaw, Leverage: c.Leverage}
	use := func(s *httptest.Server, h *http.Client, in repo.StandardV2OpeningResolveRequest, tok, lease string, expect int, override ...string) repo.StandardV2OpeningResolveReply {
		t.Helper()
		var got repo.StandardV2OpeningResolveReply
		buf, _ := json.Marshal(in)
		r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+StandardFuturesV2OpeningResolvePath, bytes.NewReader(buf))
		if e != nil {
			t.Fatal(e)
		}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-BitDx-Writer", writer)
		r.Header.Set("X-BitDx-Writer-Epoch", strconv.Itoa(generation))
		r.Header.Set("X-BitDx-Lease-Token", lease)
		if len(override) == 2 {
			r.Header.Set(override[0], override[1])
		}
		if tok != "" {
			r.Header.Set("X-BitDx-Gateway-Ticket", tok)
		}
		resp, e := h.Do(r)
		if e != nil {
			t.Fatal(e)
		}
		defer resp.Body.Close()
		raw, _ := io.ReadAll(io.LimitReader(resp.Body, 16384))
		if resp.StatusCode != expect || bytes.Contains(raw, []byte(ticket)) {
			t.Fatalf("resolver status %d want %d: %s", resp.StatusCode, expect, raw)
		}
		if expect == 200 && json.Unmarshal(raw, &got) != nil {
			t.Fatal("unreadable resolver reply")
		}
		return got
	}
	got := use(srv, cl, input, ticket, token, 200)
	if got.Symbol != input.Symbol || got.Account != input.Account || got.ClientID != input.ClientID ||
		got.ReleaseRef != "canonical-fixture-release" || got.ReleaseEpoch != 11 || got.ApprovalID != maker.ApprovalID ||
		got.OrderID != maker.OrderID || got.CommandDigest != hex.EncodeToString(digest[:]) || !bytes.Equal(got.Command, maker.Payload) {
		t.Fatal("resolver returned noncanonical or unbound proof")
	}
	if !before {
		if _, e := admin.Exec(ctx, "UPDATE bitdx_v2_authority.ordinary_gateway_verified_intents_v1 SET revoked_at=clock_timestamp(),revoke_ref='fixture-revoked' WHERE account_id=$1 AND client_order_id=$2", maker.Account, maker.ClientID); e != nil {
			t.Fatal(e)
		}
		use(srv, cl, input, ticket, token, 409)
		t.Log("resolver rejects terminal consent revocation under still-current writer")
		return
	}
	use(other, otherClient, input, ticket, token, 403)
	use(srv, cl, input, ticket, token, 401, "Authorization", "Bearer untrusted")
	use(srv, cl, input, "", token, 401)
	use(srv, cl, input, strings.Repeat("x", 43), token, 409)
	use(srv, cl, input, ticket, strings.Repeat("z", 43), 409)
	for _, change := range []func(*repo.StandardV2OpeningResolveRequest){
		func(r *repo.StandardV2OpeningResolveRequest) { r.Account = "another-fixture-owner" },
		func(r *repo.StandardV2OpeningResolveRequest) { r.ClientID = "some-other-client" },
		func(r *repo.StandardV2OpeningResolveRequest) { r.QtyRaw++ },
		func(r *repo.StandardV2OpeningResolveRequest) { r.LimitPriceRaw++ },
		func(r *repo.StandardV2OpeningResolveRequest) { r.Leverage++ },
		func(r *repo.StandardV2OpeningResolveRequest) { r.Side = "SHORT" },
	} {
		q := input
		change(&q)
		use(srv, cl, q, ticket, token, 409)
	}
	if _, e := admin.Exec(ctx, "GRANT SELECT ON bitdx_v2_authority.ordinary_gateway_issues_v1 TO bitdx_futures_v2_opening_resolver"); e != nil {
		t.Fatal(e)
	}
	use(srv, cl, input, ticket, token, 503)
	if _, e := admin.Exec(ctx, "REVOKE SELECT ON bitdx_v2_authority.ordinary_gateway_issues_v1 FROM bitdx_futures_v2_opening_resolver"); e != nil {
		t.Fatal(e)
	}
	got = use(srv, cl, input, ticket, token, 200)
	var writes int
	if e := admin.QueryRow(ctx, "SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1)+(SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1)").Scan(&writes); e != nil || writes != 0 {
		t.Fatal("read-only opening resolver moved custody", writes, e)
	}
	t.Log("verified signed opening ticket read-only over private mTLS before separate admission; wrong exact terms and broad DB role rejected, no custody changes")
}
