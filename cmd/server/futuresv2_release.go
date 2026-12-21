package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/dex/dex-backend/internal/api"
)

// The standard server accepts a protected explicit candidate, not an
// inherited test toggle or token hidden in a query/ordinary endpoint.
const v2GatewayReleaseLimit = 4096

func loadStandardV2GatewayRelease(path string) (api.StandardFuturesV2GatewayRelease, error) {
	var cfg api.StandardFuturesV2GatewayRelease
	if path == "" {
		return cfg, nil
	}
	fail := errors.New("protected Futures V2 gateway release config invalid")
	if !filepath.IsAbs(path) || filepath.Clean(path) != path {
		return cfg, fail
	}
	original, e := os.Lstat(path)
	if e != nil || !original.Mode().IsRegular() || original.Mode().Perm()&077 != 0 || original.Size() < 2 || original.Size() > v2GatewayReleaseLimit {
		return cfg, fail
	}
	f, e := os.Open(path)
	if e != nil {
		return cfg, fail
	}
	defer f.Close()
	actual, e := f.Stat()
	if e != nil || !os.SameFile(original, actual) || original.Mode() != actual.Mode() {
		return cfg, fail
	}
	raw, e := io.ReadAll(io.LimitReader(f, v2GatewayReleaseLimit+1))
	if e != nil || len(raw) > v2GatewayReleaseLimit || !exactV2ReleaseKeys(raw) {
		return cfg, fail
	}
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	if d.Decode(&cfg) != nil || d.Decode(new(any)) != io.EOF || cfg.Version != 1 || cfg.Mode == "" {
		return api.StandardFuturesV2GatewayRelease{}, fail
	}
	if _, e = cfg.Validate(); e != nil {
		return api.StandardFuturesV2GatewayRelease{}, fail
	}
	return cfg, nil
}

func exactV2ReleaseKeys(raw []byte) bool {
	d := json.NewDecoder(bytes.NewReader(raw))
	b, e := d.Token()
	if e != nil || b != json.Delim('{') {
		return false
	}
	seen := map[string]bool{}
	for d.More() {
		k, e := d.Token()
		s, ok := k.(string)
		if e != nil || !ok || seen[strings.ToLower(s)] {
			return false
		}
		switch s {
		case "version", "mode", "releaseRef", "releaseEpoch", "symbols", "operatorApprovalRef",
			"legacyGeneration", "allTenFenceSha256", "bi2xSymbol", "bi2xProviderKind", "bi2xApprovalRef", "bi2xHeldEvidenceSha256":
		default:
			return false
		}
		seen[strings.ToLower(s)] = true
		v, e := d.Token()
		if e != nil || v == nil {
			return false
		}
		switch v.(type) {
		case string, float64:
		default:
			return false
		}
	}
	b, e = d.Token()
	if e != nil || b != json.Delim('}') {
		return false
	}
	_, e = d.Token()
	return e == io.EOF
}
