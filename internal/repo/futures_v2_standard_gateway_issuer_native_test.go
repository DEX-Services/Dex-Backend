//go:build darwin || linux

package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeCanonicalFuturesV2GatewayIssuer(t *testing.T) {
	if os.Getenv("BITDX_NATIVE_STANDARD_GATEWAY_ISSUER") != "1" {
		t.Skip("owned disposable gateway fixture only")
	}
	dsn, reserve, ownerDSN := os.Getenv("DEX_CANONICAL_GATEWAY_DSN"), os.Getenv("DEX_CANONICAL_GATEWAY_RESERVE_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_OWNER_DSN")
	dir := os.Getenv("DEX_CANONICAL_TREASURY_TEST_DIR")
	o, oe := pgxpool.ParseConfig(ownerDSN)
	f, fe := os.Lstat(dir)
	root, re := filepath.EvalSymlinks(dir)
	const db = "bitdx_canonical_treasury_fixture"
	if oe != nil || fe != nil || re != nil || !f.IsDir() || f.Mode().Perm() != 0700 ||
		(filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") || !strings.HasPrefix(filepath.Base(root), "bitdx-canonical-treasury-native-") ||
		o.ConnConfig.Host != dir || o.ConnConfig.User != "bitdx_fixture_owner" || o.ConnConfig.Database != db ||
		o.ConnConfig.TLSConfig != nil || len(o.ConnConfig.Fallbacks) != 0 {
		t.Fatal("not owned disposable issuer fixture")
	}
	for _, c := range []struct{ dsn, role string }{{dsn, StandardV2GatewayIssuerRole}, {reserve, StandardV2OwnedRole}} {
		config, e := pgxpool.ParseConfig(c.dsn)
		if e != nil || config.ConnConfig.Host != "127.0.0.1" || config.ConnConfig.User != c.role ||
			config.ConnConfig.Database != db || config.ConnConfig.Port != o.ConnConfig.Port ||
			config.ConnConfig.TLSConfig == nil || config.ConnConfig.TLSConfig.InsecureSkipVerify || len(config.ConnConfig.Fallbacks) != 0 {
			t.Fatal("not the scoped loopback TLS role fixture")
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 32*time.Second)
	defer cancel()
	admin, e := pgxpool.NewWithConfig(ctx, o)
	if e != nil {
		t.Fatal(e)
	}
	defer admin.Close()
	var data string
	if admin.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&data) != nil {
		t.Fatal("issuer fixture unverified")
	}
	real, e := filepath.EvalSymlinks(data)
	if e != nil || real != filepath.Join(root, "data") {
		t.Fatal("not the fixture PostgreSQL data")
	}
	const symbol, release, issuer, keyref = "BTC-BI2XUSD", "canonical-fixture-release", "fixture-independent-issuer", "fixture-pinned-crypto-key"
	const releaseEpoch, writerEpoch, issuerEpoch = 11, 14, 1
	scope := StandardV2WriteScope{ReleaseRef: release, Epoch: releaseEpoch, SymbolsCSV: symbol}
	key := sha256.Sum256([]byte("disposable-native-gateway-issuer-key"))
	start := func(key []byte) *StandardV2GatewayIssuer {
		t.Helper()
		g, e := NewStandardV2GatewayIssuer(ctx, dsn, scope, issuer, keyref, issuerEpoch, key)
		if e != nil {
			t.Fatal(e)
		}
		if e = g.Check(ctx); e != nil {
			g.Close()
			t.Fatal(e)
		}
		t.Cleanup(g.Close)
		return g
	}
	g := start(key[:])
	stage := func(id, account string, qty int64, duration string, alternateVerifier ...string) StandardV2GatewayIssueRequest {
		t.Helper()
		consent := sha256.Sum256([]byte("fixture-independent-verified-account-consent-" + id))
		cid := id + "-cid"
		verifier := "fixture-consent-signer"
		if len(alternateVerifier) > 0 {
			verifier = alternateVerifier[0]
		}
		if _, e := admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_gateway_verified_intents_v1
		(intent_id,release_ref,release_epoch,symbol,checkpoint_ref,account_id,client_order_id,consent_digest,consent_verifier_ref,
		 account_auth_evidence,policy_evidence,policy_id,order_mode,margin_mode,side,qty_raw,limit_raw,ceiling_raw,leverage,max_leverage,
		 maker_rate,taker_rate,reserve_rate,maintenance_rate,verified_at,consent_expires_at)
		 VALUES($1,$2,11,$3,'fixture-owned-checkpoint',$4,$5,$6,$9,'fixture-account-proof',
		  'fixture-policy-version','ordinary-approved-5x','LIMIT_GTC','ISOLATED','LONG',$7,10000000000,10000000000,5,50,45000,45000,
		  2000000,500000,statement_timestamp(),statement_timestamp()+$8::interval)`, id, release, symbol, account, cid, consent[:], qty, duration, verifier); e != nil {
			t.Fatal(e)
		}
		return StandardV2GatewayIssueRequest{Symbol: symbol, IntentID: id, Account: account, ClientID: cid, ConsentDigest: hex.EncodeToString(consent[:])}
	}
	check := func(g *StandardV2GatewayIssuer, in StandardV2GatewayIssueRequest, want error) StandardV2GatewayIssuedTicket {
		t.Helper()
		got, e := g.Issue(ctx, in)
		if !errors.Is(e, want) {
			t.Fatalf("issue result for %s: got %v want %v", in.IntentID, e, want)
		}
		if want != nil && (got.GatewayTicket != "" || got.ApprovalID != "") {
			t.Fatal("denied request released a gateway ticket")
		}
		return got
	}
	good := stage("issuer-owned-happy", "owned-maker-a", 100000000, "1 minute")
	foreign, unknown, wrongDigest := good, good, good
	foreign.Account = "owned-maker-b"
	unknown.IntentID = "issuer-unknown"
	h := sha256.Sum256([]byte("wrong-consent"))
	wrongDigest.ConsentDigest = hex.EncodeToString(h[:])
	check(g, foreign, ErrStandardV2WriteConflict)
	check(g, unknown, ErrStandardV2WriteConflict)
	check(g, wrongDigest, ErrStandardV2WriteConflict)
	check(g, stage("issuer-wrong-verifier", "owned-maker-b", 100000000, "1 minute", "fixture-unknown-verifier"), ErrStandardV2WriteConflict)
	check(g, stage("issuer-over-limit", "owned-maker-b", 200000000, "1 minute"), ErrStandardV2WriteConflict)

	first := check(g, good, nil)
	var command w.Command
	if first.Replayed || first.IssuerEpoch != issuerEpoch || first.GatewayTicket == "" ||
		time.Until(first.ExpiresAt) > 45*time.Second || !ownedCanonical(first.Command, &command) ||
		command.RiskRaw != 20000000 || command.FeeRaw != 2000000 || command.OpeningRaw != 45000 {
		t.Fatal("issuer did not return exact canonical fee-bearing approved command")
	}
	check(start(h[:]), good, ErrStandardV2WriteConflict)
	replay := check(start(key[:]), good, nil)
	if !replay.Replayed || replay.GatewayTicket != first.GatewayTicket || replay.ApprovalID != first.ApprovalID ||
		replay.CommandDigest != first.CommandDigest || !replay.ExpiresAt.Equal(first.ExpiresAt) || !bytes.Equal(replay.Command, first.Command) {
		t.Fatal("fresh issuer connection did not reproduce the same ticket and approval")
	}
	var approvals, reservations int
	if e := admin.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_gateway_issues_v1),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1)`).Scan(&approvals, &reservations); e != nil || approvals != 1 || reservations != 0 {
		t.Fatalf("issuer touched trade custody or duplicated approval: %d/%d %v", approvals, reservations, e)
	}
	v2, e := NewStandardV2OwnedAuthorityClient(ctx, reserve, scope)
	if e != nil {
		t.Fatal(e)
	}
	defer v2.Close()
	walletID := StandardV2WriteIdentity{Symbol: symbol, ReleaseRef: release, ReleaseEpoch: releaseEpoch, Generation: writerEpoch,
		WriterID: "wallet-fixture-writer", OrderMode: "LIMIT_GTC", LeaseToken: "fixture-current-owned-writer-token"}
	ownReq := func(in StandardV2GatewayIssueRequest, x StandardV2GatewayIssuedTicket) StandardV2OwnedRequest {
		return StandardV2OwnedRequest{Operation: "admit", Symbol: symbol, ApprovalID: x.ApprovalID, OrderID: x.OrderID,
			Account: in.Account, ClientID: in.ClientID, Payload: x.Command}
	}
	result, e := v2.Dispatch(ctx, walletID, ownReq(good, first), first.GatewayTicket)
	if e != nil || result.Receipt == nil || result.Receipt.CommandDigest != first.CommandDigest || result.Receipt.Replayed {
		t.Fatal("canonical owned wallet did not accept the independently issued ticket", e)
	}
	seal := StandardV2OwnedRequest{Operation: "seal", Symbol: symbol, OrderID: first.OrderID, Account: good.Account, ClientID: good.ClientID, Version: 1}
	if result, e := v2.Dispatch(ctx, walletID, seal, ""); e != nil || result.Outcome != "RESTING" {
		t.Fatal("approved native order did not seal", e)
	}
	revoked := stage("issuer-revoked", "owned-maker-b", 100000000, "1 minute")
	pending := check(g, revoked, nil)
	if _, e := admin.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_gateway_verified_intents_v1
	  SET revoked_at=clock_timestamp(),revoke_ref='fixture-explicit-revocation' WHERE intent_id=$1`, revoked.IntentID); e != nil {
		t.Fatal(e)
	}
	check(g, revoked, ErrStandardV2WriteConflict)
	if _, e = v2.Dispatch(ctx, walletID, ownReq(revoked, pending), pending.GatewayTicket); !errors.Is(e, ErrStandardV2WriteUnavailable) {
		t.Fatal("revoked exact issued ticket did not roll back native custody", e)
	}
	if _, e = admin.Exec(ctx, `CREATE FUNCTION public.native_fixture_expire_gateway() RETURNS trigger LANGUAGE plpgsql AS $$
	 BEGIN IF NEW.intent_id='issuer-expired-at-commit' THEN PERFORM pg_sleep(2.4); END IF; RETURN NULL; END $$;
	 CREATE CONSTRAINT TRIGGER a_native_fixture_expire_gateway AFTER INSERT ON bitdx_v2_authority.ordinary_gateway_issues_v1
	 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.native_fixture_expire_gateway()`); e != nil {
		t.Fatal(e)
	}
	expiring := stage("issuer-expired-at-commit", "owned-maker-b", 100000000, "2 seconds")
	check(g, expiring, ErrStandardV2WriteUnavailable)
	if e := admin.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_gateway_issues_v1),
	 (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1)`).Scan(&approvals, &reservations); e != nil || approvals != 2 || reservations != 1 {
		t.Fatalf("expired/revoked operation left financial or approval artifacts: %d/%d %v", approvals, reservations, e)
	}
	if _, e = admin.Exec(ctx, `REVOKE EXECUTE ON FUNCTION bitdx_v2_authority.issue_ordinary_gateway_ticket_v1(
	 text,bigint,text,text,text,bigint,text,text,text,bytea,bytea) FROM bitdx_futures_v2_gateway_issuer`); e != nil {
		t.Fatal(e)
	}
	check(g, good, ErrStandardV2WriteUnavailable)
	t.Log("native exact consent and caps, idempotent ticket, canonical wallet handoff, revoked consent/role, and commit expiry passed")
}
