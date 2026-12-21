package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Kafka is deliberately read from its broker, not the publisher, through a
// different TLS principal. A console send/ACK is never a delivery receipt.
func runNativeBI2XCompoundDemoKafka(t *testing.T, ctx context.Context, admin, observer *pgxpool.Pool, grant string,
	sliceScope, terminalScope w.BI2XResidualScopeV2, recovery ed25519.PrivateKey, recoveryPublic ed25519.PublicKey,
	sliceSnapshot, terminalSnapshot, work string) {
	t.Helper()
	scripts := os.Getenv("BITDX_BI2X_BATCH_KAFKA_BIN")
	addr := os.Getenv("BITDX_BI2X_BATCH_KAFKA_ADDR")
	host, port, err := net.SplitHostPort(addr)
	portInt, pe := strconv.Atoi(port)
	if err != nil || pe != nil || host != "127.0.0.1" || portInt < 1024 || portInt > 65535 || !filepath.IsAbs(scripts) {
		t.Fatal("no owned loopback native Kafka broker")
	}
	const signerRef = "fixture-compound-independent-recovery"
	const observerRef = "fixture-compound-independent-kafka-observer"
	const destination = "fixture-owned-compound-tls-kafka"
	topic := os.Getenv("BITDX_BI2X_BATCH_KAFKA_TOPIC")
	cluster := os.Getenv("BITDX_BI2X_BATCH_KAFKA_CLUSTER")
	config := func(name string) string {
		t.Helper()
		p := filepath.Join(work, "compound-kafka", name+".properties")
		st, e := os.Lstat(p)
		if e != nil || !st.Mode().IsRegular() || st.Mode().Perm() != 0600 {
			t.Fatal("unsafe fixture Kafka config", name)
		}
		return p
	}
	encode := func(v any) []byte {
		t.Helper()
		b, e := json.Marshal(v)
		if e != nil {
			t.Fatal(e)
		}
		return b
	}
	rawHex := func(raw []byte) string { d := sha256.Sum256(raw); return hex.EncodeToString(d[:]) }
	snapshotHead := func(v string) string {
		t.Helper()
		var r struct {
			Pool struct {
				Head string `json:"cashHeadSHA256"`
			} `json:"pool"`
		}
		if e := json.Unmarshal([]byte(v), &r); e != nil || len(r.Pool.Head) != 64 {
			t.Fatal("invalid durable pool head", e)
		}
		return r.Pool.Head
	}
	type emission struct {
		event          w.BI2XResidualRecoveryV2
		raw, sig, line []byte
		pins           w.BI2XResidualRecoveryPinsV2
	}
	var emit [2]emission
	for i, snapshot := range []string{sliceSnapshot, terminalSnapshot} {
		p := &emit[i]
		v := &p.event
		v.Version, v.SignerRef, v.CashHeadSHA256 = 2, signerRef, snapshotHead(snapshot)
		v.Scope, v.Kind = sliceScope, w.BI2XResidualSliceV2
		if i == 1 {
			v.Scope, v.Kind = terminalScope, w.BI2XResidualTerminalV2
		}
		if e := admin.QueryRow(ctx, `SELECT o.effect_id,o.trade_id,encode(o.event_sha256,'hex'),
         encode(a.candidate_sha256,'hex'),encode(a.command_sha256,'hex'),encode(a.instruction_sha256,'hex')
         FROM bitdx_v2_authority.ordinary_compound_demo_outbox_v2 o JOIN bitdx_v2_authority.ordinary_compound_demo_actions_v2 a USING(effect_id)
         WHERE o.grant_ref=$1 AND o.kind=$2`, grant, v.Kind).Scan(&v.EffectID, &v.TradeID, &v.ReceiptSHA256, &v.CandidateSHA256, &v.CommandSHA256, &v.ApprovalSHA256); e != nil {
			t.Fatal(e)
		}
		leg := func(side string, l *w.BI2XResidualLegV2) {
			t.Helper()
			e := admin.QueryRow(ctx, `SELECT h.lot_id,o.opening_effect_id,h.version_from,h.version_to,
             encode((h.step).previous_head_sha256,'hex'),
             encode((bitdx_v2_authority.fold_ordinary_residual_lineage_v2(o.origin,
              (SELECT array_agg(j.step ORDER BY j.version_from) FROM bitdx_v2_authority.ordinary_native_residual_history_v2 j
               WHERE j.lot_id=h.lot_id AND j.version_to<=h.version_to))).chain_sha256,'hex')
             FROM bitdx_v2_authority.ordinary_native_residual_history_v2 h
             JOIN bitdx_v2_authority.ordinary_native_residual_origins_v2 o USING(lot_id)
             WHERE coalesce(h.slice_effect_id,h.terminal_effect_id)=$1 AND (h.step).side=$2`, v.EffectID, side).
				Scan(&l.LotID, &l.OpeningEffectID, &l.VersionFrom, &l.VersionTo, &l.ChainBefore, &l.ChainAfter)
			if e != nil {
				t.Fatal("missing real committed residual lineage", e)
			}
		}
		leg("LONG", &v.Long)
		leg("SHORT", &v.Short)
		if i == 1 && (v.Long.ChainBefore != emit[0].event.Long.ChainAfter || v.Short.ChainBefore != emit[0].event.Short.ChainAfter) {
			t.Fatal("broker candidate cannot skip or rewrite real residual history")
		}
		p.raw = encode(v)
		p.sig = ed25519.Sign(recovery, append([]byte(w.BI2XResidualRecoveryDomainV2), p.raw...))
		p.pins = w.BI2XResidualRecoveryPinsV2{Scope: v.Scope, SignerRef: signerRef, SignerKey: recoveryPublic, ReceiptSHA256: v.ReceiptSHA256}
		if _, e := w.VerifyBI2XResidualRecoveryV2(p.raw, p.sig, p.pins); e != nil {
			t.Fatal("physical outbox event failed recovery verification", e)
		}
		p.line = encode(struct {
			Event     json.RawMessage `json:"event"`
			Signature []byte          `json:"signature"`
		}{p.raw, p.sig})
	}
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	key := sha256.Sum256(pub)
	if _, e = admin.Exec(ctx, `INSERT INTO bitdx_v2_authority.ordinary_compound_demo_kafka_pins_v2
      VALUES($1,$2,$3,$4,$5,$6,clock_timestamp()+interval '2 minutes')`, grant, observerRef, destination, cluster, topic, key[:]); e != nil {
		t.Fatal(e)
	}

	feed := bytes.Join([][]byte{emit[0].line, emit[0].line, emit[1].line, emit[1].line, {}}, []byte("\n"))
	run := func(stem string, args ...string) *exec.Cmd {
		return exec.CommandContext(ctx, filepath.Join(scripts, stem+".sh"), args...)
	}
	send := run("kafka-console-producer", "--sync", "--bootstrap-server", addr, "--command-config", config("producer"), "--topic", topic)
	send.Stdin = bytes.NewReader(feed)
	if out, e := send.CombinedOutput(); e != nil {
		t.Fatalf("native producer failed: %v %s", e, out)
	}
	observe := func() []byte {
		t.Helper()
		c := run("kafka-console-consumer", "--bootstrap-server", addr, "--command-config", config("observer"),
			"--topic", topic, "--partition", "0", "--offset", "earliest", "--max-messages", "4", "--timeout-ms", "12000",
			"--formatter-property", "print.partition=true", "--formatter-property", "print.offset=true")
		var stderr bytes.Buffer
		c.Stderr = &stderr
		b, e := c.Output()
		if e != nil {
			t.Fatalf("native independent consumer failed: %v %s", e, stderr.Bytes())
		}
		return b
	}
	persist := func(raw, sig, observation, observationSig []byte, pins w.BI2XResidualObserverPinsV2) (off int64, replay bool) {
		t.Helper()
		v, e := w.VerifyBI2XResidualObservationV2(raw, sig, observation, observationSig, pins)
		if e != nil {
			t.Fatal("actual observed delivery did not verify independently", e)
		}
		tx, e := observer.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback(ctx)
		var result []byte
		if e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.import_ordinary_compound_demo_kafka_receipt_v2($1,$2,$3,$4)`, grant, raw, observation, key[:]).Scan(&result); e != nil {
			t.Fatal(e)
		}
		var v2 struct {
			EffectID       string `json:"effectId"`
			RecordedOffset int64  `json:"recordedOffset"`
			Replayed       bool   `json:"replayed"`
		}
		if e = json.Unmarshal(result, &v2); e != nil || v2.EffectID != v.EffectID {
			t.Fatal("wrong durable Kafka receipt", e)
		}
		if e = tx.Commit(ctx); e != nil {
			t.Fatal(e)
		}
		return v2.RecordedOffset, v2.Replayed
	}
	verifyPass := func(lines []byte, cold bool) {
		t.Helper()
		v := bytes.Split(bytes.TrimSuffix(lines, []byte("\n")), []byte("\n"))
		if len(v) != 4 {
			t.Fatal("native broker did not deliver four messages", len(v))
		}
		for n, line := range v {
			fields := bytes.SplitN(line, []byte("\t"), 3)
			if len(fields) != 3 || string(fields[0]) != "Partition:0" || string(fields[1]) != "Offset:"+strconv.Itoa(n) || !bytes.Equal(fields[2], emit[n/2].line) {
				t.Fatal("unexpected native broker bytes, partition, or offset", n)
			}
			var envelope struct {
				Event     json.RawMessage `json:"event"`
				Signature []byte          `json:"signature"`
			}
			if e := json.Unmarshal(fields[2], &envelope); e != nil {
				t.Fatal(e)
			}
			p := emit[n/2]
			o := w.BI2XResidualObservationV2{Version: 2, Scope: p.event.Scope, Kind: p.event.Kind, EffectID: p.event.EffectID,
				TradeID: p.event.TradeID, ReceiptSHA256: p.event.ReceiptSHA256, EventSHA256: rawHex(envelope.Event),
				ObserverRef: observerRef, DestinationRef: destination, ClusterID: cluster, Topic: topic, Partition: 0, Offset: int64(n), DispatchNo: int64(n/2 + 1)}
			b := encode(o)
			signature := ed25519.Sign(priv, append([]byte(w.BI2XResidualObserverDomainV2), b...))
			a := w.BI2XResidualObserverPinsV2{Recovery: p.pins, ObserverRef: observerRef, DestinationRef: destination, ClusterID: cluster, Topic: topic, ObserverKey: pub, DispatchNo: o.DispatchNo}
			if !cold && n == 0 {
				bad := o
				bad.Topic = topic + "-another"
				rawBad := encode(bad)
				if _, e := w.VerifyBI2XResidualObservationV2(envelope.Event, envelope.Signature, rawBad,
					ed25519.Sign(priv, append([]byte(w.BI2XResidualObserverDomainV2), rawBad...)), a); e == nil {
					t.Fatal("other broker topic incorrectly accepted")
				}
			}
			gotOff, replay := persist(envelope.Event, envelope.Signature, b, signature, a)
			if gotOff != int64(n/2*2) || replay != (cold || n%2 != 0) {
				t.Fatal("logical duplicate was not suppressed", n, gotOff, replay)
			}
		}
	}
	verifyPass(observe(), false)
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if !strings.HasPrefix(pg, "/") {
		t.Fatal("missing verified PostgreSQL")
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(work, "data"), "-l", filepath.Join(work, "postgres.log"), "-m", "fast", "-w", "restart")
	if out, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("observer receipt cold restart: %v %s", e, out)
	}
	observer.Reset()
	admin.Reset()
	verifyPass(observe(), true)
	var n int
	countCtx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	if e := admin.QueryRow(countCtx, `SELECT count(*) FROM bitdx_v2_authority.ordinary_compound_demo_kafka_receipts_v2 WHERE grant_ref=$1`, grant).Scan(&n); e != nil || n != 2 {
		t.Fatal("native broker duplicate deliveries did not persist as exactly two receipts", n, e)
	}
	t.Log("SYDNEY_4D_REAL_KAFKA_4_OFFSETS_2_DISTINCT_IMMUTABLE_RECEIPTS_COLD_VERIFIED")
}
