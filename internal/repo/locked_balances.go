package repo

import "context"

// LockedBalance is one (user, market, asset) pool with a non-zero locked
// amount, in the raw integer units of user_balances.
type LockedBalance struct {
	UserID string `json:"userId"`
	Market string `json:"market"`
	Asset  string `json:"asset"`
	Locked string `json:"locked"`
}

// AllLockedBalances returns every pool whose locked amount is positive. The
// matching engine compares these with the reservations it restored after a
// restart: a lock with no matching reservation is stale and a reservation
// with no matching lock is unbacked.
func (r *LedgerRepo) AllLockedBalances(ctx context.Context) ([]LockedBalance, error) {
	rows, err := r.pool.Query(ctx, `
		SELECT user_id, market_type, 'USDC', "USDC_locked"::text FROM user_balances WHERE "USDC_locked" > 0
		UNION ALL
		SELECT user_id, market_type, 'BTC', "BTC_locked"::text FROM user_balances WHERE "BTC_locked" > 0
		UNION ALL
		SELECT user_id, market_type, 'BI2X', "BI2X_locked"::text FROM user_balances WHERE "BI2X_locked" > 0
		UNION ALL
		SELECT user_id, market_type, 'USDT', "USDT_locked"::text FROM user_balances WHERE "USDT_locked" > 0
		UNION ALL
		SELECT user_id, market_type, 'BI2XUSD', "BI2XUSD_locked"::text FROM user_balances WHERE "BI2XUSD_locked" > 0
		ORDER BY 1, 2, 3`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []LockedBalance
	for rows.Next() {
		var b LockedBalance
		if err := rows.Scan(&b.UserID, &b.Market, &b.Asset, &b.Locked); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}
