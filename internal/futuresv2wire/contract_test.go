//go:build bitdx_isolated_lab

package futuresv2wire

import (
	"errors"
	"testing"
)

func TestCommandEnvelope(t *testing.T) {
	base := Command{Version: 2, Kind: "execute", EffectID: "wallet-1:e1", Symbol: "BI2X-BI2XUSD", EvidenceID: "trade-1"}
	for _, c := range []Command{
		base,
		{Version: 2, Kind: "reserve", EffectID: "r", Symbol: "BI2X-BI2XUSD", OrderID: "o", UserID: "wallet-1", PolicyID: "p", RiskRaw: 1000, QtyRaw: 100, Side: "LONG", Leverage: 10, LimitPriceRaw: 100, MaxPriceRaw: 100},
		{Version: 2, Kind: "cancel", EffectID: "c", Symbol: "BI2X-BI2XUSD", OrderID: "o", UserID: "wallet-1", ExpectedVersion: 1},
		{Version: 2, Kind: "recover", EffectID: "e", Symbol: "BI2X-BI2XUSD", IncidentID: "incident", EvidenceID: "proof", ExpectedVersion: 1},
	} {
		if e := c.ValidateEnvelope(); e != nil {
			t.Fatalf("valid command refused %+v: %v", c, e)
		}
	}
	for _, edit := range []func(*Command){
		func(c *Command) { c.Version = 1 },
		func(c *Command) { c.Symbol = "bi2x-bI2XuSd" },
		func(c *Command) { c.EvidenceID = "" },
		func(c *Command) { c.ExpectedVersion = 1 },
		func(c *Command) { c.FeeRaw = 1 },
		func(c *Command) { c.RiskRaw = -1 },
		func(c *Command) { c.OpeningRaw = 1 },
		func(c *Command) { c.QtyRaw = 1 },
		func(c *Command) { c.LimitPriceRaw = 1 },
		func(c *Command) { c.MaxPriceRaw = 1 },
		func(c *Command) { c.Leverage = 1 },
		func(c *Command) { c.Side = "LONG" },
		func(c *Command) { c.Kind = "recover"; c.IncidentID = "incident"; c.ExpectedVersion = 0 },
		func(c *Command) {
			c.Kind = "recover"
			c.IncidentID = "incident"
			c.EvidenceID = ""
			c.ExpectedVersion = 1
		},
	} {
		c := base
		edit(&c)
		if e := c.ValidateEnvelope(); !errors.Is(e, ErrInvalid) {
			t.Fatalf("invalid command accepted %+v %v", c, e)
		}
	}
}
