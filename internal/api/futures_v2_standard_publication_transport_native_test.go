//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeCanonicalFuturesV2PublicationTransport(t *testing.T) {
	if os.Getenv("BITDX_NATIVE_STANDARD_PUBLICATION_HTTP") != "1" {
		t.Skip("disposable publication transport only")
	}
	dsn, ownerDSN, dir := os.Getenv("DEX_CANONICAL_PUBLICATION_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_OWNER_DSN"), os.Getenv("DEX_CANONICAL_TREASURY_TEST_DIR")
	c, ce := pgxpool.ParseConfig(dsn)
	o, oe := pgxpool.ParseConfig(ownerDSN)
	f, fe := os.Lstat(dir)
	root, re := filepath.EvalSymlinks(dir)
	const db = "bitdx_canonical_treasury_fixture"
	if ce != nil || oe != nil || fe != nil || re != nil || !f.IsDir() || f.Mode().Perm() != 0700 ||
		(filepath.Dir(root) != "/tmp" && filepath.Dir(root) != "/private/tmp") || !strings.HasPrefix(filepath.Base(root), "bitdx-canonical-treasury-native-") ||
		c.ConnConfig.Host != "127.0.0.1" || c.ConnConfig.User != repo.StandardV2PublicationRole || c.ConnConfig.Database != db ||
		c.ConnConfig.TLSConfig == nil || c.ConnConfig.TLSConfig.InsecureSkipVerify || len(c.ConnConfig.Fallbacks) != 0 ||
		o.ConnConfig.Host != dir || o.ConnConfig.User != "bitdx_fixture_owner" || o.ConnConfig.Database != db ||
		o.ConnConfig.TLSConfig != nil || len(o.ConnConfig.Fallbacks) != 0 || c.ConnConfig.Port != o.ConnConfig.Port {
		t.Fatal("not the publication loopback TLS fixture")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 38*time.Second)
	defer cancel()
	admin, e := pgxpool.NewWithConfig(ctx, o)
	if e != nil {
		t.Fatal("owner fixture unavailable")
	}
	defer admin.Close()
	var data string
	if admin.QueryRow(ctx, `SELECT current_setting('data_directory')`).Scan(&data) != nil {
		t.Fatal("publication fixture unverified")
	}
	real, e := filepath.EvalSymlinks(data)
	if e != nil || real != filepath.Join(root, "data") {
		t.Fatal("not the fixture PostgreSQL data")
	}
	const symbol, release, uri, dest = "BTC-BI2XUSD", "canonical-fixture-release", "spiffe://fixture.local/publication-authority", "fixture-destination-reconciler"
	const token, expiringToken, nextToken, restartToken = "fixture-publication-native-token-02", "fixture-publication-native-token-03",
		"fixture-publication-native-token-04", "fixture-publication-native-token-05"
	const epoch = 11
	grant := func(dest string) []StandardV2PublicationGrant {
		return []StandardV2PublicationGrant{{symbol, uri, release, epoch, dest}}
	}
	newAuthority := func() *repo.StandardV2PublicationAuthority {
		t.Helper()
		a, e := repo.NewStandardV2PublicationAuthority(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: release, Epoch: epoch, SymbolsCSV: symbol})
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(a.Close)
		if e = a.Check(ctx); e != nil {
			t.Fatal("private publication SQL role not approved", e)
		}
		return a
	}
	a := newAuthority()
	server := func(a *repo.StandardV2PublicationAuthority, peer, expectedDest string) *httptest.Server {
		t.Helper()
		mx, e := NewStandardV2PublicationEndpoint(grant(expectedDest), a.Dispatch)
		if e != nil {
			t.Fatal(e)
		}
		cred := newNativeSettlementInteropTLS(t, peer)
		s := httptest.NewUnstartedServer(mx)
		s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, MaxVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert,
			ClientCAs: cred.ca, Certificates: []tls.Certificate{cred.server}}
		s.StartTLS()
		t.Cleanup(s.Close)
		s.Client().Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{cred.writer}
		return s
	}
	s := server(a, uri, dest)
	request := func(s *httptest.Server, body repo.StandardV2PublicationRequest, gen int, token string, custom http.Header, want int) repo.StandardV2PublicationReply {
		t.Helper()
		var out repo.StandardV2PublicationReply
		raw, _ := json.Marshal(body)
		r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+StandardFuturesV2PublicationPath, bytes.NewReader(raw))
		if e != nil {
			t.Fatal(e)
		}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set(StandardV2PublisherEpochHeader, strconv.Itoa(gen))
		r.Header.Set(StandardV2PublisherTokenHeader, token)
		for name, values := range custom {
			for _, v := range values {
				r.Header.Add(name, v)
			}
		}
		res, e := s.Client().Do(r)
		if e != nil {
			t.Fatal(e)
		}
		defer res.Body.Close()
		if res.StatusCode != want {
			b, _ := io.ReadAll(io.LimitReader(res.Body, 4096))
			t.Fatalf("publication %s generation %d got HTTP %d want %d: %s", body.Operation, gen, res.StatusCode, want, b)
		}
		if want == 200 && json.NewDecoder(res.Body).Decode(&out) != nil {
			t.Fatal("invalid publication transport response")
		}
		return out
	}
	read := repo.StandardV2PublicationRequest{Operation: "read", Symbol: symbol}
	request(server(a, "spiffe://fixture.local/matcher-workload", dest), read, 2, token, nil, 403)
	request(server(a, uri, "fixture-unauthorized-destination"), read, 2, token, nil, 409)
	wrong := read
	wrong.Symbol = "ETH-BI2XUSD"
	request(s, wrong, 2, token, nil, 403)
	request(s, read, 1, token, nil, 409)
	request(s, read, 2, expiringToken, nil, 409)
	request(s, read, 2, token, http.Header{StandardV2PublisherEpochHeader: {"2"}}, 400)
	request(s, read, 2, token, http.Header{"Authorization": {"Bearer public-browser"}}, 401)
	request(s, read, 2, token, http.Header{"X-BitDx-Writer": {"fixture-writer"}}, 401)

	expectedTrade := "owned-canonical-trade"
	if os.Getenv("BITDX_NATIVE_COMBINED_GATEWAY_KAFKA") == "1" {
		if e := admin.QueryRow(ctx, `SELECT r.trade_id FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1 r
		  JOIN bitdx_v2_authority.ordinary_gateway_issues_v1 a ON a.order_id=(SELECT p.buyer_order_id
		    FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 p WHERE p.effect_id=r.effect_id)
		  JOIN bitdx_v2_authority.ordinary_gateway_issues_v1 b ON b.order_id=(SELECT p.seller_order_id
		    FROM bitdx_v2_authority.ordinary_opening_fill_proofs_v1 p WHERE p.effect_id=r.effect_id)
		  WHERE r.symbol=$1 AND r.release_ref=$2 AND a.intent_id='fixture-gateway-maker' AND b.intent_id='fixture-gateway-taker'`, symbol, release).
			Scan(&expectedTrade); e != nil || expectedTrade == "owned-canonical-trade" {
			t.Fatal("publication fixture lacks the same wallet effect from both issued signed-consent orders", e)
		}
	}
	got := request(s, read, 2, token, nil, 200)
	event, e := hex.DecodeString(got.EventHex)
	hash := sha256.Sum256(event)
	if e != nil || got.Cursor == nil || *got.Cursor != 0 || got.DispatchNo != 1 || got.EventDigest != hex.EncodeToString(hash[:]) ||
		got.Destination != dest || !bytes.Contains(event, []byte(expectedTrade)) {
		t.Fatal("private publication response did not attest exact canonical event bytes")
	}
	att := sha256.Sum256([]byte("fixture-native-tls-publication-attestation"))
	ack := repo.StandardV2PublicationRequest{Operation: "ack", Symbol: symbol, DispatchNo: got.DispatchNo,
		EffectID: got.EffectID, EventDigest: got.EventDigest, DestinationReceiptRef: "fixture-independent-destination-21", AttestationDigest: hex.EncodeToString(att[:])}
	request(s, ack, 2, token, nil, 409)
	if _, e := admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_publication_attestations_v1
	 SELECT release_ref,release_epoch,symbol,dispatch_no,$1,effect_id,event_digest,$2,'fixture-native-independent-verifier',$3
	 FROM bitdx_v2_authority.ordinary_publication_events_v1`, dest, ack.DestinationReceiptRef, att[:]); e != nil {
		t.Fatal(e)
	}
	mismatch := ack
	mismatch.DestinationReceiptRef = "different-destination-receipt"
	request(s, mismatch, 2, token, nil, 409)
	mismatch = ack
	mismatch.DispatchNo++
	request(s, mismatch, 2, token, nil, 409)

	rotate := func(g int, token string, duration string) {
		t.Helper()
		digest := sha256.Sum256([]byte(token))
		if _, e := admin.Exec(ctx, `UPDATE bitdx_v2_authority.ordinary_publication_grants_v1
		 SET grant_epoch=$2::bigint,grant_digest=$3,approval_ref='native-publication-fixture-'||$2::bigint::text,expires_at=clock_timestamp()+$4::interval
		 WHERE symbol=$1`, symbol, g, digest[:], duration); e != nil {
			t.Fatal(e)
		}
	}
	// Delay only this fixture generation at COMMIT, after the approved
	// procedure has returned its candidate reply. No HTTP success is allowed.
	if _, e := admin.Exec(ctx, `CREATE FUNCTION public.native_test_expire_pub_ack() RETURNS trigger LANGUAGE plpgsql AS $$
	 BEGIN IF NEW.grant_epoch=3 THEN PERFORM pg_sleep(2.4); END IF; RETURN NULL; END $$;
	 CREATE CONSTRAINT TRIGGER a_native_test_expire_pub_ack AFTER INSERT ON bitdx_v2_authority.ordinary_publication_acks_v1
	 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.native_test_expire_pub_ack()`); e != nil {
		t.Fatal(e)
	}
	rotate(3, expiringToken, "2 seconds")
	request(s, ack, 3, expiringToken, nil, 503)
	rotate(4, nextToken, "5 minutes")
	if got := request(s, read, 4, nextToken, nil, 200); got.Cursor == nil || *got.Cursor != 0 || got.DispatchNo != 1 {
		t.Fatal("commit rejected after expired grant nevertheless advanced cursor")
	}
	fresh := request(s, ack, 4, nextToken, nil, 200)
	if fresh.Status != "attestation-recorded" || fresh.Replayed == nil || *fresh.Replayed || fresh.GrantEpoch != 4 {
		t.Fatal("exact independent acknowledgement not applied")
	}
	s.Close()
	a.Close()
	reopened := newAuthority()
	s = server(reopened, uri, dest)
	rotate(5, restartToken, "5 minutes")
	request(s, ack, 4, nextToken, nil, 409)
	replay := request(s, ack, 5, restartToken, nil, 200)
	if replay.Replayed == nil || !*replay.Replayed || replay.GrantEpoch != 4 || replay.EventDigest != fresh.EventDigest {
		t.Fatal("restarted authority did not return original acknowledgement")
	}
	empty := request(s, read, 5, restartToken, nil, 200)
	if empty.Cursor == nil || *empty.Cursor != 1 || empty.DispatchNo != 0 || empty.EventHex != "" {
		t.Fatal("completed journal still returned already acknowledged event")
	}

	if _, e = admin.Exec(ctx, `REVOKE EXECUTE ON FUNCTION
	 bitdx_v2_authority.dispatch_ordinary_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea)
	 FROM bitdx_futures_v2_publication_caller`); e != nil {
		t.Fatal(e)
	}
	request(s, read, 5, restartToken, nil, 503)
	var acks, cursor int
	if e = admin.QueryRow(ctx, `SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_publication_acks_v1),
	 (SELECT acknowledged FROM bitdx_v2_authority.ordinary_publication_cursor_v1)`).Scan(&acks, &cursor); e != nil || acks != 1 || cursor != 1 {
		t.Fatalf("publication attempts changed native evidence or cursor: %d/%d %v", acks, cursor, e)
	}
	t.Log("native private publisher mTLS, scoped destination, trusted attestation, deferred rollback, restart/replay, and grant revocation passed")
}
