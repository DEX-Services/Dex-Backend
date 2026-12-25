package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

func TestDedicatedBI2XV4OnlyDefaultOffAndExclusion(t *testing.T) {
	c := config{Enabled: true, DedicatedBI2XV4: &dedicatedBI2XV4Config{}}
	var b bytes.Buffer
	if e := runDedicatedBI2XV4(context.Background(), "serve", c, &b); e != nil || !strings.Contains(b.String(), "disabled") {
		t.Fatal(e)
	}
	c.DedicatedV3 = &dedicatedV3Config{}
	if dedicatedBI2XV4Exclusive(c) || dedicatedV3Exclusive(c) {
		t.Fatal("mixed private authority")
	}
	c.DedicatedV3 = nil
	c.DatabaseDSNFile = "/fixture-not-read"
	if dedicatedBI2XV4Exclusive(c) {
		t.Fatal("legacy authority overlap")
	}
	for _, key := range []string{"dedicatedBI2XV4", "DEDICATEDBI2XV4"} {
		if _, e := decodeWalletConfig([]byte(`{"version":1,"` + key + `":null}`)); e == nil {
			t.Fatal("explicit null permits fallback")
		}
	}
	if _, e := decodeWalletConfig([]byte(`{"version":1,"dedicatedBI2XV4":{},"dedicatedV3":{}}`)); e != nil {
		t.Fatal("configuration decoding should not activate", e)
	}
}
