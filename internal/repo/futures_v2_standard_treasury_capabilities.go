package repo

import (
	"context"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
)

type StandardOrdinaryTreasuryCapability struct {
	Symbol     string
	MaximumRaw int64
}

type StandardOrdinaryTreasuryStatus struct {
	Markets      []StandardOrdinaryTreasuryCapability
	RetrySymbols []string
}

// TreasuryCapabilities verifies the separately provisioned, sanitized
// projection against the live release grant catalog in one read-only
// serializable transaction. It gives no reservation or right to spend.
func (s *StandardOrdinaryTreasuryAuthority) TreasuryCapabilities(ctx context.Context, operatorMaxRaw int64) (StandardOrdinaryTreasuryStatus, error) {
	var out StandardOrdinaryTreasuryStatus
	if s == nil || s.client == nil || operatorMaxRaw <= 0 {
		return out, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, err := s.client.begin(ctx, pgx.ReadOnly)
	if err != nil {
		return out, err
	}
	defer tx.Rollback(ctx)
	var secured bool
	err = tx.QueryRow(ctx, `SELECT EXISTS(
	 SELECT FROM pg_catalog.pg_class v JOIN pg_catalog.pg_namespace n ON v.relnamespace=n.oid
	 JOIN pg_catalog.pg_roles o ON o.oid=v.relowner
	 WHERE n.nspname=$1 AND v.relname='ordinary_treasury_capabilities_v1' AND v.relkind='v'
	 AND o.rolname=$2 AND NOT o.rolcanlogin AND pg_relation_is_updatable(v.oid,true)=0
	 AND has_table_privilege(v.oid,'SELECT')
	 AND coalesce(v.reloptions,ARRAY[]::text[]) @> ARRAY['security_barrier=true']
	 AND NOT EXISTS(SELECT FROM aclexplode(coalesce(v.relacl,acldefault('r',v.relowner))) a
	  WHERE a.grantee=0 AND a.privilege_type='SELECT'))`, standardWriteSchema, ordinaryStandardAuthority).Scan(&secured)
	if err != nil || !secured {
		return out, ErrStandardV2WriteUnavailable
	}
	names := make([]string, 0, len(s.client.symbols))
	for symbol := range s.client.symbols {
		names = append(names, symbol)
	}
	sort.Strings(names)
	rows, err := tx.Query(ctx, `SELECT symbol,approval_ref,maximum_raw FROM bitdx_v2_authority.write_grants_v1
	 WHERE release_ref=$1 AND release_epoch=$2 AND symbol=ANY($3::text[])
	 AND purpose='ordinary-treasury' AND contract_version=1 AND ledger_mode='standard-wallet-v2'
	 AND currency='BI2XUSD' AND release_state='ACTIVE' AND approved_at<=clock_timestamp() AND expires_at>clock_timestamp()
	 AND authority_verified AND custody_verified AND cash_reconciled AND writer_fenced AND recovery_verified
	 AND procedures_verified AND cardinality(approved_order_modes)=0 ORDER BY symbol`, s.client.release, s.client.epoch, names)
	if err != nil {
		return out, ErrStandardV2WriteUnavailable
	}
	grants := make(map[string]standardV2Grant, len(names))
	out.RetrySymbols = make([]string, 0, len(names))
	for rows.Next() {
		var symbol string
		var g standardV2Grant
		if rows.Scan(&symbol, &g.approval, &g.maxRaw) != nil || !s.client.symbols[symbol] ||
			grants[symbol].maxRaw != 0 || !ordinaryReleaseReference.MatchString(g.approval) || g.maxRaw <= 0 {
			rows.Close()
			return StandardOrdinaryTreasuryStatus{}, ErrStandardV2WriteUnavailable
		}
		grants[symbol] = g
		out.RetrySymbols = append(out.RetrySymbols, symbol)
	}
	rows.Close()
	if rows.Err() != nil {
		return StandardOrdinaryTreasuryStatus{}, ErrStandardV2WriteUnavailable
	}
	rows, err = tx.Query(ctx, `SELECT symbol,approval_ref,maximum_raw,funded_limit_raw
	 FROM bitdx_v2_authority.ordinary_treasury_capabilities_v1
	 WHERE release_ref=$1 AND release_epoch=$2 AND symbol=ANY($3::text[]) ORDER BY symbol`,
		s.client.release, s.client.epoch, out.RetrySymbols)
	if err != nil {
		return StandardOrdinaryTreasuryStatus{}, ErrStandardV2WriteUnavailable
	}
	out.Markets = make([]StandardOrdinaryTreasuryCapability, 0, len(names))
	seen := make(map[string]bool, len(names))
	for rows.Next() {
		var symbol, approval string
		var bindingMax, funded int64
		e := rows.Scan(&symbol, &approval, &bindingMax, &funded)
		g := grants[symbol]
		if e != nil || seen[symbol] || !s.client.symbols[symbol] || approval != g.approval ||
			bindingMax <= 0 || bindingMax != g.maxRaw || funded <= 0 || funded > bindingMax {
			rows.Close()
			return StandardOrdinaryTreasuryStatus{}, ErrStandardV2WriteUnavailable
		}
		seen[symbol] = true
		capRaw := min(operatorMaxRaw, g.maxRaw)
		// Expose the approved cap, not Treasury cash. POST separately checks
		// its requested amount and current grant under the write fence.
		if funded >= capRaw {
			out.Markets = append(out.Markets, StandardOrdinaryTreasuryCapability{Symbol: symbol, MaximumRaw: capRaw})
		}
	}
	rows.Close()
	if rows.Err() != nil || tx.Commit(ctx) != nil {
		return StandardOrdinaryTreasuryStatus{}, ErrStandardV2WriteUnavailable
	}
	return out, nil
}
