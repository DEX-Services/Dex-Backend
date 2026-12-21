package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// ImportBI2XCompoundDemoGrantNative is a fixture-only native intake. No
// application handler or startup code calls it. Only a dedicated TLS
// verifier login can import, and the database must already pin the exact
// approved manifest and instruction hashes under a separate owner role.
func ImportBI2XCompoundDemoGrantNative(ctx context.Context, dsn string, fixturePort uint16,
	raw []byte, sig w.BI2XCompoundDemoSignaturesV2, pins w.BI2XCompoundDemoAuthorityPinsV2,
	scope w.BI2XResidualScopeV2, leaseToken string, now time.Time) (string, error) {
	cfg, e := pgxpool.ParseConfig(dsn)
	if e != nil || fixturePort == 0 || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Port != fixturePort ||
		cfg.ConnConfig.Database != "bitdx_bi2x_shared_fixture" || cfg.ConnConfig.User != "bitdx_fixture_compound_signed_importer" ||
		len(cfg.ConnConfig.Fallbacks) != 0 || cfg.ConnConfig.TLSConfig == nil || cfg.ConnConfig.TLSConfig.InsecureSkipVerify ||
		cfg.ConnConfig.TLSConfig.ServerName != "127.0.0.1" || cfg.ConnConfig.TLSConfig.RootCAs == nil || leaseToken == "" {
		return "", w.ErrInvalid
	}
	grant, e := w.VerifyBI2XCompoundDemoGrantV2(raw, sig, pins, scope, now)
	if e != nil {
		return "", e
	}
	slice, e := hex.DecodeString(w.BI2XCompoundDemoInstructionSHA256(grant.Slice))
	if e != nil {
		return "", w.ErrInvalid
	}
	term, e := hex.DecodeString(w.BI2XCompoundDemoInstructionSHA256(grant.Terminal))
	if e != nil {
		return "", w.ErrInvalid
	}
	token := sha256.Sum256([]byte(leaseToken))
	cfg.MaxConns = 1
	cfg.MinConns = 0
	pool, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		return "", w.ErrUnavailable
	}
	defer pool.Close()
	tx, e := pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
	if e != nil {
		return "", w.ErrUnavailable
	}
	defer tx.Rollback(ctx)
	var ref string
	if e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.import_ordinary_compound_demo_grant_v2($1,$2,$3,$4)`,
		raw, slice, term, token[:]).Scan(&ref); e != nil {
		return "", e
	}
	if ref != grant.GrantRef {
		return "", w.ErrConflict
	}
	if e = tx.Commit(ctx); e != nil {
		return "", e
	}
	return ref, nil
}

// ImportBI2XCompoundDemoActionNative admits a fresh action only after the
// separate independently pinned recovery scope was authenticated by the
// caller. The physical writer login cannot call this and does not receive
// access to the importer credentials or any private signing keys.
func ImportBI2XCompoundDemoActionNative(ctx context.Context, dsn string, fixturePort uint16,
	grantRaw, actionRaw []byte, grantSig, actionSig w.BI2XCompoundDemoSignaturesV2,
	pins w.BI2XCompoundDemoAuthorityPinsV2, grantScope, actionScope w.BI2XResidualScopeV2, now time.Time) (string, error) {
	cfg, e := pgxpool.ParseConfig(dsn)
	if e != nil || fixturePort == 0 || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.Port != fixturePort ||
		cfg.ConnConfig.Database != "bitdx_bi2x_shared_fixture" || cfg.ConnConfig.User != "bitdx_fixture_compound_signed_importer" ||
		len(cfg.ConnConfig.Fallbacks) != 0 || cfg.ConnConfig.TLSConfig == nil || cfg.ConnConfig.TLSConfig.InsecureSkipVerify ||
		cfg.ConnConfig.TLSConfig.ServerName != "127.0.0.1" || cfg.ConnConfig.TLSConfig.RootCAs == nil {
		return "", w.ErrInvalid
	}
	approved, e := w.VerifyBI2XCompoundDemoActionV2(grantRaw, actionRaw, grantSig, actionSig, pins, grantScope, actionScope, now)
	if e != nil {
		return "", e
	}
	cfg.MaxConns = 1
	cfg.MinConns = 0
	pool, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		return "", w.ErrUnavailable
	}
	defer pool.Close()
	tx, e := pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
	if e != nil {
		return "", w.ErrUnavailable
	}
	defer tx.Rollback(ctx)
	var id string
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.import_ordinary_compound_demo_action_v2($1,$2)`, grantRaw, actionRaw).Scan(&id)
	if e != nil {
		return "", e
	}
	if id != approved.EffectID {
		return "", w.ErrConflict
	}
	if e = tx.Commit(ctx); e != nil {
		return "", e
	}
	return id, nil
}
