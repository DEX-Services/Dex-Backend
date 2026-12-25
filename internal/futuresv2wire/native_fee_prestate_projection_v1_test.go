package futuresv2wire

import (
	"encoding/json"
	"testing"
)

func TestNativeFeePrestateUnsignedProjectionExplicitV5(t *testing.T) {
	f := newFeeExitFixtureV5(t, "CANCEL")
	_, original, _, _ := f.seal(t, false)
	var read ownerFeeExitRecoveryReadV5
	if json.Unmarshal(original, &read) != nil {
		t.Fatal("fixture")
	}
	r := nativePlanPrestateReadV1{Version: 5, Lane: OwnerFeeLaneV1, ReleaseRef: read.ReleaseRef, ReleaseEpoch: read.ReleaseEpoch, Symbol: read.Symbol, WriterID: read.WriterID, WriterGeneration: read.WriterGeneration, SourceSequence: read.PostSourceSequence, BookSequence: read.PostBookSequence, SourceSHA256: read.PostSourceSHA256, BookSHA256: read.PostBookSHA256, SourceBytes: read.PostSourceBytes, BookBytes: read.PostBookBytes}
	check := func(q nativePlanPrestateReadV1, cumulative bool) bool {
		return ValidateNativeFeePrestateProjectionV1(feeRecoveryTestRawV5(t, q), r.ReleaseRef, r.ReleaseEpoch, r.Symbol, r.WriterID, r.WriterGeneration, cumulative)
	}
	if check(r, false) {
		t.Fatal("strict source accepts historical exit")
	}
	if !check(r, true) {
		t.Fatal("explicit cumulative source rejected")
	}
	q := r
	q.WriterGeneration++
	if check(q, true) {
		t.Fatal("wrong native writer")
	}
	q = r
	q.SourceSHA256 = modeFixtureHashV3("f")
	if check(q, true) {
		t.Fatal("false source hash")
	}
	// An ordinary prestate with no outcomes is valid under both structures.
	b := map[string]any{"version": 5, "lane": r.Lane, "releaseRef": r.ReleaseRef, "releaseEpoch": r.ReleaseEpoch, "symbol": r.Symbol, "bookSequence": r.BookSequence, "orders": []any{}}
	bRaw := feeRecoveryTestRawV5(t, b)
	src := map[string]any{"version": 5, "lane": r.Lane, "releaseRef": r.ReleaseRef, "releaseEpoch": r.ReleaseEpoch, "symbol": r.Symbol, "writerId": r.WriterID, "writerGeneration": r.WriterGeneration, "sourceSequence": r.SourceSequence, "bookSequence": r.BookSequence, "bookSha256": ownerModeDigestV3(bRaw), "custody": []any{}, "positions": []any{}, "feeRecipients": []any{}, "effects": []any{}, "feePostings": []any{}, "outcomes": []any{}, "outbox": []any{}}
	sRaw := feeRecoveryTestRawV5(t, src)
	q = r
	q.BookSHA256 = ownerModeDigestV3(bRaw)
	q.BookBytes = feeExitB64V5(bRaw)
	q.SourceSHA256 = ownerModeDigestV3(sRaw)
	q.SourceBytes = feeExitB64V5(sRaw)
	if !check(q, false) || !check(q, true) {
		t.Fatal("ordinary fee prestate denied")
	}
}
