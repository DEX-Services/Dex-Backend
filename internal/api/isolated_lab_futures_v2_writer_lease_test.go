//go:build bitdx_isolated_lab

package api

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

func TestFuturesV2WriterLeaseExactHeaderEnvelope(t *testing.T) {
	correct := func() http.Header {
		h := make(http.Header)
		h.Set(w.WriterOwnerHeader, "trusted-test-matcher-a")
		h.Set(w.WriterLeaseTokenHeader, strings.Repeat("a", 64))
		h.Set(w.WriterEpochHeader, "42")
		return h
	}
	for _, c := range []struct {
		name        string
		edit        func(http.Header)
		has, reject bool
	}{
		{"exact", func(http.Header) {}, true, false},
		{"missing all", func(h http.Header) {
			for k := range h {
				delete(h, k)
			}
		}, false, false},
		{"missing token", func(h http.Header) { h.Del(w.WriterLeaseTokenHeader) }, false, true},
		{"duplicate owner", func(h http.Header) { h.Add(w.WriterOwnerHeader, "trusted-test-matcher-a") }, false, true},
		{"duplicate epoch", func(h http.Header) { h.Add(w.WriterEpochHeader, "42") }, false, true},
		{"noncanonical epoch", func(h http.Header) { h.Set(w.WriterEpochHeader, "042") }, false, true},
		{"token not exact", func(h http.Header) { h.Set(w.WriterLeaseTokenHeader, strings.Repeat("A", 64)) }, false, true},
	} {
		t.Run(c.name, func(t *testing.T) {
			h := correct()
			c.edit(h)
			req := httptest.NewRequest("POST", FuturesV2WalletPath, nil)
			req.Header = h
			p, has, e := futuresV2WriterHeaders(req)
			if has != c.has || (e != nil) != c.reject || has && (p.Owner != "trusted-test-matcher-a" || p.Epoch != 42 || !p.Valid()) {
				t.Fatal("unexpected lease header result")
			}
		})
	}
}
