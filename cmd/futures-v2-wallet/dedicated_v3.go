package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"net/url"
	"sort"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/api"
	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

type dedicatedSignerPin struct {
	Ref           string `json:"ref"`
	PublicKeyFile string `json:"publicKeyFile"`
}
type dedicatedOwnerPin struct {
	OwnerID string             `json:"ownerId"`
	Signer  dedicatedSignerPin `json:"signer"`
}
type dedicatedBotIssuerPin struct {
	Signer dedicatedSignerPin `json:"signer"`
	KeyRef string             `json:"keyRef"`
}
type dedicatedRecoverySignerConfig struct {
	BaseURL               string `json:"baseURL"`
	ServerName            string `json:"serverName"`
	ServerURI             string `json:"serverURI"`
	ServerSPKISHA256      string `json:"serverSPKISha256"`
	ServerCAFile          string `json:"serverCAFile"`
	ClientURI             string `json:"clientURI"`
	ClientCertificateFile string `json:"clientCertificateFile"`
	ClientPrivateKeyFile  string `json:"clientPrivateKeyFile"`
}
type dedicatedBotV3Config struct {
	OpeningDSNFile string                      `json:"openingDSNFile"`
	CancelDSNFile  string                      `json:"cancelDSNFile"`
	OpeningIssuer  dedicatedBotIssuerPin       `json:"openingIssuer"`
	CancelIssuer   dedicatedBotIssuerPin       `json:"cancelIssuer"`
	Grants         []grantConfig               `json:"grants"`
	Bindings       []dedicatedBotBindingConfig `json:"bindings"`
}
type dedicatedBotBindingConfig struct {
	BotID         string `json:"botId"`
	OwnerID       string `json:"ownerId"`
	BotSpecSHA256 string `json:"botSpecSha256"`
}
type dedicatedV3Config struct {
	Enabled            bool                           `json:"enabled"`
	OpeningDSNFile     string                         `json:"openingDSNFile"`
	ExitDSNFile        string                         `json:"exitDSNFile"`
	OpeningReadDSNFile string                         `json:"openingReadDSNFile"`
	ExitReadDSNFile    string                         `json:"exitReadDSNFile"`
	Owners             []dedicatedOwnerPin            `json:"owners"`
	Policy             dedicatedSignerPin             `json:"policy"`
	Checkpoint         dedicatedSignerPin             `json:"checkpoint"`
	Match              dedicatedSignerPin             `json:"match"`
	Clearing           []dedicatedOwnerPin            `json:"clearing"`
	Recovery           dedicatedSignerPin             `json:"recovery"`
	RecoveryService    *dedicatedRecoverySignerConfig `json:"recoveryService"`
	Bot                *dedicatedBotV3Config          `json:"bot,omitempty"`
}

var errDedicatedV3 = errors.New("invalid dedicated V3-only private wallet configuration or protected role")

func dedicatedV3Exclusive(cfg config) bool {
	return cfg.DedicatedV3 != nil && cfg.DedicatedCrossV6Read == nil && cfg.DedicatedFeeV5Exit == nil && cfg.DedicatedHistoricalRelease == nil && cfg.DedicatedFeeV5Current == nil && cfg.DedicatedNativePrestate == nil && cfg.DedicatedBI2XV4 == nil && cfg.DedicatedBI2XV4Exit == nil && cfg.DatabaseDSNFile == "" && !cfg.OwnedOpeningSettlement && cfg.Recovery == nil && cfg.OwnedAuthority == nil && cfg.OpeningResolver == nil && cfg.OwnedCancel == nil && cfg.ApprovedClose == nil && cfg.Publication == nil
}
func runDedicatedV3(ctx context.Context, cmd string, cfg config, status io.Writer) error {
	if !dedicatedV3Exclusive(cfg) {
		return errDedicatedV3
	}
	if !cfg.Enabled || !cfg.DedicatedV3.Enabled {
		fmt.Fprintln(status, "Dedicated V3 private wallet listener disabled")
		return nil
	}
	h, tc, done, e := prepareDedicatedV3(ctx, cfg)
	if e != nil {
		return e
	}
	defer done()
	if cmd == "check" {
		fmt.Fprintln(status, "Dedicated V3 only TLS and restricted read-only procedure checks passed; no listener opened")
		return nil
	}
	return serve(ctx, cfg.Listen, tc, h, status)
}
func dedicatedKey(p dedicatedSignerPin) (repo.AtomicV3SignerPin, error) {
	raw, e := readProtectedFile(p.PublicKeyFile, 4096, false)
	if e != nil {
		return repo.AtomicV3SignerPin{}, errDedicatedV3
	}
	s := string(bytes.TrimSpace(raw))
	key, e := base64.StdEncoding.DecodeString(s)
	if e != nil || len(key) != ed25519.PublicKeySize || base64.StdEncoding.EncodeToString(key) != s || p.Ref == "" || bytes.Equal(key, make([]byte, ed25519.PublicKeySize)) {
		return repo.AtomicV3SignerPin{}, errDedicatedV3
	}
	return repo.AtomicV3SignerPin{Ref: p.Ref, PublicKey: ed25519.PublicKey(key)}, nil
}

type dedicatedV3Pins struct {
	plan     repo.AtomicV3SignerPins
	exit     repo.AtomicV3ExitPins
	recovery repo.AtomicV3SignerPin
	botOpen  repo.AtomicV3BotIssuerPin
	botStop  repo.AtomicV3BotCancelIssuerPin
}

func loadDedicatedV3Pins(c *dedicatedV3Config) (dedicatedV3Pins, error) {
	var zero dedicatedV3Pins
	if c == nil || len(c.Owners) == 0 || len(c.Owners) > 4096 || len(c.Clearing) == 0 || len(c.Clearing) > 9 {
		return zero, errDedicatedV3
	}
	refs, keys := map[string]bool{}, map[string]bool{}
	add := func(p dedicatedSignerPin) (repo.AtomicV3SignerPin, error) {
		k, e := dedicatedKey(p)
		if e != nil || refs[k.Ref] || keys[string(k.PublicKey)] {
			return repo.AtomicV3SignerPin{}, errDedicatedV3
		}
		refs[k.Ref] = true
		keys[string(k.PublicKey)] = true
		return k, nil
	}
	out := dedicatedV3Pins{}
	out.plan.Owners = make(map[string]repo.AtomicV3SignerPin, len(c.Owners))
	for _, p := range c.Owners {
		if p.OwnerID == "" || out.plan.Owners[p.OwnerID].Ref != "" {
			return zero, errDedicatedV3
		}
		k, e := add(p.Signer)
		if e != nil {
			return zero, e
		}
		out.plan.Owners[p.OwnerID] = k
	}
	var e error
	out.plan.Policy, e = add(c.Policy)
	if e != nil {
		return zero, e
	}
	out.plan.Checkpoint, e = add(c.Checkpoint)
	if e != nil {
		return zero, e
	}
	out.exit.Plan = out.plan
	out.exit.Match, e = add(c.Match)
	if e != nil {
		return zero, e
	}
	out.exit.Clearing = make(map[string]repo.AtomicV3SignerPin, len(c.Clearing))
	for _, p := range c.Clearing {
		if p.OwnerID == "" || out.exit.Clearing[p.OwnerID].Ref != "" || out.plan.Owners[p.OwnerID].Ref != "" {
			return zero, errDedicatedV3
		}
		k, e := add(p.Signer)
		if e != nil {
			return zero, e
		}
		out.exit.Clearing[p.OwnerID] = k
	}
	out.recovery, e = add(c.Recovery)
	if e != nil {
		return zero, e
	}
	if c.Bot != nil {
		k, e := add(c.Bot.OpeningIssuer.Signer)
		if e != nil || c.Bot.OpeningIssuer.KeyRef == "" {
			return zero, errDedicatedV3
		}
		out.botOpen = repo.AtomicV3BotIssuerPin{Ref: k.Ref, KeyRef: c.Bot.OpeningIssuer.KeyRef, Role: w.OpeningGrantIssuerRoleV1, PublicKey: k.PublicKey}
		k, e = add(c.Bot.CancelIssuer.Signer)
		if e != nil || c.Bot.CancelIssuer.KeyRef == "" {
			return zero, errDedicatedV3
		}
		out.botStop = repo.AtomicV3BotCancelIssuerPin{Ref: k.Ref, KeyRef: c.Bot.CancelIssuer.KeyRef, Role: w.CancelGrantIssuerRoleV1, PublicKey: k.PublicKey}
	}
	return out, nil
}

type dedicatedSignerClient struct {
	base      string
	client    *http.Client
	transport *http.Transport
}

func newDedicatedSignerClient(c *dedicatedRecoverySignerConfig, serverURI string) (*dedicatedSignerClient, error) {
	if c == nil || c.BaseURL == "" || c.ServerName == "" || strings.Contains(c.ServerName, "*") || !serviceURI(c.ServerURI) || !serviceURI(c.ClientURI) || c.ServerURI == c.ClientURI || c.ServerURI == serverURI || c.ClientURI == serverURI {
		return nil, errDedicatedV3
	}
	u, e := url.Parse(c.BaseURL)
	if e != nil || u.Scheme != "https" || u.User != nil || u.Path != "" || u.RawPath != "" || u.RawQuery != "" || u.Fragment != "" || u.Opaque != "" || u.ForceQuery || u.String() != c.BaseURL {
		return nil, errDedicatedV3
	}
	addr, e := netip.ParseAddrPort(u.Host)
	if e != nil || addr.String() != u.Host || !addr.Addr().Is4() || addr.Port() == 0 || (!addr.Addr().IsPrivate() && !addr.Addr().IsLoopback()) {
		return nil, errDedicatedV3
	}
	if len(c.ServerSPKISHA256) != 64 {
		return nil, errDedicatedV3
	}
	pin, e := hex.DecodeString(c.ServerSPKISHA256)
	if e != nil || hex.EncodeToString(pin) != c.ServerSPKISHA256 || len(pin) != 32 {
		return nil, errDedicatedV3
	}
	roots, _, e := roots(c.ServerCAFile)
	if e != nil {
		return nil, errDedicatedV3
	}
	cert, e := readProtectedFile(c.ClientCertificateFile, configLimit, false)
	if e != nil {
		return nil, errDedicatedV3
	}
	key, e := readProtectedFile(c.ClientPrivateKeyFile, configLimit, true)
	if e != nil {
		return nil, errDedicatedV3
	}
	cp, e := tls.X509KeyPair(cert, key)
	if e != nil {
		return nil, errDedicatedV3
	}
	leaf, e := x509.ParseCertificate(cp.Certificate[0])
	if e != nil || leaf.IsCA || len(leaf.URIs) != 1 || leaf.URIs[0].String() != c.ClientURI {
		return nil, errDedicatedV3
	}
	use := false
	for _, v := range leaf.ExtKeyUsage {
		if v == x509.ExtKeyUsageClientAuth {
			use = true
		}
	}
	if !use {
		return nil, errDedicatedV3
	}
	tc := &tls.Config{ServerName: c.ServerName, RootCAs: roots, Certificates: []tls.Certificate{cp}, MinVersion: tls.VersionTLS13, MaxVersion: tls.VersionTLS13, SessionTicketsDisabled: true,
		VerifyConnection: func(s tls.ConnectionState) error {
			if len(s.PeerCertificates) == 0 || len(s.VerifiedChains) == 0 || len(s.VerifiedChains[0]) == 0 || !s.PeerCertificates[0].Equal(s.VerifiedChains[0][0]) {
				return errDedicatedV3
			}
			l := s.PeerCertificates[0]
			d := sha256.Sum256(l.RawSubjectPublicKeyInfo)
			if l.IsCA || len(l.URIs) != 1 || l.URIs[0].String() != c.ServerURI || !bytes.Equal(d[:], pin) {
				return errDedicatedV3
			}
			return nil
		}}
	tr := &http.Transport{TLSClientConfig: tc, Proxy: nil, DisableCompression: true, TLSHandshakeTimeout: 2 * time.Second, ResponseHeaderTimeout: 2 * time.Second, MaxIdleConns: 2, MaxIdleConnsPerHost: 2, IdleConnTimeout: 10 * time.Second}
	hc := &http.Client{Transport: tr, Timeout: 3 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return errDedicatedV3 }}
	return &dedicatedSignerClient{c.BaseURL, hc, tr}, nil
}
func (s *dedicatedSignerClient) Close() {
	if s != nil && s.transport != nil {
		s.transport.CloseIdleConnections()
	}
}
func (s *dedicatedSignerClient) SignOpening(ctx context.Context, r w.AtomicV3IndependentSignRequest) (w.AtomicV3IndependentSignReply, error) {
	return s.sign(ctx, w.AtomicV3IndependentOpenSignerPath, r)
}
func (s *dedicatedSignerClient) SignExit(ctx context.Context, r w.AtomicV3IndependentSignRequest) (w.AtomicV3IndependentSignReply, error) {
	return s.sign(ctx, w.AtomicV3IndependentExitSignerPath, r)
}
func (s *dedicatedSignerClient) sign(ctx context.Context, path string, in w.AtomicV3IndependentSignRequest) (w.AtomicV3IndependentSignReply, error) {
	var zero w.AtomicV3IndependentSignReply
	if s == nil || s.client == nil || ctx == nil || ctx.Err() != nil || len(in.Reader) == 0 || len(in.Reader) > 3<<20 || len(in.Plan) == 0 || len(in.Plan) > 131072 || len(in.CurrentCheckpointManifest) == 0 || len(in.CurrentCheckpointManifest) > 8192 || len(in.CurrentCheckpointSignature) != 64 {
		return zero, errDedicatedV3
	}
	if path != w.AtomicV3IndependentOpenSignerPath && path != w.AtomicV3IndependentExitSignerPath {
		return zero, errDedicatedV3
	}
	b, e := json.Marshal(in)
	if e != nil || len(b) > 5<<20 {
		return zero, errDedicatedV3
	}
	r, e := http.NewRequestWithContext(ctx, http.MethodPost, s.base+path, bytes.NewReader(b))
	if e != nil {
		return zero, errDedicatedV3
	}
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Accept", "application/json")
	res, e := s.client.Do(r)
	if e != nil {
		return zero, errDedicatedV3
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK || len(res.Header.Values("Content-Type")) != 1 || res.Header.Get("Content-Type") != "application/json" || len(res.Header.Values("Content-Encoding")) != 0 {
		return zero, errDedicatedV3
	}
	raw, e := io.ReadAll(io.LimitReader(res.Body, 16385))
	if e != nil || len(raw) == 0 || len(raw) > 16384 {
		return zero, errDedicatedV3
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&zero) != nil || dec.Decode(new(any)) != io.EOF || len(zero.Manifest) == 0 || len(zero.Manifest) > 8192 || len(zero.Signature) != 64 {
		return w.AtomicV3IndependentSignReply{}, errDedicatedV3
	}
	canonical, e := json.Marshal(zero)
	if e != nil || !bytes.Equal(canonical, raw) {
		return w.AtomicV3IndependentSignReply{}, errDedicatedV3
	}
	return zero, nil
}
func prepareDedicatedV3(ctx context.Context, cfg config) (http.Handler, *tls.Config, func(), error) {
	bad := func() (http.Handler, *tls.Config, func(), error) { return nil, nil, nil, errDedicatedV3 }
	if !dedicatedV3Exclusive(cfg) || cfg.DedicatedV3 == nil || !cfg.DedicatedV3.Enabled || !privateIPv4Listen(cfg.Listen) || !serviceURI(cfg.ServerURI) || len(cfg.Grants) == 0 || len(cfg.Grants) > 9 {
		return bad()
	}
	c := cfg.DedicatedV3
	names := make([]string, 0, len(cfg.Grants))
	grants := make([]api.StandardV2SettlementEndpointGrant, 0, len(cfg.Grants))
	peers := map[string]bool{}
	ref, epoch := cfg.Grants[0].ReleaseRef, cfg.Grants[0].ReleaseEpoch
	for _, g := range cfg.Grants {
		if g.Contract == "BI2X-BI2XUSD" || g.ReleaseRef != ref || g.ReleaseEpoch != epoch || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI {
			return bad()
		}
		peers[g.ClientURI] = true
		names = append(names, g.Contract)
		grants = append(grants, api.StandardV2SettlementEndpointGrant(g))
	}
	var botGrants []api.StandardV2SettlementEndpointGrant
	if c.Bot != nil {
		if len(c.Bot.Grants) == 0 || len(c.Bot.Grants) > 9 || len(c.Bot.Bindings) == 0 {
			return bad()
		}
		for _, g := range c.Bot.Grants {
			if g.Contract == "BI2X-BI2XUSD" || g.ReleaseRef != ref || g.ReleaseEpoch != epoch || !serviceURI(g.ClientURI) || g.ClientURI == cfg.ServerURI || peers[g.ClientURI] {
				return bad()
			}
			botGrants = append(botGrants, api.StandardV2SettlementEndpointGrant(g))
		}
		for _, g := range c.Bot.Grants {
			peers[g.ClientURI] = true
		}
	}
	sort.Strings(names)
	scope := repo.StandardV2WriteScope{ReleaseRef: ref, Epoch: epoch, SymbolsCSV: strings.Join(names, ",")}
	tc, e := serverTLS(cfg, peers)
	if e != nil {
		return bad()
	}
	pins, e := loadDedicatedV3Pins(c)
	if e != nil {
		return bad()
	}
	if c.RecoveryService == nil || peers[c.RecoveryService.ServerURI] || peers[c.RecoveryService.ClientURI] {
		return bad()
	}
	signer, e := newDedicatedSignerClient(c.RecoveryService, cfg.ServerURI)
	if e != nil {
		return bad()
	}
	// No signer call or order execution at startup; explicit read-only native
	// role/procedure checks only. Close every owned client on any failure.
	closers := []func(){signer.Close}
	cleanup := func() {
		for i := len(closers) - 1; i >= 0; i-- {
			closers[i]()
		}
	}
	ok := false
	defer func() {
		if !ok {
			cleanup()
		}
	}()
	probe, cancel := context.WithTimeout(ctx, 18*time.Second)
	defer cancel()
	dsn, e := databaseDSNForRole(c.OpeningDSNFile, repo.StandardV3AtomicExecutorRole)
	if e != nil {
		return bad()
	}
	open, e := repo.NewStandardV3AtomicExecutor(probe, dsn, scope, pins.plan)
	if e != nil {
		return bad()
	}
	closers = append(closers, open.Close)
	if open.Check(probe) != nil {
		return bad()
	}
	dsn, e = databaseDSNForRole(c.ExitDSNFile, repo.StandardV3AtomicExitRole)
	if e != nil {
		return bad()
	}
	exit, e := repo.NewStandardV3AtomicExitExecutor(probe, dsn, scope, pins.exit)
	if e != nil {
		return bad()
	}
	closers = append(closers, exit.Close)
	if exit.Check(probe) != nil {
		return bad()
	}
	dsn, e = databaseDSNForRole(c.OpeningReadDSNFile, repo.StandardV3AtomicRecoveryRole)
	if e != nil {
		return bad()
	}
	openRead, e := repo.NewStandardV3AtomicRecoveryReader(probe, dsn, scope)
	if e != nil {
		return bad()
	}
	closers = append(closers, openRead.Close)
	if openRead.Check(probe) != nil {
		return bad()
	}
	dsn, e = databaseDSNForRole(c.ExitReadDSNFile, repo.StandardV3AtomicExitRecoveryRole)
	if e != nil {
		return bad()
	}
	exitRead, e := repo.NewStandardV3AtomicExitRecoveryReader(probe, dsn, scope)
	if e != nil {
		return bad()
	}
	closers = append(closers, exitRead.Close)
	if exitRead.Check(probe) != nil {
		return bad()
	}
	a := api.AtomicV3TransportAuthorities{Open: open.Execute, Exit: exit.Execute, OpenRead: openRead.ReadOriginal, ExitRead: exitRead.ReadOriginal, Checkpoint: pins.plan.Checkpoint, Recovery: pins.recovery, Signer: signer}
	if c.Bot != nil {
		botNames := make([]string, 0, len(botGrants))
		for _, g := range botGrants {
			botNames = append(botNames, g.Contract)
		}
		sort.Strings(botNames)
		botScope := repo.StandardV2WriteScope{ReleaseRef: ref, Epoch: epoch, SymbolsCSV: strings.Join(botNames, ",")}
		dsn, e = databaseDSNForRole(c.Bot.OpeningDSNFile, repo.StandardV3AtomicBotExecutorRole)
		if e != nil {
			return bad()
		}
		bot, e := repo.NewStandardV3AtomicBotExecutor(probe, dsn, botScope, pins.plan, pins.botOpen)
		if e != nil {
			return bad()
		}
		closers = append(closers, bot.Close)
		if bot.Check(probe) != nil {
			return bad()
		}
		dsn, e = databaseDSNForRole(c.Bot.CancelDSNFile, repo.StandardV3AtomicBotCancelRole)
		if e != nil {
			return bad()
		}
		stop, e := repo.NewStandardV3AtomicBotCancelExecutor(probe, dsn, botScope, pins.exit, pins.botOpen, pins.botStop)
		if e != nil {
			return bad()
		}
		closers = append(closers, stop.Close)
		if stop.Check(probe) != nil {
			return bad()
		}
		bindings := make([]api.AtomicV3ProtectedBot, 0, len(c.Bot.Bindings))
		for _, b := range c.Bot.Bindings {
			bindings = append(bindings, api.AtomicV3ProtectedBot{BotID: b.BotID, OwnerID: b.OwnerID, BotSpecSHA256: b.BotSpecSHA256})
		}
		a.Bot = &api.AtomicV3BotTransport{Grants: botGrants, Bindings: bindings, OpeningIssuer: pins.botOpen, CancelIssuer: pins.botStop, Open: bot.Execute, Cancel: stop.Execute}
	}
	h, e := api.NewAtomicV3PrivateEndpoint(grants, a)
	if e != nil {
		return bad()
	}
	ok = true
	return h, tc, cleanup, nil
}
