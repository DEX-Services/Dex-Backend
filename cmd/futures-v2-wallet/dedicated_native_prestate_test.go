package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

func TestDedicatedNativePrestateOnlyDefaultOffAndExclusion(t *testing.T) {
	c := config{Enabled: true, DedicatedNativePrestate: &dedicatedNativePrestateConfig{}}
	var b bytes.Buffer
	if e := runDedicatedNativePrestate(context.Background(), "serve", c, &b); e != nil || !strings.Contains(b.String(), "disabled") {
		t.Fatal(e)
	}
	c.DedicatedNativePrestate.FeeCumulativeExitAware = true
	c.DedicatedNativePrestate.Lane = "STOCK_ZERO_V3"
	if e := runDedicatedNativePrestate(context.Background(), "serve", c, &b); e == nil {
		t.Fatal("cumulative flag on nonfee lane")
	}
	c.DedicatedNativePrestate.Lane = "STOCK_FEE_V1"
	if e := runDedicatedNativePrestate(context.Background(), "serve", c, &b); e != nil {
		t.Fatal("explicit cumulative default-off", e)
	}
	c.DedicatedNativePrestate.FeeCumulativeExitAware = false
	c.DedicatedV3 = &dedicatedV3Config{}
	if dedicatedNativePrestateExclusive(c) || dedicatedV3Exclusive(c) {
		t.Fatal("stock overlap")
	}
	c.DedicatedV3 = nil
	c.DedicatedBI2XV4 = &dedicatedBI2XV4Config{}
	if dedicatedNativePrestateExclusive(c) || dedicatedBI2XV4Exclusive(c) {
		t.Fatal("BI2X open overlap")
	}
	c.DedicatedBI2XV4 = nil
	c.DedicatedBI2XV4Exit = &dedicatedBI2XV4ExitConfig{}
	if dedicatedNativePrestateExclusive(c) || dedicatedBI2XV4ExitExclusive(c) {
		t.Fatal("BI2X exit overlap")
	}
	c.DedicatedBI2XV4Exit = nil
	c.DatabaseDSNFile = "/fixture-not-read"
	if dedicatedNativePrestateExclusive(c) {
		t.Fatal("legacy overlap")
	}
	for _, k := range []string{"dedicatedNativePrestate", "DEDICATEDNATIVEPRESTATE"} {
		if _, e := decodeWalletConfig([]byte(`{"version":1,"` + k + `":null}`)); e == nil {
			t.Fatal("explicit null fallback")
		}
	}
}
