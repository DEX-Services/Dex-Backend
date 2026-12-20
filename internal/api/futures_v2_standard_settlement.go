package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
)

const StandardFuturesV2SettlementPath = "/internal/v2/futures/settlement"

var (
	standardV2SettlementIdentity = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$`)
	standardV2SettlementContract = regexp.MustCompile(`^(BTC|ETH|AVAX|LINK|SOL|DOGE|TAO|ADA|XRP)-BI2XUSD$`)
	standardV2SettlementOpaque   = regexp.MustCompile(`^[A-Za-z0-9_-]{32,256}$`)
	standardV2SettlementWriter   = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.:-]{0,95}$`)
)

type StandardV2SettlementEndpointGrant struct {
	Contract, Writer, ClientURI, ReleaseRef string
	ReleaseEpoch                            int64
}

type StandardV2SettlementEndpointIdentity struct {
	Contract, Writer, ReleaseRef, OrderMode, LeaseToken string
	ReleaseEpoch, WriterEpoch                           int64
}

type StandardV2SettlementEndpointResult struct {
	wallet.Receipt
	CommandDigest string `json:"commandDigest"`
	WriterEpoch   int64  `json:"writerEpoch"`
}

type StandardV2SettlementExecution func(context.Context, StandardV2SettlementEndpointIdentity, wallet.Command) (StandardV2SettlementEndpointResult, error)

// NewStandardV2SettlementEndpoint builds a handler for a separate private
// mTLS listener. No standard/public startup registers it. The listener must
// require and verify client certificates; reverse-proxy identity headers do
// not qualify. The injected wallet execution independently validates the
// opaque lease and persists an immutable receipt before reporting success.
func NewStandardV2SettlementEndpoint(grants []StandardV2SettlementEndpointGrant, execute StandardV2SettlementExecution) (http.Handler, error) {
	if execute == nil || len(grants) == 0 || len(grants) > 9 {
		return nil, errors.New("private Futures V2 endpoint requires explicit scopes and wallet authority")
	}
	byContract := make(map[string]StandardV2SettlementEndpointGrant, len(grants))
	for _, g := range grants {
		if !standardV2SettlementContract.MatchString(g.Contract) || !standardV2SettlementWriter.MatchString(g.Writer) ||
			!standardV2SettlementIdentity.MatchString(g.ReleaseRef) || g.ReleaseEpoch < 1 || !validSettlementClientURI(g.ClientURI) ||
			byContract[g.Contract].Contract != "" {
			return nil, errors.New("invalid or duplicate Futures V2 settlement grant")
		}
		byContract[g.Contract] = g
	}
	return http.HandlerFunc(func(out http.ResponseWriter, req *http.Request) {
		out.Header().Set("Cache-Control", "private, no-store")
		out.Header().Set("X-Content-Type-Options", "nosniff")
		if req.URL.EscapedPath() != StandardFuturesV2SettlementPath || req.URL.RawQuery != "" || req.URL.ForceQuery {
			http.NotFound(out, req)
			return
		}
		if req.Method != http.MethodPost {
			out.Header().Set("Allow", "POST")
			writeError(out, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		clientURI, ok := verifiedSettlementClientURI(req)
		if !ok || len(req.Header.Values("Origin")) != 0 || len(req.Header.Values("Cookie")) != 0 ||
			len(req.Header.Values("Authorization")) != 0 {
			writeError(out, http.StatusUnauthorized, "verified private settlement identity required")
			return
		}
		headers := func(key string) string {
			values := req.Header.Values(key)
			if len(values) != 1 {
				return ""
			}
			return values[0]
		}
		rawEpoch := headers("X-BitDx-Writer-Epoch")
		epoch, err := strconv.ParseInt(rawEpoch, 10, 64)
		writer, lease, effect := headers("X-BitDx-Writer"), headers("X-BitDx-Lease-Token"), headers("Idempotency-Key")
		if err != nil || epoch < 1 || strconv.FormatInt(epoch, 10) != rawEpoch ||
			!standardV2SettlementWriter.MatchString(writer) || !standardV2SettlementOpaque.MatchString(lease) ||
			!standardV2SettlementIdentity.MatchString(effect) {
			writeError(out, http.StatusBadRequest, "invalid settlement identity or effect")
			return
		}
		if headers("Content-Type") != "application/json" {
			writeError(out, http.StatusUnsupportedMediaType, "canonical JSON required")
			return
		}
		body := http.MaxBytesReader(out, req.Body, 8192)
		defer body.Close()
		data, err := io.ReadAll(body)
		var cmd wallet.Command
		if err != nil || json.Unmarshal(data, &cmd) != nil || cmd.ValidateEnvelope() != nil || cmd.EffectID != effect ||
			!standardSettlementPermitted(cmd) {
			writeError(out, http.StatusBadRequest, "invalid settlement command")
			return
		}
		canonical, err := json.Marshal(cmd)
		if err != nil || !bytes.Equal(canonical, data) {
			writeError(out, http.StatusBadRequest, "canonical settlement command required")
			return
		}
		g, found := byContract[cmd.Symbol]
		if !found || g.Writer != writer || g.ClientURI != clientURI {
			writeError(out, http.StatusForbidden, "settlement scope not authorized")
			return
		}
		ctx, cancel := context.WithTimeout(req.Context(), 4*time.Second)
		defer cancel()
		res, err := execute(ctx, StandardV2SettlementEndpointIdentity{Contract: g.Contract, Writer: g.Writer, ReleaseRef: g.ReleaseRef,
			OrderMode: "LIMIT_GTC", LeaseToken: lease, ReleaseEpoch: g.ReleaseEpoch, WriterEpoch: epoch}, cmd)
		digest := sha256.Sum256(canonical)
		switch {
		case errors.Is(err, wallet.ErrInvalid):
			writeError(out, http.StatusBadRequest, "invalid settlement command")
		case errors.Is(err, wallet.ErrConflict), errors.Is(err, wallet.ErrUnfunded):
			writeError(out, http.StatusConflict, "settlement not committed")
		case err != nil || !exactStandardSettlementResult(res, cmd, epoch, hex.EncodeToString(digest[:])):
			writeError(out, http.StatusServiceUnavailable, "settlement result unavailable; retry the identical effect only")
		default:
			writeJSON(out, http.StatusOK, res)
		}
	}), nil
}

// NewStandardV2AuthoritativeWalletEndpoint couples the private transport to
// the least-privilege, transactionally fenced standard wallet adapter. The
// handler is deliberately NOT registered with the public server. Missing
// independently provisioned canonical procedures deny all writes.
func NewStandardV2AuthoritativeWalletEndpoint(grants []StandardV2SettlementEndpointGrant, authority *repo.StandardV2SettlementReleaseReader) (http.Handler, error) {
	if authority == nil {
		return nil, errors.New("verified standard Futures V2 wallet authority required")
	}
	return NewStandardV2SettlementEndpoint(grants, func(ctx context.Context, id StandardV2SettlementEndpointIdentity, cmd wallet.Command) (StandardV2SettlementEndpointResult, error) {
		res, err := authority.ExecuteStandardFuturesV2(ctx, repo.StandardV2WriteIdentity{
			WriterID: id.Writer, Symbol: id.Contract, ReleaseRef: id.ReleaseRef, OrderMode: id.OrderMode,
			LeaseToken: id.LeaseToken, ReleaseEpoch: id.ReleaseEpoch, Generation: id.WriterEpoch,
		}, cmd)
		if err != nil {
			return StandardV2SettlementEndpointResult{}, err
		}
		return StandardV2SettlementEndpointResult{Receipt: res.Receipt, CommandDigest: res.CommandDigest, WriterEpoch: res.WriterEpoch}, nil
	})
}

func standardSettlementPermitted(c wallet.Command) bool {
	if c.IncidentID != "" || c.WindowID != "" {
		return false // liquidation/recovery requires an independent wallet policy.
	}
	switch c.Kind {
	case "reserve":
		return c.TimeInForce == "GTC"
	case "cancel", "execute":
		return true
	default:
		// Recovery administration has a different approval and audit surface.
		return false
	}
}

func validSettlementClientURI(raw string) bool {
	u, err := url.Parse(raw)
	return err == nil && u.Scheme == "spiffe" && u.Host != "" && u.User == nil && u.Port() == "" &&
		u.Path != "" && u.Path != "/" && u.RawPath == "" && u.RawQuery == "" && u.Fragment == "" && !u.ForceQuery && u.Opaque == "" &&
		!strings.Contains(u.Path, "//") && u.String() == raw
}

func verifiedSettlementClientURI(r *http.Request) (string, bool) {
	if r.TLS == nil || r.TLS.Version < tls.VersionTLS13 || len(r.TLS.PeerCertificates) == 0 ||
		len(r.TLS.VerifiedChains) == 0 || len(r.TLS.VerifiedChains[0]) == 0 {
		return "", false
	}
	leaf := r.TLS.PeerCertificates[0]
	verified := r.TLS.VerifiedChains[0][0]
	if !leaf.Equal(verified) || len(leaf.URIs) != 1 || leaf.URIs[0] == nil {
		return "", false
	}
	uri := leaf.URIs[0].String()
	return uri, validSettlementClientURI(uri)
}

func exactStandardSettlementResult(r StandardV2SettlementEndpointResult, c wallet.Command, epoch int64, digest string) bool {
	return r.EffectID == c.EffectID && r.Kind == c.Kind && r.Symbol == c.Symbol &&
		r.EvidenceID == c.EvidenceID && r.IncidentID == c.IncidentID && r.WindowID == c.WindowID &&
		r.Version >= 1 && r.Status == "applied" && r.CommandDigest == digest &&
		r.WriterEpoch > 0 && r.WriterEpoch <= epoch && (r.Replayed || r.WriterEpoch == epoch) &&
		r.RevenueRaw >= 0 && r.RecoveredProfitRaw >= 0 && r.TreasuryRaw == 0 && r.UnfundedRaw == 0
}
