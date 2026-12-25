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

type dedicatedBI2XV4ExitConfig struct {
	Enabled            bool                           `json:"enabled"`
	ExitDSNFile        string                         `json:"exitDSNFile"`
	ExitReadDSNFile    string                         `json:"exitReadDSNFile"`
	Clearing           []dedicatedOwnerPin            `json:"clearing"`
	Match              dedicatedSignerPin             `json:"match"`
	Owners             []dedicatedOwnerPin            `json:"owners"`
	Policy             dedicatedSignerPin             `json:"policy"`
	Checkpoint         dedicatedSignerPin             `json:"checkpoint"`
	Mark               dedicatedSignerPin             `json:"mark"`
	ReaderIssuer       dedicatedSignerPin             `json:"readerIssuer"`
	Recovery           dedicatedSignerPin             `json:"recovery"`
	MarkHostRef        string                         `json:"markHostRef"`
	ReaderPolicySHA256 string                         `json:"readerPolicySha256"`
	RecoveryService    *dedicatedRecoverySignerConfig `json:"recoveryService"`
}

var errDedicatedBI2XV4Exit = errors.New("invalid dedicated BI2X V4 exit-only private wallet configuration or protected role")

func dedicatedBI2XV4ExitExclusive(cfg config) bool {
	return cfg.DedicatedBI2XV4Exit != nil && cfg.DedicatedCrossV6Read == nil && cfg.DedicatedFeeV5Exit == nil && cfg.DedicatedHistoricalRelease == nil && cfg.DedicatedFeeV5Current == nil && cfg.DedicatedNativePrestate == nil && cfg.DedicatedBI2XV4 == nil && cfg.DedicatedV3 == nil && cfg.DatabaseDSNFile == "" && !cfg.OwnedOpeningSettlement && cfg.Recovery == nil && cfg.OwnedAuthority == nil && cfg.OpeningResolver == nil && cfg.OwnedCancel == nil && cfg.ApprovedClose == nil && cfg.Publication == nil
}
func runDedicatedBI2XV4Exit(ctx context.Context, cmd string, cfg config, status io.Writer) error {
	if !dedicatedBI2XV4ExitExclusive(cfg) {
		return errDedicatedBI2XV4Exit
	}
	if !cfg.Enabled || !cfg.DedicatedBI2XV4Exit.Enabled {
		fmt.Fprintln(status, "Dedicated BI2X V4 exit private wallet listener disabled")
		return nil
	}
	h, tc, done, e := prepareDedicatedBI2XV4Exit(ctx, cfg)
	if e != nil {
		return e
	}
	defer done()
	if cmd == "check" {
		fmt.Fprintln(status, "Dedicated BI2X V4 exit-only TLS and restricted read-only procedure checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, h, status)
}

type dedicatedBI2XV4ExitPins struct {
	plan     repo.BI2XAtomicExitPinsV4
	recovery repo.AtomicV3SignerPin
}

func loadDedicatedBI2XV4ExitPins(c *dedicatedBI2XV4ExitConfig) (dedicatedBI2XV4ExitPins, error) {
	var zero dedicatedBI2XV4ExitPins
	if c == nil || len(c.Owners) == 0 || len(c.Owners) > 4096 || len(c.Clearing) != 1 || c.MarkHostRef == "" || len(c.ReaderPolicySHA256) != 64 {
		return zero, errDedicatedBI2XV4Exit
	}
	refs, keys := map[string]bool{}, map[string]bool{}
	add := func(p dedicatedSignerPin) (repo.AtomicV3SignerPin, error) {
		k, e := dedicatedKey(p)
		if e != nil || len(k.PublicKey) != ed25519.PublicKeySize || refs[k.Ref] || keys[string(k.PublicKey)] {
			return repo.AtomicV3SignerPin{}, errDedicatedBI2XV4Exit
		}
		refs[k.Ref] = true
		keys[string(k.PublicKey)] = true
		return k, nil
	}
	out := dedicatedBI2XV4ExitPins{}
	out.plan.Exit.Plan.Owners = make(map[string]repo.AtomicV3SignerPin, len(c.Owners))
	for _, p := range c.Owners {
		if p.OwnerID == "" || out.plan.Exit.Plan.Owners[p.OwnerID].Ref != "" {
			return zero, errDedicatedBI2XV4Exit
		}
		k, e := add(p.Signer)
		if e != nil {
			return zero, e
		}
		out.plan.Exit.Plan.Owners[p.OwnerID] = k
	}
	var e error
	out.plan.Exit.Plan.Policy, e = add(c.Policy)
	if e != nil {
		return zero, e
	}
	out.plan.Exit.Plan.Checkpoint, e = add(c.Checkpoint)
	if e != nil {
		return zero, e
	}
	out.plan.Mark, e = add(c.Mark)
	if e != nil {
		return zero, e
	}
	out.plan.ReaderIssuer, e = add(c.ReaderIssuer)
	if e != nil {
		return zero, e
	}
	out.plan.Exit.Clearing = make(map[string]repo.AtomicV3SignerPin, len(c.Clearing))
	for _, p := range c.Clearing {
		if p.OwnerID == "" || out.plan.Exit.Plan.Owners[p.OwnerID].Ref != "" {
			return zero, errDedicatedBI2XV4Exit
		}
		k, e := add(p.Signer)
		if e != nil {
			return zero, e
		}
		out.plan.Exit.Clearing[p.OwnerID] = k
	}
	out.plan.Exit.Match, e = add(c.Match)
	if e != nil {
		return zero, e
	}
	out.recovery, e = add(c.Recovery)
	if e != nil {
		return zero, e
	}
	out.plan.MarkHostRef = c.MarkHostRef
	out.plan.ReaderPolicySHA256 = c.ReaderPolicySHA256
	return out, nil
}

// Reuse only the existing pinned TLS transport construction. The actual
// V4 exit signer operation is fixed here, never calls stock sign or generic URL.
type dedicatedBI2XV4ExitSigner struct{ private *dedicatedSignerClient }

func (s *dedicatedBI2XV4ExitSigner) Close() {
	if s != nil && s.private != nil {
		s.private.Close()
	}
}
func (s *dedicatedBI2XV4ExitSigner) SignBI2XExit(ctx context.Context, in w.AtomicBI2XV4IndependentExitSignRequest) (w.AtomicBI2XV4IndependentExitSignReply, error) {
	var zero w.AtomicBI2XV4IndependentExitSignReply
	if s == nil || s.private == nil || s.private.client == nil || ctx == nil || ctx.Err() != nil || in.Symbol != "BI2X-BI2XUSD" || len(in.Reader) == 0 || len(in.Reader) > 3<<20 || len(in.Plan) == 0 || len(in.Plan) > 131072 || len(in.CurrentCheckpointManifest) == 0 || len(in.CurrentCheckpointManifest) > 8192 || len(in.CurrentCheckpointSignature) != 64 || len(in.WriterLeaseSHA256) != 64 {
		return zero, errDedicatedBI2XV4Exit
	}
	b, e := json.Marshal(in)
	if e != nil || len(b) > 5<<20 {
		return zero, errDedicatedBI2XV4Exit
	}
	r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.private.base+w.AtomicBI2XV4IndependentExitSignerPath, bytes.NewReader(b))
	if e != nil {
		return zero, errDedicatedBI2XV4Exit
	}
	r.GetBody = nil
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Accept", "application/json")
	res, e := s.private.client.Do(r)
	if e != nil {
		return zero, errDedicatedBI2XV4Exit
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK || len(res.Header.Values("Content-Type")) != 1 || res.Header.Get("Content-Type") != "application/json" || len(res.Header.Values("Content-Encoding")) != 0 {
		return zero, errDedicatedBI2XV4Exit
	}
	raw, e := io.ReadAll(io.LimitReader(res.Body, 16385))
	if e != nil || ctx.Err() != nil || len(raw) == 0 || len(raw) > 16384 {
		return zero, errDedicatedBI2XV4Exit
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&zero) != nil || dec.Decode(new(any)) != io.EOF || len(zero.Manifest) == 0 || len(zero.Manifest) > 8192 || len(zero.Signature) != 64 {
		return w.AtomicBI2XV4IndependentExitSignReply{}, errDedicatedBI2XV4Exit
	}
	canonical, e := json.Marshal(zero)
	if e != nil || !bytes.Equal(canonical, raw) {
		return w.AtomicBI2XV4IndependentExitSignReply{}, errDedicatedBI2XV4Exit
	}
	return zero, nil
}
func prepareDedicatedBI2XV4Exit(ctx context.Context, cfg config) (http.Handler, *tls.Config, func(), error) {
	bad := func() (http.Handler, *tls.Config, func(), error) { return nil, nil, nil, errDedicatedBI2XV4Exit }
	if ctx == nil || ctx.Err() != nil || !dedicatedBI2XV4ExitExclusive(cfg) || !cfg.DedicatedBI2XV4Exit.Enabled || !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) != 1 {
		return bad()
	}
	listen, e := netip.ParseAddrPort(cfg.Listen)
	if e != nil || cfg.ServerName != listen.Addr().String() {
		return bad()
	}
	c, g := cfg.DedicatedBI2XV4Exit, cfg.Grants[0]
	if g.Contract != "BI2X-BI2XUSD" || g.ReleaseRef == "" || g.ReleaseEpoch < 1 || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI {
		return bad()
	}
	tc, e := serverTLS(cfg, map[string]bool{g.ClientURI: true})
	if e != nil {
		return bad()
	}
	pins, e := loadDedicatedBI2XV4ExitPins(c)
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
	signer := &dedicatedBI2XV4ExitSigner{private}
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
	scope := repo.StandardV2WriteScope{ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: "BI2X-BI2XUSD"}
	probe, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	dsn, e := databaseDSNForRole(c.ExitDSNFile, repo.StandardBI2XAtomicExitRoleV4)
	if e != nil {
		return bad()
	}
	open, e := repo.NewStandardBI2XAtomicExitExecutorV4(probe, dsn, scope, pins.plan)
	if e != nil {
		return bad()
	}
	closers = append(closers, open.Close)
	if open.Check(probe) != nil {
		return bad()
	}
	dsn, e = databaseDSNForRole(c.ExitReadDSNFile, repo.StandardBI2XAtomicExitRecoveryRoleV4)
	if e != nil {
		return bad()
	}
	read, e := repo.NewStandardBI2XAtomicExitRecoveryReaderV4(probe, dsn, scope)
	if e != nil {
		return bad()
	}
	closers = append(closers, read.Close)
	if read.Check(probe) != nil {
		return bad()
	}
	a := api.AtomicBI2XV4ExitTransportAuthorities{Exit: open.Execute, ExitRead: read.ReadOriginal, Checkpoint: pins.plan.Exit.Plan.Checkpoint, Recovery: pins.recovery, Mark: pins.plan.Mark, ReaderIssuer: pins.plan.ReaderIssuer, MarkHostRef: pins.plan.MarkHostRef, ReaderPolicySHA256: pins.plan.ReaderPolicySHA256, Signer: signer}
	h, e := api.NewAtomicBI2XV4ExitPrivateEndpoint(api.StandardV2SettlementEndpointGrant(g), a)
	if e != nil {
		return bad()
	}
	ready = true
	return h, tc, cleanup, nil
}
