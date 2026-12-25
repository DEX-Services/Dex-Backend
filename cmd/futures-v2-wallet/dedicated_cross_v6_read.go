package main

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"github.com/dex/dex-backend/internal/api"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"io"
	"net/http"
	"net/netip"
	"time"
)

type dedicatedCrossV6ReadConfig struct {
	Enabled     bool   `json:"enabled"`
	Kind        string `json:"kind"`
	ReadDSNFile string `json:"readDSNFile"`
	OwnerID     string `json:"ownerId"`
	CustodyRef  string `json:"custodyRef"`
	ActionRef   string `json:"actionRef,omitempty"`
	PlanSHA256  string `json:"planSha256,omitempty"`
}

var errDedicatedCrossV6Read = errors.New("invalid dedicated Cross V6 read-only private wallet configuration or protected role")

func dedicatedCrossV6ReadExclusive(cfg config) bool {
	return cfg.DedicatedCrossV6Read != nil && cfg.DedicatedFeeV5Exit == nil && cfg.DedicatedHistoricalRelease == nil && cfg.DedicatedFeeV5Current == nil && cfg.DedicatedNativePrestate == nil && cfg.DedicatedBI2XV4 == nil && cfg.DedicatedBI2XV4Exit == nil && cfg.DedicatedV3 == nil && cfg.DatabaseDSNFile == "" && !cfg.OwnedOpeningSettlement && cfg.Recovery == nil && cfg.OwnedAuthority == nil && cfg.OpeningResolver == nil && cfg.OwnedCancel == nil && cfg.ApprovedClose == nil && cfg.Publication == nil
}
func runDedicatedCrossV6Read(ctx context.Context, cmd string, cfg config, status io.Writer) error {
	if !dedicatedCrossV6ReadExclusive(cfg) {
		return errDedicatedCrossV6Read
	}
	if !cfg.Enabled || !cfg.DedicatedCrossV6Read.Enabled {
		fmt.Fprintln(status, "Dedicated Cross V6 read-only listener disabled")
		return nil
	}
	h, tc, done, e := prepareDedicatedCrossV6Read(ctx, cfg)
	if e != nil {
		return e
	}
	defer done()
	if cmd == "check" {
		fmt.Fprintln(status, "Dedicated Cross V6 private TLS and fixed read-only procedure checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, h, status)
}
func prepareDedicatedCrossV6Read(ctx context.Context, cfg config) (http.Handler, *tls.Config, func(), error) {
	bad := func() (http.Handler, *tls.Config, func(), error) { return nil, nil, nil, errDedicatedCrossV6Read }
	if ctx == nil || ctx.Err() != nil || !dedicatedCrossV6ReadExclusive(cfg) || !cfg.DedicatedCrossV6Read.Enabled || !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) != 1 {
		return bad()
	}
	listen, e := netip.ParseAddrPort(cfg.Listen)
	if e != nil || cfg.ServerName != listen.Addr().String() {
		return bad()
	}
	c, g := cfg.DedicatedCrossV6Read, cfg.Grants[0]
	p := w.CrossV6ReadScope{ReleaseRef: g.ReleaseRef, ReleaseEpoch: g.ReleaseEpoch, Symbol: g.Contract, OwnerID: c.OwnerID, CustodyRef: c.CustodyRef}
	if !p.Valid() || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI {
		return bad()
	}
	tc, e := serverTLS(cfg, map[string]bool{g.ClientURI: true})
	if e != nil {
		return bad()
	}
	scope := repo.StandardV2WriteScope{ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract}
	probe, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	switch c.Kind {
	case "CURRENT":
		if c.ActionRef != "" || c.PlanSHA256 != "" {
			return bad()
		}
		dsn, e := databaseDSNForRole(c.ReadDSNFile, repo.StandardCrossV6CurrentReadRole)
		if e != nil {
			return bad()
		}
		read, e := repo.NewStandardCrossV6CurrentReader(probe, dsn, scope, p)
		if e != nil {
			return bad()
		}
		if read.Check(probe) != nil {
			read.Close()
			return bad()
		}
		h, e := api.NewCrossV6CurrentPrivateEndpoint(api.StandardV2SettlementEndpointGrant(g), p, read.ReadCurrent)
		if e != nil {
			read.Close()
			return bad()
		}
		return h, tc, read.Close, nil
	case "ORIGINAL":
		if c.ActionRef == "" || !feeV5Digest(c.PlanSHA256) {
			return bad()
		}
		dsn, e := databaseDSNForRole(c.ReadDSNFile, repo.StandardCrossV6OriginalReadRole)
		if e != nil {
			return bad()
		}
		read, e := repo.NewStandardCrossV6OriginalReader(probe, dsn, scope, p, c.ActionRef, c.PlanSHA256)
		if e != nil {
			return bad()
		}
		if read.Check(probe) != nil {
			read.Close()
			return bad()
		}
		h, e := api.NewCrossV6OriginalPrivateEndpoint(api.StandardV2SettlementEndpointGrant(g), p, c.ActionRef, c.PlanSHA256, read.ReadOriginal)
		if e != nil {
			read.Close()
			return bad()
		}
		return h, tc, read.Close, nil
	default:
		return bad()
	}
}
