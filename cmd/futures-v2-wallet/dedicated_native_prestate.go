package main

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"time"

	"github.com/dex/dex-backend/internal/api"
	"github.com/dex/dex-backend/internal/repo"
)

type dedicatedNativePrestateConfig struct {
	Enabled                bool   `json:"enabled"`
	Lane                   string `json:"lane"`
	ReadDSNFile            string `json:"readDSNFile"`
	FeeCumulativeExitAware bool   `json:"feeCumulativeExitAware,omitempty"`
}

var errDedicatedNativePrestate = errors.New("invalid dedicated current native prestate read-only wallet configuration or protected role")

func dedicatedNativePrestateExclusive(cfg config) bool {
	return cfg.DedicatedNativePrestate != nil && cfg.DedicatedCrossV6Read == nil && cfg.DedicatedFeeV5Exit == nil && cfg.DedicatedHistoricalRelease == nil && cfg.DedicatedFeeV5Current == nil && cfg.DedicatedV3 == nil && cfg.DedicatedBI2XV4 == nil && cfg.DedicatedBI2XV4Exit == nil && cfg.DatabaseDSNFile == "" && !cfg.OwnedOpeningSettlement && cfg.Recovery == nil && cfg.OwnedAuthority == nil && cfg.OpeningResolver == nil && cfg.OwnedCancel == nil && cfg.ApprovedClose == nil && cfg.Publication == nil
}
func runDedicatedNativePrestate(ctx context.Context, cmd string, cfg config, status io.Writer) error {
	if !dedicatedNativePrestateExclusive(cfg) || (cfg.DedicatedNativePrestate.FeeCumulativeExitAware && cfg.DedicatedNativePrestate.Lane != "STOCK_FEE_V1") {
		return errDedicatedNativePrestate
	}
	if !cfg.Enabled || !cfg.DedicatedNativePrestate.Enabled {
		fmt.Fprintln(status, "Dedicated native prestate read-only private wallet listener disabled")
		return nil
	}
	h, tc, done, e := prepareDedicatedNativePrestate(ctx, cfg)
	if e != nil {
		return e
	}
	defer done()
	if cmd == "check" {
		fmt.Fprintln(status, "Dedicated native prestate TLS and restricted read-only procedure checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, h, status)
}
func prepareDedicatedNativePrestate(ctx context.Context, cfg config) (http.Handler, *tls.Config, func(), error) {
	bad := func() (http.Handler, *tls.Config, func(), error) { return nil, nil, nil, errDedicatedNativePrestate }
	if ctx == nil || ctx.Err() != nil || !dedicatedNativePrestateExclusive(cfg) || !cfg.DedicatedNativePrestate.Enabled || !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) != 1 {
		return bad()
	}
	listen, e := netip.ParseAddrPort(cfg.Listen)
	if e != nil || cfg.ServerName != listen.Addr().String() {
		return bad()
	}
	c, g := cfg.DedicatedNativePrestate, cfg.Grants[0]
	if c.FeeCumulativeExitAware && c.Lane != "STOCK_FEE_V1" {
		return bad()
	}
	if g.ReleaseRef == "" || g.ReleaseEpoch < 1 || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI {
		return bad()
	}
	tc, e := serverTLS(cfg, map[string]bool{g.ClientURI: true})
	if e != nil {
		return bad()
	}
	scope := repo.StandardV2WriteScope{ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract}
	var role string
	var construct func(context.Context, string, repo.StandardV2WriteScope) (*repo.StandardNativePrestateReaderV1, error)
	var endpoint func(api.StandardV2SettlementEndpointGrant, api.NativePrestateReadV1) (http.Handler, error)
	switch c.Lane {
	case "STOCK_ZERO_V3":
		role, construct, endpoint = repo.StandardStockPrestateRoleV1, repo.NewStandardStockPrestateReaderV1, api.NewStockPrestatePrivateEndpointV1
	case "BI2X_ONLY":
		if g.Contract != "BI2X-BI2XUSD" {
			return bad()
		}
		role, construct, endpoint = repo.StandardBI2XPrestateRoleV1, repo.NewStandardBI2XPrestateReaderV1, api.NewBI2XPrestatePrivateEndpointV1
	case "STOCK_FEE_V1":
		role, construct, endpoint = repo.StandardFeePrestateRoleV1, repo.NewStandardFeePrestateReaderV1, api.NewFeePrestatePrivateEndpointV1
		if c.FeeCumulativeExitAware {
			endpoint = api.NewFeeCumulativePrestatePrivateEndpointV1
		}
	default:
		return bad()
	}
	dsn, e := databaseDSNForRole(c.ReadDSNFile, role)
	if e != nil {
		return bad()
	}
	probe, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	reader, e := construct(probe, dsn, scope)
	if e != nil {
		return bad()
	}
	ready := false
	defer func() {
		if !ready {
			reader.Close()
		}
	}()
	if reader.Check(probe) != nil {
		return bad()
	}
	h, e := endpoint(api.StandardV2SettlementEndpointGrant(g), reader.ReadCurrent)
	if e != nil {
		return bad()
	}
	ready = true
	return h, tc, reader.Close, nil
}
