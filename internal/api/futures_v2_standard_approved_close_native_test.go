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
	"strconv"
	"testing"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

type nativeApprovedPair struct {
	Version                          int
	Pair                             nativePairedPair
	ReleaseEpoch                     int64
	ApprovalRef, FeePolicyRef        string
	LongConsentRef, ShortConsentRef  string
	OrderType, MarginMode, TIF       string
	Voluntary, FullLot, ReduceOnly   bool
	MakerClosingFee, TakerClosingFee int64
	NotBefore, Expires               int64
}

const nativeCloseDomain = "BITDX_FUTURES_V2_PAIRED_CLOSE_APPROVAL_V1\n"

func stageNativeApprovedPair(t *testing.T, ctx context.Context, admin *pgxpool.Pool, p nativePairedPair, n int, key ed25519.PrivateKey) (nativeApprovedPair, []byte, []byte) {
	t.Helper()
	return stageNativeApprovedPairTTL(t, ctx, admin, p, n, key, 90*time.Second)
}

func stageNativeApprovedPairTTL(t *testing.T, ctx context.Context, admin *pgxpool.Pool, p nativePairedPair, n int, key ed25519.PrivateKey, ttl time.Duration) (nativeApprovedPair, []byte, []byte) {
	t.Helper()
	now := time.Now()
	a := nativeApprovedPair{Version: 1, Pair: p, ReleaseEpoch: 31, ApprovalRef: fmt.Sprintf("fixture-pair-approval-%d", n),
		FeePolicyRef: "fixture-zero-fee", LongConsentRef: fmt.Sprintf("fixture-long-consent-%d", n), ShortConsentRef: fmt.Sprintf("fixture-short-consent-%d", n),
		OrderType: "LIMIT", MarginMode: "ISOLATED", TIF: "GTC", Voluntary: true, FullLot: true, ReduceOnly: true,
		NotBefore: now.Add(-time.Second).Unix(), Expires: now.Add(ttl).Unix()}
	wire, _ := json.Marshal(a)
	sig := ed25519.Sign(key, append([]byte(nativeCloseDomain), wire...))
	ah, sh := sha256.Sum256(wire), sha256.Sum256(sig)
	for _, c := range []struct {
		ref, peer, side string
		leg             nativePairedLeg
	}{
		{a.LongConsentRef, a.ShortConsentRef, "LONG", p.Long}, {a.ShortConsentRef, a.LongConsentRef, "SHORT", p.Short},
	} {
		if _, e := admin.Exec(ctx, "INSERT INTO bitdx_v2_authority.ordinary_voluntary_close_consents_v1 VALUES($1,$2,$3,$4,31,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,to_timestamp($15::bigint),to_timestamp($16::bigint),NULL)",
			c.ref, a.ApprovalRef, c.peer, p.Scope.Release, p.Scope.Symbol, c.leg.Account, c.leg.LotID, c.leg.Version, c.leg.OrderID, c.side, p.QtyRaw, c.leg.LimitRaw,
			a.FeePolicyRef, "independently-verified-disposable-"+c.ref, a.NotBefore, now.Add(90*time.Second).Unix()); e != nil {
			t.Fatal("stage synthetic independent consent", e)
		}
	}
	if _, e := admin.Exec(ctx, "INSERT INTO bitdx_v2_authority.ordinary_approved_close_pairs_v1 VALUES($1,$2,31,$3,$4,$5,$6,$7,$8,$9,to_timestamp($10::bigint),true)",
		a.ApprovalRef, p.Scope.Release, p.Scope.Symbol, p.Scope.Checkpoint, a.FeePolicyRef, a.LongConsentRef, a.ShortConsentRef, ah[:], sh[:], now.Add(90*time.Second).Unix()); e != nil {
		t.Fatal("stage synthetic independently approved exact pair", e)
	}
	return a, wire, sig
}

func runNativeApprovedPairedClose(t *testing.T, ctx context.Context, admin *pgxpool.Pool, root string) {
	t.Helper()
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		pg = "/Library/PostgreSQL/18/bin"
	}
	for _, name := range []string{"futures_v2_ordinary_recovery_snapshot_v1.sql", "futures_v2_ordinary_approved_paired_close_v1.sql"} {
		raw, e := os.ReadFile(filepath.Join("../repo/sql", name))
		if e != nil {
			t.Fatal(e)
		}
		if _, e = admin.Exec(ctx, string(raw)); e != nil {
			t.Fatalf("candidate migration %s: %v", name, e)
		}
	}
	// Older disposable standard fixture had public EXECUTE on helpers;
	// never grant its shortcuts to these three dedicated native roles.
	if _, e := admin.Exec(ctx, "REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA bitdx_v2_authority FROM PUBLIC"); e != nil {
		t.Fatal(e)
	}
	key, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	scope := nativeOwnedScope{Symbol: nativeBookSymbol, Release: nativeBookRelease, Writer: nativeBookWriter, Checkpoint: "native-paired-close-checkpoint", Epoch: 7}
	if _, e = admin.Exec(ctx, "INSERT INTO bitdx_v2_authority.ordinary_recovery_checkpoints_v1 VALUES($1,31,$2,1,$3,$4,$5)",
		scope.Release, scope.Symbol, scope.Checkpoint, []byte("fixture-reviewed-checkpoint"), ed25519.Sign(priv, []byte("fixture-reviewed-checkpoint"))); e != nil {
		t.Fatal(e)
	}
	type roleInfo struct{ mode, role, proc string }
	roles := []roleInfo{
		{"prepare", repo.StandardV2ClosePrepareRole, "prepare_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,bytea,bytea,bytea)"},
		{"execute", repo.StandardV2CloseExecuteRole, "execute_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,bytea)"},
		{"confirm", repo.StandardV2CloseConfirmRole, "confirm_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea)"},
	}
	dsns := map[string]string{}
	for _, v := range roles {
		var b [24]byte
		if _, e = rand.Read(b[:]); e != nil {
			t.Fatal(e)
		}
		password := hex.EncodeToString(b[:])
		q := fmt.Sprintf("CREATE ROLE %s LOGIN PASSWORD '%s'; GRANT USAGE ON SCHEMA bitdx_v2_authority TO %s; GRANT EXECUTE ON FUNCTION bitdx_v2_authority.%s TO %s",
			v.role, password, v.role, v.proc, v.role)
		if _, e = admin.Exec(ctx, q); e != nil {
			t.Fatal("fixture paired-close role provisioning")
		}
		dsns[v.mode] = fmt.Sprintf("host=127.0.0.1 port=%d dbname=%s user=%s password=%s sslmode=verify-full sslrootcert=%s",
			admin.Config().ConnConfig.Port, admin.Config().ConnConfig.Database, v.role, password, filepath.Join(root, "server.crt"))
	}
	atomicJournal := os.Getenv("BITDX_NATIVE_APPROVED_CLOSE_ATOMIC_JOURNAL") == "1"
	legacyJournal := os.Getenv("BITDX_NATIVE_APPROVED_CLOSE_JOURNAL") == "1"
	if atomicJournal && legacyJournal {
		t.Fatal("choose one close publication fixture")
	}
	var atomicFixture *nativeCloseJournalFixture
	if atomicJournal {
		f := prepareNativeApprovedCloseJournal(t, ctx, admin, root, true)
		atomicFixture = &f
	}
	start := func(certURI string) (*httptest.Server, *http.Client) {
		t.Helper()
		var acts StandardV2CloseActions
		for _, v := range roles {
			a, e := repo.NewStandardV2ApprovedCloseAuthority(ctx, dsns[v.mode], repo.StandardV2WriteScope{ReleaseRef: scope.Release, Epoch: 31, SymbolsCSV: scope.Symbol}, v.mode, key)
			if e != nil {
				t.Fatal(e)
			}
			t.Cleanup(a.Close)
			if e = a.Check(ctx); e != nil {
				t.Fatal("fixture role not exact least privilege", v.mode, e)
			}
			switch v.mode {
			case "prepare":
				acts.Prepare = a.Prepare
			case "execute":
				acts.Execute = a.Execute
			case "confirm":
				acts.Confirm = a.Confirm
			}
		}
		h, e := NewStandardV2OwnedCloseEndpoints([]StandardV2SettlementEndpointGrant{{Contract: scope.Symbol, Writer: scope.Writer, ClientURI: nativeBookWriterURI, ReleaseRef: scope.Release, ReleaseEpoch: 31}}, acts)
		if e != nil {
			t.Fatal(e)
		}
		f := newNativeSettlementInteropTLS(t, certURI)
		s := httptest.NewUnstartedServer(h)
		s.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: f.ca, Certificates: []tls.Certificate{f.server}}
		s.StartTLS()
		t.Cleanup(s.Close)
		cl := s.Client()
		cl.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{f.writer}
		return s, cl
	}
	gen := 7
	server, client := start(nativeBookWriterURI)
	use := func(s *httptest.Server, cl *http.Client, path string, body any, lease string, status int, out any) {
		t.Helper()
		raw, _ := json.Marshal(body)
		q, e := http.NewRequestWithContext(ctx, http.MethodPost, s.URL+path, bytes.NewReader(raw))
		if e != nil {
			t.Fatal(e)
		}
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("X-BitDx-Writer", scope.Writer)
		q.Header.Set("X-BitDx-Writer-Epoch", strconv.Itoa(gen))
		q.Header.Set("X-BitDx-Lease-Token", lease)
		r, e := cl.Do(q)
		if e != nil {
			t.Fatal(e)
		}
		defer r.Body.Close()
		b, _ := io.ReadAll(io.LimitReader(r.Body, 8192))
		if r.StatusCode != status {
			t.Fatalf("approved close %s HTTP %d want %d body=%s", path, r.StatusCode, status, b)
		}
		if out != nil && json.Unmarshal(b, out) != nil {
			t.Fatal("invalid private paired-close response")
		}
	}
	testPair := func(n int) (nativeApprovedPair, repo.StandardV2ClosePrepareRequest, repo.StandardV2CloseConfirmRequest, nativePairedCandidate) {
		t.Helper()
		p, e := (nativePairedFixture{admin: admin, s: scope}).pair(ctx, n)
		if e != nil {
			t.Fatal(e)
		}
		a, wire, sig := stageNativeApprovedPair(t, ctx, admin, p, n, priv)
		c := nativePairedCandidate{Pair: p, TradeID: fmt.Sprintf("approved-native-trade-%d", n),
			ExecutedAt: time.Now().Add(-time.Millisecond).UTC().Format(time.RFC3339Nano), PriceRaw: p.Long.LimitRaw, QuantityRaw: p.QtyRaw}
		raw, _ := json.Marshal(c)
		d := sha256.Sum256(raw)
		pre := repo.StandardV2ClosePrepareRequest{Candidate: raw, CandidateDigest: hex.EncodeToString(d[:]), Approval: wire, ApprovalSignature: sig}
		conf := repo.StandardV2CloseConfirmRequest{Symbol: scope.Symbol, EffectID: nativePairedEffect(p), Approval: wire, ApprovalSignature: sig}
		return a, pre, conf, c
	}
	a, pre, conf, c := testPair(1)
	var safe repo.StandardV2CloseConfirmReply
	use(server, client, StandardV2OwnedCloseConfirmPath, conf, nativeBookLease, 200, &safe)
	if safe.State != "absent" || safe.EffectID != conf.EffectID || safe.WriterGeneration != 7 {
		t.Fatal("absent proof not exact", safe)
	}
	wrong := a
	wrong.ShortConsentRef = "unknown-external-consent"
	wrongBody, _ := json.Marshal(wrong)
	mis := pre
	mis.Approval = wrongBody
	mis.ApprovalSignature = ed25519.Sign(priv, append([]byte(nativeCloseDomain), wrongBody...))
	use(server, client, StandardV2OwnedClosePreparePath, mis, nativeBookLease, 409, nil)
	mis = pre
	mis.ApprovalSignature = make([]byte, 64)
	use(server, client, StandardV2OwnedClosePreparePath, mis, nativeBookLease, 409, nil)
	mis = pre
	part := c
	part.QuantityRaw--
	mis.Candidate, _ = json.Marshal(part)
	h := sha256.Sum256(mis.Candidate)
	mis.CandidateDigest = hex.EncodeToString(h[:])
	use(server, client, StandardV2OwnedClosePreparePath, mis, nativeBookLease, 400, nil)
	other, otherClient := start("spiffe://fixture.local/not-approved-paired-matcher")
	use(other, otherClient, StandardV2OwnedClosePreparePath, pre, nativeBookLease, 403, nil)
	var staged repo.StandardV2ClosePrepareReply
	use(server, client, StandardV2OwnedClosePreparePath, pre, nativeBookLease, 200, &staged)
	if staged.EffectID != conf.EffectID || staged.TradeID != c.TradeID || staged.CandidateDigest != pre.CandidateDigest {
		t.Fatal("unbound prepared result", staged)
	}
	use(server, client, StandardV2OwnedCloseConfirmPath, conf, nativeBookLease, 409, nil) // pending is not absent
	cmd := wallet.Command{Version: wallet.Version, Kind: "execute", EffectID: staged.EffectID, Symbol: scope.Symbol, EvidenceID: staged.EvidenceID}
	var witness nativeAtomicCloseJournalWitness
	if atomicFixture != nil {
		// No destination grant: the actual authorized close must refuse,
		// retain both original lots and leave no wallet/audit/outbox effect.
		use(server, client, StandardV2OwnedCloseExecutePath, cmd, nativeBookLease, 409, nil)
		assertNoNativeAtomicClosePublication(t, ctx, admin, cmd.EffectID)
		var lots int
		if e = admin.QueryRow(ctx, "SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE lot_id IN ($1,$2)",
			c.Pair.Long.LotID, c.Pair.Short.LotID).Scan(&lots); e != nil || lots != 2 {
			t.Fatal("ungranted publication changed the original lots", e)
		}
		grantNativeApprovedCloseJournal(t, ctx, admin)
	}
	var applied repo.StandardV2CloseExecuteReply
	use(server, client, StandardV2OwnedCloseExecutePath, cmd, nativeBookLease, 200, &applied)
	if atomicFixture != nil {
		witness = readNativeAtomicClosePublication(t, ctx, admin, cmd.EffectID, applied.CommandDigest)
	}
	if applied.Receipt.Replayed || applied.WriterEpoch != 7 {
		t.Fatal("unexpected first close receipt", applied)
	}
	var sealed repo.StandardV2CloseConfirmReply
	use(server, client, StandardV2OwnedCloseConfirmPath, conf, nativeBookLease, 200, &sealed)
	if sealed.State != "committed" || sealed.TradeID != c.TradeID || sealed.ExecutedAt != c.ExecutedAt || sealed.CandidateDigest != pre.CandidateDigest || sealed.WriterGeneration != 7 {
		t.Fatal("committed paired-close immutable timestamp or effect drifted", sealed)
	}
	// The wider independent consent remains active. Hold the actual
	// canonical cash transaction open until the shorter signed proof expires.
	p2, e := (nativePairedFixture{admin: admin, s: scope}).pair(ctx, 2)
	if e != nil {
		t.Fatal(e)
	}
	early, earlyWire, earlySig := stageNativeApprovedPairTTL(t, ctx, admin, p2, 2, priv, 4*time.Second)
	openAt := time.Now().Add(-time.Millisecond).UTC().Format(time.RFC3339Nano)
	earlyRaw, _ := json.Marshal(nativePairedCandidate{Pair: p2, TradeID: "approved-close-early-expiry", ExecutedAt: openAt, PriceRaw: p2.Long.LimitRaw, QuantityRaw: p2.QtyRaw})
	earlyDigest := sha256.Sum256(earlyRaw)
	var earlyProof repo.StandardV2ClosePrepareReply
	use(server, client, StandardV2OwnedClosePreparePath, repo.StandardV2ClosePrepareRequest{Candidate: earlyRaw, CandidateDigest: hex.EncodeToString(earlyDigest[:]), Approval: earlyWire, ApprovalSignature: earlySig}, nativeBookLease, 200, &earlyProof)
	waitPool := admin
	if atomicFixture != nil {
		// The atomic contract requires the actual authenticated executor,
		// not a privileged session that uses SET ROLE for a synthetic call.
		waitPool, e = pgxpool.New(ctx, dsns["execute"])
		if e != nil {
			t.Fatal(e)
		}
		defer waitPool.Close()
	}
	waitTx, e := waitPool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
	if e != nil {
		t.Fatal(e)
	}
	defer waitTx.Rollback(ctx)
	if atomicFixture == nil {
		if _, e = waitTx.Exec(ctx, "SET LOCAL ROLE bitdx_futures_v2_close_executor"); e != nil {
			t.Fatal(e)
		}
	}
	leaseHash := sha256.Sum256([]byte(nativeBookLease))
	earlyCmd, _ := json.Marshal(wallet.Command{Version: wallet.Version, Kind: "execute", EffectID: earlyProof.EffectID, Symbol: scope.Symbol, EvidenceID: earlyProof.EvidenceID})
	var beforeCommit []byte
	e = waitTx.QueryRow(ctx, "SELECT bitdx_v2_authority.execute_ordinary_approved_close_v1($1,31,$2,7,$3,$4,$5,$6)",
		scope.Release, scope.Symbol, scope.Writer, leaseHash[:], earlyProof.EffectID, earlyCmd).Scan(&beforeCommit)
	if e != nil {
		t.Fatal("canonical close did not reach commit fence", e)
	}
	var inFlight repo.StandardV2CloseExecuteReply
	if json.Unmarshal(beforeCommit, &inFlight) != nil || inFlight.Receipt.Status != "applied" {
		t.Fatal("expected in-transaction close before deadline")
	}
	wait := time.Until(time.Unix(early.Expires, 0)) + 200*time.Millisecond
	if wait > 0 {
		if _, e = waitTx.Exec(ctx, "SELECT pg_sleep($1)", wait.Seconds()); e != nil {
			t.Fatal(e)
		}
	}
	e = waitTx.Commit(ctx)
	var pe *pgconn.PgError
	if !errors.As(e, &pe) || pe.Code != "P8701" || pe.Message != "paired-close proof expired or was not current at commit" {
		t.Fatal("expired signed pair crossed actual commit", e)
	}
	t.Log("short signed proof expires at actual COMMIT: rollback even while independent consent remains current")
	_, unfunded, poor, _ := testPair(4)
	var unfundPrep repo.StandardV2ClosePrepareReply
	use(server, client, StandardV2OwnedClosePreparePath, unfunded, nativeBookLease, 200, &unfundPrep)
	use(server, client, StandardV2OwnedCloseExecutePath, wallet.Command{Version: wallet.Version, Kind: "execute", EffectID: unfundPrep.EffectID, Symbol: scope.Symbol, EvidenceID: unfundPrep.EvidenceID}, nativeBookLease, 409, nil)
	use(server, client, StandardV2OwnedCloseConfirmPath, poor, nativeBookLease, 409, nil)
	var n, long, short, principal, eth, poorLots int64
	check := func() {
		t.Helper()
		e = admin.QueryRow(ctx, "SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_approved_close_audit_v1),long_pnl_raw,short_pnl_raw,principal_after,(SELECT principal_raw FROM bitdx_v2_authority.ordinary_close_pools_v1 WHERE symbol='ETH-BI2XUSD'),(SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id IN ('pc-4-long','pc-4-short')) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE effect_id=$1", staged.EffectID).Scan(&n, &long, &short, &principal, &eth, &poorLots)
		var expiredArtifacts, expiredLots int
		if e != nil {
			t.Fatal(e)
		}
		if e = admin.QueryRow(ctx, "SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1 WHERE effect_id=$1),(SELECT count(*) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id IN ('pc-2-long','pc-2-short'))", earlyProof.EffectID).Scan(&expiredArtifacts, &expiredLots); e != nil || expiredArtifacts != 0 || expiredLots != 2 {
			t.Fatal("expired pair leaked a real wallet effect", expiredArtifacts, expiredLots, e)
		}
		if e != nil || n != 1 || long != 30_000_000 || short != -10_000_000 || principal != 20_000_000 || eth != 100_000_000 || poorLots != 2 {
			t.Fatal("close cash audit or contract backing drifted", n, long, short, principal, eth, poorLots, e)
		}
	}
	check()
	if atomicFixture != nil {
		assertNoNativeAtomicClosePublication(t, ctx, admin, earlyProof.EffectID)
		assertNoNativeAtomicClosePublication(t, ctx, admin, unfundPrep.EffectID)
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(root, "data"), "-l", filepath.Join(root, "pg.log"), "-m", "fast", "-w", "restart")
	if out, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("disposable close DB restart: %v %s", e, out)
	}
	admin.Reset()
	server, client = start(nativeBookWriterURI)
	var retry repo.StandardV2CloseExecuteReply
	use(server, client, StandardV2OwnedCloseExecutePath, cmd, nativeBookLease, 200, &retry)
	if !retry.Receipt.Replayed || retry.Receipt.EffectID != applied.Receipt.EffectID || retry.CommandDigest != applied.CommandDigest || retry.WriterEpoch != 7 {
		t.Fatal("cold exact owned close replay changed", retry)
	}
	var cold repo.StandardV2CloseConfirmReply
	use(server, client, StandardV2OwnedCloseConfirmPath, conf, nativeBookLease, 200, &cold)
	if cold != sealed {
		t.Fatal("cold confirmation changed", cold, sealed)
	}
	check()
	if atomicFixture != nil {
		coldWitness := readNativeAtomicClosePublication(t, ctx, admin, cmd.EffectID, applied.CommandDigest)
		if !bytes.Equal(coldWitness.wire, witness.wire) || coldWitness.tx != witness.tx {
			t.Fatal("cold close retry changed original atomic event bytes or witness")
		}
	}
	if legacyJournal || atomicFixture != nil {
		runNativeApprovedCloseJournal(t, ctx, admin, root, staged.EffectID, unfundPrep.EffectID, applied.CommandDigest, sealed, atomicFixture)
		check()
	}
	t.Log("signed independent paired consent native PASS: +30/-10, exact 20 BTC prefund draw, unfunded 40 leaves both lots and ETH untouched, cold exact replay retains original nanosecond receipt")
}
