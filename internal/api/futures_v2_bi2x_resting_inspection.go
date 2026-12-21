package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/repo"
)

const BI2XHeldOpeningInspectPath = "/internal/v2/futures/bi2x/held/opening/inspect"
const BI2XHeldOpeningConfirmPath = "/internal/v2/futures/bi2x/held/opening/confirm"

type BI2XHeldOpeningInspect func(context.Context, repo.StandardV2WriteIdentity, repo.BI2XHeldOpeningInspectionRequest) (repo.BI2XHeldOpeningInspectionReply, error)

// Dedicated held-only private endpoint. No server main calls this
// constructor. Confirmation deliberately refuses: there is no wallet
// reserve+immutable resting seal transaction for this protocol yet.
func NewBI2XHeldOpeningInspectionEndpoint(g StandardV2SettlementEndpointGrant, observerSPKI, recoveryURI string, held bool, inspect BI2XHeldOpeningInspect) (http.Handler, error) {
	pin, e := hex.DecodeString(observerSPKI)
	if !held || inspect == nil || g.Contract != repo.BI2XHeldSymbol || !standardV2SettlementWriter.MatchString(g.Writer) ||
		!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 ||
		!validSettlementClientURI(g.ClientURI) || !validSettlementClientURI(recoveryURI) || g.ClientURI == recoveryURI ||
		e != nil || len(pin) != sha256.Size || hex.EncodeToString(pin) != observerSPKI || observerSPKI == strings.Repeat("0", 64) {
		return nil, errors.New("explicit separate held BI2X opening inspector not configured")
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		path := r.URL.EscapedPath()
		if (path != BI2XHeldOpeningInspectPath && path != BI2XHeldOpeningConfirmPath) || r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(w, r)
			return
		}
		if r.Method != http.MethodPost {
			w.Header().Set("Allow", "POST")
			writeError(w, http.StatusMethodNotAllowed, "only the private evidence method is supported")
			return
		}
		identity, okay := verifiedSettlementClientURI(r)
		if !okay || r.TLS == nil || r.TLS.Version != tls.VersionTLS13 || len(r.TLS.PeerCertificates) == 0 ||
			len(r.Header.Values("Cookie"))+len(r.Header.Values("Origin"))+len(r.Header.Values("Authorization"))+len(r.Header.Values("Forwarded"))+len(r.Header.Values("X-Forwarded-Proto")) != 0 {
			writeError(w, http.StatusUnauthorized, "private inspector TLS required")
			return
		}
		got := sha256.Sum256(r.TLS.PeerCertificates[0].RawSubjectPublicKeyInfo)
		if identity != g.ClientURI || subtle.ConstantTimeCompare(pin, got[:]) != 1 {
			writeError(w, http.StatusForbidden, "wrong private inspector authority")
			return
		}
		one := func(k string) string {
			xs := r.Header.Values(k)
			if len(xs) != 1 {
				return ""
			}
			return xs[0]
		}
		writer, rawGen, token := one("X-BitDx-Writer"), one("X-BitDx-Writer-Epoch"), one("X-BitDx-Lease-Token")
		gen, e := strconv.ParseInt(rawGen, 10, 64)
		if e != nil || gen < 1 || strconv.FormatInt(gen, 10) != rawGen || writer != g.Writer || !standardV2SettlementOpaque.MatchString(token) {
			writeError(w, http.StatusBadRequest, "invalid private inspector fence")
			return
		}
		content, _, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || content != "application/json" || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(w, http.StatusUnsupportedMediaType, "exact JSON required")
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, 4096)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		var req repo.BI2XHeldOpeningInspectionRequest
		if e != nil || json.Unmarshal(raw, &req) != nil || !req.Valid() {
			writeError(w, http.StatusBadRequest, "exact scoped inspection required")
			return
		}
		canonical, _ := json.Marshal(req)
		if !bytes.Equal(raw, canonical) {
			writeError(w, http.StatusBadRequest, "canonical inspection request required")
			return
		}
		if req.Symbol != g.Contract || req.ReleaseRef != g.ReleaseRef || req.ReleaseEpoch != g.ReleaseEpoch || req.WriterGeneration != gen {
			writeError(w, http.StatusConflict, "held opening evidence unavailable")
			return
		}
		if path == BI2XHeldOpeningConfirmPath {
			writeError(w, http.StatusConflict, "original atomic held opening confirmation unavailable")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
		defer cancel()
		id := repo.StandardV2WriteIdentity{Symbol: req.Symbol, WriterID: writer, Generation: gen, LeaseToken: token, ReleaseRef: req.ReleaseRef, ReleaseEpoch: req.ReleaseEpoch, OrderMode: "LIMIT_GTC"}
		proof, e := inspect(ctx, id, req)
		if errors.Is(e, repo.ErrStandardV2WriteConflict) {
			writeError(w, http.StatusConflict, "current independently reviewed held opening unavailable")
			return
		}
		if e != nil || proof.State != "ready" || proof.Request != req || proof.OrderVersion != 0 || proof.FilledRaw != 0 || proof.PlacementDigest != "" {
			writeError(w, http.StatusServiceUnavailable, "private held inspection unavailable")
			return
		}
		writeJSON(w, http.StatusOK, proof)
	}), nil
}
