package futuresv2wire

import "bytes"

// ValidateNativeFeePrestateProjectionV1 is only an unsigned structural
// check on an already scoped native read. It never creates a verified
// prestate, checkpoint, consent, permission, or executable plan. Current
// authority requires independent signed checkpoint verification by the caller.
func ValidateNativeFeePrestateProjectionV1(raw []byte, releaseRef string, releaseEpoch int64, symbol, writerID string, generation int64, cumulative bool) bool {
	if len(raw) == 0 || len(raw) > 4<<20 || !ownerModeIDsV3(releaseRef, writerID) || releaseEpoch < 1 || generation < 1 || !ownerModeStockV3(symbol) {
		return false
	}
	raw = bytes.Clone(raw)
	var r nativePlanPrestateReadV1
	if !ownerModeReadObjectV3(raw, &r, "version", "lane", "releaseRef", "releaseEpoch", "symbol", "writerId", "writerGeneration", "sourceSequence", "bookSequence", "sourceSha256", "bookSha256", "sourceBytes", "bookBytes") || r.Version != 5 || r.Lane != OwnerFeeLaneV1 || r.CustodyLane != "" || r.ReleaseRef != releaseRef || r.ReleaseEpoch != releaseEpoch || r.Symbol != symbol || r.WriterID != writerID || r.WriterGeneration != generation || r.SourceSequence < 1 || r.BookSequence < 1 || !ownerModeDigestsV3(r.SourceSHA256, r.BookSHA256) {
		return false
	}
	b, ok := ownerModeRecoveryB64V3(r.BookBytes, ownerModeMaxRecoveryBookV3)
	if !ok || ownerModeDigestV3(b) != r.BookSHA256 {
		return false
	}
	s, ok := ownerModeRecoveryB64V3(r.SourceBytes, ownerFeeRecoverySourceMaxV5)
	if !ok || ownerModeDigestV3(s) != r.SourceSHA256 {
		return false
	}
	p := OwnerModePlanV3{Intent: OwnerModeIntentV3{ReleaseRef: releaseRef, ReleaseEpoch: releaseEpoch, Symbol: symbol}, WriterID: writerID, WriterGeneration: generation}
	_, ok = readOwnerFeeNativeImagesModeV5(p, ownerFeeRecoveryReadV5{PostSourceSequence: r.SourceSequence, PostBookSequence: r.BookSequence, PostBookSHA256: r.BookSHA256}, b, s, false, cumulative)
	return ok
}
