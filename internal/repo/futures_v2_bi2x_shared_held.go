package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	BI2XHeldSymbol        = "BI2X-BI2XUSD"
	BI2XHeldRole          = "bitdx_futures_v2_bi2x_held_recovery"
	BI2XHeldReadProcedure = "bitdx_v2_authority.read_ordinary_bi2x_held_v1(text,bigint,text,text,bigint,bytea,bigint,text,bytea,bytea)"
)

type BI2XHeldRecoveryPins struct {
	Symbol, Asset, MarkKey, MarkSource, RuntimeDigest string
	HeldOnly                                          bool
	SignerKey                                         ed25519.PublicKey
}
type BI2XHeldRecovery struct {
	pool                  *pgxpool.Pool
	release               string
	epoch                 int64
	runtime, signerDigest []byte
	verifier              ed25519.PublicKey
}

// Construct only the separate BI2X held reader. Normal startup doesn't
// mount this reader; do not pass demo keys or pin a hash of the request as
// independent runtime evidence.
func NewBI2XHeldRecovery(ctx context.Context, dsn, release string, epoch int64, p BI2XHeldRecoveryPins) (*BI2XHeldRecovery, error) {
	if !p.HeldOnly || p.Symbol != BI2XHeldSymbol || p.Asset != "BI2XUSD" || p.MarkKey != "v2mark:BI2X" || p.MarkSource != "bitdxfeed:BI2X" ||
		!recoveryHex(p.RuntimeDigest) || !recoveryID.MatchString(release) || epoch < 1 || len(p.SignerKey) != ed25519.PublicKeySize ||
		bytes.Equal(p.SignerKey, make([]byte, ed25519.PublicKeySize)) {
		return nil, ErrStandardV2WriteInvalid
	}
	cfg, e := pgxpool.ParseConfig(dsn)
	if e != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	link, secure := cfg.ConnConfig, cfg.ConnConfig.TLSConfig
	if link.User != BI2XHeldRole || secure == nil || secure.InsecureSkipVerify || secure.ServerName == "" || len(link.Fallbacks) != 0 ||
		strings.HasPrefix(link.Host, "/") || strings.HasPrefix(link.Database, "bitdx_wallet_v2_") || strings.HasPrefix(link.Database, "bitdx_isolated_lab_") {
		return nil, ErrStandardV2WriteInvalid
	}
	cfg.MinConns, cfg.MaxConns, link.ConnectTimeout = 0, 2, 2*time.Second
	pool, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	runtime, _ := hex.DecodeString(p.RuntimeDigest)
	pin := sha256.Sum256(p.SignerKey)
	return &BI2XHeldRecovery{pool: pool, release: release, epoch: epoch, runtime: runtime, signerDigest: pin[:], verifier: append(ed25519.PublicKey(nil), p.SignerKey...)}, nil
}
func (s *BI2XHeldRecovery) Close() { s.pool.Close() }

func (s *BI2XHeldRecovery) Read(ctx context.Context, id StandardV2WriteIdentity, req StandardV2RecoveryRequest) (StandardV2RecoveryReply, error) {
	var out StandardV2RecoveryReply
	if s == nil || id.Symbol != BI2XHeldSymbol || req.Symbol != BI2XHeldSymbol || id.ReleaseRef != s.release || id.ReleaseEpoch != s.epoch ||
		id.Generation < 1 || id.OrderMode != "LIMIT_GTC" || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) ||
		req.MinimumSequence < 1 || !recoveryID.MatchString(req.CheckpointRef) {
		return out, ErrStandardV2WriteInvalid
	}
	ctx, stop := context.WithTimeout(ctx, 4*time.Second)
	defer stop()
	tx, e := beginStandardV2PrivateRole(ctx, s.pool, BI2XHeldRole, BI2XHeldReadProcedure, pgx.ReadOnly)
	if e != nil {
		return out, e
	}
	defer tx.Rollback(ctx)
	d := sha256.Sum256([]byte(id.LeaseToken))
	var snap string
	var observed, lease time.Time
	e = tx.QueryRow(ctx, `SELECT snapshot,manifest,signature,sequence_no,observed_at,lease_until
	 FROM bitdx_v2_authority.read_ordinary_bi2x_held_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, d[:], req.MinimumSequence, req.CheckpointRef, s.runtime, s.signerDigest).
		Scan(&snap, &out.Manifest, &out.Signature, &out.Sequence, &observed, &lease)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) && pe.Code == "P8701" {
			return StandardV2RecoveryReply{}, ErrStandardV2WriteConflict
		}
		return StandardV2RecoveryReply{}, ErrStandardV2WriteUnavailable
	}
	out.Snapshot = []byte(snap)
	if !verifyOrdinaryRecovery(s.verifier, id, req, out, observed, lease) || tx.Commit(ctx) != nil {
		return StandardV2RecoveryReply{}, ErrStandardV2WriteConflict
	}
	return out, nil
}
