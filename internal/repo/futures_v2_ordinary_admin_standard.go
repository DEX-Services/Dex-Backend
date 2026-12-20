package repo

import (
	"context"
	"errors"
	"math"
	"math/big"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// OrdinaryClearingAdminSnapshot describes one contract without account,
// funding-source, or customer identifiers. Monetary quantities are raw
// BI2XUSD wallet atoms. Cumulative amounts can exceed int64.
type OrdinaryClearingAdminSnapshot struct {
	Symbol                               string
	Configured                           bool
	InitialRaw, RemainingRaw, SurplusRaw int64
	TotalAdvancedRaw, TotalRepaidRaw     string
	LastActivityAt                       *time.Time
}

const MaxOrdinaryClearingAdminSymbols = 32

const (
	ordinaryStandardRole      = "bitdx_futures_v2_ordinary_admin_reader"
	ordinaryStandardAuthority = "bitdx_futures_v2_wallet_authority"
	ordinaryStandardView      = "bitdx_futures_v2_ordinary_admin_v1"
)

var (
	ErrOrdinaryClearingAdminUnavailable = errors.New("ordinary clearing data unavailable")
	ordinaryReleaseReference            = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:-]{2,95}$`)
	ordinaryAtomString                  = regexp.MustCompile(`^(0|[1-9][0-9]{0,37})$`)
)

// These are stored contract identities, not requester-supplied symbols or
// prices. A server must still explicitly approve each included market.
var supportedOrdinaryAdminContracts = map[string]bool{
	"BTC-BI2XUSD": true, "ETH-BI2XUSD": true, "AVAX-BI2XUSD": true, "LINK-BI2XUSD": true, "SOL-BI2XUSD": true,
	"DOGE-BI2XUSD": true, "TAO-BI2XUSD": true, "ADA-BI2XUSD": true, "XRP-BI2XUSD": true, "BI2X-BI2XUSD": true,
}

// ParseOrdinaryClearingAdminScope parses an explicitly staffed release list.
// There is deliberately no wildcard and an empty config does not mean all.
func ParseOrdinaryClearingAdminScope(csv string) ([]string, error) {
	items := strings.Split(csv, ",")
	if len(items) > MaxOrdinaryClearingAdminSymbols {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	out := make([]string, 0, len(items))
	seen := make(map[string]bool, len(items))
	for _, item := range items {
		s := strings.TrimSpace(item)
		if !supportedOrdinaryAdminContracts[s] || seen[s] {
			return nil, ErrOrdinaryClearingAdminUnavailable
		}
		seen[s] = true
		out = append(out, s)
	}
	return out, nil
}

// StandardOrdinaryClearingReader only reads an externally provisioned,
// versioned production authority projection. It never opens the app's
// writable pool, installs a schema or falls back to an isolated wallet.
type StandardOrdinaryClearingReader struct {
	pool    *pgxpool.Pool
	symbols []string
	release string
}

func NewStandardOrdinaryClearingReader(ctx context.Context, dsn, symbolsCSV, release string) (*StandardOrdinaryClearingReader, error) {
	symbols, err := ParseOrdinaryClearingAdminScope(symbolsCSV)
	if err != nil || !ordinaryReleaseReference.MatchString(release) || strings.TrimSpace(dsn) == "" {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	c := cfg.ConnConfig
	tls := c.TLSConfig
	if c.User != ordinaryStandardRole || tls == nil || tls.InsecureSkipVerify || tls.ServerName == "" || len(c.Fallbacks) != 0 ||
		strings.HasPrefix(c.Host, "/") || strings.HasPrefix(c.Database, "bitdx_wallet_v2_") || strings.HasPrefix(c.Database, "bitdx_isolated_lab_") {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	cfg.MinConns, cfg.MaxConns = 0, 2
	cfg.ConnConfig.ConnectTimeout = 2 * time.Second
	p, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	return &StandardOrdinaryClearingReader{pool: p, symbols: symbols, release: release}, nil
}

func (s *StandardOrdinaryClearingReader) Close() { s.pool.Close() }

func (s *StandardOrdinaryClearingReader) ReadOrdinaryClearingAdmin(ctx context.Context) ([]OrdinaryClearingAdminSnapshot, error) {
	// Verify role, view and rows in one consistent, explicitly read-only
	// transaction. A misconfigured link cannot write even a view or function
	// with elevated SQL privileges. Do not surface DSNs or SQL errors in HTTP.
	tx, err := s.pool.BeginTx(ctx, pgx.TxOptions{AccessMode: pgx.ReadOnly, IsoLevel: pgx.RepeatableRead})
	if err != nil {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	defer tx.Rollback(ctx)
	var verified bool
	err = tx.QueryRow(ctx, `SELECT
	 current_user::text=$1 AND session_user::text=$1 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
	 AND NOT pg_has_role(r.oid,v.relowner,'MEMBER') AND NOT has_schema_privilege(r.oid,n.oid,'CREATE')
	 AND has_table_privilege(r.oid,v.oid,'SELECT') AND NOT has_table_privilege(r.oid,v.oid,'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
	 AND v.relkind='v' AND coalesce(v.reloptions,ARRAY[]::text[]) @> ARRAY['security_barrier=true']
	 AND pg_relation_is_updatable(v.oid,true)=0
	FROM pg_catalog.pg_class v JOIN pg_catalog.pg_namespace n ON n.oid=v.relnamespace
	JOIN pg_catalog.pg_roles r ON r.rolname=current_user
	JOIN pg_catalog.pg_roles owner ON owner.oid=v.relowner
	WHERE n.nspname='public' AND v.relname=$2 AND owner.rolname=$3`, ordinaryStandardRole, ordinaryStandardView, ordinaryStandardAuthority).Scan(&verified)
	if err != nil || !verified {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	rows, err := tx.Query(ctx, `SELECT symbol,release_ref,contract_version,ledger_mode,currency,healthy,configured,
	 prefunded_raw::text,remaining_raw::text,surplus_raw::text,total_advanced_raw::text,total_repaid_raw::text,last_activity_at
	FROM public.bitdx_futures_v2_ordinary_admin_v1 WHERE symbol=ANY($1::text[])`, s.symbols)
	if err != nil {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	defer rows.Close()
	bySymbol := make(map[string]OrdinaryClearingAdminSnapshot, len(s.symbols))
	for rows.Next() {
		var row OrdinaryClearingAdminSnapshot
		var release, mode, currency string
		var version int
		var healthy bool
		var initial, remaining, surplus, advanced, repaid *string
		err = rows.Scan(&row.Symbol, &release, &version, &mode, &currency, &healthy, &row.Configured, &initial, &remaining, &surplus, &advanced, &repaid, &row.LastActivityAt)
		_, duplicate := bySymbol[row.Symbol]
		if err != nil || duplicate || release != s.release || version != 1 || mode != "standard-wallet-v2" || currency != "BI2XUSD" || !healthy {
			return nil, ErrOrdinaryClearingAdminUnavailable
		}
		if row.Configured {
			if !parseOrdinaryProjectionMoney(&row, initial, remaining, surplus, advanced, repaid) {
				return nil, ErrOrdinaryClearingAdminUnavailable
			}
		} else if initial != nil || remaining != nil || surplus != nil || advanced != nil || repaid != nil || row.LastActivityAt != nil {
			return nil, ErrOrdinaryClearingAdminUnavailable
		}
		bySymbol[row.Symbol] = row
	}
	if rows.Err() != nil || len(bySymbol) != len(s.symbols) {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	out := make([]OrdinaryClearingAdminSnapshot, 0, len(s.symbols))
	for _, symbol := range s.symbols {
		row, ok := bySymbol[symbol]
		if !ok {
			return nil, ErrOrdinaryClearingAdminUnavailable
		}
		out = append(out, row)
	}
	rows.Close()
	if err = tx.Commit(ctx); err != nil {
		return nil, ErrOrdinaryClearingAdminUnavailable
	}
	return out, nil
}

func parseOrdinaryProjectionMoney(row *OrdinaryClearingAdminSnapshot, initial, remaining, surplus, advanced, repaid *string) bool {
	for _, s := range []*string{initial, remaining, surplus, advanced, repaid} {
		if s == nil || !ordinaryAtomString.MatchString(*s) {
			return false
		}
	}
	var err error
	if row.InitialRaw, err = strconv.ParseInt(*initial, 10, 64); err != nil || row.InitialRaw <= 0 {
		return false
	}
	if row.RemainingRaw, err = strconv.ParseInt(*remaining, 10, 64); err != nil || row.RemainingRaw > row.InitialRaw {
		return false
	}
	if row.SurplusRaw, err = strconv.ParseInt(*surplus, 10, 64); err != nil || row.SurplusRaw > math.MaxInt64-row.RemainingRaw ||
		(row.SurplusRaw > 0 && row.RemainingRaw != row.InitialRaw) {
		return false
	}
	a, _ := new(big.Int).SetString(*advanced, 10)
	b, _ := new(big.Int).SetString(*repaid, 10)
	outstanding := a.Sub(a, b)
	if outstanding.Cmp(big.NewInt(row.InitialRaw-row.RemainingRaw)) != 0 {
		return false
	}
	row.TotalAdvancedRaw, row.TotalRepaidRaw = *advanced, *repaid
	return true
}
