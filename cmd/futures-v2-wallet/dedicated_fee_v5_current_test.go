package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

func TestDedicatedFeeV5CurrentDefaultOffAndExclusion(t *testing.T) {
	c := config{Enabled: true, DedicatedFeeV5Current: &dedicatedFeeV5CurrentConfig{}}
	var b bytes.Buffer
	if e := runDedicatedFeeV5Current(context.Background(), "serve", c, &b); e != nil || !strings.Contains(b.String(), "disabled") {
		t.Fatal(e)
	}
	parsed, e := decodeWalletConfig([]byte(`{"version":1,"dedicatedFeeV5Current":{"cumulativeExitAware":true}}`))
	if e != nil || parsed.DedicatedFeeV5Current == nil || !parsed.DedicatedFeeV5Current.CumulativeExitAware {
		t.Fatal("explicit cumulative selection", e)
	}
	prior, e := decodeWalletConfig([]byte(`{"version":1,"dedicatedFeeV5Current":{}}`))
	if e != nil || prior.DedicatedFeeV5Current == nil || prior.DedicatedFeeV5Current.CumulativeExitAware {
		t.Fatal("old strict selection", e)
	}
	c.DedicatedNativePrestate = &dedicatedNativePrestateConfig{}
	if dedicatedFeeV5CurrentExclusive(c) || dedicatedNativePrestateExclusive(c) {
		t.Fatal("read role overlap")
	}
	c.DedicatedNativePrestate = nil
	c.DedicatedV3 = &dedicatedV3Config{}
	if dedicatedFeeV5CurrentExclusive(c) || dedicatedV3Exclusive(c) {
		t.Fatal("stock zero overlap")
	}
	c.DedicatedV3 = nil
	c.DedicatedBI2XV4 = &dedicatedBI2XV4Config{}
	if dedicatedFeeV5CurrentExclusive(c) || dedicatedBI2XV4Exclusive(c) {
		t.Fatal("BI2X open overlap")
	}
	c.DedicatedBI2XV4 = nil
	c.DedicatedBI2XV4Exit = &dedicatedBI2XV4ExitConfig{}
	if dedicatedFeeV5CurrentExclusive(c) || dedicatedBI2XV4ExitExclusive(c) {
		t.Fatal("BI2X exit overlap")
	}
	c.DedicatedBI2XV4Exit = nil
	c.DatabaseDSNFile = "/fixture-not-read"
	if dedicatedFeeV5CurrentExclusive(c) {
		t.Fatal("legacy overlap")
	}
	for _, k := range []string{"dedicatedFeeV5Current", "DEDICATEDFEEV5CURRENT"} {
		if _, e := decodeWalletConfig([]byte(`{"version":1,"` + k + `":null}`)); e == nil {
			t.Fatal("null allows fallback")
		}
	}
}
