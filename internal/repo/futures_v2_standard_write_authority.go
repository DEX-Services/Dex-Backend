package repo

import (
	"context"
	"errors"
	"regexp"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

// These adapters need explicit server or private listener registration. The wallet
// authority provisions its own functions, release grants, canonical custody and audit;
// this client neither bootstraps a procedure nor uses the lab wallet store.
const (
	standardWriteSchema             = "bitdx_v2_authority"
	standardTreasuryRole            = "bitdx_futures_v2_treasury_caller"
	standardSettlementRole          = "bitdx_futures_v2_settlement_caller"
	standardTreasuryProc            = "bitdx_v2_authority.allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint)"
	StandardV2OpeningSettlementRole = "bitdx_futures_v2_opening_caller"
	standardOpeningSettlementProc   = "bitdx_v2_authority.apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea)"
	standardSettlementProc          = "bitdx_v2_authority.apply_proven_settlement_v2(text,text,bigint,bigint,text,text,text,bytea,bytea)"
)

var (
	ErrStandardV2WriteUnavailable = errors.New("standard Futures V2 write authority unavailable; reconcile or retry the same request")
	ErrStandardV2WriteConflict    = errors.New("standard Futures V2 write conflicts with previously approved state")
	ErrStandardV2WriteUnfunded    = errors.New("standard Futures V2 Treasury allocation is not funded")
	ErrStandardV2WriteInvalid     = errors.New("invalid standard Futures V2 authority request")
	standardV2RequestID           = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
)

// StandardV2WriteScope supplies only an expected operator-reviewed scope and
// release epoch. It is never proof of approval, and carries no wallet owner,
// cash balance, auto-funding rate or destination account identifier.
type StandardV2WriteScope struct {
	ReleaseRef string
	Epoch      int64
	SymbolsCSV string
}

type standardV2AuthorityClient struct {
	pool                         *pgxpool.Pool
	role, purpose, proc, release string
	epoch                        int64
	symbols                      map[string]bool
}

type StandardOrdinaryTreasuryAuthority struct{ client *standardV2AuthorityClient }
type StandardV2SettlementReleaseReader struct{ client *standardV2AuthorityClient }

func NewStandardOrdinaryTreasuryAuthority(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardOrdinaryTreasuryAuthority, error) {
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, standardTreasuryRole, "ordinary-treasury", standardTreasuryProc)
	if e != nil {
		return nil, e
	}
	return &StandardOrdinaryTreasuryAuthority{client: c}, nil
}

func NewStandardV2SettlementReleaseReader(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardV2SettlementReleaseReader, error) {
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, standardSettlementRole, "settlement", standardSettlementProc)
	if e != nil {
		return nil, e
	}
	return &StandardV2SettlementReleaseReader{client: c}, nil
}

// NewStandardV2OpeningSettlementReleaseReader selects the canonical owned-opening ABI.
func NewStandardV2OpeningSettlementReleaseReader(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardV2SettlementReleaseReader, error) {
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV2OpeningSettlementRole, "settlement", standardOpeningSettlementProc)
	if e != nil {
		return nil, e
	}
	return &StandardV2SettlementReleaseReader{client: c}, nil
}

func (s *standardV2AuthorityClient) ownedOpeningOnly() bool {
	return s.proc == standardOpeningSettlementProc
}

func (s *standardV2AuthorityClient) writeViews() []string {
	switch {
	case s.ownedOpeningOnly():
		return []string{"owned_opening_write_grants_v1", "owned_opening_writer_fences_v1", "owned_opening_effect_receipts_v1"}
	case s.purpose == "ordinary-treasury":
		return []string{"write_grants_v1", "ordinary_treasury_receipts_v1", "ordinary_treasury_capabilities_v1"}
	default:
		return []string{"write_grants_v1", "settlement_writer_fences_v2", "settlement_effect_receipts_v2"}
	}
}

func newStandardV2AuthorityClient(ctx context.Context, dsn string, scope StandardV2WriteScope, role, purpose, proc string) (*standardV2AuthorityClient, error) {
	symbols, e := ParseOrdinaryClearingAdminScope(scope.SymbolsCSV)
	if e != nil || !ordinaryReleaseReference.MatchString(scope.ReleaseRef) || scope.Epoch < 1 || strings.TrimSpace(dsn) == "" {
		return nil, ErrStandardV2WriteInvalid
	}
	cfg, e := pgxpool.ParseConfig(dsn)
	if e != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	link, tls := cfg.ConnConfig, cfg.ConnConfig.TLSConfig
	if link.User != role || tls == nil || tls.InsecureSkipVerify || tls.ServerName == "" || len(link.Fallbacks) != 0 ||
		strings.HasPrefix(link.Host, "/") || strings.HasPrefix(link.Database, "bitdx_wallet_v2_") || strings.HasPrefix(link.Database, "bitdx_isolated_lab_") {
		return nil, ErrStandardV2WriteInvalid
	}
	cfg.MinConns, cfg.MaxConns = 0, 2
	link.ConnectTimeout = 2 * time.Second
	p, e := pgxpool.NewWithConfig(ctx, cfg)
	if e != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	allow := make(map[string]bool, len(symbols))
	for _, s := range symbols {
		allow[s] = true
	}
	return &standardV2AuthorityClient{pool: p, role: role, purpose: purpose, proc: proc, release: scope.ReleaseRef, epoch: scope.Epoch, symbols: allow}, nil
}

func (s *StandardOrdinaryTreasuryAuthority) Close() { s.client.pool.Close() }
func (s *StandardV2SettlementReleaseReader) Close() { s.client.pool.Close() }

// begin revalidates the authenticated PG role, procedure owner and fixed
// SECURITY DEFINER search path every transaction. It rejects direct table
// mutation grants, schema CREATE, owner membership and public EXECUTE.
func (s *standardV2AuthorityClient) begin(ctx context.Context, mode pgx.TxAccessMode) (pgx.Tx, error) {
	views := s.writeViews()
	tx, e := s.pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable, AccessMode: mode})
	if e != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	var approved bool
	e = tx.QueryRow(ctx, `SELECT current_user::text=$1 AND session_user::text=$1
	 AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
	 AND n.nspname=$2 AND owner.rolname=$4 AND NOT owner.rolcanlogin AND n.nspowner=p.proowner
	 AND NOT pg_has_role(r.oid,p.proowner,'MEMBER') AND NOT has_schema_privilege(r.oid,n.oid,'CREATE')
	 AND p.prokind='f' AND p.prosecdef AND
	    EXISTS(SELECT 1 FROM unnest(p.proconfig) AS cfg(v) WHERE replace(cfg.v,' ','')='search_path=pg_catalog,'||$2||',pg_temp')
	 AND NOT has_database_privilege(r.oid,(SELECT oid FROM pg_catalog.pg_database WHERE datname=current_database()),'TEMP')
	 AND has_function_privilege(r.oid,p.oid,'EXECUTE') AND NOT EXISTS (
	    SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
	    WHERE a.grantee=0 AND a.privilege_type='EXECUTE')
	 AND NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc other WHERE other.pronamespace=n.oid AND other.oid<>p.oid
	    AND other.prosecdef AND has_function_privilege(r.oid,other.oid,'EXECUTE'))
	 AND NOT EXISTS(
	    SELECT 1 FROM pg_catalog.pg_namespace ns WHERE ns.nspname NOT LIKE 'pg_%' AND ns.nspname<>'information_schema'
	    AND has_schema_privilege(r.oid,ns.oid,'CREATE'))
	 AND NOT EXISTS(
	    SELECT 1 FROM pg_catalog.pg_class t JOIN pg_catalog.pg_namespace ts ON ts.oid=t.relnamespace
	    WHERE ts.nspname NOT LIKE 'pg_%' AND ts.nspname<>'information_schema' AND t.relkind IN ('r','p','v','m','f')
	    AND (has_table_privilege(r.oid,t.oid,'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER') OR
	         has_any_column_privilege(r.oid,t.oid,'INSERT,UPDATE') OR
	         (NOT (ts.nspname=$2 AND t.relkind='v' AND t.relname=ANY($5::text[])) AND
	          has_any_column_privilege(r.oid,t.oid,'SELECT'))))
	FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
	JOIN pg_catalog.pg_roles r ON r.rolname=current_user JOIN pg_catalog.pg_roles owner ON owner.oid=p.proowner
	WHERE p.oid=to_regprocedure($3)`, s.role, standardWriteSchema, s.proc, ordinaryStandardAuthority, views).Scan(&approved)
	if e != nil || !approved {
		_ = tx.Rollback(ctx)
		return nil, ErrStandardV2WriteUnavailable
	}
	// Catalog/ownership is checked for each required non-updatable view.
	if s.purpose == "ordinary-treasury" {
		views = views[:2] // optional read-only capability view does not gate writes
	}
	var n int
	e = tx.QueryRow(ctx, `SELECT count(*) FROM pg_catalog.pg_class v JOIN pg_catalog.pg_namespace n ON v.relnamespace=n.oid
	 JOIN pg_catalog.pg_roles owner ON owner.oid=v.relowner WHERE n.nspname=$1 AND v.relname=ANY($2::text[])
	 AND owner.rolname=$3 AND v.relkind='v' AND pg_relation_is_updatable(v.oid,true)=0
	 AND coalesce(v.reloptions,ARRAY[]::text[]) @> ARRAY['security_barrier=true']`, standardWriteSchema, views, ordinaryStandardAuthority).Scan(&n)
	if e != nil || n != len(views) {
		_ = tx.Rollback(ctx)
		return nil, ErrStandardV2WriteUnavailable
	}
	return tx, nil
}

type standardV2Grant struct {
	approval string
	maxRaw   int64
	modes    []string
}

func (s *standardV2AuthorityClient) grant(ctx context.Context, tx pgx.Tx, symbol string) (standardV2Grant, error) {
	rows, e := tx.Query(ctx, `SELECT approval_ref,maximum_raw,approved_order_modes FROM bitdx_v2_authority.`+s.writeViews()[0]+`
	WHERE purpose=$1 AND symbol=$2 AND release_ref=$3 AND release_epoch=$4
	AND contract_version=1 AND ledger_mode='standard-wallet-v2' AND currency='BI2XUSD' AND release_state='ACTIVE'
	AND approved_at<=clock_timestamp() AND expires_at>clock_timestamp()
	AND authority_verified AND custody_verified AND cash_reconciled AND writer_fenced AND recovery_verified
	AND procedures_verified`, s.purpose, symbol, s.release, s.epoch)
	if e != nil {
		return standardV2Grant{}, ErrStandardV2WriteUnavailable
	}
	defer rows.Close()
	var g standardV2Grant
	if !rows.Next() {
		return standardV2Grant{}, ErrStandardV2WriteUnavailable
	}
	if e = rows.Scan(&g.approval, &g.maxRaw, &g.modes); e != nil || !ordinaryReleaseReference.MatchString(g.approval) ||
		rows.Next() || rows.Err() != nil {
		return standardV2Grant{}, ErrStandardV2WriteUnavailable
	}
	if s.purpose == "ordinary-treasury" && (g.maxRaw <= 0 || len(g.modes) != 0) {
		return standardV2Grant{}, ErrStandardV2WriteUnavailable
	}
	if s.purpose == "settlement" && (g.maxRaw != 0 || !validStandardV2OrderModes(g.modes)) {
		return standardV2Grant{}, ErrStandardV2WriteUnavailable
	}
	return g, nil
}

func validStandardV2OrderModes(modes []string) bool {
	if len(modes) == 0 || len(modes) > 2 {
		return false
	}
	for i, m := range modes {
		if m != "LIMIT_GTC" && m != "LIMIT_GTC_REDUCE_ONLY" {
			return false
		}
		if slices.Contains(modes[:i], m) {
			return false
		}
	}
	return true
}

type StandardV2SettlementRelease struct {
	Symbol, ReleaseRef, ApprovalRef string
	Epoch                           int64
	OrderModes                      []string
}

// Verify gates a candidate contract and exact order lane. This read-only
// check is not a writer lease, proof of currently available funds, or an
// activation or routing decision.
func (s *StandardV2SettlementReleaseReader) Verify(ctx context.Context, symbol string, modes []string) (StandardV2SettlementRelease, error) {
	if !s.client.symbols[symbol] || !validStandardV2OrderModes(modes) ||
		(s.client.ownedOpeningOnly() && !slices.Equal(modes, []string{"LIMIT_GTC"})) {
		return StandardV2SettlementRelease{}, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := s.client.begin(ctx, pgx.ReadOnly)
	if e != nil {
		return StandardV2SettlementRelease{}, e
	}
	defer tx.Rollback(ctx)
	g, e := s.client.grant(ctx, tx, symbol)
	if e != nil {
		return StandardV2SettlementRelease{}, e
	}
	for _, m := range modes {
		if !slices.Contains(g.modes, m) {
			return StandardV2SettlementRelease{}, ErrStandardV2WriteUnavailable
		}
	}
	if e = tx.Commit(ctx); e != nil {
		return StandardV2SettlementRelease{}, ErrStandardV2WriteUnavailable
	}
	return StandardV2SettlementRelease{Symbol: symbol, ReleaseRef: s.client.release, ApprovalRef: g.approval, Epoch: s.client.epoch, OrderModes: append([]string(nil), modes...)}, nil
}

type StandardOrdinaryTreasuryReceipt struct {
	RequestID, Symbol string
	AmountRaw         int64
	Replayed          bool
}

type standardAuthorityReceipt struct {
	id, release, actor, symbol, approval, currency, kind                  string
	epoch, amount, sourceTotal, sourceLocked, custodyTotal, custodyLocked int64
	sealed                                                                bool
}

func readStandardTreasuryReceipt(ctx context.Context, tx pgx.Tx, id string) (standardAuthorityReceipt, bool, error) {
	rows, e := tx.Query(ctx, `SELECT request_id::text,release_ref,actor_ref,symbol,approval_ref,currency,transfer_kind,
	release_epoch,amount_raw,source_total_delta_raw,source_locked_delta_raw,custody_total_delta_raw,custody_locked_delta_raw,sealed
	FROM bitdx_v2_authority.ordinary_treasury_receipts_v1 WHERE request_id=$1::uuid`, id)
	if e != nil {
		return standardAuthorityReceipt{}, false, e
	}
	defer rows.Close()
	var a standardAuthorityReceipt
	if !rows.Next() {
		return a, false, rows.Err()
	}
	e = rows.Scan(&a.id, &a.release, &a.actor, &a.symbol, &a.approval, &a.currency, &a.kind, &a.epoch, &a.amount,
		&a.sourceTotal, &a.sourceLocked, &a.custodyTotal, &a.custodyLocked, &a.sealed)
	if e != nil || rows.Next() || rows.Err() != nil {
		return standardAuthorityReceipt{}, false, ErrStandardV2WriteUnavailable
	}
	return a, true, nil
}

func (s *StandardOrdinaryTreasuryAuthority) validReceipt(a standardAuthorityReceipt, id, actor, symbol string, raw int64, g standardV2Grant) bool {
	return a.id == id && a.release == s.client.release && a.epoch == s.client.epoch && a.approval == g.approval &&
		a.actor == actor && a.symbol == symbol && a.currency == "BI2XUSD" && a.kind == "first-ordinary-treasury-allocation" && a.sealed &&
		a.amount == raw && a.sourceTotal == -raw && a.sourceLocked == 0 && a.custodyTotal == raw && a.custodyLocked == raw
}

// AllocateOrdinaryClearingFromTreasury must be called only by a separately
// approved, authenticated admin service. Input identifies the immutable
// request, verified actor and contract; no customer/source accounts or client
// money authority can be supplied. Success is only returned after Commit.
func (s *StandardOrdinaryTreasuryAuthority) AllocateOrdinaryClearingFromTreasury(ctx context.Context, id, actor, symbol string, raw int64) (StandardOrdinaryTreasuryReceipt, error) {
	var out StandardOrdinaryTreasuryReceipt
	if !standardV2RequestID.MatchString(id) || actor != "admin" || !s.client.symbols[symbol] || raw <= 0 {
		return out, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := s.client.begin(ctx, pgx.ReadWrite)
	if e != nil {
		return out, e
	}
	defer tx.Rollback(ctx)
	g, e := s.client.grant(ctx, tx, symbol)
	if e != nil {
		return out, e
	}
	prior, exists, e := readStandardTreasuryReceipt(ctx, tx, id)
	if e != nil {
		return out, ErrStandardV2WriteUnavailable
	}
	if exists {
		if !s.validReceipt(prior, id, actor, symbol, raw, g) {
			return out, ErrStandardV2WriteConflict
		}
		if e = tx.Commit(ctx); e != nil {
			return out, ErrStandardV2WriteUnavailable
		}
		return StandardOrdinaryTreasuryReceipt{RequestID: id, Symbol: symbol, AmountRaw: raw, Replayed: true}, nil
	}
	if raw > g.maxRaw {
		return out, ErrStandardV2WriteConflict
	}
	// This reviewed authority function must independently lock/revalidate
	// the same grant and epoch, fund the exact same contract, and commit no
	// funds except the approved balanced first allocation plus its receipt.
	var accepted bool
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.allocate_ordinary_treasury_v1($1::uuid,$2,$3,$4,$5,$6)`,
		id, actor, symbol, s.client.release, s.client.epoch, raw).Scan(&accepted)
	if e != nil {
		var pgErr *pgconn.PgError
		if errors.As(e, &pgErr) {
			switch pgErr.Code {
			case "P8701":
				return out, ErrStandardV2WriteConflict
			case "P8702":
				return out, ErrStandardV2WriteUnfunded
			}
		}
		return out, ErrStandardV2WriteUnavailable
	}
	if !accepted {
		return out, ErrStandardV2WriteUnavailable
	}
	actual, exists, e := readStandardTreasuryReceipt(ctx, tx, id)
	if e != nil || !exists || !s.validReceipt(actual, id, actor, symbol, raw, g) {
		return out, ErrStandardV2WriteUnavailable
	}
	// Protect response semantics across an expired proof or unknown commit
	// result. Any ambiguous outcome returns no success. Retry the same id.
	if final, e := s.client.grant(ctx, tx, symbol); e != nil || final.approval != g.approval || final.maxRaw != g.maxRaw {
		return out, ErrStandardV2WriteUnavailable
	}
	if e = tx.Commit(ctx); e != nil {
		return out, ErrStandardV2WriteUnavailable
	}
	return StandardOrdinaryTreasuryReceipt{RequestID: id, Symbol: symbol, AmountRaw: raw}, nil
}
