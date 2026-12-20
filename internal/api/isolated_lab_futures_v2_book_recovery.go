//go:build bitdx_isolated_lab

package api

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"regexp"
	"sync"
	"time"

	"github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const (
	FuturesV2BookRecoveryPath           = "/internal/v2/futures/book-recovery"
	FuturesV2RestrictedBookRecoveryPath = "/internal/v2/futures/restricted-book-recovery"
	recoveryNonceHeader                 = "X-Bitdx-Recovery-Nonce"
	recoveryCursorHeader                = "X-Bitdx-Recovery-Cursor"
	recoverySignatureHeader             = "X-Bitdx-Recovery-Signature"
	recoveryCursorDomain                = "BitDx Futures V2 recovery cursor v3\x00"
	recoveryPageDomain                  = "BitDx Futures V2 recovery page v3\x00"
	restrictedRecoveryPageDomain        = "BitDx Futures V2 restricted recovery page v3\x00"
	restrictedRecoveryCursorDomain      = "BitDx Futures V2 restricted recovery cursor v3\x00"
	recoveryCursorPayload               = 16 + 8 + 4
	recoveryLimitRows                   = 300000
	recoveryMaxPageBytes                = 2 << 20
)

var (
	futuresV2RecoverySymbol = regexp.MustCompile(`^[A-Z0-9][A-Z0-9_-]{0,63}$`)
	recoveryNonceFormat     = regexp.MustCompile(`^[0-9a-f]{32}$`)
	recoveryDigestFormat    = regexp.MustCompile(`^[0-9a-f]{64}$`)
)

type FuturesV2BookSnapshotStore interface {
	LoadBookRecovery(context.Context, string) (repo.FuturesV2BookSnapshot, error)
	CheckBookRecoveryWatermark(context.Context, string, repo.FuturesV2BookWatermark) error
}

type FuturesV2RestrictedBookSnapshotStore interface {
	LoadRestrictedBookRecovery(context.Context, string) (repo.FuturesV2BookSnapshot, error)
	CheckRestrictedBookRecoveryWatermark(context.Context, string, repo.FuturesV2BookWatermark, repo.FuturesV2BookRestriction) error
}

type recoveryCaps struct {
	rows, pageBytes, snapshotBytes, sessions int
	ttl                                      time.Duration
	now                                      func() time.Time
	random                                   io.Reader
}

type recoverySession struct {
	id                                 [16]byte
	symbol                             string
	nonce                              string
	expires                            int64
	watermark                          repo.FuturesV2BookWatermark
	restriction                        *repo.FuturesV2BookRestriction
	orderCount, lotCount, receiptCount int
	sealed                             bool
	sealSerial                         uint64
	orders                             []json.RawMessage
	lots                               []json.RawMessage
	receipts                           []json.RawMessage
}

type recoveryPage struct {
	Version         int                            `json:"version"`
	Symbol          string                         `json:"symbol"`
	Nonce           string                         `json:"nonce"`
	StateDigest     string                         `json:"stateDigest"`
	Restriction     *repo.FuturesV2BookRestriction `json:"restriction,omitempty"`
	SnapshotID      string                         `json:"snapshotId"`
	ThroughSequence int64                          `json:"throughSequence"`
	EventCount      int64                          `json:"eventCount"`
	ExpiresUnix     int64                          `json:"expiresUnix"`
	OrderCount      int                            `json:"orderCount"`
	LotCount        int                            `json:"lotCount"`
	ReceiptCount    int                            `json:"receiptCount"`
	Offset          int                            `json:"offset"`
	NextCursor      string                         `json:"nextCursor"`
	Sealed          bool                           `json:"sealed"`
	Orders          []json.RawMessage              `json:"orders"`
	Lots            []json.RawMessage              `json:"lots"`
	Receipts        []json.RawMessage              `json:"receipts"`
}

type recoveryHandler struct {
	store                                 FuturesV2BookSnapshotStore
	restricted                            FuturesV2RestrictedBookSnapshotStore
	path, scope, pageDomain, cursorDomain string
	secret                                []byte
	caps                                  recoveryCaps
	mu                                    sync.Mutex
	starting                              map[string]struct{}
	active                                map[[16]byte]*recoverySession
	nonces                                map[string]*recoverySession
	activeCount                           int
	sealSerial                            uint64
	sealSlots                             chan struct{}
}

// RegisterFuturesV2BookRecovery mounts an opted-in local-only reconciliation
// route. A sealed snapshot does not grant an exclusive matcher lease.
func RegisterFuturesV2BookRecovery(mux *http.ServeMux, store FuturesV2BookSnapshotStore, secret string) error {
	return RegisterFuturesV2BookRecoveryWithPageSize(mux, store, secret, 256)
}

// RegisterFuturesV2BookRecoveryWithPageSize sets a service-side page row limit;
// clients cannot choose sizes or increase the byte and session limits.
func RegisterFuturesV2BookRecoveryWithPageSize(mux *http.ServeMux, store FuturesV2BookSnapshotStore, secret string, maxRows int) error {
	return registerFuturesV2BookRecovery(mux, store, secret, recoveryCaps{
		rows: maxRows, pageBytes: recoveryMaxPageBytes, snapshotBytes: 16 << 20, sessions: 4,
		ttl: time.Minute, now: time.Now, random: rand.Reader,
	})
}

func registerFuturesV2BookRecovery(mux *http.ServeMux, store FuturesV2BookSnapshotStore, secret string, caps recoveryCaps) error {
	return registerFuturesV2BookRecoveryMode(mux, store, nil, secret, "", caps)
}

func RegisterFuturesV2RestrictedBookRecoveryWithPageSize(mux *http.ServeMux, store FuturesV2RestrictedBookSnapshotStore, secret, symbol string, maxRows int) error {
	if store == nil || !futuresV2RecoverySymbol.MatchString(symbol) {
		return errors.New("missing isolated restricted recovery scope")
	}
	return registerFuturesV2BookRecoveryMode(mux, nil, store, secret, symbol, recoveryCaps{
		rows: maxRows, pageBytes: recoveryMaxPageBytes, snapshotBytes: 16 << 20, sessions: 4,
		ttl: 15 * time.Second, now: time.Now, random: rand.Reader,
	})
}

func registerFuturesV2BookRecoveryMode(mux *http.ServeMux, store FuturesV2BookSnapshotStore, restricted FuturesV2RestrictedBookSnapshotStore, secret, symbol string, caps recoveryCaps) error {
	if mux == nil || (store == nil) == (restricted == nil) || !futuresV2Token.MatchString(secret) ||
		caps.rows < 1 || caps.rows > recoveryLimitRows || caps.pageBytes < 1 || caps.pageBytes > recoveryMaxPageBytes ||
		caps.snapshotBytes < 1 || caps.sessions < 1 || caps.ttl < time.Second || caps.now == nil || caps.random == nil {
		return errors.New("isolated book recovery configuration is incomplete")
	}
	h := &recoveryHandler{store: store, restricted: restricted, path: FuturesV2BookRecoveryPath, scope: symbol, pageDomain: recoveryPageDomain, cursorDomain: recoveryCursorDomain, secret: []byte(secret), caps: caps, starting: make(map[string]struct{}), active: make(map[[16]byte]*recoverySession), nonces: make(map[string]*recoverySession), sealSlots: make(chan struct{}, caps.sessions)}
	if restricted != nil {
		h.path = FuturesV2RestrictedBookRecoveryPath
		h.pageDomain = restrictedRecoveryPageDomain
		h.cursorDomain = restrictedRecoveryCursorDomain
	}
	mux.HandleFunc(h.path, h.serve)
	return nil
}

func (h *recoveryHandler) serve(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	peer, _, err := net.SplitHostPort(r.RemoteAddr)
	ip := net.ParseIP(peer)
	tokens := r.Header.Values("X-Engine-Secret")
	if err != nil || ip == nil || !ip.IsLoopback() || len(tokens) != 1 ||
		subtle.ConstantTimeCompare([]byte(tokens[0]), h.secret) != 1 ||
		len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("Origin")) != 0 ||
		len(r.Header.Values("Cookie")) != 0 || len(r.Header.Values("Sec-Fetch-Site")) != 0 {
		futuresV2Error(w, 403, "forbidden")
		return
	}
	if r.Method != http.MethodGet {
		w.Header().Set("Allow", "GET")
		futuresV2Error(w, 405, "method_not_allowed")
		return
	}
	q := r.URL.Query()
	symbol := q.Get("symbol")
	cursors := r.Header.Values(recoveryCursorHeader)
	nonces := r.Header.Values(recoveryNonceHeader)
	if r.URL.Path != h.path || r.URL.EscapedPath() != h.path || (h.scope != "" && symbol != h.scope) ||
		len(q) != 1 || len(q["symbol"]) != 1 || r.URL.RawQuery != "symbol="+symbol ||
		!futuresV2RecoverySymbol.MatchString(symbol) || r.ContentLength != 0 || len(r.TransferEncoding) != 0 || len(cursors) > 1 || len(nonces) != 1 || !recoveryNonceFormat.MatchString(nonces[0]) {
		futuresV2Error(w, 400, "invalid_request")
		return
	}
	ctx, stop := context.WithTimeout(r.Context(), 8*time.Second)
	defer stop()
	if len(cursors) == 0 {
		h.start(ctx, w, symbol, nonces[0])
		return
	}
	id, expiry, offset, ok := h.parseCursor(symbol, nonces[0], cursors[0])
	if !ok {
		futuresV2Error(w, 400, "invalid_request")
		return
	}
	h.mu.Lock()
	now := h.caps.now().Unix()
	h.purgeLocked(now)
	s := h.active[id]
	h.mu.Unlock()
	if s == nil || s.symbol != symbol || s.nonce != nonces[0] || s.expires != expiry || expiry <= now || offset > s.total() {
		futuresV2Error(w, 409, "recovery_fenced")
		return
	}
	seal := offset == s.total()
	if s.sealed && !seal {
		futuresV2Error(w, 409, "recovery_fenced")
		return
	}
	if seal {
		select {
		case h.sealSlots <- struct{}{}:
			defer func() { <-h.sealSlots }()
		case <-ctx.Done():
			futuresV2Error(w, 503, "unavailable")
			return
		default:
			futuresV2Error(w, 503, "unavailable")
			return
		}
		var err error
		if h.restricted != nil {
			err = h.restricted.CheckRestrictedBookRecoveryWatermark(ctx, symbol, s.watermark, *s.restriction)
		} else {
			err = h.store.CheckBookRecoveryWatermark(ctx, symbol, s.watermark)
		}
		if err != nil {
			recoveryStoreError(w, err)
			return
		}
		if ctx.Err() != nil || !h.retire(s) {
			futuresV2Error(w, 409, "recovery_fenced")
			return
		}
	}
	out, err := h.page(s, offset, seal)
	if err != nil {
		recoveryStoreError(w, err)
		return
	}
	h.respond(w, out)
}

func (h *recoveryHandler) start(ctx context.Context, w http.ResponseWriter, symbol, nonce string) {
	h.mu.Lock()
	h.purgeLocked(h.caps.now().Unix())
	if prior := h.nonces[nonce]; prior != nil {
		h.mu.Unlock()
		if prior.symbol != symbol {
			futuresV2Error(w, 400, "invalid_request")
			return
		}
		if prior.sealed {
			futuresV2Error(w, 409, "recovery_fenced")
			return
		}
		out, err := h.page(prior, 0, false)
		if err != nil {
			recoveryStoreError(w, err)
			return
		}
		h.respond(w, out)
		return
	}
	_, alreadyStarting := h.starting[nonce]
	if alreadyStarting || len(h.starting)+h.activeCount >= h.caps.sessions {
		h.mu.Unlock()
		futuresV2Error(w, 503, "unavailable")
		return
	}
	h.starting[nonce] = struct{}{}
	defer func() {
		h.mu.Lock()
		delete(h.starting, nonce)
		h.mu.Unlock()
	}()
	h.mu.Unlock()

	var snap repo.FuturesV2BookSnapshot
	var err error
	if h.restricted != nil {
		snap, err = h.restricted.LoadRestrictedBookRecovery(ctx, symbol)
	} else {
		snap, err = h.store.LoadBookRecovery(ctx, symbol)
	}
	if err != nil {
		recoveryStoreError(w, err)
		return
	}
	s, err := h.freeze(symbol, nonce, snap)
	if err != nil {
		recoveryStoreError(w, err)
		return
	}
	h.mu.Lock() // protects the injected random source during concurrent starts
	_, err = io.ReadFull(h.caps.random, s.id[:])
	h.mu.Unlock()
	if err != nil {
		recoveryStoreError(w, err)
		return
	}
	s.expires = h.caps.now().Add(h.caps.ttl).Unix()
	out, err := h.page(s, 0, false)
	if err != nil {
		recoveryStoreError(w, err)
		return
	}
	h.mu.Lock()
	h.purgeLocked(h.caps.now().Unix())
	_, collision := h.active[s.id]
	if !collision && ctx.Err() == nil && h.caps.now().Unix() < s.expires {
		h.active[s.id] = s
		h.activeCount++
		h.nonces[s.nonce] = s
	} else {
		err = errors.New("book recovery session was not cached")
	}
	h.mu.Unlock()
	if err != nil {
		recoveryStoreError(w, err)
		return
	}
	h.respond(w, out)
}

func (h *recoveryHandler) freeze(symbol, nonce string, snap repo.FuturesV2BookSnapshot) (*recoverySession, error) {
	m := snap.Watermark
	if (h.restricted != nil) != (snap.Restriction != nil) {
		return nil, errors.New("wrong recovery transcript class")
	}
	var restriction *repo.FuturesV2BookRestriction
	if snap.Restriction != nil {
		x := *snap.Restriction
		if !f2WindowIdentifier.MatchString(x.WindowID) || x.WindowVersion < 1 || x.PendingCount < 1 || x.LiabilityRaw <= 0 ||
			x.EscrowRaw < x.LiabilityRaw || !recoveryDigestFormat.MatchString(x.ProofDigest) {
			return nil, errors.New("invalid restricted recovery snapshot")
		}
		restriction = &x
	}
	if snap.Symbol != symbol || m.ThroughSequence != snap.ThroughSequence || m.ThroughSequence < 0 ||
		m.EventCount < 0 || m.EventCount > m.ThroughSequence || (m.EventCount == 0) != (m.ThroughSequence == 0) ||
		!recoveryDigestFormat.MatchString(m.StateDigest) || m.EventCount != int64(len(snap.Receipts)) ||
		len(snap.Orders) > recoveryLimitRows || len(snap.Lots) > recoveryLimitRows || len(snap.Receipts) > recoveryLimitRows ||
		len(snap.Orders)+len(snap.Lots)+len(snap.Receipts) > recoveryLimitRows {
		return nil, errors.New("invalid book recovery snapshot")
	}
	s := &recoverySession{symbol: symbol, nonce: nonce, watermark: m, restriction: restriction, orderCount: len(snap.Orders), lotCount: len(snap.Lots), receiptCount: len(snap.Receipts)}
	budget := h.caps.snapshotBytes
	var err error
	// Include accounting overhead for the raw-message descriptors, not only
	// the encoded values. Keep each row below the maximum one-row page size.
	if s.orders, err = freezeRecoveryRows(snap.Orders, &budget, h.caps.pageBytes-768); err != nil {
		return nil, err
	}
	if s.lots, err = freezeRecoveryRows(snap.Lots, &budget, h.caps.pageBytes-768); err != nil {
		return nil, err
	}
	if s.receipts, err = freezeRecoveryRows(snap.Receipts, &budget, h.caps.pageBytes-768); err != nil {
		return nil, err
	}
	return s, nil
}

func freezeRecoveryRows[T any](rows []T, budget *int, maxRow int) ([]json.RawMessage, error) {
	if len(rows) > *budget/24 {
		return nil, errors.New("book recovery cache limit exceeded")
	}
	out := make([]json.RawMessage, len(rows))
	*budget -= len(rows) * 24
	for i, row := range rows {
		b, err := json.Marshal(row)
		if err != nil || len(b) > maxRow || len(b) > *budget {
			return nil, errors.New("book recovery cache or row limit exceeded")
		}
		*budget -= len(b)
		out[i] = b
	}
	return out, nil
}

func (s *recoverySession) total() int { return s.orderCount + s.lotCount + s.receiptCount }

func (h *recoveryHandler) purgeLocked(now int64) {
	for id, s := range h.active {
		if s.expires <= now {
			h.removeLocked(id, s)
		}
	}
}

func (h *recoveryHandler) removeLocked(id [16]byte, s *recoverySession) {
	delete(h.active, id)
	delete(h.nonces, s.nonce)
	if !s.sealed {
		h.activeCount--
	}
}

func (h *recoveryHandler) retire(s *recoverySession) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.purgeLocked(h.caps.now().Unix())
	current := h.active[s.id]
	if current == nil || current.nonce != s.nonce || current.expires != s.expires || current.watermark != s.watermark {
		return false
	}
	if current.sealed {
		return true
	}
	tomb := *current
	tomb.orders, tomb.lots, tomb.receipts = nil, nil, nil
	tomb.sealed = true
	h.sealSerial++
	tomb.sealSerial = h.sealSerial
	h.active[s.id], h.nonces[s.nonce] = &tomb, &tomb
	h.activeCount--
	if len(h.active)-h.activeCount > h.caps.sessions*4 {
		var oldest *recoverySession
		for _, candidate := range h.active {
			if candidate.sealed && (oldest == nil || candidate.sealSerial < oldest.sealSerial) {
				oldest = candidate
			}
		}
		h.removeLocked(oldest.id, oldest)
	}
	return true
}

func (h *recoveryHandler) page(s *recoverySession, offset int, sealed bool) ([]byte, error) {
	page := recoveryPage{
		Version: 3, Symbol: s.symbol, Nonce: s.nonce, StateDigest: s.watermark.StateDigest, SnapshotID: hex.EncodeToString(s.id[:]), ThroughSequence: s.watermark.ThroughSequence,
		EventCount: s.watermark.EventCount, ExpiresUnix: s.expires, Restriction: s.restriction,
		OrderCount: s.orderCount, LotCount: s.lotCount, ReceiptCount: s.receiptCount, Offset: offset, Sealed: sealed,
		Orders: []json.RawMessage{}, Lots: []json.RawMessage{}, Receipts: []json.RawMessage{},
	}
	if !sealed {
		end := offset
		// Reserve a conservative bound for the fixed page envelope. Enforce
		// the exact marshaled limit below as well. Do not marshal huge pages.
		budget := h.caps.pageBytes - 768
		for end < s.total() && end-offset < h.caps.rows {
			var row json.RawMessage
			switch {
			case end < len(s.orders):
				row = s.orders[end]
			case end < len(s.orders)+len(s.lots):
				row = s.lots[end-len(s.orders)]
			default:
				row = s.receipts[end-len(s.orders)-len(s.lots)]
			}
			if len(row)+1 > budget && end > offset {
				break
			}
			budget -= len(row) + 1
			switch {
			case end < len(s.orders):
				page.Orders = append(page.Orders, row)
			case end < len(s.orders)+len(s.lots):
				page.Lots = append(page.Lots, row)
			default:
				page.Receipts = append(page.Receipts, row)
			}
			end++
		}
		page.NextCursor = h.cursor(s, end)
	}
	out, err := json.Marshal(page)
	if err != nil || len(out) > h.caps.pageBytes {
		return nil, errors.New("book recovery page limit exceeded")
	}
	return out, nil
}

func (h *recoveryHandler) mac(domain string, chunks ...[]byte) []byte {
	m := hmac.New(sha256.New, h.secret)
	_, _ = io.WriteString(m, domain)
	for _, b := range chunks {
		_, _ = m.Write(b)
	}
	return m.Sum(nil)
}

func (h *recoveryHandler) cursor(s *recoverySession, offset int) string {
	var p [recoveryCursorPayload]byte
	copy(p[:16], s.id[:])
	binary.BigEndian.PutUint64(p[16:24], uint64(s.expires))
	binary.BigEndian.PutUint32(p[24:], uint32(offset))
	return base64.RawURLEncoding.EncodeToString(append(p[:], h.mac(h.cursorDomain, []byte(s.symbol), []byte{0}, []byte(s.nonce), []byte{0}, p[:])...))
}

func (h *recoveryHandler) parseCursor(symbol, nonce, token string) (id [16]byte, expires int64, offset int, ok bool) {
	if len(token) != base64.RawURLEncoding.EncodedLen(recoveryCursorPayload+sha256.Size) {
		return
	}
	b, err := base64.RawURLEncoding.Strict().DecodeString(token)
	if err != nil || len(b) != recoveryCursorPayload+sha256.Size || base64.RawURLEncoding.EncodeToString(b) != token {
		return
	}
	p := b[:recoveryCursorPayload]
	if !hmac.Equal(h.mac(h.cursorDomain, []byte(symbol), []byte{0}, []byte(nonce), []byte{0}, p), b[recoveryCursorPayload:]) {
		return
	}
	copy(id[:], p[:16])
	expires = int64(binary.BigEndian.Uint64(p[16:24]))
	offset = int(binary.BigEndian.Uint32(p[24:]))
	return id, expires, offset, expires > 0 && offset >= 0 && offset <= recoveryLimitRows
}

func (h *recoveryHandler) respond(w http.ResponseWriter, raw []byte) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set(recoverySignatureHeader, hex.EncodeToString(h.mac(h.pageDomain, raw)))
	_, _ = w.Write(raw)
}

func recoveryStoreError(w http.ResponseWriter, err error) {
	if errors.Is(err, futuresv2wire.ErrConflict) {
		futuresV2Error(w, 409, "recovery_fenced")
	} else {
		futuresV2Error(w, 503, "unavailable")
	}
}
