package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"io"
	"mime"
	"net/http"
	"strconv"
)

type CrossV6CurrentRead func(context.Context, repo.StandardV2WriteIdentity, string) (w.CrossV6CurrentReadReply, error)
type CrossV6OriginalRead func(context.Context, repo.StandardV2WriteIdentity, string, string, string) (w.CrossV6OriginalReadReply, error)

func NewCrossV6CurrentPrivateEndpoint(g StandardV2SettlementEndpointGrant, s w.CrossV6ReadScope, read CrossV6CurrentRead) (http.Handler, error) {
	if read == nil {
		return nil, errors.New("exact Cross current reader required")
	}
	return newCrossV6ReadPrivateEndpoint(g, s, "", "", read, nil)
}
func NewCrossV6OriginalPrivateEndpoint(g StandardV2SettlementEndpointGrant, s w.CrossV6ReadScope, action, plan string, read CrossV6OriginalRead) (http.Handler, error) {
	if read == nil || !standardV2SettlementIdentity.MatchString(action) || !atomicV3HexDigest(plan) {
		return nil, errors.New("exact Cross original reader required")
	}
	return newCrossV6ReadPrivateEndpoint(g, s, action, plan, nil, read)
}
func newCrossV6ReadPrivateEndpoint(g StandardV2SettlementEndpointGrant, s w.CrossV6ReadScope, action, plan string, current CrossV6CurrentRead, original CrossV6OriginalRead) (http.Handler, error) {
	if !s.Valid() || s.ReleaseRef != g.ReleaseRef || s.ReleaseEpoch != g.ReleaseEpoch || s.Symbol != g.Contract || !standardV2SettlementWriter.MatchString(g.Writer) || !validSettlementClientURI(g.ClientURI) || (current == nil) == (original == nil) {
		return nil, errors.New("exact protected Cross read scope required")
	}
	path, mode := w.CrossV6CurrentReadPath, repo.StandardCrossV6CurrentReadMode
	if original != nil {
		path, mode = w.CrossV6OriginalReadPath, repo.StandardCrossV6OriginalReadMode
	}
	return http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.EscapedPath() != path || r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(out, r)
			return
		}
		if r.Method != http.MethodPost {
			out.Header().Set("Allow", "POST")
			writeError(out, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		uri, ok := verifiedSettlementClientURI(r)
		if !ok || uri != g.ClientURI || len(r.Header.Values("Origin")) != 0 || len(r.Header.Values("Cookie")) != 0 || len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("X-BitDx-Gateway-Ticket")) != 0 {
			writeError(out, http.StatusUnauthorized, "verified private Cross V6 reader required")
			return
		}
		one := func(n string) string {
			v := r.Header.Values(n)
			if len(v) != 1 {
				return ""
			}
			return v[0]
		}
		writer, epoch, lease := one("X-BitDx-Writer"), one("X-BitDx-Writer-Epoch"), one("X-BitDx-Lease-Token")
		gen, e := strconv.ParseInt(epoch, 10, 64)
		if e != nil || gen < 1 || strconv.FormatInt(gen, 10) != epoch || writer != g.Writer || !standardV2SettlementOpaque.MatchString(lease) {
			atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
			return
		}
		mt, params, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || mt != "application/json" || len(params) != 0 || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(out, r.Body, 1024)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		if e != nil || r.Context().Err() != nil {
			atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
			return
		}
		id := repo.StandardV2WriteIdentity{WriterID: g.Writer, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, Symbol: g.Contract, OrderMode: mode, LeaseToken: lease, Generation: gen}
		if current != nil {
			var q w.CrossV6CurrentReadRequest
			if !atomicV3Canonical(raw, &q) || q.Symbol != s.Symbol || q.OwnerID != s.OwnerID {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			v, e := current(r.Context(), id, q.OwnerID)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			if len(v.RosterBytes) == 0 || len(v.RosterBytes) > 4<<20 || len(v.HeadBytes) == 0 || len(v.HeadBytes) > 65536 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			v.RosterBytes = bytes.Clone(v.RosterBytes)
			v.HeadBytes = bytes.Clone(v.HeadBytes)
			hash := sha256.Sum256([]byte(lease))
			if !w.ValidateCrossV6CurrentReadScope(v, s, writer, hex.EncodeToString(hash[:]), gen) || r.Context().Err() != nil {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			b, e := json.Marshal(v)
			if e != nil || len(b) > w.CrossV6CurrentReplyMax || r.Context().Err() != nil {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, b, w.CrossV6CurrentReplyMax)
		} else {
			var q w.CrossV6OriginalReadRequest
			if !atomicV3Canonical(raw, &q) || q.Symbol != s.Symbol || q.OwnerID != s.OwnerID || q.ActionRef != action || q.PlanSHA256 != plan {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			v, e := original(r.Context(), id, q.OwnerID, q.ActionRef, q.PlanSHA256)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			if len(v.OriginalBytes) == 0 || len(v.OriginalBytes) > 16384 || len(v.BeforeRoster) == 0 || len(v.BeforeRoster) > 4<<20 || len(v.AfterRoster) == 0 || len(v.AfterRoster) > 4<<20 || len(v.BeforeHeads) == 0 || len(v.BeforeHeads) > 65536 || len(v.AfterHeads) == 0 || len(v.AfterHeads) > 65536 {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			v = w.CrossV6OriginalReadReply{OriginalBytes: bytes.Clone(v.OriginalBytes), BeforeRoster: bytes.Clone(v.BeforeRoster), AfterRoster: bytes.Clone(v.AfterRoster), BeforeHeads: bytes.Clone(v.BeforeHeads), AfterHeads: bytes.Clone(v.AfterHeads)}
			if !w.ValidateCrossV6OriginalReadScope(v, s, action, plan) || r.Context().Err() != nil {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			b, e := json.Marshal(v)
			if e != nil || len(b) > w.CrossV6OriginalReplyMax || r.Context().Err() != nil {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			atomicV3Raw(out, b, w.CrossV6OriginalReplyMax)
		}
	}), nil
}
