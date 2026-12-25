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

type dedicatedHistoricalReleaseConfig struct {
	Enabled                  bool                           `json:"enabled"`
	ExecuteEnabled           bool                           `json:"executeEnabled"`
	FeeCumulativeExitAware   bool                           `json:"feeCumulativeExitAware,omitempty"`
	ExecuteDSNFile           string                         `json:"executeDSNFile,omitempty"`
	ReadDSNFile              string                         `json:"readDSNFile"`
	Lane                     string                         `json:"lane"`
	OwnerID                  string                         `json:"ownerId"`
	OrderID                  string                         `json:"orderId"`
	ActionRef                string                         `json:"actionRef"`
	OriginalAuthorityRef     string                         `json:"originalAuthorityRef"`
	OriginalAuthoritySHA256  string                         `json:"originalAuthoritySha256"`
	OriginalWriterID         string                         `json:"originalWriterId"`
	OriginalWriterGeneration int64                          `json:"originalWriterGeneration"`
	OriginalLeaseSHA256      string                         `json:"originalLeaseSha256"`
	OriginalCheckpointRef    string                         `json:"originalCheckpointRef"`
	OriginalLatestExpiryUnix int64                          `json:"originalLatestExpiryUnix"`
	CurrentAuthorityRef      string                         `json:"currentAuthorityRef"`
	CurrentLatestExpiryUnix  int64                          `json:"currentLatestExpiryUnix"`
	OriginalOwner            dedicatedSignerPin             `json:"originalOwner"`
	OriginalRelease          dedicatedSignerPin             `json:"originalRelease"`
	OriginalCheckpoint       dedicatedSignerPin             `json:"originalCheckpoint"`
	CurrentRelease           dedicatedSignerPin             `json:"currentRelease"`
	CurrentCheckpoint        dedicatedSignerPin             `json:"currentCheckpoint"`
	Recovery                 dedicatedSignerPin             `json:"recovery"`
	RecoveryService          *dedicatedRecoverySignerConfig `json:"recoveryService"`
}

var errDedicatedHistoricalRelease = errors.New("invalid dedicated historical release-only private wallet configuration or protected role")

func dedicatedHistoricalReleaseExclusive(cfg config) bool {
	return cfg.DedicatedHistoricalRelease != nil && cfg.DedicatedCrossV6Read == nil && cfg.DedicatedFeeV5Exit == nil && cfg.DedicatedFeeV5Current == nil && cfg.DedicatedV3 == nil && cfg.DedicatedBI2XV4 == nil && cfg.DedicatedBI2XV4Exit == nil && cfg.DedicatedNativePrestate == nil && cfg.DatabaseDSNFile == "" && !cfg.OwnedOpeningSettlement && cfg.Recovery == nil && cfg.OwnedAuthority == nil && cfg.OpeningResolver == nil && cfg.OwnedCancel == nil && cfg.ApprovedClose == nil && cfg.Publication == nil
}
func runDedicatedHistoricalRelease(ctx context.Context, cmd string, cfg config, status io.Writer) error {
	if !dedicatedHistoricalReleaseExclusive(cfg) || (cfg.DedicatedHistoricalRelease.FeeCumulativeExitAware && cfg.DedicatedHistoricalRelease.Lane != "STOCK_FEE_V1") {
		return errDedicatedHistoricalRelease
	}
	if !cfg.Enabled || !cfg.DedicatedHistoricalRelease.Enabled {
		fmt.Fprintln(status, "Dedicated historical release-only listener disabled")
		return nil
	}
	h, tc, done, e := prepareDedicatedHistoricalRelease(ctx, cfg)
	if e != nil {
		return e
	}
	defer done()
	if cmd == "check" {
		fmt.Fprintln(status, "Dedicated historical release-only TLS and restricted read-only procedure checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, h, status)
}

type dedicatedHistoricalReleaseSigner struct{ private *dedicatedSignerClient }

func (s *dedicatedHistoricalReleaseSigner) Close() {
	if s != nil && s.private != nil {
		s.private.Close()
	}
}
func (s *dedicatedHistoricalReleaseSigner) SignHistoricalRelease(ctx context.Context, in w.HistoricalReleaseIndependentSignRequestV1) (w.HistoricalReleaseIndependentSignReplyV1, error) {
	var z w.HistoricalReleaseIndependentSignReplyV1
	if s == nil || s.private == nil || s.private.client == nil || ctx == nil || ctx.Err() != nil || !(feeV5StockSymbol(in.Symbol) || in.Symbol == "BI2X-BI2XUSD") || len(in.Reader) == 0 || len(in.Reader) > 4<<20 || len(in.Plan) == 0 || len(in.Plan) > 16384 || len(in.CurrentCheckpoint) == 0 || len(in.CurrentCheckpoint) > 8192 || len(in.CurrentReleaseSignature) != 64 || len(in.CurrentCheckpointSignature) != 64 || len(in.OwnerSignature) != 64 || len(in.ReleaseSignature) != 64 || len(in.CheckpointSignature) != 64 || !feeV5Digest(in.CurrentLeaseSHA256) {
		return z, errDedicatedHistoricalRelease
	}
	b, e := json.Marshal(in)
	if e != nil || len(b) > 6<<20 {
		return z, errDedicatedHistoricalRelease
	}
	r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.private.base+w.HistoricalReleaseIndependentSignerPathV1, bytes.NewReader(b))
	if e != nil {
		return z, errDedicatedHistoricalRelease
	}
	r.GetBody = nil
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Accept", "application/json")
	res, e := s.private.client.Do(r)
	if e != nil {
		return z, errDedicatedHistoricalRelease
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK || len(res.Header.Values("Content-Type")) != 1 || res.Header.Get("Content-Type") != "application/json" || len(res.Header.Values("Content-Encoding")) != 0 {
		return z, errDedicatedHistoricalRelease
	}
	raw, e := io.ReadAll(io.LimitReader(res.Body, 16385))
	if e != nil || len(raw) == 0 || len(raw) > 16384 || ctx.Err() != nil {
		return z, errDedicatedHistoricalRelease
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&z) != nil || dec.Decode(new(any)) != io.EOF || len(z.Manifest) == 0 || len(z.Manifest) > 8192 || len(z.Signature) != ed25519.SignatureSize {
		return w.HistoricalReleaseIndependentSignReplyV1{}, errDedicatedHistoricalRelease
	}
	canonical, e := json.Marshal(z)
	if e != nil || !bytes.Equal(canonical, raw) {
		return w.HistoricalReleaseIndependentSignReplyV1{}, errDedicatedHistoricalRelease
	}
	return z, nil
}
func prepareDedicatedHistoricalRelease(ctx context.Context, cfg config) (http.Handler, *tls.Config, func(), error) {
	bad := func() (http.Handler, *tls.Config, func(), error) { return nil, nil, nil, errDedicatedHistoricalRelease }
	if ctx == nil || ctx.Err() != nil || !dedicatedHistoricalReleaseExclusive(cfg) || !cfg.DedicatedHistoricalRelease.Enabled || !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) != 1 {
		return bad()
	}
	listen, e := netip.ParseAddrPort(cfg.Listen)
	if e != nil || cfg.ServerName != listen.Addr().String() {
		return bad()
	}
	c, g := cfg.DedicatedHistoricalRelease, cfg.Grants[0]
	if c.FeeCumulativeExitAware && c.Lane != "STOCK_FEE_V1" {
		return bad()
	}
	if !(c.Lane == "BI2X_ONLY" && g.Contract == "BI2X-BI2XUSD" || (c.Lane == "STOCK_ZERO_V3" || c.Lane == "STOCK_FEE_V1") && feeV5StockSymbol(g.Contract)) || g.ReleaseRef == "" || g.ReleaseEpoch < 1 || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI || (!c.ExecuteEnabled && c.ExecuteDSNFile != "") {
		return bad()
	}
	tc, e := serverTLS(cfg, map[string]bool{g.ClientURI: true})
	if e != nil {
		return bad()
	}
	o, e := dedicatedKey(c.OriginalOwner)
	if e != nil {
		return bad()
	}
	r, e := dedicatedKey(c.OriginalRelease)
	if e != nil {
		return bad()
	}
	cp, e := dedicatedKey(c.OriginalCheckpoint)
	if e != nil {
		return bad()
	}
	cr, e := dedicatedKey(c.CurrentRelease)
	if e != nil {
		return bad()
	}
	cc, e := dedicatedKey(c.CurrentCheckpoint)
	if e != nil {
		return bad()
	}
	recovery, e := dedicatedKey(c.Recovery)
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
	signer := &dedicatedHistoricalReleaseSigner{private}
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
	original := w.HistoricalReleasePinV1{OwnerID: c.OwnerID, OwnerSignerRef: o.Ref, ReleaseSignerRef: r.Ref, CheckpointSignerRef: cp.Ref, Owner: o.PublicKey, Release: r.PublicKey, Checkpoint: cp.PublicKey, Lane: c.Lane, ReleaseRef: g.ReleaseRef, Symbol: g.Contract, AuthorityRef: c.OriginalAuthorityRef, AuthoritySHA256: c.OriginalAuthoritySHA256, WriterID: c.OriginalWriterID, LeaseSHA256: c.OriginalLeaseSHA256, CheckpointRef: c.OriginalCheckpointRef, ReleaseEpoch: g.ReleaseEpoch, WriterGeneration: c.OriginalWriterGeneration, LatestExpiryUnix: c.OriginalLatestExpiryUnix}
	a := api.HistoricalReleaseTransportAuthoritiesV1{ExecuteEnabled: c.ExecuteEnabled, FeeCumulativeExitAware: c.FeeCumulativeExitAware, OriginalPin: original, OrderID: c.OrderID, ActionRef: c.ActionRef, CurrentAuthorityRef: c.CurrentAuthorityRef, CurrentLatestExpiryUnix: c.CurrentLatestExpiryUnix, CurrentRelease: cr, CurrentCheckpoint: cc, Recovery: recovery, Signer: signer}
	probe, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	dsn, e := databaseDSNForRole(c.ReadDSNFile, repo.HistoricalReleaseRecoveryRoleV1)
	if e != nil {
		return bad()
	}
	read, e := repo.NewHistoricalReleaseRecoveryReaderV1(probe, dsn, scope, c.Lane, c.CurrentAuthorityRef)
	if e != nil {
		return bad()
	}
	closers = append(closers, read.Close)
	if read.Check(probe) != nil {
		return bad()
	}
	a.ReadOriginal = read.ReadOriginal
	if c.ExecuteEnabled {
		dsn, e := databaseDSNForRole(c.ExecuteDSNFile, repo.HistoricalReleaseExecutorRoleV1)
		if e != nil {
			return bad()
		}
		ex, e := repo.NewHistoricalReleaseExecutorV1(probe, dsn, scope, original)
		if e != nil {
			return bad()
		}
		closers = append(closers, ex.Close)
		if ex.Check(probe) != nil {
			return bad()
		}
		a.Execute = ex.Execute
	}
	h, e := api.NewHistoricalReleasePrivateEndpointV1(api.StandardV2SettlementEndpointGrant(g), a)
	if e != nil {
		return bad()
	}
	ready = true
	return h, tc, cleanup, nil
}
