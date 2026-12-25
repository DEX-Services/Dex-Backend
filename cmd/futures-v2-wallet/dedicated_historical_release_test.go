package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

func TestDedicatedHistoricalReleaseDefaultOffAndExclusion(t *testing.T) {
	c := config{Enabled: true, DedicatedHistoricalRelease: &dedicatedHistoricalReleaseConfig{}}
	var b bytes.Buffer
	if e := runDedicatedHistoricalRelease(context.Background(), "serve", c, &b); e != nil || !strings.Contains(b.String(), "disabled") {
		t.Fatal(e)
	}
	c.DedicatedHistoricalRelease.FeeCumulativeExitAware = true
	c.DedicatedHistoricalRelease.Lane = "STOCK_ZERO_V3"
	if e := runDedicatedHistoricalRelease(context.Background(), "serve", c, &b); e == nil {
		t.Fatal("cumulative flag on nonfee historical scope")
	}
	c.DedicatedHistoricalRelease.Lane = "STOCK_FEE_V1"
	if e := runDedicatedHistoricalRelease(context.Background(), "serve", c, &b); e != nil {
		t.Fatal("fee cumulative default-off", e)
	}
	c.DedicatedHistoricalRelease.FeeCumulativeExitAware = false
	c.DedicatedNativePrestate = &dedicatedNativePrestateConfig{}
	if dedicatedHistoricalReleaseExclusive(c) || dedicatedNativePrestateExclusive(c) {
		t.Fatal("read role overlap")
	}
	c.DedicatedNativePrestate = nil
	c.DedicatedFeeV5Current = &dedicatedFeeV5CurrentConfig{}
	if dedicatedHistoricalReleaseExclusive(c) || dedicatedFeeV5CurrentExclusive(c) {
		t.Fatal("fee overlap")
	}
	c.DedicatedFeeV5Current = nil
	c.DedicatedV3 = &dedicatedV3Config{}
	if dedicatedHistoricalReleaseExclusive(c) || dedicatedV3Exclusive(c) {
		t.Fatal("stock zero overlap")
	}
	c.DedicatedV3 = nil
	c.DedicatedBI2XV4 = &dedicatedBI2XV4Config{}
	if dedicatedHistoricalReleaseExclusive(c) || dedicatedBI2XV4Exclusive(c) {
		t.Fatal("BI2X open overlap")
	}
	c.DedicatedBI2XV4 = nil
	c.DedicatedBI2XV4Exit = &dedicatedBI2XV4ExitConfig{}
	if dedicatedHistoricalReleaseExclusive(c) || dedicatedBI2XV4ExitExclusive(c) {
		t.Fatal("BI2X exit overlap")
	}
	c.DedicatedBI2XV4Exit = nil
	c.DatabaseDSNFile = "/fixture-not-read"
	if dedicatedHistoricalReleaseExclusive(c) {
		t.Fatal("legacy overlap")
	}
	for _, k := range []string{"dedicatedHistoricalRelease", "DEDICATEDHISTORICALRELEASE"} {
		if _, e := decodeWalletConfig([]byte(`{"version":1,"` + k + `":null}`)); e == nil {
			t.Fatal("null allows fallback")
		}
	}
}
