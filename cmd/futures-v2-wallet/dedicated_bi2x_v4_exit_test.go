package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

func TestDedicatedBI2XV4ExitOnlyDefaultOffAndExclusion(t *testing.T) {
	c := config{Enabled: true, DedicatedBI2XV4Exit: &dedicatedBI2XV4ExitConfig{}}
	var b bytes.Buffer
	if e := runDedicatedBI2XV4Exit(context.Background(), "serve", c, &b); e != nil || !strings.Contains(b.String(), "disabled") {
		t.Fatal(e)
	}
	c.DedicatedBI2XV4 = &dedicatedBI2XV4Config{}
	if dedicatedBI2XV4ExitExclusive(c) || dedicatedBI2XV4Exclusive(c) {
		t.Fatal("opening/exit overlap")
	}
	c.DedicatedBI2XV4 = nil
	c.DedicatedV3 = &dedicatedV3Config{}
	if dedicatedBI2XV4ExitExclusive(c) || dedicatedV3Exclusive(c) {
		t.Fatal("stock/exit overlap")
	}
	c.DedicatedV3 = nil
	c.DatabaseDSNFile = "/fixture-not-read"
	if dedicatedBI2XV4ExitExclusive(c) {
		t.Fatal("legacy overlap")
	}
	for _, k := range []string{"dedicatedBI2XV4Exit", "DEDICATEDBI2XV4EXIT"} {
		if _, e := decodeWalletConfig([]byte(`{"version":1,"` + k + `":null}`)); e == nil {
			t.Fatal("explicit null permits fallback")
		}
	}
}
