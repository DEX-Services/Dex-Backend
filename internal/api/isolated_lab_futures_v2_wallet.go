//go:build bitdx_isolated_lab

package api

import (
	"bytes"
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net"
	"net/http"
	"reflect"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/dex/dex-backend/internal/futuresv2wire"
)

const FuturesV2WalletPath = "/internal/v2/futures/settlement"
const futuresV2MaxBody int64 = 64 << 10

var futuresV2Token = regexp.MustCompile(`^[A-Za-z0-9_-]{32,256}$`)

// FuturesV2ErrorKind is transport policy. No store errors, request details or
// account/SQL identifiers are returned through the service boundary.
type FuturesV2ErrorKind uint8

const (
	FuturesV2Unavailable FuturesV2ErrorKind = iota
	FuturesV2Invalid
	FuturesV2Conflict
	FuturesV2Unfunded
	FuturesV2NotFound
)

type FuturesV2WalletStore interface {
	Apply(context.Context, futuresv2wire.Command) (futuresv2wire.Receipt, error)
}

func RegisterFuturesV2Wallet(mux *http.ServeMux, store FuturesV2WalletStore, secret string) error {
	if store == nil {
		return errors.New("missing isolated Futures V2 wallet store")
	}
	value := reflect.ValueOf(store)
	if value.Kind() == reflect.Pointer && value.IsNil() {
		return errors.New("missing isolated Futures V2 wallet store")
	}
	return registerFuturesV2Wallet(mux, FuturesV2WalletPath, secret, func(ctx context.Context, c futuresv2wire.Command) (futuresv2wire.Receipt, error) {
		if err := c.ValidateEnvelope(); err != nil {
			return futuresv2wire.Receipt{}, err
		}
		r, err := store.Apply(ctx, c)
		if err == nil && (r.EffectID != c.EffectID || r.Kind != c.Kind || r.Symbol != c.Symbol || r.Status == "" || r.Version <= 0 ||
			(c.EvidenceID != "" && r.EvidenceID != c.EvidenceID) || (c.IncidentID != "" && r.IncidentID != c.IncidentID) || r.WindowID != c.WindowID) {
			return futuresv2wire.Receipt{}, futuresv2wire.ErrUnavailable
		}
		return r, err
	}, func(err error) FuturesV2ErrorKind {
		switch {
		case errors.Is(err, futuresv2wire.ErrInvalid):
			return FuturesV2Invalid
		case errors.Is(err, futuresv2wire.ErrConflict):
			return FuturesV2Conflict
		case errors.Is(err, futuresv2wire.ErrUnfunded):
			return FuturesV2Unfunded
		default:
			return FuturesV2Unavailable
		}
	})
}

// RegisterFuturesV2Wallet explicitly mounts a single private lab route. The
// build tag excludes it from ordinary binaries. A lab runner must provide its
// own trusted wallet service and independent synthetic service capability;
// standard startup has no registration or environment activation path.
func registerFuturesV2Wallet[Request any, Receipt any](
	mux *http.ServeMux, path, secret string,
	apply func(context.Context, Request) (Receipt, error),
	classify func(error) FuturesV2ErrorKind,
) error {
	if mux == nil || !futuresV2Token.MatchString(secret) || apply == nil || classify == nil {
		return errors.New("invalid isolated Futures V2 wallet configuration")
	}
	secretBytes := []byte(secret)
	mux.HandleFunc(path, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		// Never infer an identity from Host, forwarding headers, cookies or JWT.
		// This is not a gateway proxy, admin endpoint, or browser CORS surface.
		peer, _, splitErr := net.SplitHostPort(r.RemoteAddr)
		hostIP := net.ParseIP(peer)
		token := r.Header.Values("X-Engine-Secret")
		if splitErr != nil || hostIP == nil || !hostIP.IsLoopback() ||
			len(token) != 1 || len(token[0]) < 32 || len(token[0]) > 256 ||
			subtle.ConstantTimeCompare([]byte(token[0]), secretBytes) != 1 ||
			len(r.Header.Values("Cookie")) != 0 || len(r.Header.Values("Origin")) != 0 ||
			len(r.Header.Values("Authorization")) != 0 || len(r.Header.Values("Sec-Fetch-Site")) != 0 {
			futuresV2Error(w, 403, "forbidden")
			return
		}
		if r.URL.Path != path || r.URL.EscapedPath() != path || r.URL.RawQuery != "" || r.URL.ForceQuery {
			futuresV2Error(w, 400, "invalid_request")
			return
		}
		if r.Method != http.MethodPost {
			w.Header().Set("Allow", http.MethodPost)
			futuresV2Error(w, 405, "method_not_allowed")
			return
		}
		cts := r.Header.Values("Content-Type")
		if len(cts) != 1 || len(r.Header.Values("Content-Encoding")) != 0 {
			futuresV2Error(w, 415, "json_required")
			return
		}
		ct, params, e := mime.ParseMediaType(cts[0])
		if e != nil || ct != "application/json" || (len(params) > 0 && (len(params) != 1 || !strings.EqualFold(params["charset"], "utf-8"))) {
			futuresV2Error(w, 415, "json_required")
			return
		}
		if r.ContentLength > futuresV2MaxBody {
			futuresV2Error(w, 413, "body_too_large")
			return
		}
		body := http.MaxBytesReader(w, r.Body, futuresV2MaxBody)
		defer body.Close()
		raw, e := io.ReadAll(body)
		var size *http.MaxBytesError
		if errors.As(e, &size) {
			futuresV2Error(w, 413, "body_too_large")
			return
		}
		var request Request
		if e != nil || decodeFuturesV2(raw, &request) != nil {
			futuresV2Error(w, 400, "invalid_request")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
		defer cancel()
		proof, has, leaseErr := futuresV2WriterHeaders(r)
		if leaseErr != nil || has && path != FuturesV2WalletPath && path != FuturesV2WriterPublicationPath {
			futuresV2Error(w, 400, "invalid_request")
			return
		}
		if has {
			ctx = futuresv2wire.WithWriterLeaseProof(ctx, proof)
		}
		receipt, e := apply(ctx, request)
		if e != nil {
			switch classify(e) {
			case FuturesV2Invalid:
				futuresV2Error(w, 400, "invalid_request")
			case FuturesV2Conflict:
				futuresV2Error(w, 409, "conflict")
			case FuturesV2Unfunded:
				futuresV2Error(w, 409, "unfunded")
			case FuturesV2NotFound:
				futuresV2Error(w, 404, "not_found")
			default:
				futuresV2Error(w, 503, "unavailable")
			}
			return
		}
		data, e := json.Marshal(receipt)
		if e != nil {
			futuresV2Error(w, 503, "unavailable")
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(data)
	})
	return nil
}

func futuresV2Error(w http.ResponseWriter, status int, code string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(struct {
		Code string `json:"code"`
	}{code})
}

// Standard JSON unmarshalling tolerates repeated keys, which is not safe for
// a wallet authority envelope. Inspect every depth including arrays before
// strongly decoding, and reject key collisions (also across key case).
func decodeFuturesV2(raw []byte, dst any) error {
	raw = bytes.TrimSpace(raw)
	if !utf8.Valid(raw) || len(raw) == 0 || raw[0] != '{' {
		return errors.New("invalid object")
	}
	d := json.NewDecoder(bytes.NewReader(raw))
	d.UseNumber()
	if e := scanFuturesV2JSON(d, 0); e != nil {
		return e
	}
	if _, e := d.Token(); e != io.EOF {
		return errors.New("trailing JSON")
	}
	typ := reflect.TypeOf(dst)
	if typ == nil || typ.Kind() != reflect.Pointer || typ.Elem().Kind() != reflect.Struct {
		return errors.New("invalid protocol shape")
	}
	fields := make(map[string]bool)
	typ = typ.Elem()
	for i := 0; i < typ.NumField(); i++ {
		name, _, _ := strings.Cut(typ.Field(i).Tag.Get("json"), ",")
		if name != "" && name != "-" {
			fields[name] = true
		}
	}
	var rawFields map[string]json.RawMessage
	if e := json.Unmarshal(raw, &rawFields); e != nil {
		return e
	}
	for key, value := range rawFields {
		if !fields[key] || bytes.Equal(bytes.TrimSpace(value), []byte("null")) {
			return errors.New("invalid protocol field")
		}
	}
	d = json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	return d.Decode(dst)
}
func scanFuturesV2JSON(d *json.Decoder, depth int) error {
	if depth > 24 {
		return errors.New("JSON depth exceeded")
	}
	t, e := d.Token()
	if e != nil {
		return e
	}
	delim, ok := t.(json.Delim)
	if !ok {
		return nil
	}
	switch delim {
	case '{':
		seen := make(map[string]struct{})
		for d.More() {
			name, e := d.Token()
			if e != nil {
				return e
			}
			key, ok := name.(string)
			if !ok {
				return errors.New("invalid key")
			}
			key = strings.ToLower(key)
			if _, exists := seen[key]; exists {
				return errors.New("duplicate key")
			}
			seen[key] = struct{}{}
			if e = scanFuturesV2JSON(d, depth+1); e != nil {
				return e
			}
		}
	case '[':
		for d.More() {
			if e := scanFuturesV2JSON(d, depth+1); e != nil {
				return e
			}
		}
	default:
		return errors.New("invalid JSON token")
	}
	close, e := d.Token()
	if e != nil || (delim == '{' && close != json.Delim('}')) || (delim == '[' && close != json.Delim(']')) {
		return errors.New("invalid JSON close")
	}
	return nil
}
