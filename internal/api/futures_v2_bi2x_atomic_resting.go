package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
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

const BI2XHeldAtomicRestingPlacePath = "/internal/v2/futures/bi2x/held/opening/place"

type BI2XHeldAtomicRestingPlaceRequest struct {
	Request             repo.BI2XHeldOpeningInspectionRequest `json:"request"`
	Authority           repo.BI2XHeldAtomicRestingAuthority   `json:"authority"`
	AuthoritySignature  []byte                                `json:"authoritySignature"`
	GatewayTicketDigest string                                `json:"gatewayTicketDigest"`
	ReserveCommand      []byte                                `json:"reserveCommand"`
}

// This is an unmounted, private, held-only wallet adapter. It does not
// mint authority, dispatch other operations, or create a production listener.
func NewBI2XHeldAtomicRestingEndpoint(g StandardV2SettlementEndpointGrant, placementSPKI, inspectorURI, recoveryURI string,
	heldOnly bool, wallet *repo.BI2XHeldAtomicResting) (http.Handler, error) {
	pin, e := hex.DecodeString(placementSPKI)
	if !heldOnly || wallet == nil || g.Contract != repo.BI2XHeldSymbol || !standardV2SettlementWriter.MatchString(g.Writer) ||
		!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 ||
		!validSettlementClientURI(g.ClientURI) || !validSettlementClientURI(inspectorURI) || !validSettlementClientURI(recoveryURI) ||
		g.ClientURI == inspectorURI || g.ClientURI == recoveryURI || inspectorURI == recoveryURI || e != nil || len(pin) != sha256.Size ||
		hex.EncodeToString(pin) != placementSPKI || placementSPKI == strings.Repeat("0", 64) {
		return nil, errors.New("independent held BI2X atomic placement transport not configured")
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.EscapedPath() != BI2XHeldAtomicRestingPlacePath || r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(w, r)
			return
		}
		if r.Method != http.MethodPost {
			w.Header().Set("Allow", "POST")
			writeError(w, http.StatusMethodNotAllowed, "only private atomic placement is supported")
			return
		}
		for k := range r.Header {
			h := strings.ToLower(k)
			if h == "cookie" || h == "origin" || h == "authorization" || h == "forwarded" || strings.HasPrefix(h, "x-forwarded-") || strings.HasPrefix(h, "sec-fetch-") {
				writeError(w, http.StatusUnauthorized, "direct private placement TLS required")
				return
			}
		}
		uri, ok := verifiedSettlementClientURI(r)
		if !ok || r.TLS == nil || r.TLS.Version != tls.VersionTLS13 || len(r.TLS.PeerCertificates) == 0 {
			writeError(w, http.StatusUnauthorized, "direct private placement TLS required")
			return
		}
		peer := sha256.Sum256(r.TLS.PeerCertificates[0].RawSubjectPublicKeyInfo)
		if uri != g.ClientURI || subtle.ConstantTimeCompare(pin, peer[:]) != 1 {
			writeError(w, http.StatusForbidden, "wrong independent BI2X placement identity")
			return
		}
		one := func(k string) string {
			v := r.Header.Values(k)
			if len(v) != 1 {
				return ""
			}
			return v[0]
		}
		writer, rawGen, token := one("X-BitDx-Writer"), one("X-BitDx-Writer-Epoch"), one("X-BitDx-Lease-Token")
		gen, e := strconv.ParseInt(rawGen, 10, 64)
		if e != nil || gen < 1 || strconv.FormatInt(gen, 10) != rawGen || writer != g.Writer || !standardV2SettlementOpaque.MatchString(token) {
			writeError(w, http.StatusBadRequest, "invalid private BI2X placement fence")
			return
		}
		media, params, e := mime.ParseMediaType(one("Content-Type"))
		if e != nil || media != "application/json" || len(params) != 0 || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(w, http.StatusUnsupportedMediaType, "exact JSON required")
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, 12288)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		var in BI2XHeldAtomicRestingPlaceRequest
		if e != nil || json.Unmarshal(raw, &in) != nil || !in.Request.Valid() || len(in.AuthoritySignature) != ed25519.SignatureSize ||
			len(in.ReserveCommand) < 1 || len(in.ReserveCommand) > 4096 {
			writeError(w, http.StatusBadRequest, "exact BI2X held placement envelope required")
			return
		}
		reencoded, _ := json.Marshal(in)
		ticket, te := hex.DecodeString(in.GatewayTicketDigest)
		if !bytes.Equal(raw, reencoded) || te != nil || len(ticket) != sha256.Size || in.GatewayTicketDigest != hex.EncodeToString(ticket) ||
			in.GatewayTicketDigest == strings.Repeat("0", 64) {
			writeError(w, http.StatusBadRequest, "exact BI2X held placement envelope required")
			return
		}
		q := in.Request
		if q.Symbol != g.Contract || q.ReleaseRef != g.ReleaseRef || q.ReleaseEpoch != g.ReleaseEpoch || q.WriterGeneration != gen {
			writeError(w, http.StatusConflict, "current independently approved BI2X placement unavailable")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
		defer cancel()
		id := repo.StandardV2WriteIdentity{Symbol: q.Symbol, WriterID: writer, Generation: gen, LeaseToken: token,
			ReleaseRef: q.ReleaseRef, ReleaseEpoch: q.ReleaseEpoch, OrderMode: "LIMIT_GTC"}
		out, e := wallet.Place(ctx, id, q, in.Authority, in.AuthoritySignature, [32]byte(ticket), in.ReserveCommand)
		if errors.Is(e, repo.ErrStandardV2WriteConflict) || errors.Is(e, repo.ErrStandardV2WriteInvalid) {
			writeError(w, http.StatusConflict, "current independently approved BI2X placement unavailable")
			return
		}
		if e != nil || out.State != "committed" || out.Request != q || out.OrderVersion != 1 || out.FilledRaw != 0 || len(out.PlacementDigest) != 64 {
			writeError(w, http.StatusServiceUnavailable, "private placement outcome unconfirmed; reconcile the original ID")
			return
		}
		writeJSON(w, http.StatusOK, out)
	}), nil
}
