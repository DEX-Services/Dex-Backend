package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

func TestDedicatedV3OnlyDefaultOffAndLegacyExclusion(t *testing.T) {
	c := config{Enabled: true, DedicatedV3: &dedicatedV3Config{Enabled: false}}
	var b bytes.Buffer
	if e := runDedicatedV3(context.Background(), "serve", c, &b); e != nil || !strings.Contains(b.String(), "disabled") {
		t.Fatal("dedicated default off", e)
	}
	b.Reset()
	c.DatabaseDSNFile = "/not-read"
	if e := runDedicatedV3(context.Background(), "serve", c, &b); e == nil {
		t.Fatal("legacy DSN coexistence")
	}
	c.DatabaseDSNFile = ""
	c.OwnedAuthority = &ownedAuthorityConfig{Enabled: false}
	if dedicatedV3Exclusive(c) {
		t.Fatal("even disabled legacy authority block prohibited")
	}
	c.OwnedAuthority = nil
	c.Publication = &publicationConfig{}
	if dedicatedV3Exclusive(c) {
		t.Fatal("legacy publication coexistence")
	}
}

func TestDedicatedV3ExplicitNullNeverFallsThrough(t *testing.T) {
	for _, key := range []string{"dedicatedV3", "DEDICATEDV3"} {
		if _, e := decodeWalletConfig([]byte(`{"version":1,"` + key + `":null}`)); e == nil {
			t.Fatal("explicit null must refuse, not select legacy")
		}
	}
	if c, e := decodeWalletConfig([]byte(`{"version":1}`)); e != nil || c.DedicatedV3 != nil {
		t.Fatal("omitted legacy configuration", e)
	}
}
