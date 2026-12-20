//go:build bitdx_isolated_lab

package api

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const recoveryTestSymbol = "REHEARSAL-BI2XUSD"

var recoveryTestKey = strings.Repeat("s", 40)

type v2RecoveryFixture struct {
	loads, seals atomic.Int64
	change       atomic.Bool
	empty        bool
	wait         <-chan struct{}
	entered      chan<- struct{}
	sealWait     <-chan struct{}
	sealEntered  chan<- struct{}
}

func (f *v2RecoveryFixture) LoadBookRecovery(ctx context.Context, symbol string) (repo.FuturesV2BookSnapshot, error) {
	f.loads.Add(1)
	if f.wait != nil {
		f.entered <- struct{}{}
		select {
		case <-f.wait:
		case <-ctx.Done():
			return repo.FuturesV2BookSnapshot{}, ctx.Err()
		}
	}
	w := repo.FuturesV2BookWatermark{ThroughSequence: 5, EventCount: 2, StateDigest: strings.Repeat("d", 64)}
	if f.empty {
		w.ThroughSequence, w.EventCount = 0, 0
		return repo.FuturesV2BookSnapshot{Symbol: symbol, Watermark: w}, nil
	}
	return repo.FuturesV2BookSnapshot{
		Symbol: symbol, ThroughSequence: w.ThroughSequence, Watermark: w,
		Orders: []repo.FuturesV2BookOrder{{OrderID: "first", Priority: 3}, {OrderID: "second", Priority: 5}},
		Lots:   []repo.FuturesV2BookLot{{LotID: "third"}},
		Receipts: []futuresv2wire.Receipt{
			{EffectID: "fourth", Symbol: symbol}, {EffectID: "fifth", Symbol: symbol},
		},
	}, nil
}

func (f *v2RecoveryFixture) CheckBookRecoveryWatermark(ctx context.Context, symbol string, w repo.FuturesV2BookWatermark) error {
	f.seals.Add(1)
	if f.sealWait != nil {
		f.sealEntered <- struct{}{}
		select {
		case <-f.sealWait:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	if f.change.Load() || symbol != recoveryTestSymbol || w.StateDigest != strings.Repeat("d", 64) ||
		(!f.empty && (w.ThroughSequence != 5 || w.EventCount != 2)) ||
		(f.empty && (w.ThroughSequence != 0 || w.EventCount != 0)) {
		return futuresv2wire.ErrConflict
	}
	return nil
}

func recoveryTestRequest(mux *http.ServeMux, query, nonce, cursor string, edits ...func(*http.Request)) *httptest.ResponseRecorder {
	r := httptest.NewRequest(http.MethodGet, FuturesV2BookRecoveryPath+query, nil)
	r.RemoteAddr = "127.0.0.1:1234"
	r.Header.Set("X-Engine-Secret", recoveryTestKey)
	if nonce != "" {
		r.Header.Set("X-Bitdx-Recovery-Nonce", nonce)
	}
	if cursor != "" {
		r.Header.Set("X-Bitdx-Recovery-Cursor", cursor)
	}
	for _, edit := range edits {
		edit(r)
	}
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	return w
}

func recoveryParseTestPage(t *testing.T, w *httptest.ResponseRecorder) recoveryPage {
	t.Helper()
	if w.Code != 200 {
		t.Fatalf("status %d: %s", w.Code, w.Body.String())
	}
	if w.Header().Get("Cache-Control") != "private, no-store" {
		t.Fatal("missing no-store")
	}
	m := hmac.New(sha256.New, []byte(recoveryTestKey))
	m.Write([]byte("BitDx Futures V2 recovery page v3\x00"))
	m.Write(w.Body.Bytes())
	if w.Header().Get("X-Bitdx-Recovery-Signature") != hex.EncodeToString(m.Sum(nil)) {
		t.Fatal("invalid exact response signature")
	}
	var p recoveryPage
	if err := json.Unmarshal(w.Body.Bytes(), &p); err != nil {
		t.Fatal(err)
	}
	var keys map[string]json.RawMessage
	if err := json.Unmarshal(w.Body.Bytes(), &keys); err != nil {
		t.Fatal(err)
	}
	for _, k := range strings.Fields("version symbol nonce stateDigest snapshotId throughSequence eventCount expiresUnix orderCount lotCount receiptCount offset nextCursor sealed orders lots receipts") {
		if keys[k] == nil {
			t.Fatalf("missing %s", k)
		}
		delete(keys, k)
	}
	if len(keys) != 0 || p.Version != 3 || p.Symbol != recoveryTestSymbol || !recoveryNonceFormat.MatchString(p.SnapshotID) ||
		p.StateDigest != strings.Repeat("d", 64) || p.Orders == nil || p.Lots == nil || p.Receipts == nil {
		t.Fatalf("unexpected page shape: %+v; extras %v", p, keys)
	}
	return p
}

func recoveryTestConfig() recoveryCaps {
	return recoveryCaps{rows: 2, pageBytes: 4096, snapshotBytes: 16384, sessions: 2,
		ttl: time.Minute, now: time.Now, random: bytes.NewReader(bytes.Repeat([]byte{42}, 16))}
}

func assertRecoveryFailure(t *testing.T, w *httptest.ResponseRecorder, code int) {
	t.Helper()
	if w.Code != code || w.Header().Get("X-Bitdx-Recovery-Signature") != "" || strings.Contains(w.Body.String(), "snapshotId") ||
		strings.Contains(w.Body.String(), "first") {
		t.Fatalf("expected %d with no exposed snapshot, got %d %s", code, w.Code, w.Body.String())
	}
}

func TestFuturesV2ReleaseSnapshotAuthorizedPaginationAndSeal(t *testing.T) {
	mux, f := http.NewServeMux(), &v2RecoveryFixture{}
	if err := RegisterFuturesV2BookRecoveryWithPageSize(mux, f, recoveryTestKey, 2); err != nil {
		t.Fatal(err)
	}
	q, nonce := "?symbol="+recoveryTestSymbol, strings.Repeat("1", 32)
	first := recoveryTestRequest(mux, q, nonce, "")
	p0 := recoveryParseTestPage(t, first)
	if p0.Offset != 0 || p0.Nonce != nonce || p0.ThroughSequence != 5 || p0.EventCount != 2 || p0.OrderCount != 2 ||
		p0.LotCount != 1 || p0.ReceiptCount != 2 || p0.Sealed || p0.NextCursor == "" || len(p0.Orders) != 2 ||
		len(p0.Lots) != 0 || len(p0.Receipts) != 0 || !bytes.Contains(p0.Orders[0], []byte("first")) || !bytes.Contains(p0.Orders[1], []byte("second")) {
		t.Fatalf("unexpected first page: %+v", p0)
	}
	same := recoveryTestRequest(mux, q, nonce, "")
	if f.loads.Load() != 1 || !bytes.Equal(first.Body.Bytes(), same.Body.Bytes()) {
		t.Fatal("replayed start was not pinned to its immutable snapshot")
	}
	p1r := recoveryTestRequest(mux, q, nonce, p0.NextCursor)
	p1 := recoveryParseTestPage(t, p1r)
	again := recoveryTestRequest(mux, q, nonce, p0.NextCursor)
	if !bytes.Equal(p1r.Body.Bytes(), again.Body.Bytes()) || p1.Offset != 2 || p1.NextCursor == "" || p1.Sealed ||
		p1.SnapshotID != p0.SnapshotID || len(p1.Orders) != 0 || len(p1.Lots) != 1 || len(p1.Receipts) != 1 ||
		!bytes.Contains(p1.Lots[0], []byte("third")) || !bytes.Contains(p1.Receipts[0], []byte("fourth")) {
		t.Fatalf("unexpected intermediate page: %+v", p1)
	}
	p2 := recoveryParseTestPage(t, recoveryTestRequest(mux, q, nonce, p1.NextCursor))
	if p2.Offset != 4 || p2.NextCursor == "" || p2.Sealed || len(p2.Receipts) != 1 ||
		!bytes.Contains(p2.Receipts[0], []byte("fifth")) || f.seals.Load() != 0 {
		t.Fatalf("unexpected last data page: %+v", p2)
	}
	f.change.Store(true)
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, nonce, p2.NextCursor), 409)
	f.change.Store(false)
	p3 := recoveryParseTestPage(t, recoveryTestRequest(mux, q, nonce, p2.NextCursor))
	p3again := recoveryParseTestPage(t, recoveryTestRequest(mux, q, nonce, p2.NextCursor))
	if p3.Offset != 5 || p3.NextCursor != "" || !p3.Sealed || p3.OrderCount != 2 || p3.LotCount != 1 || p3.ReceiptCount != 2 ||
		len(p3.Orders)+len(p3.Lots)+len(p3.Receipts) != 0 || !reflect.DeepEqual(p3, p3again) || f.seals.Load() != 3 {
		t.Fatalf("unexpected seal or unchecked replay: %+v", p3)
	}
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, nonce, p0.NextCursor), 409)
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, nonce, ""), 409)
	f.change.Store(true)
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, nonce, p2.NextCursor), 409)
}

func TestFuturesV2ReleaseSnapshotNoScopeOrCursorBypassAndExpiry(t *testing.T) {
	mux, f := http.NewServeMux(), &v2RecoveryFixture{}
	cfg := recoveryTestConfig()
	now := time.Unix(1234567, 0)
	cfg.now = func() time.Time { return now }
	if err := registerFuturesV2BookRecovery(mux, f, recoveryTestKey, cfg); err != nil {
		t.Fatal(err)
	}
	q, nonce := "?symbol="+recoveryTestSymbol, strings.Repeat("2", 32)
	for _, tc := range []struct {
		code int
		edit func(*http.Request)
	}{
		{403, func(r *http.Request) { r.Header.Del("X-Engine-Secret") }},
		{403, func(r *http.Request) { r.Header.Add("X-Engine-Secret", recoveryTestKey) }},
		{403, func(r *http.Request) { r.RemoteAddr = "192.0.2.1:1234" }},
		{403, func(r *http.Request) { r.Header.Set("Origin", "http://127.0.0.1:7777") }},
		{403, func(r *http.Request) { r.Header.Set("Cookie", "session=synthetic") }},
		{403, func(r *http.Request) { r.Header.Set("Authorization", "Bearer synthetic") }},
		{405, func(r *http.Request) { r.Method = http.MethodPost }},
		{400, func(r *http.Request) { r.Header.Add("X-Bitdx-Recovery-Nonce", nonce) }},
		{400, func(r *http.Request) { r.Header.Set("X-Bitdx-Recovery-Nonce", strings.Repeat("A", 32)) }},
		{400, func(r *http.Request) { r.URL.RawQuery += "&symbol=" + recoveryTestSymbol }},
		{400, func(r *http.Request) { r.URL.RawQuery += "&cursor=bad" }},
		{400, func(r *http.Request) { r.Header.Set("X-Bitdx-Recovery-Cursor", "") }},
	} {
		assertRecoveryFailure(t, recoveryTestRequest(mux, q, nonce, "", tc.edit), tc.code)
	}
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, "", ""), 400)
	if f.loads.Load() != 0 {
		t.Fatal("unauthorized or malformed request attempted a snapshot")
	}
	p := recoveryParseTestPage(t, recoveryTestRequest(mux, q, nonce, ""))
	bad := []byte(p.NextCursor)
	bad[10] ^= 1
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, nonce, string(bad)), 400)
	assertRecoveryFailure(t, recoveryTestRequest(mux, "?symbol=OTHER", nonce, p.NextCursor), 400)
	assertRecoveryFailure(t, recoveryTestRequest(mux, "?symbol=OTHER", nonce, ""), 400)
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, strings.Repeat("3", 32), p.NextCursor), 400)
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, nonce, p.NextCursor,
		func(r *http.Request) { r.Header.Add("X-Bitdx-Recovery-Cursor", p.NextCursor) }), 400)
	now = time.Unix(p.ExpiresUnix, 0)
	assertRecoveryFailure(t, recoveryTestRequest(mux, q, nonce, p.NextCursor), 409)
	if f.loads.Load() != 1 || f.seals.Load() != 0 {
		t.Fatal("rejected cursor attempted an expensive store method")
	}
}

func TestFuturesV2ReleaseSnapshotResourceBoundsAndEmptySeal(t *testing.T) {
	q := "?symbol=" + recoveryTestSymbol
	t.Run("cached plus concurrent starts bounded", func(t *testing.T) {
		mux := http.NewServeMux()
		wait, entered := make(chan struct{}), make(chan struct{})
		f := &v2RecoveryFixture{wait: wait, entered: entered}
		cfg := recoveryTestConfig()
		cfg.sessions = 1
		if err := registerFuturesV2BookRecovery(mux, f, recoveryTestKey, cfg); err != nil {
			t.Fatal(err)
		}
		first := make(chan *httptest.ResponseRecorder, 1)
		go func() { first <- recoveryTestRequest(mux, q, fmt.Sprintf("%032x", 1), "") }()
		<-entered
		assertRecoveryFailure(t, recoveryTestRequest(mux, q, fmt.Sprintf("%032x", 2), ""), 503)
		close(wait)
		recoveryParseTestPage(t, <-first)
		assertRecoveryFailure(t, recoveryTestRequest(mux, q, fmt.Sprintf("%032x", 2), ""), 503)
		if f.loads.Load() != 1 {
			t.Fatal("over-cap load started")
		}
	})
	t.Run("concurrent seals bounded", func(t *testing.T) {
		mux := http.NewServeMux()
		wait, entered := make(chan struct{}), make(chan struct{}, 2)
		f := &v2RecoveryFixture{empty: true, sealWait: wait, sealEntered: entered}
		cfg := recoveryTestConfig()
		cfg.sessions = 1
		if err := registerFuturesV2BookRecovery(mux, f, recoveryTestKey, cfg); err != nil {
			t.Fatal(err)
		}
		nonce := fmt.Sprintf("%032x", 99)
		p := recoveryParseTestPage(t, recoveryTestRequest(mux, q, nonce, ""))
		first := make(chan *httptest.ResponseRecorder, 1)
		go func() { first <- recoveryTestRequest(mux, q, nonce, p.NextCursor) }()
		<-entered
		extra := make(chan *httptest.ResponseRecorder, 1)
		go func() { extra <- recoveryTestRequest(mux, q, nonce, p.NextCursor) }()
		select {
		case out := <-extra:
			close(wait)
			assertRecoveryFailure(t, out, 503)
		case <-time.After(time.Second):
			close(wait)
			t.Fatal("concurrent terminal proof did not honor its resource cap")
		}
		out := recoveryParseTestPage(t, <-first)
		if !out.Sealed || f.seals.Load() != 1 {
			t.Fatal("bounded concurrent proof did not leave a usable exact seal")
		}
	})
	t.Run("empty and sequential retire bounded tombstones", func(t *testing.T) {
		mux, f := http.NewServeMux(), &v2RecoveryFixture{empty: true}
		cfg := recoveryTestConfig()
		cfg.sessions = 1
		var random []byte
		for i := 0; i < 16; i++ {
			random = append(random, bytes.Repeat([]byte{byte(i + 1)}, 16)...)
		}
		cfg.random = bytes.NewReader(random)
		if err := registerFuturesV2BookRecovery(mux, f, recoveryTestKey, cfg); err != nil {
			t.Fatal(err)
		}
		var oldest string
		for i := 1; i <= 9; i++ {
			nonce := fmt.Sprintf("%032x", i)
			p := recoveryParseTestPage(t, recoveryTestRequest(mux, q, nonce, ""))
			if p.Sealed || p.Offset != 0 || p.NextCursor == "" {
				t.Fatalf("empty data page was not distinct: %+v", p)
			}
			if i == 1 {
				oldest = p.NextCursor
			}
			if p = recoveryParseTestPage(t, recoveryTestRequest(mux, q, nonce, p.NextCursor)); !p.Sealed || p.NextCursor != "" {
				t.Fatalf("empty snapshot was not sealed separately: %+v", p)
			}
		}
		assertRecoveryFailure(t, recoveryTestRequest(mux, q, fmt.Sprintf("%032x", 1), oldest), 409)
	})
	for _, item := range []struct {
		name         string
		bytes, cache int
	}{
		{"wire page bound", 256, 16384}, {"whole cache bound", 4096, 40},
	} {
		t.Run(item.name, func(t *testing.T) {
			mux, f := http.NewServeMux(), &v2RecoveryFixture{}
			cfg := recoveryTestConfig()
			cfg.pageBytes, cfg.snapshotBytes = item.bytes, item.cache
			if err := registerFuturesV2BookRecovery(mux, f, recoveryTestKey, cfg); err != nil {
				t.Fatal(err)
			}
			assertRecoveryFailure(t, recoveryTestRequest(mux, q, fmt.Sprintf("%032x", 1), ""), 503)
		})
	}
}

type v2RecoveryLargeFixture struct {
	snapshot     repo.FuturesV2BookSnapshot
	loads, seals atomic.Int64
}

func (f *v2RecoveryLargeFixture) LoadBookRecovery(_ context.Context, _ string) (repo.FuturesV2BookSnapshot, error) {
	f.loads.Add(1)
	return f.snapshot, nil
}
func (f *v2RecoveryLargeFixture) CheckBookRecoveryWatermark(_ context.Context, symbol string, w repo.FuturesV2BookWatermark) error {
	f.seals.Add(1)
	if symbol != f.snapshot.Symbol || w != f.snapshot.Watermark {
		return futuresv2wire.ErrConflict
	}
	return nil
}

func TestFuturesV2ReleaseSnapshotBiggerThanOldSingleResponse(t *testing.T) {
	// HTTP-envelope test uses a synthetic verified-store fixture, not a
	// production test or a large financial PostgreSQL run.
	const rows = 4500
	mux := http.NewServeMux()
	wm := repo.FuturesV2BookWatermark{ThroughSequence: rows, EventCount: rows, StateDigest: strings.Repeat("d", 64)}
	f := &v2RecoveryLargeFixture{snapshot: repo.FuturesV2BookSnapshot{Symbol: recoveryTestSymbol, ThroughSequence: rows, Watermark: wm}}
	for i := range rows {
		oid := fmt.Sprintf("order-%05d-%s", i, strings.Repeat("x", 68))
		f.snapshot.Orders = append(f.snapshot.Orders, repo.FuturesV2BookOrder{OrderID: oid, UserID: strings.Repeat("u", 60),
			PolicyID: "fixture-policy", Side: "SHORT", Version: 1, QuantityRaw: 100000, OriginalQuantityRaw: 100000,
			LimitPriceRaw: 100000000, MaxPriceRaw: 100000000, Leverage: 2, RiskRaw: 50, FeeRaw: 2, OpeningRaw: 1, Priority: int64(i + 1),
			TimeInForce: "GTC"})
		f.snapshot.Receipts = append(f.snapshot.Receipts, futuresv2wire.Receipt{EffectID: oid, Symbol: recoveryTestSymbol, Kind: "reserve", Version: 1, Status: "applied"})
	}
	raw, e := json.Marshal(f.snapshot)
	if e != nil || len(raw) <= recoveryMaxPageBytes {
		t.Fatalf("fixture did not exceed the previous single-response cap: %d %v", len(raw), e)
	}
	if e = RegisterFuturesV2BookRecovery(mux, f, recoveryTestKey); e != nil {
		t.Fatal(e)
	}
	nonce, q, next := strings.Repeat("9", 32), "?symbol="+recoveryTestSymbol, ""
	orders, receipts, offset, pages, encoded := 0, 0, 0, 0, 0
	for {
		w := recoveryTestRequest(mux, q, nonce, next)
		p := recoveryParseTestPage(t, w)
		n := len(p.Orders) + len(p.Receipts)
		if w.Body.Len() > recoveryMaxPageBytes || p.Offset != offset || p.OrderCount != rows || p.ReceiptCount != rows || n > 256 {
			t.Fatal("response exceeded bounds or left a gap")
		}
		encoded += w.Body.Len()
		offset += n
		orders += len(p.Orders)
		receipts += len(p.Receipts)
		pages++
		if p.Sealed {
			break
		}
		if pages > 40 || p.NextCursor == "" {
			t.Fatal("fixture did not reach a complete signed seal")
		}
		next = p.NextCursor
	}
	if encoded <= recoveryMaxPageBytes || orders != rows || receipts != rows || pages < 2 || f.loads.Load() != 1 || f.seals.Load() != 1 {
		t.Fatalf("large cut did not stream from one frozen read: bytes=%d orders=%d receipts=%d pages=%d", encoded, orders, receipts, pages)
	}
	t.Logf("paged and sealed %d bytes across %d responses", encoded, pages)
}
