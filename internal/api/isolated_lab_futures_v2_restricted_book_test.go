//go:build bitdx_isolated_lab

package api

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type signedRestrictedFixture struct {
	v2RecoveryFixture
	changed bool
	proof   repo.FuturesV2BookRestriction
}

func (f *signedRestrictedFixture) LoadRestrictedBookRecovery(ctx context.Context, symbol string) (repo.FuturesV2BookSnapshot, error) {
	out, e := f.LoadBookRecovery(ctx, symbol)
	out.Restriction = &f.proof
	return out, e
}
func (f *signedRestrictedFixture) CheckRestrictedBookRecoveryWatermark(ctx context.Context, symbol string, watermark repo.FuturesV2BookWatermark, proof repo.FuturesV2BookRestriction) error {
	if f.changed || proof != f.proof {
		return w.ErrConflict
	}
	return f.CheckBookRecoveryWatermark(ctx, symbol, watermark)
}

func TestFuturesV2RestrictedBookSeparatesAudienceAndRevalidatesSeal(t *testing.T) {
	for _, change := range []bool{false, true} {
		mux := http.NewServeMux()
		f := &signedRestrictedFixture{proof: repo.FuturesV2BookRestriction{WindowID: "exact-pending", WindowVersion: 3, PendingCount: 1, LiabilityRaw: 18_000_000, EscrowRaw: 20_000_000, ProofDigest: strings.Repeat("b", 64)}}
		if e := RegisterFuturesV2RestrictedBookRecoveryWithPageSize(mux, f, recoveryTestKey, recoveryTestSymbol, 2); e != nil {
			t.Fatal(e)
		}
		if e := RegisterFuturesV2BookRecoveryWithPageSize(mux, &f.v2RecoveryFixture, recoveryTestKey, 2); e != nil {
			t.Fatal(e)
		}
		nonce := strings.Repeat("2", 32)
		get := func(path, cursor, secret, symbol string) *httptest.ResponseRecorder {
			req := httptest.NewRequest("GET", path+"?symbol="+symbol, nil)
			req.RemoteAddr = "127.0.0.1:1234"
			req.Header.Set("X-Engine-Secret", secret)
			req.Header.Set(recoveryNonceHeader, nonce)
			if cursor != "" {
				req.Header.Set(recoveryCursorHeader, cursor)
			}
			out := httptest.NewRecorder()
			mux.ServeHTTP(out, req)
			return out
		}
		p := FuturesV2RestrictedBookRecoveryPath
		assertRecoveryFailure(t, get(p, "", "", recoveryTestSymbol), 403)
		assertRecoveryFailure(t, get(p, "", recoveryTestKey, "ETH-PERP"), 400)
		first := get(p, "", recoveryTestKey, recoveryTestSymbol)
		read := func(rr *httptest.ResponseRecorder) recoveryPage {
			t.Helper()
			var b recoveryPage
			if rr.Code != 200 || json.Unmarshal(rr.Body.Bytes(), &b) != nil || b.Restriction == nil || *b.Restriction != f.proof ||
				b.Nonce != nonce || (b.NextCursor == "" && !b.Sealed) {
				t.Fatalf("invalid restricted page: %d %s", rr.Code, rr.Body.String())
			}
			mac := func(domain string) string {
				key := hmac.New(sha256.New, []byte(recoveryTestKey))
				key.Write([]byte(domain))
				key.Write(rr.Body.Bytes())
				return hex.EncodeToString(key.Sum(nil))
			}
			if rr.Header().Get(recoverySignatureHeader) != mac(restrictedRecoveryPageDomain) || rr.Header().Get(recoverySignatureHeader) == mac(recoveryPageDomain) {
				t.Fatal("restricted page not audience-bound")
			}
			return b
		}
		b := read(first)
		assertRecoveryFailure(t, get(FuturesV2BookRecoveryPath, b.NextCursor, recoveryTestKey, recoveryTestSymbol), 400)
		for consumed := 0; ; {
			consumed += len(b.Orders) + len(b.Lots) + len(b.Receipts)
			if consumed == b.OrderCount+b.LotCount+b.ReceiptCount {
				break
			}
			b = read(get(p, b.NextCursor, recoveryTestKey, recoveryTestSymbol))
		}
		f.changed = change
		seal := get(p, b.NextCursor, recoveryTestKey, recoveryTestSymbol)
		if change {
			assertRecoveryFailure(t, seal, 409)
		} else if !read(seal).Sealed {
			t.Fatal("no final seal")
		}
	}
}
