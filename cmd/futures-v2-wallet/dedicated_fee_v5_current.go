package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"encoding/hex"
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

type dedicatedFeeV5CurrentConfig struct {
	Enabled             bool                           `json:"enabled"`
	CumulativeExitAware bool                           `json:"cumulativeExitAware,omitempty"`
	OpenDSNFile         string                         `json:"openDSNFile"`
	OpenReadDSNFile     string                         `json:"openReadDSNFile"`
	Owners              []dedicatedOwnerPin            `json:"owners"`
	Policy              dedicatedSignerPin             `json:"policy"`
	Checkpoint          dedicatedSignerPin             `json:"checkpoint"`
	Recipient           dedicatedSignerPin             `json:"recipient"`
	Recovery            dedicatedSignerPin             `json:"recovery"`
	OriginalLeaseSHA256 string                         `json:"originalLeaseSha256"`
	RecoveryService     *dedicatedRecoverySignerConfig `json:"recoveryService"`
}

var errDedicatedFeeV5Current = errors.New("invalid dedicated current-recipient fee V5 private wallet configuration or protected role")

func feeV5Digest(s string) bool {
	if len(s) != 64 || strings.ToLower(s) != s {
		return false
	}
	_, e := hex.DecodeString(s)
	return e == nil
}
func feeV5StockSymbol(s string) bool {
	switch s {
	case "ADA-BI2XUSD", "AVAX-BI2XUSD", "BTC-BI2XUSD", "DOGE-BI2XUSD", "ETH-BI2XUSD", "LINK-BI2XUSD", "SOL-BI2XUSD", "TAO-BI2XUSD", "XRP-BI2XUSD":
		return true
	}
	return false
}
func dedicatedFeeV5CurrentExclusive(cfg config) bool {
	return cfg.DedicatedFeeV5Current != nil && cfg.DedicatedCrossV6Read == nil && cfg.DedicatedFeeV5Exit == nil && cfg.DedicatedHistoricalRelease == nil && cfg.DedicatedV3 == nil && cfg.DedicatedBI2XV4 == nil && cfg.DedicatedBI2XV4Exit == nil && cfg.DedicatedNativePrestate == nil && cfg.DatabaseDSNFile == "" && !cfg.OwnedOpeningSettlement && cfg.Recovery == nil && cfg.OwnedAuthority == nil && cfg.OpeningResolver == nil && cfg.OwnedCancel == nil && cfg.ApprovedClose == nil && cfg.Publication == nil
}
func runDedicatedFeeV5Current(ctx context.Context, cmd string, cfg config, status io.Writer) error {
	if !dedicatedFeeV5CurrentExclusive(cfg) {
		return errDedicatedFeeV5Current
	}
	if !cfg.Enabled || !cfg.DedicatedFeeV5Current.Enabled {
		fmt.Fprintln(status, "Dedicated fee V5 current-recipient private wallet listener disabled")
		return nil
	}
	h, tc, done, e := prepareDedicatedFeeV5Current(ctx, cfg)
	if e != nil {
		return e
	}
	defer done()
	if cmd == "check" {
		fmt.Fprintln(status, "Dedicated current-recipient fee V5 TLS and restricted read-only procedure checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, h, status)
}

type dedicatedFeeV5CurrentPins struct {
	plan                repo.AtomicV3SignerPins
	recipient, recovery repo.AtomicV3SignerPin
}

func loadDedicatedFeeV5CurrentPins(c *dedicatedFeeV5CurrentConfig) (dedicatedFeeV5CurrentPins, error) {
	var z dedicatedFeeV5CurrentPins
	if c == nil || len(c.Owners) == 0 || len(c.Owners) > 4096 || !feeV5Digest(c.OriginalLeaseSHA256) {
		return z, errDedicatedFeeV5Current
	}
	refs, keys := map[string]bool{}, map[string]bool{}
	add := func(p dedicatedSignerPin) (repo.AtomicV3SignerPin, error) {
		k, e := dedicatedKey(p)
		if e != nil || len(k.PublicKey) != 32 || bytes.Equal(k.PublicKey, make([]byte, 32)) || refs[k.Ref] || keys[string(k.PublicKey)] {
			return repo.AtomicV3SignerPin{}, errDedicatedFeeV5Current
		}
		refs[k.Ref] = true
		keys[string(k.PublicKey)] = true
		return k, nil
	}
	out := dedicatedFeeV5CurrentPins{}
	out.plan.Owners = make(map[string]repo.AtomicV3SignerPin, len(c.Owners))
	for _, p := range c.Owners {
		if p.OwnerID == "" || out.plan.Owners[p.OwnerID].Ref != "" {
			return z, errDedicatedFeeV5Current
		}
		k, e := add(p.Signer)
		if e != nil {
			return z, e
		}
		out.plan.Owners[p.OwnerID] = k
	}
	var e error
	out.plan.Policy, e = add(c.Policy)
	if e != nil {
		return z, e
	}
	out.plan.Checkpoint, e = add(c.Checkpoint)
	if e != nil {
		return z, e
	}
	out.recipient, e = add(c.Recipient)
	if e != nil {
		return z, e
	}
	out.recovery, e = add(c.Recovery)
	if e != nil {
		return z, e
	}
	return out, nil
}

type dedicatedFeeV5CurrentSigner struct{ private *dedicatedSignerClient }

func (s *dedicatedFeeV5CurrentSigner) Close() {
	if s != nil && s.private != nil {
		s.private.Close()
	}
}
func (s *dedicatedFeeV5CurrentSigner) SignFeeOpening(ctx context.Context, in w.AtomicFeeV5IndependentOpenSignRequest) (w.AtomicFeeV5IndependentOpenSignReply, error) {
	var z w.AtomicFeeV5IndependentOpenSignReply
	if s == nil || s.private == nil || s.private.client == nil || ctx == nil || ctx.Err() != nil || !feeV5StockSymbol(in.Symbol) || len(in.Reader) == 0 || len(in.Reader) > 10<<20 || len(in.Plan) == 0 || len(in.Plan) > 1<<20 || len(in.CurrentCheckpointManifest) == 0 || len(in.CurrentCheckpointManifest) > 8192 || len(in.CurrentCheckpointSignature) != 64 || !feeV5Digest(in.WriterLeaseSHA256) || !feeV5Digest(in.OriginalLeaseSHA256) {
		return z, errDedicatedFeeV5Current
	}
	b, e := json.Marshal(in)
	if e != nil || len(b) > 16<<20 {
		return z, errDedicatedFeeV5Current
	}
	r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.private.base+w.AtomicFeeV5IndependentOpenSignerPath, bytes.NewReader(b))
	if e != nil {
		return z, errDedicatedFeeV5Current
	}
	r.GetBody = nil
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Accept", "application/json")
	res, e := s.private.client.Do(r)
	if e != nil {
		return z, errDedicatedFeeV5Current
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK || len(res.Header.Values("Content-Type")) != 1 || res.Header.Get("Content-Type") != "application/json" || len(res.Header.Values("Content-Encoding")) != 0 {
		return z, errDedicatedFeeV5Current
	}
	raw, e := io.ReadAll(io.LimitReader(res.Body, 16385))
	if e != nil || len(raw) == 0 || len(raw) > 16384 || ctx.Err() != nil {
		return z, errDedicatedFeeV5Current
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&z) != nil || dec.Decode(new(any)) != io.EOF || len(z.Manifest) == 0 || len(z.Manifest) > 8192 || len(z.Signature) != ed25519.SignatureSize {
		return w.AtomicFeeV5IndependentOpenSignReply{}, errDedicatedFeeV5Current
	}
	canonical, e := json.Marshal(z)
	if e != nil || !bytes.Equal(canonical, raw) {
		return w.AtomicFeeV5IndependentOpenSignReply{}, errDedicatedFeeV5Current
	}
	return z, nil
}
func prepareDedicatedFeeV5Current(ctx context.Context, cfg config) (http.Handler, *tls.Config, func(), error) {
	bad := func() (http.Handler, *tls.Config, func(), error) { return nil, nil, nil, errDedicatedFeeV5Current }
	if ctx == nil || ctx.Err() != nil || !dedicatedFeeV5CurrentExclusive(cfg) || !cfg.DedicatedFeeV5Current.Enabled || !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) != 1 {
		return bad()
	}
	listen, e := netip.ParseAddrPort(cfg.Listen)
	if e != nil || cfg.ServerName != listen.Addr().String() {
		return bad()
	}
	c, g := cfg.DedicatedFeeV5Current, cfg.Grants[0]
	if !feeV5StockSymbol(g.Contract) || g.ReleaseRef == "" || g.ReleaseEpoch < 1 || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI {
		return bad()
	}
	tc, e := serverTLS(cfg, map[string]bool{g.ClientURI: true})
	if e != nil {
		return bad()
	}
	pins, e := loadDedicatedFeeV5CurrentPins(c)
	if e != nil || c.RecoveryService == nil || c.RecoveryService.ServerURI == g.ClientURI || c.RecoveryService.ClientURI == g.ClientURI {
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
	signer := &dedicatedFeeV5CurrentSigner{private}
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
	scope := repo.StandardV2WriteScope{ReleaseRef: g.ReleaseRef, Epoch: g.ReleaseEpoch, SymbolsCSV: g.Contract}
	probe, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	dsn, e := databaseDSNForRole(c.OpenDSNFile, repo.StandardFeeAtomicExecutorRoleV1)
	if e != nil {
		return bad()
	}
	open, e := repo.NewStandardFeeAtomicCurrentExecutorV1(probe, dsn, scope, pins.plan, pins.recipient)
	if e != nil {
		return bad()
	}
	closers = append(closers, open.Close)
	if open.Check(probe) != nil {
		return bad()
	}
	dsn, e = databaseDSNForRole(c.OpenReadDSNFile, repo.StandardFeeAtomicRecoveryRoleV1)
	if e != nil {
		return bad()
	}
	read, e := repo.NewStandardFeeAtomicRecoveryReaderV1(probe, dsn, scope)
	if e != nil {
		return bad()
	}
	closers = append(closers, read.Close)
	if read.Check(probe) != nil {
		return bad()
	}
	a := api.AtomicFeeV5TransportAuthorities{Open: open.Execute, OpenRead: read.ReadOriginal, Checkpoint: pins.plan.Checkpoint, Recovery: pins.recovery, Recipient: pins.recipient, OriginalLeaseSHA256: c.OriginalLeaseSHA256, CumulativeExitAware: c.CumulativeExitAware, Signer: signer}
	h, e := api.NewAtomicFeeV5CurrentPrivateEndpoint(api.StandardV2SettlementEndpointGrant(g), a)
	if e != nil {
		return bad()
	}
	ready = true
	return h, tc, cleanup, nil
}
