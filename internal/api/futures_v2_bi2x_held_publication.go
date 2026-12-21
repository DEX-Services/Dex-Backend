package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"

	"github.com/dex/dex-backend/internal/repo"
)

const (
	BI2XHeldPublicationPath       = "/internal/v2/futures/bi2x/held/publication-authority"
	BI2XHeldPublicationImportPath = "/internal/v2/futures/bi2x/held/publication-import"
)

type BI2XHeldPublicationPeer struct{ ClientURI, SPKISHA256 string }
type BI2XHeldReceiptImport func(context.Context, repo.BI2XHeldSignedDestinationEvidence) (repo.BI2XHeldPublicationAttestation, error)

func (p BI2XHeldPublicationPeer) valid() bool {
	if !validSettlementClientURI(p.ClientURI) {
		return false
	}
	d, e := hex.DecodeString(p.SPKISHA256)
	return e == nil && len(d) == 32 && hex.EncodeToString(d) == p.SPKISHA256 && !bytes.Equal(d, make([]byte, 32))
}
func (p BI2XHeldPublicationPeer) exact(req *http.Request) bool {
	uri, ok := verifiedSettlementClientURI(req)
	if !ok || uri != p.ClientURI || req.TLS == nil || len(req.TLS.PeerCertificates) == 0 {
		return false
	}
	h := sha256.Sum256(req.TLS.PeerCertificates[0].RawSubjectPublicKeyInfo)
	return hex.EncodeToString(h[:]) == p.SPKISHA256
}

// Explicit dependency injection only. No production or standard router imports
// this pair. Both arms must have independently approved distinct mTLS peers.
func NewBI2XHeldPublicationEndpoints(p repo.BI2XHeldPublicationPins, pub, witness BI2XHeldPublicationPeer,
	dispatch StandardV2PublicationDispatch, observe BI2XHeldReceiptImport) (http.Handler, http.Handler, error) {
	if !p.HeldOnly || p.Symbol != repo.BI2XHeldSymbol || p.Asset != "BI2XUSD" || p.MarkKey != "v2mark:BI2X" || p.MarkSource != "bitdxfeed:BI2X" ||
		!standardV2SettlementIdentity.MatchString(p.ReleaseRef) || p.ReleaseEpoch < 1 || !standardV2SettlementIdentity.MatchString(p.Destination) ||
		!pub.valid() || !witness.valid() || pub.ClientURI == witness.ClientURI || pub.SPKISHA256 == witness.SPKISHA256 || dispatch == nil || observe == nil {
		return nil, nil, errors.New("distinct pinned BI2X held publisher and independent receipt importer required")
	}
	g := StandardV2PublicationGrant{Contract: p.Symbol, ClientURI: pub.ClientURI, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch, Destination: p.Destination}
	journal := newScopedV2PublicationEndpoint(BI2XHeldPublicationPath, map[string]StandardV2PublicationGrant{p.Symbol: g}, dispatch, pub.exact)
	receive := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.EscapedPath() != BI2XHeldPublicationImportPath || r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(w, r)
			return
		}
		if r.Method != http.MethodPost {
			w.Header().Set("Allow", "POST")
			writeError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		if !witness.exact(r) {
			writeError(w, http.StatusUnauthorized, "independent private receiver required")
			return
		}
		for _, name := range []string{"Authorization", "Cookie", "Origin", StandardV2PublisherEpochHeader, StandardV2PublisherTokenHeader,
			"X-BitDx-Writer", "X-BitDx-Writer-Epoch", "X-BitDx-Lease-Token", "X-BitDx-Gateway-Ticket"} {
			if len(r.Header.Values(name)) != 0 {
				writeError(w, http.StatusUnauthorized, "independent private receiver required")
				return
			}
		}
		types := r.Header.Values("Content-Type")
		if len(types) != 1 || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(w, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		media, _, e := mime.ParseMediaType(types[0])
		if e != nil || media != "application/json" {
			writeError(w, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, 4096)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		var in repo.BI2XHeldSignedDestinationEvidence
		if e != nil || json.Unmarshal(raw, &in) != nil {
			writeError(w, http.StatusBadRequest, "invalid BI2X receipt")
			return
		}
		canonical, _ := json.Marshal(in)
		if !bytes.Equal(canonical, raw) {
			writeError(w, http.StatusBadRequest, "invalid BI2X receipt")
			return
		}
		if in.Evidence.Stream.Symbol != p.Symbol || in.Evidence.Stream.ReleaseRef != p.ReleaseRef || in.Evidence.Stream.ReleaseEpoch != p.ReleaseEpoch ||
			in.Evidence.Destination != p.Destination {
			writeError(w, http.StatusForbidden, "receipt scope not authorized")
			return
		}
		out, e := observe(r.Context(), in)
		switch {
		case errors.Is(e, repo.ErrStandardV2WriteInvalid):
			writeError(w, http.StatusBadRequest, "invalid BI2X receipt")
		case errors.Is(e, repo.ErrStandardV2WriteConflict):
			writeError(w, http.StatusConflict, "BI2X witness or journal does not reconcile")
		case e != nil:
			writeError(w, http.StatusServiceUnavailable, "BI2X receipt unavailable; reconcile exact evidence")
		default:
			writeJSON(w, http.StatusOK, out)
		}
	})
	return journal, receive, nil
}
