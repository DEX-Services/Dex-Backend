//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

// These fixtures run only through the existing disposable native test. The
// atomic variant creates the private catalog before close, never stages a
// previously committed close, and uses the same publication transport.
const (
	nativeCloseJournalDest  = "isolated-verified-close-recipient"
	nativeCloseJournalURI   = "spiffe://fixture.local/close-publisher"
	nativeCloseJournalToken = "disposable-canonical-close-publisher-grant"
)

type nativeCloseJournalFixture struct{ dsn string }

func prepareNativeApprovedCloseJournal(t *testing.T, ctx context.Context, admin *pgxpool.Pool, root string, atomic bool) nativeCloseJournalFixture {
	t.Helper()
	names := []string{"futures_v2_ordinary_owned_authority_v1.sql", "futures_v2_ordinary_publication_journal_v1.sql",
		"futures_v2_ordinary_publication_transport_v1.sql", "futures_v2_ordinary_close_publication_v1.sql"}
	if atomic {
		names = append(names, "futures_v2_ordinary_atomic_close_publication_v1.sql")
	}
	for _, name := range names {
		raw, e := os.ReadFile(filepath.Join("../repo/sql", name))
		if e != nil {
			t.Fatal(e)
		}
		if _, e = admin.Exec(ctx, string(raw)); e != nil {
			t.Fatal("close journal SQL migration", name, e)
		}
	}
	var p [24]byte
	if _, e := rand.Read(p[:]); e != nil {
		t.Fatal(e)
	}
	pass := hex.EncodeToString(p[:])
	if _, e := admin.Exec(ctx, fmt.Sprintf("CREATE ROLE %s LOGIN PASSWORD '%s'; GRANT USAGE ON SCHEMA bitdx_v2_authority TO %s; GRANT EXECUTE ON FUNCTION bitdx_v2_authority.dispatch_ordinary_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea) TO %s",
		repo.StandardV2PublicationRole, pass, repo.StandardV2PublicationRole, repo.StandardV2PublicationRole)); e != nil {
		t.Fatal("disposable journal role creation failed")
	}
	return nativeCloseJournalFixture{dsn: fmt.Sprintf("host=127.0.0.1 port=%d dbname=%s user=%s password=%s sslmode=verify-full sslrootcert=%s",
		admin.Config().ConnConfig.Port, admin.Config().ConnConfig.Database, repo.StandardV2PublicationRole, pass, filepath.Join(root, "server.crt"))}
}

func grantNativeApprovedCloseJournal(t *testing.T, ctx context.Context, admin *pgxpool.Pool) {
	t.Helper()
	hash := sha256.Sum256([]byte(nativeCloseJournalToken))
	if _, e := admin.Exec(ctx, "INSERT INTO bitdx_v2_authority.ordinary_publication_grants_v1 VALUES($1,31,$2,$3,$4,7,$5,'disposable-close-publisher-approved',clock_timestamp()+interval '2 minutes',true)",
		nativeBookRelease, nativeBookSymbol, nativeCloseJournalDest, repo.StandardV2PublicationRole, hash[:]); e != nil {
		t.Fatal(e)
	}
}

func assertNoNativeAtomicClosePublication(t *testing.T, ctx context.Context, admin *pgxpool.Pool, effect string) {
	t.Helper()
	var any bool
	if e := admin.QueryRow(ctx, `SELECT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE effect_id=$1)
	 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_wallet_postings_v1 WHERE effect_id=$1)
	 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_approved_close_audit_v1 WHERE effect_id=$1)
	 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_close_publication_tx_v1 WHERE effect_id=$1)
	 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_publication_lineage_v2 WHERE effect_id=$1)
	 OR EXISTS(SELECT FROM bitdx_v2_authority.ordinary_publication_events_v1 WHERE effect_id=$1)`, effect).Scan(&any); e != nil || any {
		t.Fatal("refused close retained custody or publication artifacts", e)
	}
}

type nativeAtomicCloseJournalWitness struct {
	wire []byte
	tx   string
}

func readNativeAtomicClosePublication(t *testing.T, ctx context.Context, admin *pgxpool.Pool, effect, digestHex string) nativeAtomicCloseJournalWitness {
	t.Helper()
	var out nativeAtomicCloseJournalWitness
	var eventDigest, walletDigest []byte
	var dispatch, staged, acknowledged int64
	var sameInsert bool
	e := admin.QueryRow(ctx, `SELECT e.event_bytes,e.event_digest,e.wallet_digest,e.dispatch_no,m.tx_id::text,cur.staged,cur.acknowledged,
	 e.xmin=r.xmin AND e.xmin=m.xmin AND e.xmin=a.xmin
	 FROM bitdx_v2_authority.ordinary_publication_events_v1 e
	 JOIN bitdx_v2_authority.ordinary_close_publication_tx_v1 m USING(effect_id)
	 JOIN bitdx_v2_authority.ordinary_paired_close_receipts_v1 r USING(effect_id)
	 JOIN bitdx_v2_authority.ordinary_approved_close_audit_v1 a USING(effect_id)
	 JOIN bitdx_v2_authority.ordinary_publication_cursor_v1 cur ON (cur.release_ref,cur.release_epoch,cur.symbol)=(e.release_ref,e.release_epoch,e.symbol)
	 WHERE e.effect_id=$1`, effect).Scan(&out.wire, &eventDigest, &walletDigest, &dispatch, &out.tx, &staged, &acknowledged, &sameInsert)
	hash := sha256.Sum256(out.wire)
	if e != nil || !sameInsert || out.tx == "" || dispatch != 1 || staged != 1 || acknowledged != 0 ||
		len(out.wire) == 0 || !bytes.Equal(hash[:], eventDigest) || hex.EncodeToString(walletDigest) != digestHex {
		t.Fatal("original close transaction did not contain exact publication", e)
	}
	return out
}

func runNativeApprovedCloseJournal(t *testing.T, ctx context.Context, admin *pgxpool.Pool, root, effect, unfunded, digestHex string, sealed repo.StandardV2CloseConfirmReply, atomic *nativeCloseJournalFixture) {
	t.Helper()
	const dest, uri, token = nativeCloseJournalDest, nativeCloseJournalURI, nativeCloseJournalToken
	const externalRef = "isolated-independently-verified-close-ack"
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		pg = "/Library/PostgreSQL/18/bin"
	}
	changed := sha256.Sum256([]byte("not-wallet-command"))
	var dsn string
	if atomic != nil {
		dsn = atomic.dsn
		readNativeAtomicClosePublication(t, ctx, admin, effect, digestHex)
		assertNoNativeAtomicClosePublication(t, ctx, admin, unfunded)
	} else {
		legacy := prepareNativeApprovedCloseJournal(t, ctx, admin, root, false)
		dsn = legacy.dsn
		grantNativeApprovedCloseJournal(t, ctx, admin)
		stage := func(id string, digest []byte, want bool) {
			t.Helper()
			tx, e := admin.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
			if e != nil {
				t.Fatal(e)
			}
			defer tx.Rollback(ctx)
			var n int64
			e = tx.QueryRow(ctx, "SELECT bitdx_v2_authority.stage_ordinary_publication_v1($1,31,$2,$3,$4)", nativeBookRelease, nativeBookSymbol, id, digest).Scan(&n)
			if !want {
				var p *pgconn.PgError
				if !errors.As(e, &p) || p.Code != "P8701" {
					t.Fatal("uncommitted or altered close publication not denied", e)
				}
				return
			}
			if e != nil || n != 1 || tx.Commit(ctx) != nil {
				t.Fatal("same exact closing wallet effect did not stage once", n, e)
			}
		}
		digest, e := hex.DecodeString(digestHex)
		if e != nil {
			t.Fatal(e)
		}
		stage(effect, changed[:], false)
		stage(unfunded, digest, false)
		stage(effect, digest, true)
		stage(effect, digest, true)
	}

	start := func() (*httptest.Server, *http.Client) {
		t.Helper()
		a, e := repo.NewStandardV2PublicationAuthority(ctx, dsn, repo.StandardV2WriteScope{ReleaseRef: nativeBookRelease, Epoch: 31, SymbolsCSV: nativeBookSymbol})
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(a.Close)
		if e = a.Check(ctx); e != nil {
			t.Fatal("native close journal role is not confined", e)
		}
		handler, e := NewStandardV2PublicationEndpoint([]StandardV2PublicationGrant{{Contract: nativeBookSymbol, Destination: dest, ClientURI: uri, ReleaseRef: nativeBookRelease, ReleaseEpoch: 31}}, a.Dispatch)
		if e != nil {
			t.Fatal(e)
		}
		f := newNativeSettlementInteropTLS(t, uri)
		s := httptest.NewUnstartedServer(handler)
		s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: f.ca, Certificates: []tls.Certificate{f.server}}
		s.StartTLS()
		t.Cleanup(s.Close)
		cl := s.Client()
		cl.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{f.writer}
		return s, cl
	}
	use := func(s *httptest.Server, cl *http.Client, in repo.StandardV2PublicationRequest, want int) repo.StandardV2PublicationReply {
		t.Helper()
		var x repo.StandardV2PublicationReply
		raw, _ := json.Marshal(in)
		q, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+StandardFuturesV2PublicationPath, bytes.NewReader(raw))
		if e != nil {
			t.Fatal(e)
		}
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set(StandardV2PublisherEpochHeader, "7")
		q.Header.Set(StandardV2PublisherTokenHeader, token)
		r, e := cl.Do(q)
		if e != nil {
			t.Fatal(e)
		}
		defer r.Body.Close()
		output, _ := io.ReadAll(io.LimitReader(r.Body, 32768))
		if r.StatusCode != want {
			t.Fatalf("close journal %s HTTP %d want %d: %s", in.Operation, r.StatusCode, want, output)
		}
		if want == 200 && json.Unmarshal(output, &x) != nil {
			t.Fatal("invalid close publication response")
		}
		return x
	}
	s, cl := start()
	read := repo.StandardV2PublicationRequest{Operation: "read", Symbol: nativeBookSymbol}
	got := use(s, cl, read, 200)
	wire, e := hex.DecodeString(got.EventHex)
	var lin struct {
		Kind            string `json:"kind"`
		EffectID        string `json:"effectId"`
		EvidenceID      string `json:"evidenceId"`
		TradeID         string `json:"tradeId"`
		CandidateDigest string `json:"candidateDigest"`
		ExecutedAt      string `json:"executedAt"`
	}
	if e != nil || json.Unmarshal(wire, &lin) != nil || got.DispatchNo != 1 || got.Cursor == nil || *got.Cursor != 0 ||
		lin.Kind != "owned-closing-receipt" || lin.EffectID != effect || lin.EvidenceID != sealed.EvidenceID || lin.TradeID != sealed.TradeID ||
		lin.CandidateDigest != sealed.CandidateDigest || lin.ExecutedAt != sealed.ExecutedAt {
		t.Fatal("journal did not preserve exact canonical approved closing event")
	}
	// Test-safe independent verification: producer does not grant or stage the
	// synthetic recipient's signed receipt. This is not Kafka delivery proof.
	pub, key, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	receipt, _ := json.Marshal([]any{dest, externalRef, effect, got.EventDigest, int64(1)})
	sign := ed25519.Sign(key, receipt)
	if !ed25519.Verify(pub, receipt, sign) {
		t.Fatal("fixture independent signature rejected")
	}
	h := sha256.New()
	h.Write(receipt)
	h.Write(sign)
	att := h.Sum(nil)
	eventHash, e := hex.DecodeString(got.EventDigest)
	if e != nil {
		t.Fatal(e)
	}
	in := repo.StandardV2PublicationRequest{Operation: "ack", Symbol: nativeBookSymbol, DispatchNo: 1, EffectID: effect, EventDigest: got.EventDigest,
		DestinationReceiptRef: externalRef, AttestationDigest: hex.EncodeToString(att)}
	use(s, cl, in, 409)
	if _, e = admin.Exec(ctx, "INSERT INTO bitdx_v2_authority.ordinary_publication_attestations_v1 VALUES($1,31,$2,1,$3,$4,$5,$6,'fixture-independent-closing-verifier',$7)",
		nativeBookRelease, nativeBookSymbol, dest, effect, eventHash, externalRef, att); e != nil {
		t.Fatal(e)
	}
	mutated := in
	mutated.EventDigest = hex.EncodeToString(changed[:])
	use(s, cl, mutated, 409)
	x := use(s, cl, in, 200)
	if x.Replayed == nil || *x.Replayed {
		t.Fatal("first close receipt was not acknowledged")
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(root, "data"), "-l", filepath.Join(root, "pg.log"), "-m", "fast", "-w", "restart")
	if output, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("isolated close journal restart: %v %s", e, output)
	}
	admin.Reset()
	s, cl = start()
	x = use(s, cl, in, 200)
	q := use(s, cl, read, 200)
	if x.Replayed == nil || !*x.Replayed || x.EffectID != effect || x.EventDigest != got.EventDigest || q.Cursor == nil || *q.Cursor != 1 || q.DispatchNo != 0 {
		t.Fatal("cold native close receipt retry changed logical publication")
	}
	t.Log("canonical close journal native PASS: one closing event with original UTC execution, independent attestation required, exact ACK replay after PostgreSQL restart")
}
