//go:build darwin || linux

package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/dex/dex-backend/internal/api"
)

func TestBackendAllTenProtectedAnchorNeverFallsBack(t *testing.T) {
	owner := uint32(os.Getuid())
	base, e := filepath.EvalSymlinks(t.TempDir())
	if e != nil {
		t.Fatal(e)
	}
	parent := filepath.Join(base, "approved")
	if e = os.Mkdir(parent, 0700); e != nil {
		t.Fatal(e)
	}
	dir := filepath.Join(parent, "gateway")
	legacy := filepath.Join(parent, "legacy-v1.json")
	w := func(path, content string, mode os.FileMode) {
		t.Helper()
		if e := os.WriteFile(path, []byte(content), mode); e != nil {
			t.Fatal(e)
		}
	}
	w(legacy, `{"version":1,"mode":"held","releaseRef":"legacy-scope","releaseEpoch":11,"symbols":"BTC-BI2XUSD","operatorApprovalRef":"legacy-approved"}`, 0600)
	before, e := loadStandardV2GatewayStartup(dir, owner, legacy)
	if e != nil || before.Version != 1 || before.SymbolsCSV != "BTC-BI2XUSD" {
		t.Fatal("legacy behavior changed without protected anchor", e)
	}
	if e = os.Mkdir(dir, 0700); e != nil {
		t.Fatal(e)
	}
	if _, e = loadStandardV2GatewayStartup(dir, owner, legacy); e == nil {
		t.Fatal("incomplete hold fell back to legacy")
	}
	c := api.StandardFuturesV2GatewayRelease{Version: 2, Mode: api.StandardFuturesV2AllTenHoldMode, ReleaseRef: "cutover-held-test",
		ReleaseEpoch: 11, LegacyGeneration: 7, SymbolsCSV: api.StandardFuturesV2StockNineCSV, OperatorApprovalRef: "operator-global-proof",
		AllTenFenceSHA256: strings.Repeat("a", 64), BI2XSymbol: "BI2X-BI2XUSD", BI2XProviderKind: api.StandardFuturesV2DedicatedBI2XHeldProvider,
		BI2XApprovalRef: "operator-bi2x-separate-proof", BI2XHeldEvidenceSHA256: strings.Repeat("b", 64)}
	write := func(raw []byte) {
		t.Helper()
		h := sha256.Sum256(raw)
		w(filepath.Join(dir, standardAllTenGatewayHoldFile), string(raw), 0600)
		w(filepath.Join(dir, standardAllTenGatewayHoldPin), hex.EncodeToString(h[:])+"\n", 0600)
	}
	b, e := json.Marshal(c)
	if e != nil {
		t.Fatal(e)
	}
	write(b)
	got, e := loadStandardV2GatewayStartup(dir, owner, legacy)
	if e != nil || got != c {
		t.Fatal("exact protected all-ten denial anchor failed", e)
	}
	scope, e := got.Validate()
	if e != nil || len(scope) != 10 || scope[9] != "BI2X-BI2XUSD" {
		t.Fatal("did not retain ten exact scope identities")
	}
	// The same file copied to the old environment variable cannot
	// establish a protected all-ten hold outside its root.
	w(legacy, string(b), 0600)
	if _, e = loadStandardV2GatewayRelease(legacy); e == nil {
		t.Fatal("accepted version two from ordinary environment path")
	}
	for _, bad := range []string{
		strings.Replace(string(b), `"held-all"`, `"wired"`, 1),
		strings.Replace(string(b), `"held-all"`, `"off"`, 1),
		strings.Replace(string(b), "ADA-BI2XUSD,", "", 1),
		strings.Replace(string(b), "ADA-BI2XUSD,", "BI2X-BI2XUSD,", 1),
		strings.Replace(string(b), api.StandardFuturesV2DedicatedBI2XHeldProvider, "stock-generic", 1),
		strings.Replace(string(b), "operator-bi2x-separate-proof", "operator-global-proof", 1),
		strings.Replace(string(b), strings.Repeat("b", 64), strings.Repeat("a", 64), 1),
		string(b[:len(b)-1]) + `,"Mode":"off"}`,
		string(b[:len(b)-1]) + `,"publicOpeningReady":true}`,
	} {
		write([]byte(bad))
		if _, e = loadStandardV2GatewayStartup(dir, owner, legacy); e == nil {
			t.Fatal("invalid format or partial activation accepted")
		}
	}
	write(b)
	w(filepath.Join(dir, standardAllTenGatewayHoldPin), strings.Repeat("2", 64)+"\n", 0600)
	if _, e = loadStandardV2GatewayStartup(dir, owner, legacy); e == nil {
		t.Fatal("wrong anchor digest accepted")
	}
	write(b)
	f := filepath.Join(dir, standardAllTenGatewayHoldFile)
	if e = os.Chmod(f, 0660); e != nil {
		t.Fatal(e)
	}
	if _, e = loadStandardV2GatewayStartup(dir, owner, legacy); e == nil {
		t.Fatal("group-writable anchor accepted")
	}
	if e = os.Chmod(f, 0600); e != nil {
		t.Fatal(e)
	}
	if e = os.Link(f, filepath.Join(dir, "hard")); e != nil {
		t.Fatal(e)
	}
	if _, e = loadStandardV2GatewayStartup(dir, owner, legacy); e == nil {
		t.Fatal("hard-linked anchor accepted")
	}
	if e = os.Remove(filepath.Join(dir, "hard")); e != nil {
		t.Fatal(e)
	}
	rawLink := filepath.Join(dir, "old")
	if e = os.Rename(f, rawLink); e != nil {
		t.Fatal(e)
	}
	if e = os.Symlink(rawLink, f); e != nil {
		t.Fatal(e)
	}
	if _, e = loadStandardV2GatewayStartup(dir, owner, legacy); e == nil {
		t.Fatal("symlink anchor accepted")
	}
	t.Log("all-ten protected boot denied malformed/wired/missing anchors without legacy fallback")
}

// Both leaves are protected by the same existing deny-only format. A
// synthetic checkpoint never authorizes a provider or modifies the legacy
// release; it can only block a mismatched startup.
func TestBackendRetirementCheckpointDeniesRollback(t *testing.T) {
	owner := uint32(os.Getuid())
	parent, e := filepath.EvalSymlinks(t.TempDir())
	if e != nil {
		t.Fatal(e)
	}
	root := filepath.Join(parent, "gateway")
	checkpoint := root + "-retirement"
	write := func(dir string, c api.StandardFuturesV2GatewayRelease) {
		t.Helper()
		raw, e := json.Marshal(c)
		if e != nil {
			t.Fatal(e)
		}
		pr := sha256.Sum256(raw)
		if e = os.WriteFile(filepath.Join(dir, standardAllTenGatewayHoldFile), raw, 0600); e != nil {
			t.Fatal(e)
		}
		if e = os.WriteFile(filepath.Join(dir, standardAllTenGatewayHoldPin), []byte(hex.EncodeToString(pr[:])+"\n"), 0600); e != nil {
			t.Fatal(e)
		}
	}
	deny := func() {
		t.Helper()
		if got, e := loadStandardV2GatewayStartup(root, owner, ""); e == nil || got != (api.StandardFuturesV2GatewayRelease{}) {
			t.Fatal("retirement checkpoint permitted missing or mismatched hold")
		}
	}
	c := api.StandardFuturesV2GatewayRelease{Version: 2, Mode: api.StandardFuturesV2AllTenHoldMode,
		ReleaseRef: "checkpoint-test", ReleaseEpoch: 12, LegacyGeneration: 8,
		SymbolsCSV: api.StandardFuturesV2StockNineCSV, OperatorApprovalRef: "checkpoint-global",
		AllTenFenceSHA256: strings.Repeat("a", 64), BI2XSymbol: "BI2X-BI2XUSD",
		BI2XProviderKind: api.StandardFuturesV2DedicatedBI2XHeldProvider, BI2XApprovalRef: "checkpoint-bi2x",
		BI2XHeldEvidenceSHA256: strings.Repeat("b", 64)}
	if got, e := loadStandardV2GatewayStartup(root, owner, ""); e != nil || got != (api.StandardFuturesV2GatewayRelease{}) {
		t.Fatal("changed never-installed default", e)
	}
	if e := os.Mkdir(checkpoint, 0700); e != nil {
		t.Fatal(e)
	}
	deny() // partial checkpoint
	write(checkpoint, c)
	deny() // checkpoint without primary hold
	if e := os.Mkdir(root, 0700); e != nil {
		t.Fatal(e)
	}
	deny() // partial primary
	write(root, c)
	if got, e := loadStandardV2GatewayStartup(root, owner, ""); e != nil || got != c {
		t.Fatal("identical protected deny-only checkpoint refused", e)
	}
	for _, changed := range []api.StandardFuturesV2GatewayRelease{
		func() api.StandardFuturesV2GatewayRelease { x := c; x.ReleaseEpoch--; return x }(),
		func() api.StandardFuturesV2GatewayRelease { x := c; x.LegacyGeneration--; return x }(),
		func() api.StandardFuturesV2GatewayRelease { x := c; x.ReleaseEpoch++; return x }(),
		func() api.StandardFuturesV2GatewayRelease {
			x := c
			x.AllTenFenceSHA256 = strings.Repeat("c", 64)
			return x
		}(),
		func() api.StandardFuturesV2GatewayRelease {
			x := c
			x.BI2XHeldEvidenceSHA256 = strings.Repeat("d", 64)
			return x
		}(),
	} {
		write(root, changed)
		deny()
	}
	write(root, c)
	if e := os.WriteFile(filepath.Join(checkpoint, standardAllTenGatewayHoldPin), []byte(strings.Repeat("0", 64)+"\n"), 0600); e != nil {
		t.Fatal(e)
	}
	deny() // cannot ignore invalid checkpoint just because primary is valid
	write(checkpoint, c)
	if e := os.Rename(root, root+".old"); e != nil {
		t.Fatal(e)
	}
	deny() // primary removed, checkpoint retained
}
