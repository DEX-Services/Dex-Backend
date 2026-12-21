package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestProtectedStandardV2GatewayRelease(t *testing.T) {
	off, e := loadStandardV2GatewayRelease("")
	if e != nil || off.Mode != "" {
		t.Fatal("no config did not remain off", e)
	}
	dir := t.TempDir()
	path := filepath.Join(dir, "release.json")
	// These tests load only files in a disposable local directory.
	write := func(s string, perms os.FileMode) {
		t.Helper()
		if e := os.WriteFile(path, []byte(s), 0600); e != nil {
			t.Fatal(e)
		}
		if e := os.Chmod(path, perms); e != nil {
			t.Fatal(e)
		}
	}
	ok := "{\"version\":1,\"mode\":\"held\",\"releaseRef\":\"crypto-reviewed\",\"releaseEpoch\":7,\"symbols\":\"BTC-BI2XUSD\",\"operatorApprovalRef\":\"operator-reviewed\"}"
	write(ok, 0600)
	c, e := loadStandardV2GatewayRelease(path)
	if e != nil || c.Mode != "held" || c.SymbolsCSV != "BTC-BI2XUSD" {
		t.Fatalf("protected held file rejected: %#v %v", c, e)
	}
	for name, bad := range map[string]string{
		"BI2X":                 strings.Replace(ok, "BTC-BI2XUSD", "BI2X-BI2XUSD", 1),
		"wildcard":             strings.Replace(ok, "BTC-BI2XUSD", "*", 1),
		"duplicate case alias": strings.Replace(ok, "\"mode\":\"held\"", "\"mode\":\"held\",\"Mode\":\"wired\"", 1),
		"duplicate exact":      strings.Replace(ok, "\"mode\":\"held\"", "\"mode\":\"held\",\"mode\":\"wired\"", 1),
		"unknown field":        strings.Replace(ok, "\"mode\":\"held\"", "\"mode\":\"held\",\"key\":\"never\"", 1),
		"null":                 strings.Replace(ok, "\"mode\":\"held\"", "\"mode\":null", 1),
		"trailing":             ok + "{}",
		"off-with-scope":       strings.Replace(ok, "\"held\"", "\"off\"", 1),
	} {
		t.Run(name, func(t *testing.T) {
			write(bad, 0600)
			if _, e := loadStandardV2GatewayRelease(path); e == nil {
				t.Fatal("invalid release accepted")
			}
		})
	}
	write(ok, 0640)
	if _, e := loadStandardV2GatewayRelease(path); e == nil {
		t.Fatal("exposed config accepted")
	}
	write(ok, 0600)
	link := filepath.Join(dir, "link.json")
	if e := os.Symlink(path, link); e != nil {
		t.Fatal(e)
	}
	if _, e := loadStandardV2GatewayRelease(link); e == nil {
		t.Fatal("symlink config accepted")
	}
}
