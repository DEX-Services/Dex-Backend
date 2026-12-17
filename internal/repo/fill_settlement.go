package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"sort"
	"strings"

	"github.com/jackc/pgx/v5"
)

// fillSettleEndpoint namespaces fill-settlement keys in internal_idempotency_keys.
const fillSettleEndpoint = "/internal/settlement/fill"

// FillLeg is one balance effect of a matched fill. Op is one of:
//   - "settle_locked": consume Amount from the user's locked and total balance
//     (the matching engine already reserved it)
//   - "unlock": release unused locked Amount without changing the total balance
//   - "credit": add Amount to the user's available balance
//   - "debit": subtract Amount from the user's balance
//   - "debit_free": debit only free Futures funds
//   - "debit_spot_free": debit only free Spot funds, excluding withdrawals
type FillLeg struct {
	UserID         string `json:"userId"`
	Market         string `json:"market"`
	Asset          string `json:"asset"`
	Op             string `json:"op"`
	Amount         string `json:"amount"`
	SpotFOKOrderID string `json:"spotFokOrderId,omitempty"`
}

// FillFee is a fee that must be routed to referrers or the treasury as part of
// the same fill. Category follows SettleFeeIdempotent ("futures", "spot", ...).
// For category "futures" the payer's FUTURES balance is also debited, matching
// SettleFeeIdempotent.
type FillFee struct {
	PayerUserID   string `json:"payerUserId"`
	Asset         string `json:"asset"`
	Amount        string `json:"amount"`
	Category      string `json:"category"`
	TradeRef      string `json:"tradeRef"`
	FromAvailable bool   `json:"fromAvailable,omitempty"`
}

// SettleFillIdempotent applies every leg and every fee of one fill in a single
// database transaction, together with the idempotency record for key. Either
// all effects and the record commit, or none do. A retry with the same key and
// identical payload is a no-op. The same key with a different payload fails
// with an error and changes nothing.
//
// Rows are locked in a deterministic (user, market) order so concurrent fills
// that share accounts cannot deadlock on each other.
func (r *ReferralRepo) SettleFillIdempotent(ctx context.Context, key string, legs []FillLeg, fees []FillFee) error {
	if key == "" {
		return errors.New("fill settlement requires an idempotency key")
	}
	if len(legs) == 0 && len(fees) == 0 {
		return errors.New("fill settlement has no effects")
	}
	// Validate and normalize every amount and market before touching the database.
	type lockKey struct{ user, market string }
	locks := map[lockKey]struct{}{}
	for i := range legs {
		l := &legs[i]
		if l.UserID == "" {
			return fmt.Errorf("leg %d: missing userId", i)
		}
		if l.Op != "settle_locked" && l.Op != "credit" && l.Op != "debit" && l.Op != "debit_free" && l.Op != "debit_spot_free" && l.Op != "unlock" {
			return fmt.Errorf("leg %d: unknown op %q", i, l.Op)
		}
		if err := validatePositiveAmount(l.Amount); err != nil {
			return fmt.Errorf("leg %d: %w", i, err)
		}
		m, err := normalizeMarket(l.Market)
		if err != nil {
			return fmt.Errorf("leg %d: %w", i, err)
		}
		if l.Op == "debit_free" && m != "FUTURES" {
			return fmt.Errorf("leg %d: debit_free is restricted to futures", i)
		}
		if l.Op == "debit_spot_free" && (m != "SPOT" || !strings.HasPrefix(key, "spot:") || len(key) == len("spot:")) {
			return fmt.Errorf("leg %d: debit_spot_free requires a Spot settlement key and Spot wallet", i)
		}
		if l.SpotFOKOrderID != "" && (m != "SPOT" || (l.Op != "unlock" && l.Op != "settle_locked")) {
			return fmt.Errorf("leg %d: invalid Spot FOK reservation effect", i)
		}
		l.Market = m
		locks[lockKey{l.UserID, m}] = struct{}{}
	}
	for i, f := range fees {
		if f.PayerUserID == "" {
			return fmt.Errorf("fee %d: missing payer", i)
		}
		if err := validatePositiveAmount(f.Amount); err != nil {
			return fmt.Errorf("fee %d: %w", i, err)
		}
		if f.FromAvailable && f.Category != "futures" && f.Category != "liquidation" {
			return fmt.Errorf("fee %d: available-only payment is restricted to futures", i)
		}
		if f.Category == "futures" || f.Category == "liquidation" {
			locks[lockKey{f.PayerUserID, "FUTURES"}] = struct{}{}
		}
	}

	funding := strings.HasPrefix(key, "funding:")
	if funding {
		if err := validateFundingBatch(legs, fees); err != nil {
			return err
		}
	}

	// Existing completed releases retain their old fingerprint. The order
	// ID encoded in the journal key is used only for an unapplied effect.
	rejectOrderID, err := spotFOKRejectOrderID(key, legs, fees)
	if err != nil {
		return err
	}
	// Fingerprint after normalization so retries with equivalent input match.
	fingerprint, err := fillFingerprint(legs, fees)
	if err != nil {
		return err
	}

	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	found, err := claimIdempotency(ctx, tx, fillSettleEndpoint, key, fingerprint)
	if err != nil {
		return err
	}
	if found {
		return tx.Commit(ctx)
	}

	ordered := make([]lockKey, 0, len(locks))
	for k := range locks {
		ordered = append(ordered, k)
	}
	sort.Slice(ordered, func(i, j int) bool {
		if ordered[i].user != ordered[j].user {
			return ordered[i].user < ordered[j].user
		}
		return ordered[i].market < ordered[j].market
	})
	for _, k := range ordered {
		if err := r.ledger.lockBalanceMarket(ctx, tx, k.user, k.market); err != nil {
			return fmt.Errorf("lock %s/%s: %w", k.user, k.market, err)
		}
	}

	for i, l := range legs {
		if funding {
			if err := r.applyFundingLeg(ctx, tx, l); err != nil {
				return fmt.Errorf("funding leg %d: %w", i, err)
			}
			continue
		}
		orderID := l.SpotFOKOrderID
		if rejectOrderID != "" {
			orderID = rejectOrderID
		}
		if orderID != "" {
			if err := consumeSpotFOKReservation(ctx, tx, l, orderID, rejectOrderID != ""); err != nil {
				return fmt.Errorf("leg %d: %w", i, err)
			}
		}
		if err := r.applyFillLeg(ctx, tx, l); err != nil {
			return fmt.Errorf("leg %d (%s %s %s): %w", i, l.Op, l.UserID, l.Asset, err)
		}
	}
	for i, f := range fees {
		if f.Category == "futures" || f.Category == "liquidation" {
			var err error
			if f.FromAvailable {
				err = r.debitAvailableFillTx(ctx, tx, f.PayerUserID, f.Asset, f.Amount)
			} else {
				// Retain exact behavior for effects journaled before the
				// switch, so their existing idempotency keys remain valid.
				err = r.ledger.debitBalanceMarketTx(ctx, tx, f.PayerUserID, "FUTURES", f.Asset, f.Amount)
			}
			if err != nil {
				return fmt.Errorf("fee %d futures debit: %w", i, err)
			}
		}
		if err := r.settleFeeTx(ctx, tx, f.PayerUserID, f.Asset, f.Amount, f.TradeRef, f.Category); err != nil {
			return fmt.Errorf("fee %d routing: %w", i, err)
		}
	}
	return tx.Commit(ctx)
}

// spotFOKRejectOrderID recognizes the immutable release key already used by
// the engine journal. No fee, fill, or second leg can share this effect.
func spotFOKRejectOrderID(key string, legs []FillLeg, fees []FillFee) (string, error) {
	const prefix, suffix = "spot-fok-reject:", ":reject-unlock"
	if !strings.HasPrefix(key, prefix) {
		return "", nil
	}
	id := strings.TrimSuffix(strings.TrimPrefix(key, prefix), suffix)
	if !strings.HasSuffix(key, suffix) || strings.TrimSpace(id) == "" || len(legs) != 1 || len(fees) != 0 ||
		legs[0].Market != "SPOT" || legs[0].Op != "unlock" || (legs[0].SpotFOKOrderID != "" && legs[0].SpotFOKOrderID != id) {
		return "", errors.New("invalid Spot FOK rejection release")
	}
	return id, nil
}

func consumeSpotFOKReservation(ctx context.Context, tx pgx.Tx, leg FillLeg, orderID string, exact bool) error {
	asset, _, err := normalizeAsset(leg.Asset)
	if err != nil {
		return err
	}
	tag, err := tx.Exec(ctx, `UPDATE spot_fok_reservations SET remaining = remaining - $5::numeric
       WHERE order_id = $1 AND user_id = $2 AND market_type = $3 AND asset = $4
         AND remaining >= $5::numeric AND (NOT $6::boolean OR remaining = $5::numeric)`,
		orderID, leg.UserID, leg.Market, asset, leg.Amount, exact)
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return explainUnprovenSpotFOKReservation(ctx, tx, leg, orderID, exact)
	}
	return nil
}

var (
	errSpotFOKOwnedMismatch       = errors.New("order-owned Spot FOK reservation does not match the requested release")
	errSpotFOKOwnedMissing        = errors.New("no order-owned Spot FOK reservation")
	errSpotFOKLegacyReceipt       = errors.New("legacy Spot FOK acquisition receipt matches, but remaining ownership is unproven; hold for reconciliation")
	errSpotFOKLegacyUnknown       = errors.New("legacy Spot FOK acquisition receipt is missing or does not match; hold for reconciliation")
	errSpotFOKEvidenceUnavailable = errors.New("Spot FOK reservation evidence unavailable; hold for reconciliation")
)

// These reads are diagnostic only. A legacy acquisition receipt does not
// identify the effect of later pooled unlock/debit operations. Neither that
// receipt nor any pooled balance may authorize a first-time release.
func explainUnprovenSpotFOKReservation(ctx context.Context, tx pgx.Tx, leg FillLeg, orderID string, exact bool) error {
	var owned bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM spot_fok_reservations WHERE order_id=$1)`, orderID).Scan(&owned); err != nil {
		return errSpotFOKEvidenceUnavailable
	}
	if owned {
		return errSpotFOKOwnedMismatch
	}
	if !exact { // Only the rejected-FOK journal path concerns old acquisitions.
		return errSpotFOKOwnedMissing
	}
	var receipt string
	err := tx.QueryRow(ctx, `SELECT request FROM internal_idempotency_keys WHERE endpoint=$1 AND key=$2`,
		balanceLockEndpoint, orderID).Scan(&receipt)
	if errors.Is(err, pgx.ErrNoRows) {
		return classifyLegacySpotFOKProof(leg, nil)
	}
	if err != nil {
		return errSpotFOKEvidenceUnavailable
	}
	return classifyLegacySpotFOKProof(leg, &receipt)
}

func classifyLegacySpotFOKProof(leg FillLeg, receipt *string) error {
	asset, _, err := normalizeAsset(leg.Asset)
	if err == nil && leg.Market == "SPOT" && receipt != nil &&
		*receipt == walletLockFingerprint(leg.UserID, leg.Market, asset, leg.Amount) {
		return errSpotFOKLegacyReceipt
	}
	return errSpotFOKLegacyUnknown
}

func (r *ReferralRepo) applyFillLeg(ctx context.Context, tx pgx.Tx, l FillLeg) error {
	switch l.Op {
	case "credit":
		return r.ledger.creditBalanceMarketTx(ctx, tx, l.UserID, l.Market, l.Asset, l.Amount)
	case "debit":
		return r.ledger.debitBalanceMarketTx(ctx, tx, l.UserID, l.Market, l.Asset, l.Amount)
	case "debit_free":
		return r.debitAvailableFillTx(ctx, tx, l.UserID, l.Asset, l.Amount)
	case "debit_spot_free":
		return r.debitSpotFreeFillTx(ctx, tx, l.UserID, l.Asset, l.Amount)
	case "settle_locked", "unlock":
		normalized, column, err := normalizeAsset(l.Asset)
		if err != nil {
			return err
		}
		lockedColumn := lockedColumns[normalized]
		if l.Op == "unlock" {
			tag, err := tx.Exec(ctx, `UPDATE user_balances SET `+lockedColumn+` = `+lockedColumn+` - $2::numeric, updated_at = now()
				WHERE user_id = $1 AND market_type = $3 AND `+lockedColumn+` >= $2::numeric`, l.UserID, l.Amount, l.Market)
			if err == nil && tag.RowsAffected() != 1 {
				return fmt.Errorf("insufficient %s locked balance to release", normalized)
			}
			return err
		}
		tag, err := tx.Exec(ctx,
			`UPDATE user_balances
			 SET `+column+` = `+column+` - $2::numeric,
			     `+lockedColumn+` = `+lockedColumn+` - $2::numeric,
			     updated_at = now()
			 WHERE user_id = $1 AND market_type = $3
			   AND `+column+` >= $2::numeric AND `+lockedColumn+` >= $2::numeric`,
			l.UserID, l.Amount, l.Market)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			// Refuse rather than clamp: a locked shortfall means the reservation
			// no longer covers this fill, which must not be hidden.
			return fmt.Errorf("insufficient %s locked or available balance to settle", normalized)
		}
		return nil
	}
	return fmt.Errorf("unknown op %q", l.Op)
}

// The settlement transaction already holds this wallet row. Withdrawal
// creation takes the same row lock before checking or recording a hold.
func (r *ReferralRepo) debitSpotFreeFillTx(ctx context.Context, tx pgx.Tx, userID, asset, amount string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	pending, err := r.ledger.pendingWithdrawalHoldTx(ctx, tx, userID, normalized)
	if err != nil {
		return err
	}
	tag, err := tx.Exec(ctx, `UPDATE user_balances SET `+column+` = `+column+` - $2::numeric, updated_at=now()
		WHERE user_id=$1 AND market_type='SPOT' AND `+column+` - `+lockedColumns[normalized]+` - $3::numeric >= $2::numeric`,
		userID, amount, pending.String())
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return fmt.Errorf("insufficient available %s for Spot settlement", normalized)
	}
	return nil
}

func (r *ReferralRepo) debitAvailableFillTx(ctx context.Context, tx pgx.Tx, userID, asset, amount string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	tag, err := tx.Exec(ctx, `UPDATE user_balances SET `+column+` = `+column+` - $2::numeric, updated_at=now()
		WHERE user_id=$1 AND market_type='FUTURES' AND `+column+` - `+lockedColumns[normalized]+` >= $2::numeric`, userID, amount)
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return fmt.Errorf("insufficient available %s for futures settlement", normalized)
	}
	return nil
}

func fillFingerprint(legs []FillLeg, fees []FillFee) (string, error) {
	b, err := json.Marshal(struct {
		Legs []FillLeg `json:"legs"`
		Fees []FillFee `json:"fees"`
	}{legs, fees})
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(b)
	return "fill:" + hex.EncodeToString(sum[:]), nil
}

// A funding interval moves existing cash between futures wallets only.
// Validate this independently of the engine before claiming the retry key.
func validateFundingBatch(legs []FillLeg, fees []FillFee) error {
	if len(fees) > 0 || len(legs) < 2 {
		return errors.New("invalid funding batch")
	}
	seen := make(map[string]bool)
	total := new(big.Int)
	for _, leg := range legs {
		if leg.Market != "FUTURES" || leg.Asset != legs[0].Asset || seen[leg.UserID] {
			return errors.New("funding requires distinct futures wallets in one asset")
		}
		seen[leg.UserID] = true
		amount, ok := new(big.Int).SetString(leg.Amount, 10)
		if !ok || amount.Sign() <= 0 {
			return errors.New("invalid funding amount")
		}
		switch leg.Op {
		case "debit":
			total.Sub(total, amount)
		case "credit":
			total.Add(total, amount)
		default:
			return errors.New("invalid funding operation")
		}
	}
	if total.Sign() != 0 {
		return errors.New("funding debits and credits do not balance")
	}
	return nil
}

// The caller locked all affected rows in deterministic order. Unlike a
// liquidation, funding must not spend cash reserved by an unrelated order.
func (r *ReferralRepo) applyFundingLeg(ctx context.Context, tx pgx.Tx, l FillLeg) error {
	asset, column, err := normalizeAsset(l.Asset)
	if err != nil {
		return err
	}
	delta := l.Amount
	if l.Op == "debit" {
		delta = "-" + delta
	}
	tag, err := tx.Exec(ctx, `UPDATE user_balances SET `+column+`=`+column+`+$2::numeric,updated_at=now()
        WHERE user_id=$1 AND market_type='FUTURES' AND `+column+`+$2::numeric>=`+lockedColumns[asset], l.UserID, delta)
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return fmt.Errorf("insufficient available %s in futures wallet %s", asset, l.UserID)
	}
	// A past failed backfill can carry a stale pre-funding amount. Force the
	// next startup to use the updated balance, including a zero balance.
	_, err = tx.Exec(ctx, `DELETE FROM engine_backfill_failures WHERE user_id=$1 AND market_type='FUTURES' AND asset=$2`, l.UserID, asset)
	return err
}
