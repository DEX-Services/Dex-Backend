package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5/pgxpool"
)

const standardSettlementFixtureA = "synthetic-wallet-lease-a-0123456789abcdef0123456789"
const standardSettlementFixtureB = "synthetic-wallet-lease-b-0123456789abcdef0123456789"

func standardFixtureCommand(effect string) w.Command {
	return w.Command{Version: 2, Kind: "execute", EffectID: effect, Symbol: "BTC-BI2XUSD", EvidenceID: effect + "-evidence"}
}
func standardFixtureWriterA() StandardV2WriteIdentity {
	return StandardV2WriteIdentity{WriterID: "wallet-fixture-writer-a", Symbol: "BTC-BI2XUSD", ReleaseRef: "fixture-release-write-v1",
		OrderMode: "LIMIT_GTC", LeaseToken: standardSettlementFixtureA, ReleaseEpoch: 31, Generation: 7}
}

func TestStandardV2WriteAuthoritySettlementScope(t *testing.T) {
	id := standardFixtureWriterA()
	c := standardFixtureCommand("scope-test")
	if !standardV2CommandScope(id, c) {
		t.Fatal("proof-only execution rejected")
	}
	for _, other := range []w.Command{
		{Version: 2, Kind: "execute", EffectID: "foreign", Symbol: "ETH-BI2XUSD", EvidenceID: "other"},
		{Version: 2, Kind: "execute", EffectID: "forced-unapproved", Symbol: "BTC-BI2XUSD", EvidenceID: "other", IncidentID: "forced"},
		{Version: 2, Kind: "recover-window", EffectID: "unapproved-recovery", Symbol: "BTC-BI2XUSD", WindowID: "protected", ExpectedVersion: 1},
		{Version: 2, Kind: "execute", EffectID: "money-over-wire", Symbol: "BTC-BI2XUSD", EvidenceID: "other", RiskRaw: 1},
		{Version: 2, Kind: "reserve", EffectID: "unapproved-ioc", Symbol: "BTC-BI2XUSD", OrderID: "self", PolicyID: "policy", UserID: "owner",
			QtyRaw: 100, Leverage: 10, LimitPriceRaw: 100, MaxPriceRaw: 100, Side: "LONG", TimeInForce: "IOC"},
	} {
		if standardV2CommandScope(id, other) {
			t.Fatalf("scope silently widened: %+v", other)
		}
	}
	res := w.Command{Version: 2, Kind: "reserve", EffectID: "ordinary", Symbol: "BTC-BI2XUSD", OrderID: "self", PolicyID: "policy", UserID: "owner",
		QtyRaw: 100, Leverage: 10, LimitPriceRaw: 100, MaxPriceRaw: 100, Side: "LONG", TimeInForce: "GTC"}
	if !standardV2CommandScope(id, res) {
		t.Fatal("GTC reserve was blocked")
	}
	id.OrderMode = "LIMIT_GTC_REDUCE_ONLY"
	if standardV2CommandScope(id, res) || standardV2CommandScope(id, c) {
		t.Fatal("restricted mode allowed new risk or missing window")
	}
	c.WindowID, c.WindowVersion = "approved-protected-window", 2
	if !standardV2CommandScope(id, c) {
		t.Fatal("restricted/window-bound execute was refused")
	}
}

func TestNativeStandardV2WriteAuthoritySettlementAdapter(t *testing.T) {
	dsn, owner, dir := os.Getenv("DEX_STANDARD_V2_SETTLEMENT_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_OWNER_TEST_DSN"), os.Getenv("DEX_STANDARD_ORDINARY_TEST_DIR")
	if dsn == "" || owner == "" || dir == "" {
		t.Skip("explicit disposable verified-TLS settlement authority required")
	}
	sc, se := pgxpool.ParseConfig(dsn)
	oc, oe := pgxpool.ParseConfig(owner)
	if se != nil || oe != nil || filepath.Dir(dir) != "/tmp" || !strings.HasPrefix(filepath.Base(dir), "bitdx-ordinary-standard-read-") ||
		oc.ConnConfig.Host != dir || oc.ConnConfig.User != "bitdx_fixture_owner" || oc.ConnConfig.Database != "bitdx_standard_read_fixture" ||
		sc.ConnConfig.Host != "127.0.0.1" || sc.ConnConfig.Database != oc.ConnConfig.Database || sc.ConnConfig.Port != oc.ConnConfig.Port {
		t.Fatal("not a guarded disposable settlement source")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	p, e := pgxpool.NewWithConfig(ctx, oc)
	if e != nil {
		t.Fatal(e)
	}
	defer p.Close()
	scope := StandardV2WriteScope{ReleaseRef: "fixture-release-write-v1", Epoch: 31, SymbolsCSV: "BTC-BI2XUSD"}
	s, e := NewStandardV2SettlementReleaseReader(ctx, dsn, scope)
	if e != nil {
		t.Fatal(e)
	}
	defer s.Close()
	caller, e := pgxpool.NewWithConfig(ctx, sc)
	if e != nil {
		t.Fatal(e)
	}
	defer caller.Close()
	if _, e = caller.Exec(ctx, "UPDATE bitdx_v2_authority.fixture_settlement_wallet SET total_raw=0"); e == nil {
		t.Fatal("settlement caller could directly mutate wallet balances")
	}
	if _, e = caller.Exec(ctx, "SELECT * FROM bitdx_v2_authority.fixture_settlement_proofs"); e == nil {
		t.Fatal("settlement caller could directly read private match data")
	}
	seed := func(c w.Command, amt int64) string {
		t.Helper()
		raw, err := json.Marshal(c)
		if err != nil {
			t.Fatal(err)
		}
		hash := sha256.Sum256(raw)
		_, err = p.Exec(ctx, `INSERT INTO bitdx_v2_authority.fixture_settlement_proofs(effect_id,evidence_id,symbol,command_sha256,raw,payer,payee)
		 VALUES($1,$2,$3,$4,$5,'fixture-payer','fixture-payee')`, c.EffectID, c.EvidenceID, c.Symbol, hash[:], amt)
		if err != nil {
			t.Fatal(err)
		}
		return hex.EncodeToString(hash[:])
	}
	check := func(payer, payee, effects int64) {
		t.Helper()
		var a, b, n, m int64
		e := p.QueryRow(ctx, `SELECT
		  (SELECT total_raw FROM bitdx_v2_authority.fixture_settlement_wallet WHERE owner='fixture-payer'),
		  (SELECT total_raw FROM bitdx_v2_authority.fixture_settlement_wallet WHERE owner='fixture-payee'),
		  (SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_effects),
		  (SELECT count(*) FROM bitdx_v2_authority.fixture_settlement_cash_audit)`).Scan(&a, &b, &n, &m)
		if e != nil || a != payer || b != payee || n != effects || m != effects {
			t.Fatalf("fixture custody/audit %d,%d,%d,%d wanted %d,%d,%d (%v)", a, b, n, m, payer, payee, effects, e)
		}
	}
	fail := func(id StandardV2WriteIdentity, c w.Command, wanted error) {
		t.Helper()
		rc, e := s.ExecuteStandardFuturesV2(ctx, id, c)
		if rc != (StandardV2SettlementResult{}) || !errors.Is(e, wanted) {
			t.Fatalf("%s unexpected receipt %+v %v want %v", c.EffectID, rc, e, wanted)
		}
	}
	id := standardFixtureWriterA()
	good := standardFixtureCommand("fixture-authoritative-fill")
	digest := seed(good, 20_000_001)
	bad := standardFixtureCommand("fixture-malformed-receipt")
	seed(bad, 2_000_001)
	commit := standardFixtureCommand("fixture-commit-failure")
	seed(commit, 3_000_001)
	expensive := standardFixtureCommand("fixture-unfunded-fill")
	seed(expensive, 90_000_000)
	badLease := id
	badLease.LeaseToken = "synthetic-incorrect-lease-0123456789abcdef0123456"
	fail(badLease, good, w.ErrConflict)
	badEpoch := id
	badEpoch.ReleaseEpoch = 32
	fail(badEpoch, good, w.ErrInvalid)
	fail(id, standardFixtureCommand("fixture-no-evidence"), w.ErrInvalid)
	fail(id, expensive, w.ErrUnfunded)
	check(80_000_000, 20_000_000, 0)
	fail(id, bad, w.ErrUnavailable)
	check(80_000_000, 20_000_000, 0)
	fail(id, commit, w.ErrUnavailable)
	check(80_000_000, 20_000_000, 0)
	rc, e := s.ExecuteStandardFuturesV2(ctx, id, good)
	if e != nil || rc.CommandDigest != digest || rc.WriterEpoch != 7 || rc.Receipt.Replayed ||
		rc.Receipt.EvidenceID != good.EvidenceID || rc.Receipt.EffectID != good.EffectID || rc.Receipt.Kind != "execute" || rc.Receipt.Status != "applied" {
		t.Fatalf("committed standard effect mismatch %+v %v", rc, e)
	}
	check(59_999_999, 40_000_001, 1)
	replay, e := s.ExecuteStandardFuturesV2(ctx, id, good)
	rc.Receipt.Replayed = true
	if e != nil || replay != rc {
		t.Fatalf("same-epoch replay %+v %v", replay, e)
	}
	modified := good
	modified.EvidenceID = "fixture-changed-proof"
	fail(id, modified, w.ErrConflict)
	check(59_999_999, 40_000_001, 1)
	next := id
	next.WriterID, next.Generation, next.LeaseToken = "wallet-fixture-writer-b", 8, standardSettlementFixtureB
	d := sha256.Sum256([]byte(next.LeaseToken))
	_, e = p.Exec(ctx, `UPDATE bitdx_v2_authority.fixture_writer_fences SET writer_id=$2,writer_generation=$3,lease_token_sha256=$4 WHERE symbol=$1`,
		next.Symbol, next.WriterID, next.Generation, d[:])
	if e != nil {
		t.Fatal(e)
	}
	fail(id, good, w.ErrConflict)
	replay, e = s.ExecuteStandardFuturesV2(ctx, next, good)
	if e != nil || replay != rc || replay.WriterEpoch >= next.Generation {
		t.Fatalf("exact older-generation replay not recovered: %+v %v", replay, e)
	}
	fail(next, modified, w.ErrConflict)
	check(59_999_999, 40_000_001, 1)
	later := standardFixtureCommand("fixture-next-generation-fill")
	digest = seed(later, 10_000_000)
	applied, e := s.ExecuteStandardFuturesV2(ctx, next, later)
	if e != nil || applied.Receipt.Replayed || applied.WriterEpoch != 8 || applied.CommandDigest != digest {
		t.Fatalf("new generation could not commit a distinct effect %+v %v", applied, e)
	}
	check(49_999_999, 50_000_001, 2)
	_, e = p.Exec(ctx, `UPDATE bitdx_v2_authority.fixture_writer_fences SET lease_expires_at=clock_timestamp()-interval '1 second' WHERE symbol=$1`, next.Symbol)
	if e != nil {
		t.Fatal(e)
	}
	fail(next, later, w.ErrConflict)
	check(49_999_999, 50_000_001, 2)
	// An ill-formed authority view admitting another active writer must
	// not authorize posting or claiming a prior success.
	if _, e = p.Exec(ctx, `UPDATE bitdx_v2_authority.fixture_writer_fences SET lease_expires_at=clock_timestamp()+interval '1 hour' WHERE symbol=$1`, next.Symbol); e != nil {
		t.Fatal(e)
	}
	if _, e = p.Exec(ctx, `ALTER TABLE bitdx_v2_authority.fixture_writer_fences DROP CONSTRAINT fixture_writer_fences_pkey`); e != nil {
		t.Fatal(e)
	}
	if _, e = p.Exec(ctx, `INSERT INTO bitdx_v2_authority.fixture_writer_fences SELECT release_ref,symbol,release_epoch,writer_generation+1,
	  'another-fixture-writer',approved_order_mode,lease_token_sha256,active,lease_issued_at,lease_expires_at
	  FROM bitdx_v2_authority.fixture_writer_fences WHERE symbol=$1`, next.Symbol); e != nil {
		t.Fatal(e)
	}
	fail(next, later, w.ErrConflict)
	check(49_999_999, 50_000_001, 2)
}
