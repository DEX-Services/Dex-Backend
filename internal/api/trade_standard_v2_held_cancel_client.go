package api

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"mime"
	"net/http"

	"github.com/dex/dex-backend/internal/repo"
)

const StandardFuturesV2HeldCancelPath = "/internal/v2/futures/held/cancel"

// StandardV2HeldCancelClient reuses the exact same independently pinned
// private matcher transport validation as opening, but has no fallback or
// opening bearer proof. The matcher must resolve the pre-existing consent
// and verify a durable terminal native custody receipt before returning.
type StandardV2HeldCancelClient struct{ private *StandardV2HeldOpeningClient }

func NewStandardV2HeldCancelClient(c StandardV2HeldOpeningClientConfig) (*StandardV2HeldCancelClient, error) {
	p, e := NewStandardV2HeldOpeningClient(c)
	if e != nil {
		return nil, e
	}
	return &StandardV2HeldCancelClient{private: p}, nil
}
func (s *StandardV2HeldCancelClient) Close() { s.private.Close() }
func (s *StandardV2HeldCancelClient) CancelHeld(ctx context.Context, in StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error) {
	var zero StandardFuturesV2CancelResult
	if s == nil || s.private == nil || !repo.ValidOwnedCancelInput(in) || !s.private.symbols[in.Command.Symbol] ||
		in.ReleaseRef != s.private.release || in.ReleaseEpoch != s.private.epoch {
		return zero, repo.ErrStandardV2WriteInvalid
	}
	raw, _ := json.Marshal(in)
	r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.private.origin+StandardFuturesV2HeldCancelPath, bytes.NewReader(raw))
	if e != nil {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	r.Header.Set("Content-Type", "application/json")
	res, e := s.private.client.Do(r)
	if e != nil {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusConflict {
		return zero, repo.ErrStandardV2WriteConflict
	}
	if res.StatusCode != http.StatusOK {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	ct, _, err := mime.ParseMediaType(res.Header.Get("Content-Type"))
	if err != nil || ct != "application/json" || len(res.Header.Values("Content-Type")) != 1 || len(res.Header.Values("Content-Encoding")) != 0 {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	raw, e = io.ReadAll(io.LimitReader(res.Body, 8193))
	raw = bytes.TrimSpace(raw)
	var out StandardFuturesV2CancelResult
	if e != nil || len(raw) > 8192 || json.Unmarshal(raw, &out) != nil {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	canonical, _ := json.Marshal(out)
	if !bytes.Equal(canonical, raw) || !repo.ValidOwnedCancelResult(in, out) {
		return zero, repo.ErrStandardV2WriteUnavailable
	}
	return out, nil
}
