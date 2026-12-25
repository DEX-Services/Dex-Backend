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

type dedicatedBI2XV4Config struct {
	Enabled            bool                           `json:"enabled"`
	OpeningDSNFile     string                         `json:"openingDSNFile"`
	OpeningReadDSNFile string                         `json:"openingReadDSNFile"`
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

var errDedicatedBI2XV4 = errors.New("invalid dedicated BI2X V4-only private wallet configuration or protected role")

func dedicatedBI2XV4Exclusive(cfg config) bool {
	return cfg.DedicatedBI2XV4 != nil && cfg.DedicatedCrossV6Read == nil && cfg.DedicatedFeeV5Exit == nil && cfg.DedicatedHistoricalRelease == nil && cfg.DedicatedFeeV5Current == nil && cfg.DedicatedNativePrestate == nil && cfg.DedicatedV3 == nil && cfg.DedicatedBI2XV4Exit == nil && cfg.DatabaseDSNFile == "" && !cfg.OwnedOpeningSettlement && cfg.Recovery == nil && cfg.OwnedAuthority == nil && cfg.OpeningResolver == nil && cfg.OwnedCancel == nil && cfg.ApprovedClose == nil && cfg.Publication == nil
}
func runDedicatedBI2XV4(ctx context.Context, cmd string, cfg config, status io.Writer) error {
	if !dedicatedBI2XV4Exclusive(cfg) {
		return errDedicatedBI2XV4
	}
	if !cfg.Enabled || !cfg.DedicatedBI2XV4.Enabled {
		fmt.Fprintln(status, "Dedicated BI2X V4 private wallet listener disabled")
		return nil
	}
	h, tc, done, e := prepareDedicatedBI2XV4(ctx, cfg)
	if e != nil {
		return e
	}
	defer done()
	if cmd == "check" {
		fmt.Fprintln(status, "Dedicated BI2X V4-only TLS and restricted read-only procedure checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, h, status)
}

type dedicatedBI2XV4Pins struct {
	plan     repo.BI2XAtomicSignerPinsV4
	recovery repo.AtomicV3SignerPin
}

func loadDedicatedBI2XV4Pins(c *dedicatedBI2XV4Config) (dedicatedBI2XV4Pins, error) {
	var zero dedicatedBI2XV4Pins
	if c == nil || len(c.Owners) == 0 || len(c.Owners) > 4096 || c.MarkHostRef == "" || len(c.ReaderPolicySHA256) != 64 {
		return zero, errDedicatedBI2XV4
	}
	refs, keys := map[string]bool{}, map[string]bool{}
	add := func(p dedicatedSignerPin) (repo.AtomicV3SignerPin, error) {
		k, e := dedicatedKey(p)
		if e != nil || len(k.PublicKey) != ed25519.PublicKeySize || refs[k.Ref] || keys[string(k.PublicKey)] {
			return repo.AtomicV3SignerPin{}, errDedicatedBI2XV4
		}
		refs[k.Ref] = true
		keys[string(k.PublicKey)] = true
		return k, nil
	}
	out := dedicatedBI2XV4Pins{}
	out.plan.Plan.Owners = make(map[string]repo.AtomicV3SignerPin, len(c.Owners))
	for _, p := range c.Owners {
		if p.OwnerID == "" || out.plan.Plan.Owners[p.OwnerID].Ref != "" {
			return zero, errDedicatedBI2XV4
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
	out.plan.Mark, e = add(c.Mark)
	if e != nil {
		return zero, e
	}
	out.plan.ReaderIssuer, e = add(c.ReaderIssuer)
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
// V4 signer operation is fixed here, never calls stock sign or generic URL.
type dedicatedBI2XV4Signer struct{ private *dedicatedSignerClient }

func (s *dedicatedBI2XV4Signer) Close() {
	if s != nil && s.private != nil {
		s.private.Close()
	}
}
func (s *dedicatedBI2XV4Signer) SignBI2XOpening(ctx context.Context, in w.AtomicBI2XV4IndependentSignRequest) (w.AtomicBI2XV4IndependentSignReply, error) {
	var zero w.AtomicBI2XV4IndependentSignReply
	if s == nil || s.private == nil || s.private.client == nil || ctx == nil || ctx.Err() != nil || in.Symbol != "BI2X-BI2XUSD" || len(in.Reader) == 0 || len(in.Reader) > 3<<20 || len(in.Plan) == 0 || len(in.Plan) > 131072 || len(in.CurrentCheckpointManifest) == 0 || len(in.CurrentCheckpointManifest) > 8192 || len(in.CurrentCheckpointSignature) != 64 || len(in.WriterLeaseSHA256) != 64 {
		return zero, errDedicatedBI2XV4
	}
	b, e := json.Marshal(in)
	if e != nil || len(b) > 5<<20 {
		return zero, errDedicatedBI2XV4
	}
	r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.private.base+w.AtomicBI2XV4IndependentOpenSignerPath, bytes.NewReader(b))
	if e != nil {
		return zero, errDedicatedBI2XV4
	}
	r.GetBody = nil
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Accept", "application/json")
	res, e := s.private.client.Do(r)
	if e != nil {
		return zero, errDedicatedBI2XV4
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK || len(res.Header.Values("Content-Type")) != 1 || res.Header.Get("Content-Type") != "application/json" || len(res.Header.Values("Content-Encoding")) != 0 {
		return zero, errDedicatedBI2XV4
	}
	raw, e := io.ReadAll(io.LimitReader(res.Body, 16385))
	if e != nil || ctx.Err() != nil || len(raw) == 0 || len(raw) > 16384 {
		return zero, errDedicatedBI2XV4
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&zero) != nil || dec.Decode(new(any)) != io.EOF || len(zero.Manifest) == 0 || len(zero.Manifest) > 8192 || len(zero.Signature) != 64 {
		return w.AtomicBI2XV4IndependentSignReply{}, errDedicatedBI2XV4
	}
	canonical, e := json.Marshal(zero)
	if e != nil || !bytes.Equal(canonical, raw) {
		return w.AtomicBI2XV4IndependentSignReply{}, errDedicatedBI2XV4
	}
	return zero, nil
}
func prepareDedicatedBI2XV4(ctx context.Context, cfg config) (http.Handler, *tls.Config, func(), error) {
	bad := func() (http.Handler, *tls.Config, func(), error) { return nil, nil, nil, errDedicatedBI2XV4 }
	if ctx == nil || ctx.Err() != nil || !dedicatedBI2XV4Exclusive(cfg) || !cfg.DedicatedBI2XV4.Enabled || !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) != 1 {
		return bad()
	}
	listen, e := netip.ParseAddrPort(cfg.Listen)
	if e != nil || cfg.ServerName != listen.Addr().String() {
		return bad()
	}
	c, g := cfg.DedicatedBI2XV4, cfg.Grants[0]
	if g.Contract != "BI2X-BI2XUSD" || g.ReleaseRef == "" || g.ReleaseEpoch < 1 || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI {
		return bad()
	}
	tc, e := serverTLS(cfg, map[string]bool{g.ClientURI: true})
	if e != nil {
		return bad()
	}
	pins, e := loadDedicatedBI2XV4Pins(c)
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
	signer := &dedicatedBI2XV4Signer{private}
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
	dsn, e := databaseDSNForRole(c.OpeningDSNFile, repo.StandardBI2XAtomicExecutorRoleV4)
	if e != nil {
		return bad()
	}
	open, e := repo.NewStandardBI2XAtomicExecutorV4(probe, dsn, scope, pins.plan)
	if e != nil {
		return bad()
	}
	closers = append(closers, open.Close)
	if open.Check(probe) != nil {
		return bad()
	}
	dsn, e = databaseDSNForRole(c.OpeningReadDSNFile, repo.StandardBI2XAtomicRecoveryRoleV4)
	if e != nil {
		return bad()
	}
	read, e := repo.NewStandardBI2XAtomicRecoveryReaderV4(probe, dsn, scope)
	if e != nil {
		return bad()
	}
	closers = append(closers, read.Close)
	if read.Check(probe) != nil {
		return bad()
	}
	a := api.AtomicBI2XV4TransportAuthorities{Open: open.Execute, OpenRead: read.ReadOriginal, Checkpoint: pins.plan.Plan.Checkpoint, Recovery: pins.recovery, Mark: pins.plan.Mark, ReaderIssuer: pins.plan.ReaderIssuer, MarkHostRef: pins.plan.MarkHostRef, ReaderPolicySHA256: pins.plan.ReaderPolicySHA256, Signer: signer}
	h, e := api.NewAtomicBI2XV4PrivateEndpoint(api.StandardV2SettlementEndpointGrant(g), a)
	if e != nil {
		return bad()
	}
	ready = true
	return h, tc, cleanup, nil
}
