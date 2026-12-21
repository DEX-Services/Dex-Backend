package api

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"

	"github.com/dex/dex-backend/internal/repo"
)

const BI2XHeldPublicationArchivePath = "/internal/v2/futures/bi2x/held/publication-archive"

type BI2XHeldArchiveRead func(context.Context, repo.BI2XHeldArchiveRequest) (repo.BI2XHeldArchiveReply, error)

// Hand this handler only to a tightly scoped held-only mTLS listener. The
// release's existing publisher and importer peer pins cannot authorize it.
func NewBI2XHeldArchiveEndpoint(p repo.BI2XHeldArchivePins, observer, publisher, importer BI2XHeldPublicationPeer, read BI2XHeldArchiveRead) (http.Handler, error) {
	g := p.Publication
	peers := []BI2XHeldPublicationPeer{observer, publisher, importer}
	seenURIs, seenSPKI := map[string]bool{}, map[string]bool{}
	for _, v := range peers {
		if !v.valid() || seenURIs[v.ClientURI] || seenSPKI[v.SPKISHA256] {
			return nil, errors.New("separate BI2X observer, publisher and importer TLS peers required")
		}
		seenURIs[v.ClientURI], seenSPKI[v.SPKISHA256] = true, true
	}
	if !g.HeldOnly || g.Symbol != repo.BI2XHeldSymbol || g.Asset != "BI2XUSD" || g.MarkKey != "v2mark:BI2X" || g.MarkSource != "bitdxfeed:BI2X" ||
		!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !standardV2SettlementIdentity.MatchString(g.Destination) ||
		g.ClusterID == "" || g.Topic == "" || read == nil {
		return nil, errors.New("exact independently approved BI2X held archive scope required")
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.EscapedPath() != BI2XHeldPublicationArchivePath || r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(w, r)
			return
		}
		if r.Method != http.MethodPost {
			w.Header().Set("Allow", "POST")
			writeError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		if !observer.exact(r) {
			writeError(w, http.StatusUnauthorized, "independent private observer required")
			return
		}
		for _, name := range []string{"Authorization", "Cookie", "Origin", StandardV2PublisherEpochHeader, StandardV2PublisherTokenHeader,
			"X-BitDx-Writer", "X-BitDx-Writer-Epoch", "X-BitDx-Lease-Token", "X-BitDx-Gateway-Ticket", "X-BitDx-V2-Gateway-Proof"} {
			if len(r.Header.Values(name)) != 0 {
				writeError(w, http.StatusUnauthorized, "independent private observer required")
				return
			}
		}
		ct := r.Header.Values("Content-Type")
		if len(ct) != 1 || len(r.Header.Values("Content-Encoding")) != 0 {
			writeError(w, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		media, _, e := mime.ParseMediaType(ct[0])
		if e != nil || media != "application/json" {
			writeError(w, http.StatusUnsupportedMediaType, "JSON required")
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, 4096)
		defer r.Body.Close()
		raw, e := io.ReadAll(r.Body)
		var in repo.BI2XHeldArchiveRequest
		if e != nil || json.Unmarshal(raw, &in) != nil {
			writeError(w, http.StatusBadRequest, "exact archived event required")
			return
		}
		canonical, _ := json.Marshal(in)
		if !bytes.Equal(canonical, raw) {
			writeError(w, http.StatusBadRequest, "exact archived event required")
			return
		}
		if in.Symbol != g.Symbol || in.ReleaseRef != g.ReleaseRef || in.ReleaseEpoch != g.ReleaseEpoch || in.Destination != g.Destination ||
			in.ClusterID != g.ClusterID || in.Topic != g.Topic {
			writeError(w, http.StatusForbidden, "BI2X archive outside observer scope")
			return
		}
		out, e := read(r.Context(), in)
		switch {
		case errors.Is(e, repo.ErrStandardV2WriteInvalid):
			writeError(w, http.StatusBadRequest, "invalid exact archive lookup")
		case errors.Is(e, repo.ErrStandardV2WriteConflict):
			writeError(w, http.StatusConflict, "BI2X archive and current checkpoint do not reconcile")
		case e != nil:
			writeError(w, http.StatusServiceUnavailable, "BI2X archive unavailable; reconcile exact event")
		default:
			writeJSON(w, http.StatusOK, out)
		}
	}), nil
}
