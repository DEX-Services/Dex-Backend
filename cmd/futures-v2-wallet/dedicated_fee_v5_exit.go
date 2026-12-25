package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/api"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type dedicatedFeeV5ExitConfig struct {
	Enabled             bool                           `json:"enabled"`
	ExitDSNFile         string                         `json:"exitDSNFile"`
	ExitReadDSNFile     string                         `json:"exitReadDSNFile"`
	Clearing            []dedicatedOwnerPin            `json:"clearing"`
	Match               dedicatedSignerPin             `json:"match"`
	Owners              []dedicatedOwnerPin            `json:"owners"`
	Policy              dedicatedSignerPin             `json:"policy"`
	Checkpoint          dedicatedSignerPin             `json:"checkpoint"`
	CloseEnabled        bool                           `json:"closeEnabled"`
	Recipient           *dedicatedSignerPin            `json:"recipient,omitempty"`
	Recovery            dedicatedSignerPin             `json:"recovery"`
	OriginalLeaseSHA256 string                         `json:"originalLeaseSha256,omitempty"`
	RecoveryService     *dedicatedRecoverySignerConfig `json:"recoveryService"`
}

var errDedicatedFeeV5Exit = errors.New("invalid dedicated fee V5 exit-only private wallet configuration or protected role")

func dedicatedFeeV5ExitExclusive(cfg config) bool {
	return cfg.DedicatedFeeV5Exit != nil && cfg.DedicatedCrossV6Read == nil && cfg.DedicatedBI2XV4Exit == nil && cfg.DedicatedHistoricalRelease == nil && cfg.DedicatedFeeV5Current == nil && cfg.DedicatedNativePrestate == nil && cfg.DedicatedBI2XV4 == nil && cfg.DedicatedV3 == nil && cfg.DatabaseDSNFile == "" && !cfg.OwnedOpeningSettlement && cfg.Recovery == nil && cfg.OwnedAuthority == nil && cfg.OpeningResolver == nil && cfg.OwnedCancel == nil && cfg.ApprovedClose == nil && cfg.Publication == nil
}
func runDedicatedFeeV5Exit(ctx context.Context, cmd string, cfg config, status io.Writer) error {
	if !dedicatedFeeV5ExitExclusive(cfg) {
		return errDedicatedFeeV5Exit
	}
	if !cfg.Enabled || !cfg.DedicatedFeeV5Exit.Enabled {
		fmt.Fprintln(status, "Dedicated fee V5 exit private wallet listener disabled")
		return nil
	}
	h, tc, done, e := prepareDedicatedFeeV5Exit(ctx, cfg)
	if e != nil {
		return e
	}
	defer done()
	if cmd == "check" {
		fmt.Fprintln(status, "Dedicated fee V5 exit-only TLS and restricted read-only procedure checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, h, status)
}

type dedicatedFeeV5ExitPins struct {
	plan                repo.AtomicV3ExitPins
	recovery, recipient repo.AtomicV3SignerPin
}

func loadDedicatedFeeV5ExitPins(c *dedicatedFeeV5ExitConfig) (dedicatedFeeV5ExitPins, error) {
	var zero dedicatedFeeV5ExitPins
	if c == nil || len(c.Owners) == 0 || len(c.Owners) > 4096 || (c.CloseEnabled && (len(c.Clearing) != 1 || c.Recipient == nil || !feeV5Digest(c.OriginalLeaseSHA256))) || (!c.CloseEnabled && (len(c.Clearing) != 0 || c.Match.Ref != "" || c.Match.PublicKeyFile != "" || c.Recipient != nil || c.OriginalLeaseSHA256 != "")) {
		return zero, errDedicatedFeeV5Exit
	}
	refs, keys := map[string]bool{}, map[string]bool{}
	add := func(p dedicatedSignerPin) (repo.AtomicV3SignerPin, error) {
		k, e := dedicatedKey(p)
		if e != nil || len(k.PublicKey) != ed25519.PublicKeySize || refs[k.Ref] || keys[string(k.PublicKey)] {
			return repo.AtomicV3SignerPin{}, errDedicatedFeeV5Exit
		}
		refs[k.Ref] = true
		keys[string(k.PublicKey)] = true
		return k, nil
	}
	out := dedicatedFeeV5ExitPins{}
	out.plan.Plan.Owners = make(map[string]repo.AtomicV3SignerPin, len(c.Owners))
	for _, p := range c.Owners {
		if p.OwnerID == "" || out.plan.Plan.Owners[p.OwnerID].Ref != "" || out.plan.Clearing[p.OwnerID].Ref != "" {
			return zero, errDedicatedFeeV5Exit
		}
		k, e := add(p.Signer)
		if e != nil {
			return zero, e
		}
		out.plan.Plan.Owners[p.OwnerID] = k
	}
	var e error
	out.plan.Plan.Policy, e = add(c.Policy)
	if e != nil {
		return zero, e
	}
	out.plan.Plan.Checkpoint, e = add(c.Checkpoint)
	if e != nil {
		return zero, e
	}
	out.plan.Clearing = make(map[string]repo.AtomicV3SignerPin, len(c.Clearing))
	for _, p := range c.Clearing {
		if p.OwnerID == "" || out.plan.Plan.Owners[p.OwnerID].Ref != "" {
			return zero, errDedicatedFeeV5Exit
		}
		k, e := add(p.Signer)
		if e != nil {
			return zero, e
		}
		out.plan.Clearing[p.OwnerID] = k
	}
	if c.CloseEnabled {
		out.plan.Match, e = add(c.Match)
		if e != nil {
			return zero, e
		}
		out.recipient, e = add(*c.Recipient)
		if e != nil {
			return zero, e
		}
	}
	out.recovery, e = add(c.Recovery)
	if e != nil {
		return zero, e
	}
	return out, nil
}

// Reuse only the existing pinned TLS transport construction. The actual
// V5 fee exit signer operation is fixed here, never calls opening or generic URL.
type dedicatedFeeV5ExitSigner struct{ private *dedicatedSignerClient }

func (s *dedicatedFeeV5ExitSigner) Close() {
	if s != nil && s.private != nil {
		s.private.Close()
	}
}
func (s *dedicatedFeeV5ExitSigner) SignFeeExit(ctx context.Context, in w.AtomicFeeV5IndependentExitSignRequest) (w.AtomicFeeV5IndependentExitSignReply, error) {
	var zero w.AtomicFeeV5IndependentExitSignReply
	if s == nil || s.private == nil || s.private.client == nil || ctx == nil || ctx.Err() != nil || !feeV5StockSymbol(in.Symbol) || len(in.Reader) == 0 || len(in.Reader) > w.OwnerFeeExitRecoveryReadMaxV5 || len(in.Plan) == 0 || len(in.Plan) > 65536 || len(in.CurrentCheckpointManifest) == 0 || len(in.CurrentCheckpointManifest) > 8192 || len(in.CurrentCheckpointSignature) != 64 || !feeV5Digest(in.WriterLeaseSHA256) || (in.OriginalLeaseSHA256 != "" && !feeV5Digest(in.OriginalLeaseSHA256)) {
		return zero, errDedicatedFeeV5Exit
	}
	b, e := json.Marshal(in)
	if e != nil || len(b) > 8<<20 {
		return zero, errDedicatedFeeV5Exit
	}
	r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.private.base+w.AtomicFeeV5IndependentExitSignerPath, bytes.NewReader(b))
	if e != nil {
		return zero, errDedicatedFeeV5Exit
	}
	r.GetBody = nil
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Accept", "application/json")
	res, e := s.private.client.Do(r)
	if e != nil {
		return zero, errDedicatedFeeV5Exit
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK || len(res.Header.Values("Content-Type")) != 1 || res.Header.Get("Content-Type") != "application/json" || len(res.Header.Values("Content-Encoding")) != 0 {
		return zero, errDedicatedFeeV5Exit
	}
	raw, e := io.ReadAll(io.LimitReader(res.Body, 16385))
	if e != nil || ctx.Err() != nil || len(raw) == 0 || len(raw) > 16384 {
		return zero, errDedicatedFeeV5Exit
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&zero) != nil || dec.Decode(new(any)) != io.EOF || len(zero.Manifest) == 0 || len(zero.Manifest) > 8192 || len(zero.Signature) != 64 {
		return w.AtomicFeeV5IndependentExitSignReply{}, errDedicatedFeeV5Exit
	}
	canonical, e := json.Marshal(zero)
	if e != nil || !bytes.Equal(canonical, raw) {
		return w.AtomicFeeV5IndependentExitSignReply{}, errDedicatedFeeV5Exit
	}
	return zero, nil
}
func prepareDedicatedFeeV5Exit(ctx context.Context, cfg config) (http.Handler, *tls.Config, func(), error) {
	bad := func() (http.Handler, *tls.Config, func(), error) { return nil, nil, nil, errDedicatedFeeV5Exit }
	if ctx == nil || ctx.Err() != nil || !dedicatedFeeV5ExitExclusive(cfg) || !cfg.DedicatedFeeV5Exit.Enabled || !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) != 1 {
		return bad()
	}
	listen, e := netip.ParseAddrPort(cfg.Listen)
	if e != nil || cfg.ServerName != listen.Addr().String() {
		return bad()
	}
	c, g := cfg.DedicatedFeeV5Exit, cfg.Grants[0]
	if !feeV5StockSymbol(g.Contract) || g.ReleaseRef == "" || g.ReleaseEpoch < 1 || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI {
		return bad()
	}
	tc, e := serverTLS(cfg, map[string]bool{g.ClientURI: true})
	if e != nil {
		return bad()
	}
	pins, e := loadDedicatedFeeV5ExitPins(c)
	if e != nil {
		return bad()
	}
	if c.RecoveryService == nil || c.RecoveryService.ServerURI == g.ClientURI || c.RecoveryService.ClientURI == g.ClientURI {
		return bad()
	}
	raw, ok := strings.CutPrefix(c.RecoveryService.BaseURL, "https://")
	ap, e := netip.ParseAddrPort(raw)
	if !ok || e != nil || ap.String() != raw || c.RecoveryService.ServerName != ap.Addr().String() {
		return bad()
	}
	private, e := newDedicatedSignerClient(c.RecoveryService, cfg.ServerURI)
	if e != nil {
		return bad()
	}
	signer := &dedicatedFeeV5ExitSigner{private}
	closers := []func(){signer.Close}
	cleanup := func() {
		for j := len(closers) - 1; j >= 0; j-- {
			closers[j]()
		}
	}
	ready := false
	defer func() {
		if !ready {
			cleanup()
		}
	}()
	// Independent actual protected matching credentials and separately
	// admitted native roles are provisioned outside this source. Startup
	// probes are read-only, no signer request or native effect.
	scope := repo.StandardV2WriteScope{ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract}
	probe, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	dsn, e := databaseDSNForRole(c.ExitDSNFile, repo.StandardFeeExitRoleV1)
	if e != nil {
		return bad()
	}
	open, e := repo.NewStandardFeeExitExecutorV1(probe, dsn, scope, pins.plan, pins.recipient)
	if e != nil {
		return bad()
	}
	closers = append(closers, open.Close)
	if open.Check(probe) != nil {
		return bad()
	}
	dsn, e = databaseDSNForRole(c.ExitReadDSNFile, repo.StandardFeeExitRecoveryRoleV1)
	if e != nil {
		return bad()
	}
	read, e := repo.NewStandardFeeExitRecoveryReaderV1(probe, dsn, scope)
	if e != nil {
		return bad()
	}
	closers = append(closers, read.Close)
	if read.Check(probe) != nil {
		return bad()
	}
	a := api.AtomicFeeV5ExitTransportAuthorities{Exit: open.Execute, ExitRead: read.ReadOriginal, Checkpoint: pins.plan.Plan.Checkpoint, Recovery: pins.recovery, CloseEnabled: c.CloseEnabled, Recipient: pins.recipient, OriginalLeaseSHA256: c.OriginalLeaseSHA256, Signer: signer}
	h, e := api.NewAtomicFeeV5ExitPrivateEndpoint(api.StandardV2SettlementEndpointGrant(g), a)
	if e != nil {
		return bad()
	}
	ready = true
	return h, tc, cleanup, nil
}
