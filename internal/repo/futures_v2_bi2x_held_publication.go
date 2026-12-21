package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	BI2XHeldPublicationRole         = "bitdx_futures_v2_bi2x_held_publisher"
	BI2XHeldPublicationImporterRole = "bitdx_futures_v2_bi2x_held_importer"
	bi2xHeldPublicationProc         = "bitdx_v2_authority.dispatch_ordinary_bi2x_held_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea)"
	bi2xHeldPublicationImportProc   = "bitdx_v2_authority.import_ordinary_bi2x_held_publication_v1(text,bigint,text,bytea,bytea,bytea)"
	bi2xReceiptDomain               = "BITDX_FUTURES_V2_KAFKA_DESTINATION_RECEIPT_V1\n"
)

var bi2xReceiptCluster = regexp.MustCompile(`^[A-Za-z0-9_-]{12,80}$`)
var bi2xReceiptTopic = regexp.MustCompile(`^bitdx-v2-execution-bi2x-[a-z0-9][a-z0-9-]{1,74}$`)

// Explicit, default-off held lane. Neither stock authority nor standard
// application startup registers it.
type BI2XHeldPublicationPins struct {
	HeldOnly                                       bool
	Symbol, Asset, MarkKey, MarkSource, ReleaseRef string
	ReleaseEpoch                                   int64
	Destination, ClusterID, Topic, Verifier        string
	VerifierKey                                    ed25519.PublicKey
}

func (p BI2XHeldPublicationPins) valid() bool {
	return p.HeldOnly && p.Symbol == BI2XHeldSymbol && p.Asset == "BI2XUSD" && p.MarkKey == "v2mark:BI2X" &&
		p.MarkSource == "bitdxfeed:BI2X" && recoveryID.MatchString(p.ReleaseRef) && p.ReleaseEpoch > 0 &&
		recoveryID.MatchString(p.Destination) && recoveryID.MatchString(p.Verifier) &&
		bi2xReceiptCluster.MatchString(p.ClusterID) && bi2xReceiptTopic.MatchString(p.Topic) &&
		len(p.VerifierKey) == ed25519.PublicKeySize && !bytes.Equal(p.VerifierKey, make([]byte, ed25519.PublicKeySize))
}
func bi2xHeldPublicationPool(ctx context.Context, dsn, role string) (*pgxpool.Pool, error) {
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	link, secure := cfg.ConnConfig, cfg.ConnConfig.TLSConfig
	if link.User != role || secure == nil || secure.InsecureSkipVerify || secure.ServerName == "" ||
		len(link.Fallbacks) != 0 || strings.HasPrefix(link.Host, "/") || strings.HasPrefix(link.Database, "bitdx_wallet_v2_") ||
		strings.HasPrefix(link.Database, "bitdx_isolated_lab_") {
		return nil, ErrStandardV2WriteInvalid
	}
	cfg.MinConns, cfg.MaxConns, link.ConnectTimeout = 0, 2, 2*time.Second
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	return pool, nil
}

func NewBI2XHeldPublicationAuthority(ctx context.Context, dsn string, p BI2XHeldPublicationPins) (*StandardV2PublicationAuthority, error) {
	if !p.valid() {
		return nil, ErrStandardV2WriteInvalid
	}
	pool, err := bi2xHeldPublicationPool(ctx, dsn, BI2XHeldPublicationRole)
	if err != nil {
		return nil, err
	}
	return &StandardV2PublicationAuthority{client: &standardV2AuthorityClient{pool: pool, role: BI2XHeldPublicationRole,
		purpose: "held-bi2x-publication", proc: bi2xHeldPublicationProc, release: p.ReleaseRef, epoch: p.ReleaseEpoch, symbols: map[string]bool{BI2XHeldSymbol: true}}}, nil
}

// Exact partner wire. Preserve order, spelling and types; Ed25519 covers
// the existing canonical Kafka attestation domain, not an incoming digest.
type BI2XHeldPublicationStream struct {
	Symbol, ReleaseRef string
	ReleaseEpoch       int64
}
type BI2XHeldBrokerLocation struct {
	ClusterID, Topic string
	Partition        int
	Offset           int64
}
type BI2XHeldDestinationEvidence struct {
	Version                            int
	Stream                             BI2XHeldPublicationStream
	Destination, EffectID, EventDigest string
	DispatchNo                         int64
	Location                           BI2XHeldBrokerLocation
	Verifier                           string
}
type BI2XHeldSignedDestinationEvidence struct {
	Evidence  BI2XHeldDestinationEvidence
	Signature []byte
}
type BI2XHeldPublicationAttestation struct {
	DestinationReceiptRef string `json:"destinationReceiptRef"`
	AttestationDigest     string `json:"attestationDigest"`
}

type BI2XHeldPublicationImporter struct {
	pool *pgxpool.Pool
	pins BI2XHeldPublicationPins
}

func NewBI2XHeldPublicationImporter(ctx context.Context, dsn string, p BI2XHeldPublicationPins) (*BI2XHeldPublicationImporter, error) {
	if !p.valid() {
		return nil, ErrStandardV2WriteInvalid
	}
	pool, e := bi2xHeldPublicationPool(ctx, dsn, BI2XHeldPublicationImporterRole)
	if e != nil {
		return nil, e
	}
	p.VerifierKey = bytes.Clone(p.VerifierKey)
	return &BI2XHeldPublicationImporter{pool: pool, pins: p}, nil
}
func (i *BI2XHeldPublicationImporter) Close() { i.pool.Close() }
func (i *BI2XHeldPublicationImporter) Check(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, i.pool, BI2XHeldPublicationImporterRole, bi2xHeldPublicationImportProc, pgx.ReadOnly)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}
func (i *BI2XHeldPublicationImporter) Import(ctx context.Context, s BI2XHeldSignedDestinationEvidence) (BI2XHeldPublicationAttestation, error) {
	var zero BI2XHeldPublicationAttestation
	if i == nil {
		return zero, ErrStandardV2WriteInvalid
	}
	p, v := i.pins, s.Evidence
	if v.Version != 1 || v.Stream != (BI2XHeldPublicationStream{Symbol: p.Symbol, ReleaseRef: p.ReleaseRef, ReleaseEpoch: p.ReleaseEpoch}) ||
		v.Destination != p.Destination || v.Verifier != p.Verifier || !publicationEffect(v.EffectID) || !recoveryHex(v.EventDigest) ||
		v.DispatchNo < 1 || v.DispatchNo > 999999999999999999 || v.Location.ClusterID != p.ClusterID || v.Location.Topic != p.Topic ||
		v.Location.Partition != 0 || v.Location.Offset < 0 || v.Location.Offset > 999999999999999999 || len(s.Signature) != ed25519.SignatureSize {
		return zero, ErrStandardV2WriteInvalid
	}
	raw, _ := json.Marshal(v)
	signed := append([]byte(bi2xReceiptDomain), raw...)
	if !ed25519.Verify(p.VerifierKey, signed, s.Signature) {
		return zero, ErrStandardV2WriteConflict
	}
	ref, att, key := sha256.Sum256(signed), sha256.Sum256(append(signed, s.Signature...)), sha256.Sum256(p.VerifierKey)
	want := BI2XHeldPublicationAttestation{DestinationReceiptRef: "kafka-receipt-" + hex.EncodeToString(ref[:]), AttestationDigest: hex.EncodeToString(att[:])}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, i.pool, BI2XHeldPublicationImporterRole, bi2xHeldPublicationImportProc, pgx.ReadWrite)
	if e != nil {
		return zero, e
	}
	defer tx.Rollback(ctx)
	var result []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.import_ordinary_bi2x_held_publication_v1($1,$2,$3,$4,$5,$6)`,
		p.ReleaseRef, p.ReleaseEpoch, p.Symbol, key[:], raw, s.Signature).Scan(&result)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) && pe.Code == "P8701" {
			return zero, ErrStandardV2WriteConflict
		}
		if errors.As(e, &pe) && pe.Code == "P8703" {
			return zero, ErrStandardV2WriteInvalid
		}
		return zero, ErrStandardV2WriteUnavailable
	}
	var out BI2XHeldPublicationAttestation
	if len(result) > 1024 || !decodeCanonicalRecovery(result, &out) || out != want || tx.Commit(ctx) != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return out, nil
}
