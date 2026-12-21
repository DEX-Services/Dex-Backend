package repo

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/models"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const privateOrdinaryAdminRole = "bitdx_futures_v2_private_admin_reader"
const privateOrdinaryAdminView = "bitdx_futures_v2_private_admin_role_v1"
const privateOrdinaryAdminViewOwner = "bitdx_futures_v2_private_admin_role_owner"

var errPrivateOrdinaryAdminRole = errors.New("private ordinary admin role unavailable")

// PrivateOrdinaryAdminRoleReader is independent of the general AdminRepo,
// never queries profile PII, and re-verifies the current restricted grant on
// every request. The standard application pool cannot satisfy this type.
type PrivateOrdinaryAdminRoleReader struct{ p *pgxpool.Pool }

func NewPrivateOrdinaryAdminRoleReader(ctx context.Context, dsn string) (*PrivateOrdinaryAdminRoleReader, error) {
	c, e := pgxpool.ParseConfig(dsn)
	if e != nil || c.ConnConfig.User != privateOrdinaryAdminRole || c.ConnConfig.TLSConfig == nil ||
		c.ConnConfig.TLSConfig.InsecureSkipVerify || c.ConnConfig.TLSConfig.ServerName == "" ||
		len(c.ConnConfig.Fallbacks) != 0 || strings.HasPrefix(c.ConnConfig.Host, "/") || c.ConnConfig.Password == "" {
		return nil, errPrivateOrdinaryAdminRole
	}
	c.MinConns = 0
	c.MaxConns = 2
	c.ConnConfig.ConnectTimeout = 2 * time.Second
	c.ConnConfig.RuntimeParams = map[string]string{"default_transaction_read_only": "on", "statement_timeout": "1500", "search_path": "pg_catalog,public"}
	p, e := pgxpool.NewWithConfig(ctx, c)
	if e != nil {
		return nil, errPrivateOrdinaryAdminRole
	}
	return &PrivateOrdinaryAdminRoleReader{p}, nil
}

func (p *PrivateOrdinaryAdminRoleReader) Close() { p.p.Close() }

func (p *PrivateOrdinaryAdminRoleReader) Profile(ctx context.Context, login string) (models.AdminProfile, error) {
	var out models.AdminProfile
	if p == nil || p.p == nil || login != "admin" {
		return out, errPrivateOrdinaryAdminRole
	}
	tx, e := p.p.BeginTx(ctx, pgx.TxOptions{AccessMode: pgx.ReadOnly, IsoLevel: pgx.RepeatableRead})
	if e != nil {
		return out, errPrivateOrdinaryAdminRole
	}
	defer tx.Rollback(ctx)
	var okay bool
	if e = tx.QueryRow(ctx, `
SELECT current_user::text=$1 AND session_user::text=$1
 AND NOT(r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND NOT pg_has_role(r.oid,o.oid,'MEMBER')
 AND NOT EXISTS(SELECT 1 FROM pg_auth_members WHERE member=r.oid)
 AND NOT has_schema_privilege(r.oid,n.oid,'CREATE')
 AND NOT has_table_privilege(r.oid,'public.admin_profiles','SELECT,INSERT,UPDATE,DELETE')
 AND NOT has_any_column_privilege(r.oid,'public.admin_profiles','SELECT,INSERT,UPDATE')
 AND has_table_privilege(r.oid,v.oid,'SELECT')
 AND NOT has_table_privilege(r.oid,v.oid,'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
 AND v.relkind='v' AND coalesce(v.reloptions,ARRAY[]::text[]) @> ARRAY['security_barrier=true']
 AND pg_relation_is_updatable(v.oid,true)=0
FROM pg_class v JOIN pg_namespace n ON n.oid=v.relnamespace
JOIN pg_roles r ON r.rolname=current_user
JOIN pg_roles o ON o.oid=v.relowner
WHERE n.nspname='public' AND v.relname=$2 AND o.rolname=$3
`, privateOrdinaryAdminRole, privateOrdinaryAdminView, privateOrdinaryAdminViewOwner).Scan(&okay); e != nil || !okay {
		return out, errPrivateOrdinaryAdminRole
	}
	if e = tx.QueryRow(ctx, `SELECT login_id,role FROM public.bitdx_futures_v2_private_admin_role_v1 WHERE login_id=$1`, login).Scan(&out.LoginID, &out.Role); e != nil || out.LoginID != login {
		return models.AdminProfile{}, errPrivateOrdinaryAdminRole
	}
	if e = tx.Commit(ctx); e != nil {
		return models.AdminProfile{}, errPrivateOrdinaryAdminRole
	}
	return out, nil
}
