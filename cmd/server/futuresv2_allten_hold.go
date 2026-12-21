//go:build darwin || linux

package main

import (
	"bytes"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"syscall"

	"github.com/dex/dex-backend/internal/api"
)

const standardAllTenGatewayHoldRoot = "/etc/bitdx/futures-v2-gateway"
const standardAllTenGatewayHoldFile = "all-ten-hold.json"
const standardAllTenGatewayHoldPin = "all-ten-hold.sha256"

var errGatewayHoldAnchor = errors.New("protected all-ten Futures gateway hold unavailable; no backend startup")

// A present root-owned anchor is deny-only and takes precedence over every
// version-one environment-supplied gateway release. A corrupt/partial anchor
// aborts normal startup; it never reverts to the ordinary legacy gateway.
func loadStandardV2GatewayStartup(root string, owner uint32, legacyPath string) (api.StandardFuturesV2GatewayRelease, error) {
	var zero api.StandardFuturesV2GatewayRelease
	if !filepath.IsAbs(root) || filepath.Clean(root) != root {
		return zero, errGatewayHoldAnchor
	}
	di, e := os.Lstat(root)
	if errors.Is(e, os.ErrNotExist) {
		return loadStandardV2GatewayRelease(legacyPath)
	}
	if e != nil || !gatewayProtectedDirectory(root, di, owner) {
		return zero, errGatewayHoldAnchor
	}
	parent := filepath.Dir(root)
	pa, e := os.Lstat(parent)
	if e != nil || !gatewayProtectedDirectory(parent, pa, owner) {
		return zero, errGatewayHoldAnchor
	}
	dir, e := os.OpenRoot(root)
	if e != nil {
		return zero, errGatewayHoldAnchor
	}
	defer dir.Close()
	fresh, e := dir.Stat(".")
	if e != nil || !os.SameFile(di, fresh) || !gatewayProtectedDirectory(root, fresh, owner) {
		return zero, errGatewayHoldAnchor
	}
	pin, e := readGatewayProtectedAnchor(dir, standardAllTenGatewayHoldPin, owner, 65)
	if e != nil || len(pin) != 65 || pin[64] != '\n' {
		return zero, errGatewayHoldAnchor
	}
	expect, e := hex.DecodeString(string(pin[:64]))
	if e != nil || len(expect) != sha256.Size || hex.EncodeToString(expect) != string(pin[:64]) {
		return zero, errGatewayHoldAnchor
	}
	raw, e := readGatewayProtectedAnchor(dir, standardAllTenGatewayHoldFile, owner, v2GatewayReleaseLimit)
	if e != nil || !exactV2ReleaseKeys(raw) {
		return zero, errGatewayHoldAnchor
	}
	sum := sha256.Sum256(raw)
	if subtle.ConstantTimeCompare(expect, sum[:]) != 1 {
		return zero, errGatewayHoldAnchor
	}
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	if d.Decode(&zero) != nil || d.Decode(new(any)) != io.EOF || zero.Version != 2 || zero.Mode != api.StandardFuturesV2AllTenHoldMode {
		return api.StandardFuturesV2GatewayRelease{}, errGatewayHoldAnchor
	}
	if _, e = zero.Validate(); e != nil {
		return api.StandardFuturesV2GatewayRelease{}, errGatewayHoldAnchor
	}
	return zero, nil
}

func gatewayProtectedDirectory(path string, st os.FileInfo, owner uint32) bool {
	if !st.IsDir() || st.Mode().Perm()&0022 != 0 {
		return false
	}
	x, ok := st.Sys().(*syscall.Stat_t)
	if !ok || x.Uid != owner {
		return false
	}
	real, e := filepath.EvalSymlinks(path)
	return e == nil && (real == path || (real == "/private"+path && (strings.HasPrefix(path, "/etc/") || strings.HasPrefix(path, "/var/"))))
}
func readGatewayProtectedAnchor(dir *os.Root, name string, owner uint32, max int64) ([]byte, error) {
	f, e := dir.OpenFile(name, syscall.O_RDONLY|syscall.O_NONBLOCK|syscall.O_NOFOLLOW|syscall.O_CLOEXEC, 0)
	if e != nil {
		return nil, errGatewayHoldAnchor
	}
	defer f.Close()
	s, e := f.Stat()
	if e != nil || !s.Mode().IsRegular() || (s.Mode().Perm() != 0600 && s.Mode().Perm() != 0640) || s.Size() < 2 || s.Size() > max {
		return nil, errGatewayHoldAnchor
	}
	x, ok := s.Sys().(*syscall.Stat_t)
	if !ok || x.Uid != owner || x.Nlink != 1 {
		return nil, errGatewayHoldAnchor
	}
	p, e := io.ReadAll(io.LimitReader(f, max+1))
	if e != nil || int64(len(p)) != s.Size() {
		return nil, errGatewayHoldAnchor
	}
	return p, nil
}
