//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"strconv"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	nativeHandoffIssuerRef = "fixture-independent-issuer"
	nativeHandoffKeyRef    = "fixture-pinned-crypto-key"
	nativeHandoffVerifier  = "fixture-consent-signer"
)

type nativeGatewayHandoffConsent struct {
	Signer, Checkpoint, Release, Symbol, IntentID, Account, ClientID, Side, MarginMode, Mode string
	ReleaseEpoch, QtyRaw, PriceRaw, Leverage                                                 int64
	IssuedAt, ExpiresAt                                                                      time.Time
}

type nativeGatewayHandoffVerifier struct {
	admin *pgxpool.Pool
	key   ed25519.PublicKey
}

// Test-only independently pinned verifier. The issuer and matcher are never
// given its private key and cannot stage approvals themselves.
func (v nativeGatewayHandoffVerifier) stage(ctx context.Context, original, sig []byte, authenticatedAccount string) (repo.StandardV2GatewayIssueRequest, error) {
	var out repo.StandardV2GatewayIssueRequest
	invalid := errors.New("native fixture consent not verified")
	dec := json.NewDecoder(bytes.NewReader(original))
	dec.DisallowUnknownFields()
	var c nativeGatewayHandoffConsent
	if len(original) > 4096 || !ed25519.Verify(v.key, original, sig) || dec.Decode(&c) != nil || dec.Decode(new(any)) != io.EOF {
		return out, invalid
	}
	exact, _ := json.Marshal(c)
	now := time.Now()
	if !bytes.Equal(exact, original) || c.Signer != nativeHandoffVerifier || c.Checkpoint != "fixture-owned-checkpoint" ||
		c.Release != "canonical-fixture-release" || c.ReleaseEpoch != 11 || c.Symbol != "BTC-BI2XUSD" ||
		c.Account != authenticatedAccount || c.MarginMode != "ISOLATED" || c.Mode != "LIMIT_GTC" || c.PriceRaw != 10_000_000_000 ||
		c.Leverage != 5 || c.IssuedAt.After(now) || !c.ExpiresAt.After(now) || c.ExpiresAt.Sub(c.IssuedAt) > time.Minute {
		return out, invalid
	}
	maker := c.Account == "owned-maker-a" && c.ClientID == "gateway-buyer-a-0001" && c.IntentID == "fixture-gateway-maker" && c.Side == "LONG" && c.QtyRaw == 200_000_000
	taker := c.Account == "owned-taker-s" && c.ClientID == "gateway-seller-0001" && c.IntentID == "fixture-gateway-taker" && c.Side == "SHORT" && c.QtyRaw == 100_000_000
	if !maker && !taker {
		return out, invalid
	}
	// Exact signed bytes are only retained in this fixture. The standard
	// issuer gets the sealed digest and canonical approved account facts.
	h := sha256.New()
	_, _ = h.Write(original)
	_, _ = h.Write(sig)
	digest := h.Sum(nil)
	_, e := v.admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_gateway_verified_intents_v1
	 (intent_id,release_ref,release_epoch,symbol,checkpoint_ref,account_id,client_order_id,consent_digest,consent_verifier_ref,
	  account_auth_evidence,policy_evidence,policy_id,order_mode,margin_mode,side,qty_raw,limit_raw,ceiling_raw,
	  leverage,max_leverage,maker_rate,taker_rate,reserve_rate,maintenance_rate,verified_at,consent_expires_at)
	 VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,'fixture-handoff-reviewed-policy','ordinary-approved-5x',
	  $11,$12,$13,$14,$15,$15,$16,50,0,0,2000000,500000,$17,$18)`,
		c.IntentID, c.Release, c.ReleaseEpoch, c.Symbol, c.Checkpoint, c.Account, c.ClientID, digest, c.Signer,
		"synthetic-independent-owner:"+c.Account, c.Mode, c.MarginMode, c.Side, c.QtyRaw, c.PriceRaw, c.Leverage, c.IssuedAt, c.ExpiresAt)
	if e != nil {
		return out, e
	}
	return repo.StandardV2GatewayIssueRequest{Symbol: c.Symbol, IntentID: c.IntentID, Account: c.Account, ClientID: c.ClientID, ConsentDigest: hex.EncodeToString(digest)}, nil
}

func nativeGatewaySignedHandoff(t *testing.T, ctx context.Context, admin *pgxpool.Pool, owner *pgxpool.Config) (repo.StandardV2OwnedRequest, repo.StandardV2OwnedRequest, map[string]string) {
	t.Helper()
	dsn := os.Getenv("DEX_CANONICAL_GATEWAY_DSN")
	c, e := pgxpool.ParseConfig(dsn)
	if e != nil || c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.Port != owner.ConnConfig.Port ||
		c.ConnConfig.Database != owner.ConnConfig.Database || c.ConnConfig.User != repo.StandardV2GatewayIssuerRole ||
		c.ConnConfig.TLSConfig == nil || c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 {
		t.Fatal("not a disposable loopback issuer role")
	}
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	other, unapproved, e := ed25519.GenerateKey(rand.Reader)
	if e != nil || bytes.Equal(pub, other) {
		t.Fatal("independent consent test key unavailable")
	}
	v := nativeGatewayHandoffVerifier{admin: admin, key: pub}
	var issuerKey [32]byte
	if _, e = rand.Read(issuerKey[:]); e != nil {
		t.Fatal(e)
	}
	scope := repo.StandardV2WriteScope{ReleaseRef: "canonical-fixture-release", Epoch: 11, SymbolsCSV: "BTC-BI2XUSD"}
	i, e := repo.NewStandardV2GatewayIssuer(ctx, dsn, scope, nativeHandoffIssuerRef, nativeHandoffKeyRef, 1, issuerKey[:])
	if e != nil {
		t.Fatal(e)
	}
	defer i.Close()
	if e = i.Check(ctx); e != nil {
		t.Fatal(e)
	}
	issued := time.Now().UTC().Truncate(time.Microsecond)
	prepare := func(account, client, intent, side string, qty int64) (repo.StandardV2OwnedRequest, string) {
		t.Helper()
		signed := nativeGatewayHandoffConsent{Signer: nativeHandoffVerifier, Checkpoint: "fixture-owned-checkpoint", Release: scope.ReleaseRef,
			Symbol: "BTC-BI2XUSD", IntentID: intent, Account: account, ClientID: client, Side: side, MarginMode: "ISOLATED", Mode: "LIMIT_GTC",
			ReleaseEpoch: 11, QtyRaw: qty, PriceRaw: 10_000_000_000, Leverage: 5, IssuedAt: issued, ExpiresAt: issued.Add(time.Minute)}
		wire, _ := json.Marshal(signed)
		sig := ed25519.Sign(priv, wire)
		if _, e := v.stage(ctx, wire, ed25519.Sign(unapproved, wire), account); e == nil {
			t.Fatal("unapproved fixture consent signer accepted")
		}
		if _, e := v.stage(ctx, wire, sig, "outside-account"); e == nil {
			t.Fatal("signed consent borrowed for different account")
		}
		different := signed
		different.QtyRaw++
		other, _ := json.Marshal(different)
		if _, e := v.stage(ctx, other, sig, account); e == nil {
			t.Fatal("mutated signed order accepted")
		}
		req, e := v.stage(ctx, wire, sig, account)
		if e != nil {
			t.Fatal(e)
		}
		got, e := i.Issue(ctx, req)
		if e != nil || got.Replayed || got.GatewayTicket == "" || len(got.Command) == 0 {
			t.Fatal("canonical signed issuer failed", e)
		}
		replay, e := i.Issue(ctx, req)
		if e != nil || !replay.Replayed || replay.GatewayTicket != got.GatewayTicket || replay.ApprovalID != got.ApprovalID ||
			!bytes.Equal(got.Command, replay.Command) || got.CommandDigest != replay.CommandDigest {
			t.Fatal("canonical signed issue replay failed", e)
		}
		var c w.Command
		if json.Unmarshal(got.Command, &c) != nil || c.UserID != account || c.QtyRaw != qty || c.Side != side {
			t.Fatal("issuer returned changed canonical order")
		}
		return repo.StandardV2OwnedRequest{Operation: "admit", Symbol: req.Symbol, ApprovalID: got.ApprovalID, OrderID: got.OrderID, Account: req.Account,
			ClientID: req.ClientID, Payload: got.Command}, got.GatewayTicket
	}
	m, mt := prepare("owned-maker-a", "gateway-buyer-a-0001", "fixture-gateway-maker", "LONG", 200_000_000)
	s, st := prepare("owned-taker-s", "gateway-seller-0001", "fixture-gateway-taker", "SHORT", 100_000_000)
	var issues, holds int
	if e := admin.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_gateway_issues_v1),
	  (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1)`).Scan(&issues, &holds); e != nil || issues != 2 || holds != 0 {
		t.Fatalf("signed issue should not move custody: approved=%d holds=%d %v", issues, holds, e)
	}
	t.Log("independently verified synthetic signed account consent generated both exact canonical short-lived tickets, with no wallet debit before admission")
	return m, s, map[string]string{m.ApprovalID: mt, s.ApprovalID: st}
}

type nativeGatewaySignedSnapshot struct {
	Snapshot, Manifest, Signature, SignerPubKey []byte
}

// The held-lane probe starts from independently signed bytes read from the
// existing native canonical inventory, not a Book assembled from request terms.
func nativeGatewayHandoffSnapshot(t *testing.T, ctx context.Context, admin *pgxpool.Pool, g StandardV2SettlementEndpointGrant, generation int64) nativeGatewaySignedSnapshot {
	t.Helper()
	var raw string
	var forceTime, leaseEnd time.Time
	if e := admin.QueryRow(ctx, `SELECT bitdx_v2_authority.build_ordinary_recovery_snapshot_v1($1,$2,$3),clock_timestamp(),l.lease_expires_at
	  FROM bitdx_v2_authority.ordinary_hold_leases_v1 l WHERE release_ref=$1 AND release_epoch=$2 AND symbol=$3
	   AND writer_id=$4 AND generation=$5 AND active`, g.ReleaseRef, g.ReleaseEpoch, g.Contract, g.Writer, generation).
		Scan(&raw, &forceTime, &leaseEnd); e != nil {
		t.Fatal("native held-lane canonical start unavailable", e)
	}
	var view struct {
		Orders, Positions, Effects, Outbox []json.RawMessage
		CustodyReconciled                  bool
		UnresolvedEffects                  int64
	}
	if json.Unmarshal([]byte(raw), &view) != nil || view.Orders == nil || view.Positions == nil || view.Effects == nil || view.Outbox == nil ||
		len(view.Orders)+len(view.Positions)+len(view.Effects)+len(view.Outbox) != 0 || !view.CustodyReconciled || view.UnresolvedEffects != 0 {
		t.Fatal("native signed held lane expected an empty reconciled Book")
	}
	sum := sha256.Sum256([]byte(raw))
	// Recovery accepts a bounded signed checkpoint even when the underlying
	// independently approved wallet lease has a much longer lifetime.
	end := forceTime.Add(5 * time.Minute)
	if leaseEnd.Before(end) {
		end = leaseEnd
	}
	manifest := repo.RecoveryManifest{Version: 1, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch,
		Writer: g.Writer, Generation: generation, CheckpointRef: "fixture-owned-checkpoint", Sequence: 1, ApprovalRef: "fixture-held-lane-independent-recovery",
		Product: "LIMIT_GTC", Currency: "BI2XUSD", IssuedAt: forceTime.UTC(), ExpiresAt: end.UTC(), SnapshotSHA256: hex.EncodeToString(sum[:]), V1Drained: true}
	canonical, e := json.Marshal(manifest)
	if e != nil {
		t.Fatal(e)
	}
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	return nativeGatewaySignedSnapshot{[]byte(raw), canonical, ed25519.Sign(priv, canonical), pub}
}

// This callback can execute only the existing ordinary opening procedure and
// read its committed audit. It is only registered in an isolated test server.
func nativeGatewayOwnedRoute(t *testing.T, admin *pgxpool.Pool, owned http.Handler, g StandardV2SettlementEndpointGrant) http.Handler {
	t.Helper()
	settle, e := NewStandardV2SettlementEndpoint([]StandardV2SettlementEndpointGrant{g}, func(ctx context.Context, id StandardV2SettlementEndpointIdentity, c w.Command) (StandardV2SettlementEndpointResult, error) {
		var out StandardV2SettlementEndpointResult
		if c.Kind != "execute" {
			return out, w.ErrInvalid
		}
		tx, e := admin.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			return out, e
		}
		defer tx.Rollback(ctx)
		wire, e := json.Marshal(c)
		if e != nil {
			return out, e
		}
		expected := sha256.Sum256(wire)
		token := sha256.Sum256([]byte(id.LeaseToken))
		var raw []byte
		e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.apply_ordinary_opening_fill_v1($1,$2,$3,$4,$5,$6,$7,$8)`,
			id.ReleaseRef, id.ReleaseEpoch, id.Contract, id.WriterEpoch, id.Writer, c.EffectID, wire, token[:]).Scan(&raw)
		if e != nil {
			var pe *pgconn.PgError
			if errors.As(e, &pe) {
				switch pe.Code {
				case "P8701":
					return out, w.ErrConflict
				case "P8702":
					return out, w.ErrUnfunded
				case "P8703":
					return out, w.ErrInvalid
				}
			}
			return out, e
		}
		var count int
		e = tx.QueryRow(ctx, `SELECT min(o.generation),min(encode(o.command_digest,'hex')),count(*)
		 FROM bitdx_v2_authority.ordinary_opening_fill_outbox_v1 o JOIN bitdx_v2_authority.ordinary_owned_opening_preparations_v1 p USING(effect_id)
		 WHERE o.effect_id=$1 AND o.release_ref=$2 AND o.release_epoch=$3 AND o.symbol=$4 AND o.evidence_id=$5`,
			c.EffectID, id.ReleaseRef, id.ReleaseEpoch, id.Contract, c.EvidenceID).Scan(&out.WriterEpoch, &out.CommandDigest, &count)
		if e != nil || count != 1 || out.CommandDigest != hex.EncodeToString(expected[:]) || json.Unmarshal(raw, &out.Receipt) != nil {
			return StandardV2SettlementEndpointResult{}, errors.New("fixture has no exact owned wallet audit")
		}
		if e = tx.Commit(ctx); e != nil {
			return StandardV2SettlementEndpointResult{}, e
		}
		return out, nil
	})
	if e != nil {
		t.Fatal(e)
	}
	if os.Getenv("BITDX_NATIVE_OWNED_OPENING_SETTLEMENT") == "1" {
		dsn := os.Getenv("DEX_CANONICAL_OPENING_DSN")
		pg, err := pgxpool.ParseConfig(dsn)
		if err != nil || pg.ConnConfig.User != repo.StandardV2OpeningSettlementRole || pg.ConnConfig.Host != "127.0.0.1" ||
			pg.ConnConfig.Port != admin.Config().ConnConfig.Port || pg.ConnConfig.Database != admin.Config().ConnConfig.Database ||
			pg.ConnConfig.TLSConfig == nil || pg.ConnConfig.TLSConfig.InsecureSkipVerify || len(pg.ConnConfig.Fallbacks) != 0 {
			t.Fatal("not a disposable owned-opening TLS settlement role")
		}
		a, err := repo.NewStandardV2OpeningSettlementReleaseReader(context.Background(), dsn,
			repo.StandardV2WriteScope{ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract})
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(a.Close)
		settle, err = NewStandardV2AuthoritativeWalletEndpoint([]StandardV2SettlementEndpointGrant{g}, a)
		if err != nil {
			t.Fatal(err)
		}
	}
	mux := http.NewServeMux()
	mux.Handle(StandardFuturesV2SettlementPath, settle)
	mux.Handle(StandardFuturesV2OwnedPath, owned)
	if os.Getenv("BITDX_NATIVE_OWNED_CANCEL_AUTHORITY") == "1" {
		mux.Handle(StandardFuturesV2OwnedCancelResolvePath, nativeOwnedCancelAuthorityEndpoint(t, admin, g, false))
		mux.Handle(StandardFuturesV2OwnedCancelExecutePath, nativeOwnedCancelAuthorityEndpoint(t, admin, g, true))
	}

	if os.Getenv("BITDX_NATIVE_OPENING_RESOLVER_HTTP") == "1" {
		mux.Handle(StandardFuturesV2OpeningResolvePath, nativeOpeningResolverEndpoint(t, admin, g))
	}

	mux.HandleFunc("/internal/v2/futures/fixture-current-writer", func(out http.ResponseWriter, r *http.Request) {
		uri, ok := verifiedSettlementClientURI(r)
		if !ok || uri != g.ClientURI || len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("Origin")) != 0 || len(r.Header.Values("Cookie")) != 0 {
			http.Error(out, "private fixture identity required", http.StatusForbidden)
			return
		}
		if r.Method != http.MethodGet || r.URL.RawQuery != "" || r.URL.ForceQuery || r.ContentLength != 0 {
			http.Error(out, "exact fixture writer query required", http.StatusBadRequest)
			return
		}
		one := func(h string) string {
			v := r.Header.Values(h)
			if len(v) != 1 {
				return ""
			}
			return v[0]
		}
		raw := one("X-BitDx-Writer-Epoch")
		gen, er := strconv.ParseInt(raw, 10, 64)
		token := one("X-BitDx-Lease-Token")
		if er != nil || gen < 1 || strconv.FormatInt(gen, 10) != raw || one("X-BitDx-Writer") != g.Writer || !standardV2SettlementOpaque.MatchString(token) {
			http.Error(out, "invalid fixture writer claim", http.StatusBadRequest)
			return
		}
		d := sha256.Sum256([]byte(token))
		var current bool
		er = admin.QueryRow(r.Context(), `SELECT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_leases_v1
		 WHERE release_ref=$1 AND release_epoch=$2 AND symbol=$3 AND writer_id=$4 AND generation=$5 AND token_digest=$6
		  AND active AND lease_expires_at>clock_timestamp() AND approved_until>clock_timestamp())`,
			g.ReleaseRef, g.ReleaseEpoch, g.Contract, g.Writer, gen, d[:]).Scan(&current)
		if er != nil || !current {
			http.Error(out, "fixture writer not current", http.StatusConflict)
			return
		}
		out.WriteHeader(http.StatusNoContent)
	})
	return mux
}

func nativeGatewayFixtureExecute(t *testing.T, ctx context.Context, cl *http.Client, origin, writer, token string, epoch int,
	c w.Command) StandardV2SettlementEndpointResult {
	t.Helper()
	wire, e := json.Marshal(c)
	if e != nil {
		t.Fatal(e)
	}
	req, e := http.NewRequestWithContext(ctx, http.MethodPost, origin+StandardFuturesV2SettlementPath, bytes.NewReader(wire))
	if e != nil {
		t.Fatal(e)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-BitDx-Writer", writer)
	req.Header.Set("X-BitDx-Writer-Epoch", strconv.Itoa(epoch))
	req.Header.Set("X-BitDx-Lease-Token", token)
	req.Header.Set("Idempotency-Key", c.EffectID)
	res, e := cl.Do(req)
	if e != nil {
		t.Fatal(e)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		t.Fatalf("issued ticket proof never reached exact native wallet settlement: HTTP %d", res.StatusCode)
	}
	var got StandardV2SettlementEndpointResult
	digest := sha256.Sum256(wire)
	if json.NewDecoder(io.LimitReader(res.Body, 8192)).Decode(&got) != nil ||
		!exactStandardSettlementResult(got, c, int64(epoch), hex.EncodeToString(digest[:])) {
		t.Fatal("native authenticated settlement returned an invalid audit receipt")
	}
	return got
}
