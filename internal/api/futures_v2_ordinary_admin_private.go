package api

import (
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"encoding/hex"
	"errors"
	"net/http"
	"net/netip"
	"regexp"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/repo"
	"github.com/golang-jwt/jwt/v5"
)

const privateOrdinaryAudience = "bitdx-futures-v2-admin-only"

// This interface is deliberately the same minimal capability as the standard
// Admin guard. Its production implementation projects only login and role.
type OrdinaryAdminOnlyRoleReader interface{ ordinaryAdminProfileLookup }

type OrdinaryAdminOnlyControl struct {
	Origin, Release, Issuer, ClientURI, ClientSPKI string
	Key                                            ed25519.PublicKey
	Roles                                          OrdinaryAdminOnlyRoleReader
}

var privateAdminRef = regexp.MustCompile("^[A-Za-z0-9][A-Za-z0-9._:-]{2,95}$")

type privateOrdinaryClaims struct {
	UID        string `json:"uid"`
	Address    string `json:"addr"`
	Release    string `json:"release"`
	ClientSPKI string `json:"clientSpkiSha256"`
	Permission string `json:"permission"`
	jwt.RegisteredClaims
}

func (p OrdinaryAdminOnlyControl) VerifyPeer(st tls.ConnectionState) error {
	denied := errors.New("private ordinary admin peer unavailable")
	if st.Version != tls.VersionTLS13 || len(st.VerifiedChains) == 0 || len(st.PeerCertificates) == 0 {
		return denied
	}
	leaf := st.PeerCertificates[0]
	if len(leaf.URIs) != 1 || leaf.URIs[0].String() != p.ClientURI {
		return denied
	}
	h := sha256.Sum256(leaf.RawSubjectPublicKeyInfo)
	if subtle.ConstantTimeCompare([]byte(hex.EncodeToString(h[:])), []byte(p.ClientSPKI)) != 1 {
		return denied
	}
	return nil
}

// NewPrivateOrdinaryAdminHandler has no ordinary trade/wallet routes, login,
// proxy fallback, browser credential mode, signer, funding approval or workers.
// The caller must bind its own private TLS1.3 listener.
func NewPrivateOrdinaryAdminHandler(p OrdinaryAdminOnlyControl, read StandardOrdinaryClearingAdminConfig, treasury StandardOrdinaryTreasuryAdminConfig) (http.Handler, error) {
	scope, e := repo.ParseOrdinaryClearingAdminScope(read.SymbolsCSV)
	bad := errors.New("invalid private ordinary admin provision")
	originOK := StandardOrdinaryClearingAdminOrigin(p.Origin)
	host, hostErr := netip.ParseAddrPort(strings.TrimPrefix(p.Origin, "https://"))
	pin, pinErr := hex.DecodeString(p.ClientSPKI)
	if !originOK || hostErr != nil || !host.Addr().Is4() || !host.Addr().IsLoopback() || host.Port() == 0 ||
		!privateAdminRef.MatchString(p.Release) || !privateAdminRef.MatchString(p.Issuer) || !strictPrivateAdminURI(p.ClientURI) ||
		pinErr != nil || len(pin) != sha256.Size || hex.EncodeToString(pin) != p.ClientSPKI || p.ClientSPKI == strings.Repeat("0", 64) ||
		len(p.Key) != ed25519.PublicKeySize || p.Key.Equal(ed25519.PublicKey(make([]byte, ed25519.PublicKeySize))) || p.Roles == nil ||
		e != nil || !read.Enabled || read.Reader == nil || read.Origin != p.Origin {
		return nil, bad
	}
	p.Key = append(ed25519.PublicKey(nil), p.Key...)
	allowed := make(map[string]bool, len(scope))
	for _, name := range scope {
		allowed[name] = true
	}
	if treasury.Enabled && (treasury.Authority == nil || treasury.OperatorMaxRaw <= 0 || treasury.Origin != p.Origin ||
		treasury.SymbolsCSV != read.SymbolsCSV || treasury.TLSProxyIP != "" || treasury.TLSProxyHeaderRewriteVerified) {
		return nil, bad
	}
	mux := http.NewServeMux()
	mux.HandleFunc(OrdinaryClearingAdminPath, ordinaryClearingAdminWithAuth(p.authorize, read, scope, true))
	if treasury.Enabled {
		mux.HandleFunc(StandardOrdinaryClearingTreasuryPath, ordinaryTreasuryAdminWithAuth(p.authorize, treasury, netip.Addr{}, allowed, true))
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.EscapedPath() != OrdinaryClearingAdminPath && r.URL.EscapedPath() != StandardOrdinaryClearingTreasuryPath {
			http.NotFound(w, r)
			return
		}
		if r.TLS == nil || !r.TLS.HandshakeComplete || p.VerifyPeer(*r.TLS) != nil {
			writeError(w, http.StatusForbidden, "private approved TLS peer required")
			return
		}
		if r.Host != host.String() || len(r.Header.Values("Forwarded")) != 0 || len(r.Header.Values("X-Forwarded-Proto")) != 0 ||
			len(r.Header.Values("Origin")) != 1 || r.Header.Get("Origin") != p.Origin {
			writeError(w, http.StatusForbidden, "direct approved admin origin required")
			return
		}
		if r.Method == http.MethodOptions {
			writeError(w, http.StatusMethodNotAllowed, "browser preflight not available")
			return
		}
		mux.ServeHTTP(w, r)
	}), nil
}

func strictPrivateAdminURI(s string) bool {
	// This must be an exact scoped workload URI, not a wildcard, host alias
	// or browser/client-supplied role.
	if !strings.HasPrefix(s, "spiffe://") || strings.ContainsAny(s, "?#*@% \t\n") || len(s) > 240 {
		return false
	}
	d, path, ok := strings.Cut(strings.TrimPrefix(s, "spiffe://"), "/")
	return ok && strings.Contains(d, ".") && d == strings.ToLower(d) && path == "futures-v2/ordinary-admin"
}

func (p OrdinaryAdminOnlyControl) authorize(w http.ResponseWriter, r *http.Request) (string, bool) {
	heads := r.Header.Values("Authorization")
	if len(heads) != 1 || !strings.HasPrefix(heads[0], "Bearer ") || len(heads[0]) > 4096 || len(r.Header.Values("Cookie")) != 0 {
		writeError(w, http.StatusUnauthorized, "private bearer required")
		return "", false
	}
	now := time.Now().UTC()
	c := new(privateOrdinaryClaims)
	wire := strings.TrimPrefix(heads[0], "Bearer ")
	t, err := jwt.ParseWithClaims(wire, c, func(t *jwt.Token) (any, error) { return p.Key, nil },
		jwt.WithValidMethods([]string{jwt.SigningMethodEdDSA.Alg()}), jwt.WithAudience(privateOrdinaryAudience),
		jwt.WithIssuer(p.Issuer), jwt.WithIssuedAt(), jwt.WithExpirationRequired(), jwt.WithTimeFunc(func() time.Time { return now }))
	if err != nil || t == nil || !t.Valid || c.UID != adminLoginID || c.Subject != adminLoginID || c.Address != "admin" ||
		c.Release != p.Release || c.ClientSPKI != p.ClientSPKI || !privateAdminRef.MatchString(c.ID) || c.IssuedAt == nil || c.NotBefore == nil ||
		c.NotBefore.Time.Before(c.IssuedAt.Time) || c.ExpiresAt.Time.Sub(c.IssuedAt.Time) > 2*time.Minute ||
		len(c.Audience) != 1 || c.Audience[0] != privateOrdinaryAudience {
		writeError(w, http.StatusUnauthorized, "invalid private bearer")
		return "", false
	}
	permission := "ordinary-clearing:read"
	if r.Method == http.MethodPost {
		permission = "ordinary-clearing:first-allocation"
	}
	if c.Permission != permission {
		writeError(w, http.StatusForbidden, "ordinary admin scope required")
		return "", false
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	profile, err := p.Roles.Profile(ctx, c.UID)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "admin access unavailable")
		return "", false
	}
	if profile.LoginID != c.UID || profile.Role != "Super Admin" {
		writeError(w, http.StatusForbidden, "not authorized")
		return "", false
	}
	return c.UID, true
}
