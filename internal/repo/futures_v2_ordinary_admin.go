//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"math"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

// OrdinaryClearingAdminSnapshot deliberately contains no account identity,
// organization/customer information, or allocation references. Values are
// raw wallet atoms; this reader does not mutate funding or batch settlement.
type OrdinaryClearingAdminSnapshot struct {
	Symbol                               string
	Configured                           bool
	InitialRaw, RemainingRaw, SurplusRaw int64
	// Cumulative amounts are decimal integers, which may exceed int64.
	TotalAdvancedRaw, TotalRepaidRaw string
	LastActivityAt                   *time.Time
}

const MaxOrdinaryClearingAdminSymbols = 32

func (s *FuturesV2Store) OrdinaryClearingAdminSnapshots(ctx context.Context, symbols []string) ([]OrdinaryClearingAdminSnapshot, error) {
	if len(symbols) == 0 || len(symbols) > MaxOrdinaryClearingAdminSymbols {
		return nil, w.ErrInvalid
	}
	seen := make(map[string]bool, len(symbols))
	for _, symbol := range symbols {
		if !f2ID.MatchString(symbol) || seen[symbol] {
			return nil, w.ErrInvalid
		}
		seen[symbol] = true
	}
	// One SQL statement means the list and all custody balances share one
	// PostgreSQL snapshot. Never turn an absent balance or broken backing
	// into "zero" or return it as money available for settlement.
	rows, err := s.pool.Query(ctx, `SELECT scope.symbol, p.symbol IS NOT NULL,
	 COALESCE(p.initial_raw,0),COALESCE(p.remaining_raw,0),COALESCE(p.surplus_raw,0),
	 CASE WHEN p.version=1 THEN p.allocated_at ELSE posting.committed_at END,
	 flow.advanced::text,flow.repaid::text,
	 p.symbol IS NULL OR COALESCE(
	   b."BI2XUSD_locked"=p.remaining_raw::numeric+p.surplus_raw AND b."BI2XUSD">=b."BI2XUSD_locked"
	   AND (p.version=1 OR posting.effect_id IS NOT NULL) AND p.version-1=flow.n
	   AND p.remaining_raw::numeric=p.initial_raw::numeric+flow.repaid-flow.advanced
	   AND p.surplus_raw::numeric=flow.surplus,false)
	FROM unnest($1::text[]) WITH ORDINALITY AS scope(symbol,idx)
	LEFT JOIN public.futures_v2_ordinary_clearing p ON p.symbol=scope.symbol
	LEFT JOIN public.futures_v2_ordinary_clearing_postings posting ON posting.symbol=p.symbol AND posting.version=p.version
	LEFT JOIN public.user_balances b ON b.user_id=p.user_id AND b.market_type='FUTURES'
	LEFT JOIN LATERAL (
	 SELECT count(*) n, COALESCE(sum(GREATEST(-principal,0)),0) advanced,
	  COALESCE(sum(GREATEST(principal,0)),0) repaid, COALESCE(sum(surplus),0) surplus
	 FROM (
	  SELECT a.delta_raw::numeric-a.surplus_delta_raw AS principal,a.surplus_delta_raw::numeric AS surplus
	  FROM public.futures_v2_ordinary_clearing_postings a WHERE a.symbol=p.symbol
	 ) movements
	) flow ON true
	ORDER BY scope.idx`, symbols)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]OrdinaryClearingAdminSnapshot, 0, len(symbols))
	for rows.Next() {
		var row OrdinaryClearingAdminSnapshot
		var backed bool
		if err = rows.Scan(&row.Symbol, &row.Configured, &row.InitialRaw, &row.RemainingRaw,
			&row.SurplusRaw, &row.LastActivityAt, &row.TotalAdvancedRaw, &row.TotalRepaidRaw, &backed); err != nil {
			return nil, err
		}
		if !backed || row.RemainingRaw < 0 || row.RemainingRaw > row.InitialRaw ||
			row.SurplusRaw < 0 || row.SurplusRaw > math.MaxInt64-row.RemainingRaw ||
			(row.Configured && row.InitialRaw <= 0) {
			return nil, w.ErrUnavailable
		}
		out = append(out, row)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}
