package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"reflect"
	"strconv"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

// Independently provisioned recovery source, fixed purpose only. This
// interface never signs arbitrary bytes or exposes a generic proxy.
type AtomicV3RecoverySigner interface {
	SignOpening(context.Context, w.AtomicV3IndependentSignRequest) (w.AtomicV3IndependentSignReply, error)
	SignExit(context.Context, w.AtomicV3IndependentSignRequest) (w.AtomicV3IndependentSignReply, error)
}

func nilAtomicV3Signer(s AtomicV3RecoverySigner) bool {
	if s == nil {
		return true
	}
	v := reflect.ValueOf(s)
	switch v.Kind() {
	case reflect.Pointer, reflect.Map, reflect.Interface, reflect.Func, reflect.Slice, reflect.Chan:
		return v.IsNil()
	}
	return false
}

type AtomicV3OpenDispatch func(context.Context, repo.StandardV2WriteIdentity, w.OwnerModePlanV3, repo.AtomicV3PlanProof) (repo.AtomicV3ExecutionResult, error)
type AtomicV3ExitDispatch func(context.Context, repo.StandardV2WriteIdentity, repo.AtomicV3ExitPlan, repo.AtomicV3ExitProof) (repo.AtomicV3ExitResult, error)
type AtomicV3OriginalRead func(context.Context, repo.StandardV2WriteIdentity, string) ([]byte, error)
type AtomicV3BotOpenDispatch func(context.Context, repo.StandardV2WriteIdentity, w.OwnerModePlanV3, repo.AtomicV3PlanProof, repo.AtomicV3BotBinding, repo.AtomicV3BotGrantProof) (repo.AtomicV3ExecutionResult, error)
type AtomicV3BotCancelDispatch func(context.Context, repo.StandardV2WriteIdentity, repo.AtomicV3ExitPlan, repo.AtomicV3ExitProof, repo.AtomicV3BotCancelBinding, repo.AtomicV3BotCancelGrantProof) (repo.AtomicV3ExitResult, error)
type AtomicV3ProtectedBot struct{ BotID, OwnerID, BotSpecSHA256 string }
type AtomicV3BotTransport struct {
	Grants        []StandardV2SettlementEndpointGrant
	Bindings      []AtomicV3ProtectedBot
	OpeningIssuer repo.AtomicV3BotIssuerPin
	CancelIssuer  repo.AtomicV3BotCancelIssuerPin
	Open          AtomicV3BotOpenDispatch
	Cancel        AtomicV3BotCancelDispatch
}
type AtomicV3TransportAuthorities struct {
	Open                 AtomicV3OpenDispatch
	Exit                 AtomicV3ExitDispatch
	OpenRead, ExitRead   AtomicV3OriginalRead
	Checkpoint, Recovery repo.AtomicV3SignerPin
	Signer               AtomicV3RecoverySigner
	Bot                  *AtomicV3BotTransport
}

func atomicV3HexDigest(s string) bool {
	if len(s) != 64 {
		return false
	}
	b, e := hex.DecodeString(s)
	return e == nil && hex.EncodeToString(b) == s
}
func atomicV3GoodSigner(p repo.AtomicV3SignerPin) bool {
	return standardV2SettlementIdentity.MatchString(p.Ref) && len(p.PublicKey) == ed25519.PublicKeySize && !bytes.Equal(p.PublicKey, make([]byte, ed25519.PublicKeySize))
}
func atomicV3Grants(grants []StandardV2SettlementEndpointGrant) (map[string]StandardV2SettlementEndpointGrant, error) {
	if len(grants) == 0 || len(grants) > 9 {
		return nil, errors.New("exact private V3 scopes required")
	}
	out := make(map[string]StandardV2SettlementEndpointGrant, len(grants))
	for _, g := range grants {
		if !standardV2SettlementContract.MatchString(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) || !standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) || out[g.Contract].Contract != "" {
			return nil, errors.New("invalid private V3 scope")
		}
		out[g.Contract] = g
	}
	return out, nil
}
func atomicV3Canonical(raw []byte, out any) bool {
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	if d.Decode(out) != nil || d.Decode(new(any)) != io.EOF {
		return false
	}
	b, e := json.Marshal(out)
	return e == nil && bytes.Equal(b, raw)
}
func atomicV3OpenProof(r w.AtomicV3OpenRequest) (w.OwnerModePlanV3, repo.AtomicV3PlanProof, error) {
	p, e := w.DecodeOwnerModePlanV3(r.Plan)
	if e != nil || p.Intent.ReduceOnly || p.Intent.Symbol != r.Symbol || r.Makers == nil || len(r.Makers) != len(p.Fills) || len(r.OwnerSignature) != 64 || len(r.PolicySignature) != 64 || len(r.CheckpointSignature) != 64 || len(r.CheckpointManifest) == 0 || len(r.CheckpointManifest) > 8192 {
		return w.OwnerModePlanV3{}, repo.AtomicV3PlanProof{}, repo.ErrStandardV2WriteInvalid
	}
	m := make([]repo.AtomicV3MakerConsent, 0, len(r.Makers))
	for n, x := range r.Makers {
		if x.EffectID != p.Fills[n].Effect.EffectID || len(x.Signature) != 64 {
			return w.OwnerModePlanV3{}, repo.AtomicV3PlanProof{}, repo.ErrStandardV2WriteInvalid
		}
		m = append(m, repo.AtomicV3MakerConsent{EffectID: x.EffectID, Signature: x.Signature})
	}
	return p, repo.AtomicV3PlanProof{OwnerSignature: r.OwnerSignature, PolicySignature: r.PolicySignature, CheckpointManifest: r.CheckpointManifest, CheckpointSignature: r.CheckpointSignature, Makers: m}, nil
}
func atomicV3ExitProof(r w.AtomicV3ExitRequest) (repo.AtomicV3ExitPlan, repo.AtomicV3ExitProof, error) {
	var p repo.AtomicV3ExitPlan
	if len(r.Plan) == 0 || len(r.Plan) > 16384 || !atomicV3Canonical(r.Plan, &p) || p.Symbol != r.Symbol || len(r.FirstSignature) != 64 || len(r.PolicySignature) != 64 || len(r.CheckpointSignature) != 64 || len(r.CheckpointManifest) == 0 || len(r.CheckpointManifest) > 8192 {
		return p, repo.AtomicV3ExitProof{}, repo.ErrStandardV2WriteInvalid
	}
	seal, e := repo.EncodeAtomicV3ExitPlan(p)
	if e != nil || !bytes.Equal(seal, r.Plan) {
		return p, repo.AtomicV3ExitProof{}, repo.ErrStandardV2WriteInvalid
	}
	if p.Kind == "CANCEL" {
		if r.SecondSignature != nil || r.ClearingSignature != nil || r.MatchSignature != nil {
			return p, repo.AtomicV3ExitProof{}, repo.ErrStandardV2WriteInvalid
		}
	} else if len(r.SecondSignature) != 64 || len(r.ClearingSignature) != 64 || len(r.MatchSignature) != 64 {
		return p, repo.AtomicV3ExitProof{}, repo.ErrStandardV2WriteInvalid
	}
	return p, repo.AtomicV3ExitProof{FirstSignature: r.FirstSignature, SecondSignature: r.SecondSignature, PolicySignature: r.PolicySignature, ClearingSignature: r.ClearingSignature, MatchSignature: r.MatchSignature, CheckpointManifest: r.CheckpointManifest, CheckpointSignature: r.CheckpointSignature}, nil
}
func atomicV3WriteError(out http.ResponseWriter, e error) {
	switch {
	case errors.Is(e, repo.ErrStandardV2WriteInvalid):
		writeError(out, http.StatusBadRequest, "invalid private V3 authority request")
	case errors.Is(e, repo.ErrStandardV2WriteConflict), errors.Is(e, repo.ErrStandardV2WriteUnfunded):
		writeError(out, http.StatusConflict, "private V3 authority refused; reconcile")
	default:
		writeError(out, http.StatusServiceUnavailable, "private V3 result unknown; reconcile original")
	}
}

// The four raw endpoints and two signed observation endpoints are different
// outputs. Original raw bytes alone never assert current signed authority.
func atomicV3Raw(out http.ResponseWriter, raw []byte, max int) {
	if len(raw) == 0 || len(raw) > max || !json.Valid(raw) {
		atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
		return
	}
	out.Header().Set("Content-Type", "application/json")
	out.WriteHeader(http.StatusOK)
	_, _ = out.Write(raw)
}
func atomicV3CheckpointPin(id repo.StandardV2WriteIdentity, checkpoint, recovery repo.AtomicV3SignerPin, raw, sig []byte, now int64) (w.OwnerModeRecoveryPinV3, error) {
	var cm repo.AtomicV3CheckpointManifest
	var zero w.OwnerModeRecoveryPinV3
	if len(raw) == 0 || len(raw) > 8192 || len(sig) != 64 || !atomicV3Canonical(raw, &cm) || !ed25519.Verify(checkpoint.PublicKey, append([]byte("BITDX_FUTURES_V3_CHECKPOINT_V1\n"), raw...), sig) ||
		cm.Version != 3 || cm.ReleaseRef != id.ReleaseRef || cm.ReleaseEpoch != id.ReleaseEpoch || cm.Symbol != id.Symbol || cm.WriterID != id.WriterID || cm.WriterGeneration != id.Generation ||
		!standardV2SettlementIdentity.MatchString(cm.CheckpointRef) || cm.SourceSequence < 1 || cm.BookSequence < 1 || !atomicV3HexDigest(cm.SourceSHA256) || !atomicV3HexDigest(cm.BookSHA256) ||
		cm.ObservedUnix < 1 || cm.ObservedUnix > now || cm.ExpiresUnix <= now || cm.ExpiresUnix <= cm.ObservedUnix {
		return zero, repo.ErrStandardV2WriteConflict
	}
	lease := sha256.Sum256([]byte(id.LeaseToken))
	key := sha256.Sum256(checkpoint.PublicKey)
	return w.OwnerModeRecoveryPinV3{ReleaseRef: id.ReleaseRef, Symbol: id.Symbol, WriterID: id.WriterID, CurrentCheckpointRef: cm.CheckpointRef, ReleaseEpoch: id.ReleaseEpoch, WriterGeneration: id.Generation,
		CurrentSourceSequence: cm.SourceSequence, CurrentBookSequence: cm.BookSequence, CurrentSourceSHA256: cm.SourceSHA256, CurrentBookSHA256: cm.BookSHA256, LeaseSHA256: hex.EncodeToString(lease[:]),
		RecoverySignerRef: recovery.Ref, CheckpointSignerRef: checkpoint.Ref, CheckpointSignerSHA256: hex.EncodeToString(key[:]), RecoverySigner: bytes.Clone(recovery.PublicKey), ExpiresUnix: cm.ExpiresUnix}, nil
}
func atomicV3Observe(ctx context.Context, a AtomicV3TransportAuthorities, id repo.StandardV2WriteIdentity, r w.AtomicV3ObservationRequest, exit bool) (w.AtomicV3SignedObservationReply, int64, error) {
	var zero w.AtomicV3SignedObservationReply
	// Caller supplies independently signed checkpoint bytes, not a trusted
	// current-head claim. Exact role/lease and current native reader separately
	// establish observed state; external signer must return a valid signature.
	pin, e := atomicV3CheckpointPin(id, a.Checkpoint, a.Recovery, r.CurrentCheckpointManifest, r.CurrentCheckpointSignature, time.Now().Unix())
	if e != nil {
		return zero, 0, e
	}
	if exit {
		p, e := w.DecodeAtomicV3ExitPlan(r.Plan)
		if e != nil || p.Symbol != id.Symbol || p.ReleaseRef != id.ReleaseRef || p.ReleaseEpoch != id.ReleaseEpoch {
			return zero, 0, repo.ErrStandardV2WriteInvalid
		}
	} else {
		p, e := w.DecodeOwnerModePlanV3(r.Plan)
		if e != nil || p.Intent.Symbol != id.Symbol || p.Intent.ReleaseRef != id.ReleaseRef || p.Intent.ReleaseEpoch != id.ReleaseEpoch {
			return zero, 0, repo.ErrStandardV2WriteInvalid
		}
	}
	h := sha256.Sum256(r.Plan)
	digest := hex.EncodeToString(h[:])
	read := a.OpenRead
	if exit {
		read = a.ExitRead
	}
	raw, e := read(ctx, id, digest)
	if e != nil {
		return zero, 0, e
	}
	if len(raw) == 0 || len(raw) > 3<<20 {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	req := w.AtomicV3IndependentSignRequest{Symbol: id.Symbol, Plan: bytes.Clone(r.Plan), Reader: bytes.Clone(raw), CurrentCheckpointManifest: bytes.Clone(r.CurrentCheckpointManifest), CurrentCheckpointSignature: bytes.Clone(r.CurrentCheckpointSignature), WriterLeaseSHA256: pin.LeaseSHA256}
	var signed w.AtomicV3IndependentSignReply
	if exit {
		signed, e = a.Signer.SignExit(ctx, req)
	} else {
		signed, e = a.Signer.SignOpening(ctx, req)
	}
	if e != nil || ctx.Err() != nil {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	now := time.Now().Unix()
	var expires int64
	var valid bool
	if exit {
		v, e := w.VerifyAtomicV3ExitRecovery(pin, r.Plan, raw, signed.Manifest, signed.Signature, now)
		if e != nil {
			return zero, 0, repo.ErrStandardV2WriteUnavailable
		}
		expires, valid = v.ObservationExpiresUnix()
	} else {
		v, e := w.VerifyOwnerModeRecoveryV3(pin, r.Plan, raw, signed.Manifest, signed.Signature, now)
		if e != nil {
			return zero, 0, repo.ErrStandardV2WriteUnavailable
		}
		expires, valid = v.ObservationExpiresUnix()
	}
	if !valid || ctx.Err() != nil || expires <= time.Now().Unix() || pin.ExpiresUnix <= time.Now().Unix() {
		return zero, 0, repo.ErrStandardV2WriteUnavailable
	}
	if pin.ExpiresUnix < expires {
		expires = pin.ExpiresUnix
	}
	return w.AtomicV3SignedObservationReply{Reader: raw, Manifest: signed.Manifest, Signature: signed.Signature}, expires, nil
}

// Only the dedicated V3-only private listener constructs this endpoint.
// Fixed method/scope maps; no generic proxy, wallet, V1 or public routes.
func NewAtomicV3PrivateEndpoint(grants []StandardV2SettlementEndpointGrant, a AtomicV3TransportAuthorities) (http.Handler, error) {
	normal, e := atomicV3Grants(grants)
	if e != nil || a.Open == nil || a.Exit == nil || a.OpenRead == nil || a.ExitRead == nil || nilAtomicV3Signer(a.Signer) || !atomicV3GoodSigner(a.Checkpoint) || !atomicV3GoodSigner(a.Recovery) ||
		a.Checkpoint.Ref == a.Recovery.Ref || bytes.Equal(a.Checkpoint.PublicKey, a.Recovery.PublicKey) {
		return nil, errors.New("exact independent private V3 roles required")
	}
	a.Checkpoint.PublicKey = bytes.Clone(a.Checkpoint.PublicKey)
	a.Recovery.PublicKey = bytes.Clone(a.Recovery.PublicKey)
	var botGrants map[string]StandardV2SettlementEndpointGrant
	bots := map[string]AtomicV3ProtectedBot{}
	if a.Bot != nil {
		botCopy := *a.Bot
		a.Bot = &botCopy
		botGrants, e = atomicV3Grants(a.Bot.Grants)
		if e != nil || a.Bot.Open == nil || a.Bot.Cancel == nil || a.Bot.OpeningIssuer.Role != w.OpeningGrantIssuerRoleV1 || a.Bot.CancelIssuer.Role != w.CancelGrantIssuerRoleV1 ||
			!atomicV3GoodSigner(repo.AtomicV3SignerPin{Ref: a.Bot.OpeningIssuer.Ref, PublicKey: a.Bot.OpeningIssuer.PublicKey}) || !atomicV3GoodSigner(repo.AtomicV3SignerPin{Ref: a.Bot.CancelIssuer.Ref, PublicKey: a.Bot.CancelIssuer.PublicKey}) ||
			!standardV2SettlementIdentity.MatchString(a.Bot.OpeningIssuer.KeyRef) || !standardV2SettlementIdentity.MatchString(a.Bot.CancelIssuer.KeyRef) ||
			bytes.Equal(a.Bot.OpeningIssuer.PublicKey, a.Bot.CancelIssuer.PublicKey) || len(a.Bot.Bindings) == 0 || len(a.Bot.Bindings) > 4096 {
			return nil, errors.New("exact distinct bot role scope required")
		}
		for _, b := range a.Bot.Bindings {
			if !standardV2SettlementIdentity.MatchString(b.BotID) || !standardV2SettlementIdentity.MatchString(b.OwnerID) || !atomicV3HexDigest(b.BotSpecSHA256) || bots[b.BotID].BotID != "" {
				return nil, errors.New("invalid bot binding")
			}
			bots[b.BotID] = b
		}
		for symbol, b := range botGrants {
			n, ok := normal[symbol]
			if !ok || n.ReleaseRef != b.ReleaseRef || n.ReleaseEpoch != b.ReleaseEpoch || n.Writer != b.Writer {
				return nil, errors.New("bot scope not bound to same canonical writer")
			}
			for _, x := range normal {
				if x.ClientURI == b.ClientURI {
					return nil, errors.New("bot/user transport identity overlap")
				}
			}
		}
		a.Bot.OpeningIssuer.PublicKey = bytes.Clone(a.Bot.OpeningIssuer.PublicKey)
		a.Bot.CancelIssuer.PublicKey = bytes.Clone(a.Bot.CancelIssuer.PublicKey)
	}
	return http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		path := r.URL.EscapedPath()
		if r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(out, r)
			return
		}
		var limit int64
		switch path {
		case w.AtomicV3OpenPath:
			limit = 256 << 10
		case w.AtomicV3ExitPath:
			limit = 48 << 10
		case w.AtomicV3OpenOriginalPath, w.AtomicV3ExitOriginalPath:
			limit = 1024
		case w.AtomicV3OpenObservationPath:
			limit = 256 << 10
		case w.AtomicV3ExitObservationPath:
			limit = 48 << 10
		case w.AtomicV3BotOpenPath:
			limit = 280 << 10
		case w.AtomicV3BotCancelPath:
			limit = 64 << 10
		default:
			http.NotFound(out, r)
			return
		}
		bot := path == w.AtomicV3BotOpenPath || path == w.AtomicV3BotCancelPath
		if bot && a.Bot == nil {
			http.NotFound(out, r)
			return
		}
		if r.Method != http.MethodPost {
			out.Header().Set("Allow", "POST")
			writeError(out, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		uri, ok := verifiedSettlementClientURI(r)
		if !ok || len(r.Header.Values("Origin")) != 0 || len(r.Header.Values("Cookie")) != 0 || len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("X-BitDx-Gateway-Ticket")) != 0 {
			writeError(out, http.StatusUnauthorized, "verified private V3 identity required")
			return
		}
		one := func(name string) string {
			v := r.Header.Values(name)
			if len(v) != 1 {
				return ""
			}
			return v[0]
		}
		writer, epoch, lease := one("X-BitDx-Writer"), one("X-BitDx-Writer-Epoch"), one("X-BitDx-Lease-Token")
		gen, e := strconv.ParseInt(epoch, 10, 64)
		if e != nil || gen < 1 || strconv.FormatInt(gen, 10) != epoch || !standardV2SettlementWriter.MatchString(writer) || !standardV2SettlementOpaque.MatchString(lease) {
			atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
			return
		}
		mt, params, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || mt != "application/json" || len(params) != 0 || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(out, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(out, r.Body, limit)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		if e != nil {
			atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
			return
		}
		bind := func(symbol string, exit bool) (repo.StandardV2WriteIdentity, bool) {
			chosen := normal
			if bot {
				chosen = botGrants
			}
			g := chosen[symbol]
			if g.Contract == "" || g.Writer != writer || g.ClientURI != uri {
				return repo.StandardV2WriteIdentity{}, false
			}
			mode := repo.StandardV3AtomicOrderMode
			if exit {
				mode = repo.StandardV3AtomicExitMode
			}
			return repo.StandardV2WriteIdentity{WriterID: g.Writer, Symbol: g.Contract, ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, OrderMode: mode, LeaseToken: lease, Generation: gen}, true
		}
		deny := func() { writeError(out, http.StatusForbidden, "private V3 scope not authorized") }
		switch path {
		case w.AtomicV3OpenPath:
			var req w.AtomicV3OpenRequest
			if !atomicV3Canonical(raw, &req) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			id, ok := bind(req.Symbol, false)
			if !ok {
				deny()
				return
			}
			p, proof, e := atomicV3OpenProof(req)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			res, e := a.Open(r.Context(), id, p, proof)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			atomicV3Raw(out, res.Original, 512<<10)
		case w.AtomicV3ExitPath:
			var req w.AtomicV3ExitRequest
			if !atomicV3Canonical(raw, &req) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			id, ok := bind(req.Symbol, true)
			if !ok {
				deny()
				return
			}
			p, proof, e := atomicV3ExitProof(req)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			res, e := a.Exit(r.Context(), id, p, proof)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			atomicV3Raw(out, res.Original, 8192)
		case w.AtomicV3OpenOriginalPath, w.AtomicV3ExitOriginalPath:
			var req w.AtomicV3OriginalRequest
			if !atomicV3Canonical(raw, &req) || !atomicV3HexDigest(req.PlanSHA256) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			exit := path == w.AtomicV3ExitOriginalPath
			id, ok := bind(req.Symbol, exit)
			if !ok {
				deny()
				return
			}
			read := a.OpenRead
			if exit {
				read = a.ExitRead
			}
			res, e := read(r.Context(), id, req.PlanSHA256)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			atomicV3Raw(out, res, 3<<20)
		case w.AtomicV3OpenObservationPath, w.AtomicV3ExitObservationPath:
			var req w.AtomicV3ObservationRequest
			if !atomicV3Canonical(raw, &req) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			exit := path == w.AtomicV3ExitObservationPath
			id, ok := bind(req.Symbol, exit)
			if !ok {
				deny()
				return
			}
			ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
			defer cancel()
			res, expires, e := atomicV3Observe(ctx, a, id, req, exit)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			b, e := json.Marshal(res)
			if e != nil || len(b) == 0 || len(b) > 5<<20 || ctx.Err() != nil || expires <= time.Now().Unix() {
				atomicV3WriteError(out, repo.ErrStandardV2WriteUnavailable)
				return
			}
			out.Header().Set("Content-Type", "application/json")
			out.WriteHeader(http.StatusOK)
			_, _ = out.Write(b)
		case w.AtomicV3BotOpenPath:
			var req w.AtomicV3BotOpenRequest
			if !atomicV3Canonical(raw, &req) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			id, ok := bind(req.Symbol, false)
			if !ok {
				deny()
				return
			}
			p, proof, e := atomicV3OpenProof(req.AtomicV3OpenRequest)
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			g, e := w.DecodeOpeningGrantV1(req.Grant)
			if e != nil || len(req.GrantSignature) != 64 || g.IssuerRef != a.Bot.OpeningIssuer.Ref || g.IssuerKeyRef != a.Bot.OpeningIssuer.KeyRef ||
				!ed25519.Verify(a.Bot.OpeningIssuer.PublicKey, append([]byte(w.OpeningGrantDomainV1), req.Grant...), req.GrantSignature) {
				deny()
				return
			}
			b := bots[g.BotID]
			if b.BotID == "" || b.OwnerID != g.OwnerID || b.BotSpecSHA256 != g.BotSpecSHA256 {
				deny()
				return
			}
			res, e := a.Bot.Open(r.Context(), id, p, proof, repo.AtomicV3BotBinding{BotID: b.BotID, OwnerID: b.OwnerID, BotSpecSHA256: b.BotSpecSHA256, BotPlanID: g.BotPlanID}, repo.AtomicV3BotGrantProof{GrantBytes: req.Grant, Signature: req.GrantSignature})
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			atomicV3Raw(out, res.Original, 512<<10)
		case w.AtomicV3BotCancelPath:
			var req w.AtomicV3BotCancelRequest
			if !atomicV3Canonical(raw, &req) {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			id, ok := bind(req.Symbol, true)
			if !ok {
				deny()
				return
			}
			p, proof, e := atomicV3ExitProof(req.AtomicV3ExitRequest)
			if e != nil || p.Kind != "CANCEL" {
				atomicV3WriteError(out, repo.ErrStandardV2WriteInvalid)
				return
			}
			g, e := w.DecodeCancelGrantV1(req.Grant)
			if e != nil || len(req.GrantSignature) != 64 || g.IssuerRef != a.Bot.CancelIssuer.Ref || g.IssuerKeyRef != a.Bot.CancelIssuer.KeyRef ||
				!ed25519.Verify(a.Bot.CancelIssuer.PublicKey, append([]byte(w.CancelGrantDomainV1), req.Grant...), req.GrantSignature) {
				deny()
				return
			}
			b := bots[g.BotID]
			if b.BotID == "" || b.OwnerID != g.OwnerID || b.BotSpecSHA256 != g.BotSpecSHA256 {
				deny()
				return
			}
			binding := repo.AtomicV3BotCancelBinding{Bot: repo.AtomicV3BotBinding{BotID: b.BotID, OwnerID: b.OwnerID, BotSpecSHA256: b.BotSpecSHA256, BotPlanID: g.BotPlanID}, ClientID: g.ClientID, OrderID: g.OrderID, OpeningIntentSHA256: g.OpeningIntentSHA256, OpeningPlanSHA256: g.OpeningPlanSHA256, OpeningGrantSHA256: g.OpeningGrantSHA256, OpeningOutcomeSHA256: g.OpeningOutcomeSHA256}
			res, e := a.Bot.Cancel(r.Context(), id, p, proof, binding, repo.AtomicV3BotCancelGrantProof{GrantBytes: req.Grant, Signature: req.GrantSignature})
			if e != nil {
				atomicV3WriteError(out, e)
				return
			}
			atomicV3Raw(out, res.Original, 8192)
		}
	}), nil
}
