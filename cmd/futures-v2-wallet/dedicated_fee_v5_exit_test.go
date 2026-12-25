package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

func TestDedicatedFeeV5ExitDefaultOffAndExclusion(t *testing.T) {
	c := config{Enabled: true, DedicatedFeeV5Exit: &dedicatedFeeV5ExitConfig{}}
	var b bytes.Buffer
	if e := runDedicatedFeeV5Exit(context.Background(), "serve", c, &b); e != nil || !strings.Contains(b.String(), "disabled") {
		t.Fatal(e)
	}
	c.DedicatedHistoricalRelease = &dedicatedHistoricalReleaseConfig{}
	if dedicatedFeeV5ExitExclusive(c) || dedicatedHistoricalReleaseExclusive(c) {
		t.Fatal("historical overlap")
	}
	c.DedicatedHistoricalRelease = nil
	c.DedicatedFeeV5Current = &dedicatedFeeV5CurrentConfig{}
	if dedicatedFeeV5ExitExclusive(c) || dedicatedFeeV5CurrentExclusive(c) {
		t.Fatal("fee opening overlap")
	}
	c.DedicatedFeeV5Current = nil
	c.DedicatedNativePrestate = &dedicatedNativePrestateConfig{}
	if dedicatedFeeV5ExitExclusive(c) || dedicatedNativePrestateExclusive(c) {
		t.Fatal("prestate overlap")
	}
	c.DedicatedNativePrestate = nil
	c.DedicatedV3 = &dedicatedV3Config{}
	if dedicatedFeeV5ExitExclusive(c) || dedicatedV3Exclusive(c) {
		t.Fatal("stock overlap")
	}
	c.DedicatedV3 = nil
	c.DedicatedBI2XV4 = &dedicatedBI2XV4Config{}
	if dedicatedFeeV5ExitExclusive(c) || dedicatedBI2XV4Exclusive(c) {
		t.Fatal("BI2X overlap")
	}
	c.DedicatedBI2XV4 = nil
	c.DedicatedBI2XV4Exit = &dedicatedBI2XV4ExitConfig{}
	if dedicatedFeeV5ExitExclusive(c) || dedicatedBI2XV4ExitExclusive(c) {
		t.Fatal("BI2X exit overlap")
	}
	c.DedicatedBI2XV4Exit = nil
	c.DatabaseDSNFile = "/fixture-not-read"
	if dedicatedFeeV5ExitExclusive(c) {
		t.Fatal("legacy overlap")
	}
	for _, k := range []string{"dedicatedFeeV5Exit", "DEDICATEDFEEV5EXIT"} {
		if _, e := decodeWalletConfig([]byte(`{"version":1,"` + k + `":null}`)); e == nil {
			t.Fatal("null fallback")
		}
	}
}
