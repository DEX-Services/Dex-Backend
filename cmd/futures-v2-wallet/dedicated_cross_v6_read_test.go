package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

func TestDedicatedCrossV6ReadDefaultOffAndExclusion(t *testing.T) {
	c := config{Enabled: true, DedicatedCrossV6Read: &dedicatedCrossV6ReadConfig{}}
	var b bytes.Buffer
	if e := runDedicatedCrossV6Read(context.Background(), "serve", c, &b); e != nil || !strings.Contains(b.String(), "disabled") {
		t.Fatal(e)
	}
	c.DedicatedFeeV5Exit = &dedicatedFeeV5ExitConfig{}
	if dedicatedCrossV6ReadExclusive(c) || dedicatedFeeV5ExitExclusive(c) {
		t.Fatal("fee exit overlap")
	}
	c.DedicatedFeeV5Exit = nil
	c.DedicatedHistoricalRelease = &dedicatedHistoricalReleaseConfig{}
	if dedicatedCrossV6ReadExclusive(c) || dedicatedHistoricalReleaseExclusive(c) {
		t.Fatal("historical overlap")
	}
	c.DedicatedHistoricalRelease = nil
	c.DedicatedFeeV5Current = &dedicatedFeeV5CurrentConfig{}
	if dedicatedCrossV6ReadExclusive(c) || dedicatedFeeV5CurrentExclusive(c) {
		t.Fatal("fee opening overlap")
	}
	c.DedicatedFeeV5Current = nil
	c.DedicatedNativePrestate = &dedicatedNativePrestateConfig{}
	if dedicatedCrossV6ReadExclusive(c) || dedicatedNativePrestateExclusive(c) {
		t.Fatal("prestate overlap")
	}
	c.DedicatedNativePrestate = nil
	c.DedicatedV3 = &dedicatedV3Config{}
	if dedicatedCrossV6ReadExclusive(c) || dedicatedV3Exclusive(c) {
		t.Fatal("stock overlap")
	}
	c.DedicatedV3 = nil
	c.DedicatedBI2XV4 = &dedicatedBI2XV4Config{}
	if dedicatedCrossV6ReadExclusive(c) || dedicatedBI2XV4Exclusive(c) {
		t.Fatal("BI2X overlap")
	}
	c.DedicatedBI2XV4 = nil
	c.DedicatedBI2XV4Exit = &dedicatedBI2XV4ExitConfig{}
	if dedicatedCrossV6ReadExclusive(c) || dedicatedBI2XV4ExitExclusive(c) {
		t.Fatal("BI2X exit overlap")
	}
	c.DedicatedBI2XV4Exit = nil
	c.DatabaseDSNFile = "/fixture-not-read"
	if dedicatedCrossV6ReadExclusive(c) {
		t.Fatal("legacy overlap")
	}
	for _, k := range []string{"dedicatedCrossV6Read", "DEDICATEDCROSSV6READ"} {
		if _, e := decodeWalletConfig([]byte(`{"version":1,"` + k + `":null}`)); e == nil {
			t.Fatal("null fallback")
		}
	}
}
