package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeV1RetirementQueueCountsSeparateDurableAndUnknown(t *testing.T) {
	if os.Getenv("BITDX_QUEUE_RETIREMENT_NATIVE") != "1" {
		t.Skip("separate isolated native PG18 fixture required")
	}
	work := os.Getenv("BITDX_QUEUE_RETIREMENT_TEST_DIR")
	resolved, e := filepath.EvalSymlinks(work)
	st, se := os.Lstat(work)
	if e != nil || se != nil || resolved != work || filepath.Dir(work) != "/tmp" || !strings.HasPrefix(filepath.Base(work), "bitdx-v1-queue-count-native-") ||
		!st.IsDir() || st.Mode().Perm() != 0700 {
		t.Fatal("not the exact disposable queue fixture")
	}
	const database = "bitdx_v1_queue_retirement_fixture"
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	dsn := os.Getenv("DEX_V1_QUEUE_RETIREMENT_READER_DSN")
	ob := os.Getenv("DEX_V1_QUEUE_RETIREMENT_OWNER_DSN")
	config := func(s, role, host string) *pgxpool.Config {
		t.Helper()
		c, e := pgxpool.ParseConfig(s)
		if e != nil || c.ConnConfig.Database != database || c.ConnConfig.User != role || c.ConnConfig.Host != host || len(c.ConnConfig.Fallbacks) != 0 {
			t.Fatal("fixture connection escaped exact source")
		}
		return c
	}
	owner := config(ob, "bitdx_fixture_owner", work)
	reader := config(dsn, V1RetirementQueueReaderRole, "127.0.0.1")
	if owner.ConnConfig.Port != reader.ConnConfig.Port || reader.ConnConfig.TLSConfig == nil || reader.ConnConfig.TLSConfig.InsecureSkipVerify {
		t.Fatal("wrong isolated TLS source")
	}
	admin, e := pgxpool.NewWithConfig(ctx, owner)
	if e != nil {
		t.Fatal(e)
	}
	defer admin.Close()
	unpriv, e := pgxpool.NewWithConfig(ctx, reader)
	if e != nil {
		t.Fatal(e)
	}
	defer unpriv.Close()
	var actual string
	if e = admin.QueryRow(ctx, "SELECT current_setting('data_directory')").Scan(&actual); e != nil || actual != filepath.Join(work, "data") {
		t.Fatal("not isolated database")
	}
	do := func(s string, a ...any) {
		t.Helper()
		if _, e := admin.Exec(ctx, s, a...); e != nil {
			t.Fatal(e)
		}
	}
	stamp := time.Now().UTC().Truncate(time.Microsecond).Add(-time.Minute)
	tracked := stamp.Add(-time.Hour)
	do("INSERT INTO public.engine_state_meta(id,tracking_since,generation,last_flush_at) VALUES(1,$1,27,$2)", tracked, stamp)
	ready := `{"symbol":"BTC-BI2XUSD","market":"FUTURES","id":"fixture-ready-not-for-export","account":"fixture-account-not-for-export"}`
	do("INSERT INTO public.settlement_journal(effect_id,account_ids,fingerprint,payload,state,created_at,updated_at) VALUES "+
		"('fixture-apply-not-for-export',ARRAY['fixture-account-not-for-export'],'fixture-fingerprint',$1,'applied',$2,$2),"+
		"('fixture-pending-not-for-export',ARRAY['fixture-account-not-for-export'],'fixture-fingerprint','{}','pending',$2,$2),"+
		"('fixture-blocked-not-for-export',ARRAY['fixture-account-not-for-export'],'fixture-fingerprint','malformed fixture','blocked',$2,$2),"+
		"('fixture-aborted-not-for-export',ARRAY['fixture-account-not-for-export'],'fixture-fingerprint','{}','aborted',$2,$2)",
		`{"protection":[`+ready+`]}`, stamp)
	do(`INSERT INTO public.attachment_outbox(id,effect_id,account_id,symbol,body,state,created_at) VALUES
  ('fixture-ready-not-for-export','fixture-apply-not-for-export','fixture-account-not-for-export','BTC-BI2XUSD',$1::jsonb,'pending',$2),
  ('fixture-wait-not-for-export','fixture-pending-not-for-export','fixture-account-not-for-export','BTC-BI2XUSD',
    '{"symbol":"BTC-BI2XUSD","market":"FUTURES","id":"fixture-wait-not-for-export","account":"fixture-account-not-for-export"}','pending',$2),
  ('fixture-live-not-for-export','fixture-apply-not-for-export','fixture-account-not-for-export','BTC-BI2XUSD',
    '{"symbol":"BTC-BI2XUSD","market":"FUTURES","id":"fixture-live-not-for-export","account":"fixture-account-not-for-export"}','installing',$2),
  ('fixture-block-not-for-export','fixture-blocked-not-for-export','fixture-account-not-for-export','ETH-BI2XUSD',
    '{"symbol":"ETH-BI2XUSD","market":"FUTURES","id":"fixture-block-not-for-export","account":"fixture-account-not-for-export"}','blocked',$2),
  ('fixture-other-not-for-export','fixture-apply-not-for-export','fixture-account-not-for-export','BI2X-BI2XUSD',
    '{"symbol":"BI2X-BI2XUSD","market":"SPOT","id":"fixture-other-not-for-export","account":"fixture-account-not-for-export"}','pending',$2),
  ('fixture-unknown-not-for-export','fixture-blocked-not-for-export','fixture-account-not-for-export','ETH-BI2XUSD',
    '{"symbol":"BTC-BI2XUSD","market":"FUTURES","id":"fixture-unknown-not-for-export","account":"fixture-account-not-for-export"}','pending',$2),
  ('fixture-done-not-for-export','fixture-apply-not-for-export','fixture-account-not-for-export','BTC-BI2XUSD','{}','done',$2)`, ready, stamp)
	do(`INSERT INTO public.event_outbox(payload,created_at) VALUES
  ('{"market":"FUTURES","symbol":"BTC-BI2XUSD","type":"TRADE","sequenceNumber":1,"private":"fixture-not-for-export"}',$1),
  ('{"market":"FUTURES","symbol":"BTC-BI2XUSD","type":"TRADE_SETTLEMENT_FAILED","sequenceNumber":2}',$1),
  ('{"market":"FUTURES","symbol":"BI2X-BI2XUSD","type":"ORDER_OPEN","sequenceNumber":1}',$1),
  ('{"market":"FUTURES","symbol":"NEW-BI2XUSD","type":"TRADE","sequenceNumber":1}',$1),
  ('{"market":"SPOT","symbol":"BI2X-BI2XUSD","type":"TRADE","sequenceNumber":1}',$1),
  ('{"market":"FUTURES","symbol":"ETH-BI2XUSD","type":"FAKE","sequenceNumber":0}',$1)`, stamp)
	do(`INSERT INTO public.pending_backend_sync(op,account_id,market,asset,amount,idempotency_key,attempts,created_at) VALUES
 ('settle','fixture-account-not-for-export','FUTURES','BI2XUSD','5','fixture-sync-not-for-export',0,$1),
 ('lock','fixture-account-not-for-export','FUTURES','BI2XUSD','5','fixture-sync-2-not-for-export',2,$1),
 ('unlock','fixture-account-not-for-export','SPOT','BI2XUSD','5','fixture-sync-3-not-for-export',0,$1),
 ('credit','fixture-account-not-for-export','','BI2XUSD','5','fixture-sync-4-not-for-export',1,$1)`, stamp)
	do(`INSERT INTO public.engine_backfill_failures(user_id,market_type,asset,amount,last_error,attempts,first_seen_at,last_seen_at) VALUES
 ('fixture-account-not-for-export','FUTURES','BI2XUSD','5','fixture',2,$1,$1),
 ('fixture-account-not-for-export','SPOT','BI2XUSD','5','fixture',1,$1,$1)`, stamp)
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	pins, _ := json.Marshal(v1WalletCountPins{Version: 1, PublicKey: pub})
	pin := bi2xInspectionSHA(pins)
	f := V1RetirementQueueFence{Version: 1, Source: "queues", Release: "fixture-independent-retirement-release", Database: database,
		TLSName: "127.0.0.1", Reader: V1RetirementQueueReaderRole, Fence: strings.Repeat("a", 64), ApprovedEngineHead: strings.Repeat("c", 64), ApprovedWalletHead: strings.Repeat("d", 64),
		ReleaseEpoch: 5, LegacyGeneration: 27, FencedUnix: time.Now().Unix() - 5, Expires: time.Now().Unix() + 60, ExpectedTrackingSinceUS: tracked.UnixMicro(),
		ExpectedLastFlushUS: stamp.UnixMicro(), EngineBackendQueueWritersStopped: true, Symbols: append([]string(nil), v1WalletCountContracts...)}
	q := V1RetirementQueueObservation{
		Generation: 27, TrackingSinceUS: tracked.UnixMicro(), LastFlushUS: stamp.UnixMicro(), LastQueueRowTimeUS: stamp.UnixMicro(),
		Rows: make([]V1RetirementQueueContractRow, 10), LocalOutboxNonFutures: 1, LocalOutboxUnknown: 2, ProtectionOtherMarketActive: 1,
		ProtectionUnknownActive: 1, ProtectionHistoricalDone: 1, UnattributedSettlementPending: 1, UnattributedSettlementBlocked: 1,
		HistoricalSettlementApplied: 1, HistoricalSettlementAborted: 1, UnattributedFuturesBackendSync: 2, UnattributedFuturesBackendSyncRetried: 1,
		OtherMarketBackendSync: 1, UnknownMarketBackendSync: 1, UnattributedFuturesBackendBackfill: 1, OtherMarketBackendBackfill: 1}
	for i, id := range f.Symbols {
		q.Rows[i].Symbol = id
	}
	q.Rows[2].LocalOutboxPending = 1
	q.Rows[3] = V1RetirementQueueContractRow{Symbol: "BTC-BI2XUSD", LocalOutboxPending: 2, LocalOutboxSettlementFailedEvents: 1,
		ProtectionReady: 1, ProtectionAwaitingParentOrProof: 1, ProtectionInstalling: 1}
	q.Rows[5].ProtectionBlocked = 1
	sign := func(a V1RetirementQueueFence, o V1RetirementQueueObservation) V1RetirementSignedQueueFence {
		a.ExpectedQueueCountHead = v1RetirementQueueHead(a, o)
		return V1RetirementSignedQueueFence{Fence: a, Signature: ed25519.Sign(priv, V1RetirementQueueFenceSigningBytes(a))}
	}
	exported := sign(f, q)
	got, e := ExportV1RetirementQueues(ctx, dsn, pins, pin, exported)
	if e != nil || got.CanRetire || !got.PostgresSourceOnly || !got.Unsigned || got.KafkaAcknowledged != nil || got.KafkaPending != nil || got.InMemoryOrRemoteWorkerJobs != nil {
		t.Fatal("native counted scope refused or invented broker/worker proof", e)
	}
	wire, e := json.Marshal(got)
	if e != nil || bytes.Contains(wire, []byte("not-for-export")) || !bytes.Contains(wire, []byte(`"kafkaAcknowledged":null`)) {
		t.Fatal("private identifiers leaked or the external unknown was replaced")
	}
	if _, e = unpriv.Exec(ctx, "SELECT id,payload FROM public.event_outbox"); e == nil {
		t.Fatal("count role can read raw queue rows")
	}
	if _, e = unpriv.Exec(ctx, "DELETE FROM public.pending_backend_sync WHERE false"); e == nil {
		t.Fatal("count role can mutate retry state")
	}
	deny := func(proof V1RetirementSignedQueueFence, why string) {
		t.Helper()
		r, e := ExportV1RetirementQueues(ctx, dsn, pins, pin, proof)
		if !errors.Is(e, errV1RetirementQueueCounts) || len(r.NativeLocalQueues.Rows) != 0 {
			t.Fatal("invalid native scope accepted:", why)
		}
	}
	changed := exported
	changed.Fence.Fence = strings.Repeat("e", 64)
	deny(changed, "wrong signed fence")
	stale := f
	stale.Expires = time.Now().Unix() - 1
	deny(sign(stale, q), "expired signed fence")
	do("UPDATE public.engine_state_meta SET generation=28 WHERE id=1")
	deny(exported, "changed native generation")
	do("UPDATE public.engine_state_meta SET generation=27 WHERE id=1")
	do("GRANT SELECT ON public.event_outbox TO bitdx_v1_queue_retirement_reader")
	deny(exported, "overbroad raw privilege")
	do("REVOKE SELECT ON public.event_outbox FROM bitdx_v1_queue_retirement_reader")
	do("UPDATE public.settlement_journal SET state='applied' WHERE effect_id='fixture-pending-not-for-export'")
	deny(exported, "same timestamps but changed queue head")
	do("UPDATE public.settlement_journal SET state='pending' WHERE effect_id='fixture-pending-not-for-export'")
	do("REVOKE SELECT ON public.engine_backfill_failures FROM bitdx_v1_queue_retirement_owner")
	deny(exported, "missing backend source scope")
	t.Log("V1_RETIREMENT_QUEUE_NATIVE_AGGREGATES_PASS: source generation and signed head; pending/installing/blocked, unknown, historic separated; local outbox only; no raw IDs or broker proof")
}
