package repo

import (
	"context"
	"errors"
	"fmt"
	"regexp"

	"github.com/dex/dex-backend/internal/models"
)

var (
	ErrSpotAmendInvalid  = errors.New("invalid Spot reservation adjustment")
	ErrSpotAmendFunds    = errors.New("insufficient Spot balance for amended order")
	ErrSpotAmendMismatch = errors.New("Spot reserved balance changed; refresh and retry")
	spotAmendRaw         = regexp.MustCompile(`^-?(0|[1-9][0-9]{0,23})$`)
)

// AdjustSpotAmendReservation compares the full pooled asset lock and applies
// an exact signed delta atomically with its idempotency receipt. It never
// clamps a decrease to zero and cannot consume a newly pending withdrawal.
func (r *LedgerRepo) AdjustSpotAmendReservation(ctx context.Context, userID, asset, expected, delta, key string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil || userID == "" || key == "" || len(key) > 128 ||
		!spotAmendRaw.MatchString(expected) || expected[0] == '-' ||
		!spotAmendRaw.MatchString(delta) || delta == "0" || delta == "-0" {
		return ErrSpotAmendInvalid
	}
	locked := lockedColumns[normalized]
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	fingerprint := fmt.Sprintf("spot-amend:%s:%s:%s:%s", userID, normalized, expected, delta)
	replay, err := claimIdempotency(ctx, tx, "/internal/balance/amend-reservation", key, fingerprint)
	if err != nil {
		return err
	}
	if replay {
		return tx.Commit(ctx)
	}
	if err = r.lockBalanceMarket(ctx, tx, userID, "SPOT"); err != nil {
		return err
	}
	var currentOK bool
	if err = tx.QueryRow(ctx, `SELECT `+locked+` = $2::numeric AND `+locked+` + $3::numeric >= 0
        FROM user_balances WHERE user_id=$1 AND market_type='SPOT'`, userID, expected, delta).Scan(&currentOK); err != nil {
		return err
	}
	if !currentOK {
		return ErrSpotAmendMismatch
	}
	tag, err := tx.Exec(ctx, `UPDATE user_balances SET `+locked+` = `+locked+` + $2::numeric, updated_at=now()
        WHERE user_id=$1 AND market_type='SPOT' AND (
            $2::numeric < 0 OR `+column+` - `+locked+` - (
                SELECT COALESCE(SUM(amount),0) FROM ledger_entries
                WHERE user_id=$1 AND token=$3 AND kind=$4 AND status IN ($5,$6)
            ) >= $2::numeric
        )`, userID, delta, normalized, models.LedgerKindWithdrawalRequest, models.LedgerStatusPending, models.LedgerStatusProcessing)
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return ErrSpotAmendFunds
	}
	return tx.Commit(ctx)
}
