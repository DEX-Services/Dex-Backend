package repo

import (
	"context"
	"errors"
	"fmt"
	"math/big"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/models"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type LedgerRepo struct {
	pool *pgxpool.Pool
}

func NewLedgerRepo(pool *pgxpool.Pool) *LedgerRepo {
	return &LedgerRepo{pool: pool}
}

var assetColumns = map[string]string{
	"BTC":  `"BTC"`,
	"USDC": `"USDC"`,
	"USDT": `"USDT"`,
	// BI2XUSD is the platform's internal stable quote currency, pegged 1:1 to
	// USDT — it has no on-chain contract of its own. Every market's quote
	// leg trades in BI2XUSD, but USDC and USDT remain separate spot assets until
	// the user explicitly swaps them.
	"BI2XUSD": `"BI2XUSD"`,
	// BI2X: base asset for the BI2X-BI2XUSD spot/futures pair (added
	// 2026-09-12) — same shape as BTC.
	//
	// ETH, SOL, and BNB previously had columns here backing the
	// ETH-BI2XUSD/SOL-BI2XUSD/BNB-BI2XUSD SPOT markets. Those SPOT markets were
	// removed in the 2026-09-12 restructure (ETH/SOL are now FUTURES-only,
	// settled entirely in BI2XUSD; BNB has no market at all) — see
	// matching-engine's cmd/engine/markets.go. Futures settlement never
	// touches a base-asset column (internal/settlement/futures.go debits/
	// credits quoteAsset only), so these columns became genuinely unused and
	// were dropped (see migrateDropETHSOLBNBColumns in internal/db/db.go).
	//
	// BI (the platform's own native token, distinct from BI2X/BI2XUSD) was
	// also removed (2026-09-13): it was never wired into any
	// matching-engine market, same as ETH/SOL/BNB were before their
	// removal — a wallet/ledger column with nothing behind it.
	"BI2X": `"BI2X"`,
}

var lockedColumns = map[string]string{
	"BTC":     `"BTC_locked"`,
	"USDC":    `"USDC_locked"`,
	"USDT":    `"USDT_locked"`,
	"BI2XUSD": `"BI2XUSD_locked"`,
	"BI2X":    `"BI2X_locked"`,
}

func normalizeAsset(asset string) (string, string, error) {
	normalized := strings.ToUpper(strings.TrimSpace(asset))
	normalized = strings.ReplaceAll(normalized, "-", "_")
	column, ok := assetColumns[normalized]
	if !ok {
		return "", "", fmt.Errorf("unsupported asset %q", asset)
	}
	return normalized, column, nil
}

// validMarketTypes mirrors the matching-engine's models.MarketType values
// that map to a real user_balances.market_type partition (ComboOptions
// shares the Options pool on the engine side and never reaches this layer
// under its own name — see risk.Ledger's doc comment). Kept as a small
// local set rather than importing the engine's type: this repo package has
// no existing dependency on matching-engine's module, and market_type here
// is just a TEXT column value, not a shared Go type.
var validMarketTypes = map[string]bool{"SPOT": true, "FUTURES": true, "OPTIONS": true}

// normalizeMarket validates and upper-cases a market-type string for a
// user_balances row. Empty defaults to SPOT — the general-purpose pool
// every market-agnostic caller (deposits, withdrawals, swaps, admin
// credits/debits, P2P/staking transfers) targets implicitly, matching the
// matching-engine side's identical default for /internal/ledger/sync and
// /admin/balance.
func normalizeMarket(market string) (string, error) {
	m := strings.ToUpper(strings.TrimSpace(market))
	if m == "" {
		m = "SPOT"
	}
	if !validMarketTypes[m] {
		return "", fmt.Errorf("unsupported market type %q", market)
	}
	return m, nil
}
func validatePositiveAmount(amountRaw string) error {
	amount, ok := new(big.Int).SetString(amountRaw, 10)
	if !ok || amount.Sign() <= 0 {
		return fmt.Errorf("amount must be a positive integer raw token amount")
	}
	return nil
}

func validateNonNegativeAmount(amountRaw string) error {
	amount, ok := new(big.Int).SetString(amountRaw, 10)
	if !ok || amount.Sign() < 0 {
		return fmt.Errorf("amount must be a non-negative integer raw token amount")
	}
	return nil
}

// ErrIdempotencyKeyReused means the same (endpoint, key) pair was seen
// before with different request parameters — the caller is either reusing a
// key across unrelated operations (a bug) or something is generating
// colliding keys; either way it's unsafe to guess which request was
// "right", so this fails loudly instead of silently applying one of them.
var ErrIdempotencyKeyReused = fmt.Errorf("idempotency key already used for a different request")

// checkIdempotency looks up (endpoint, key) inside tx. found=true means a
// prior attempt already completed and the caller should skip re-applying
// the mutation (fingerprint must match — see ErrIdempotencyKeyReused).
// It is only used by claimIdempotency; mutations call claimIdempotency before
// they change balances, so the key row and the balance change commit or roll
// back together.
func checkIdempotency(ctx context.Context, tx pgx.Tx, endpoint, key, fingerprint string) (found bool, err error) {
	if key == "" {
		return false, nil
	}
	var priorFingerprint string
	err = tx.QueryRow(ctx, `SELECT request FROM internal_idempotency_keys WHERE endpoint = $1 AND key = $2`, endpoint, key).Scan(&priorFingerprint)
	if err == nil {
		if priorFingerprint != fingerprint {
			return false, ErrIdempotencyKeyReused
		}
		return true, nil
	}
	if err == pgx.ErrNoRows {
		return false, nil
	}
	return false, err
}

// claimIdempotency atomically claims (endpoint, key) inside tx, before any
// mutation. It returns found=true when the key was already recorded with the
// same fingerprint (replay: the caller must skip the mutation), an error when
// the recorded fingerprint differs (ErrIdempotencyKeyReused), and found=false
// when this tx now owns the key and must apply the mutation. The insert uses
// ON CONFLICT DO NOTHING: a concurrent tx holding the same key blocks until it
// commits or rolls back, so duplicates cannot both claim it and the loser never
// sees a raw unique-violation. Callers must not call recordIdempotency
// afterwards, since the row is already written in this tx.
func claimIdempotency(ctx context.Context, tx pgx.Tx, endpoint, key, fingerprint string) (found bool, err error) {
	if key == "" {
		return false, nil
	}
	tag, err := tx.Exec(ctx, `INSERT INTO internal_idempotency_keys (endpoint, key, request) VALUES ($1, $2, $3) ON CONFLICT (endpoint, key) DO NOTHING`, endpoint, key, fingerprint)
	if err != nil {
		return false, err
	}
	if tag.RowsAffected() == 1 {
		return false, nil
	}
	found, err = checkIdempotency(ctx, tx, endpoint, key, fingerprint)
	if err != nil {
		return false, err
	}
	if !found {
		return false, fmt.Errorf("idempotency key %s/%s conflicted but no committed row was visible", endpoint, key)
	}
	return true, nil
}

func (r *LedgerRepo) lockUser(ctx context.Context, tx pgx.Tx, userID string) error {
	var exists int
	if err := tx.QueryRow(ctx, `SELECT 1 FROM users WHERE id = $1 FOR UPDATE`, userID).Scan(&exists); err != nil {
		if err == pgx.ErrNoRows {
			return fmt.Errorf("user %s not found", userID)
		}
		return err
	}
	return nil
}

// lockBalance ensures the account has a user_balances row and row-locks it for
// the caller's transaction. Every ledger mutation funnels through here, so this
// is the one place that has to guarantee the row exists.
//
// user_balances.user_id carries a foreign key to users(id) (currently named
// user_balances_reordered_user_id_fkey — the constraint kept its name from the
// table rebuild that reordered the asset columns). The balance INSERT below is
// an intentional create-on-demand, but it can only ever satisfy that FK when
// the users row already exists: otherwise Postgres raises SQLSTATE 23503 and
// the whole ledger call fails with an opaque
//
//	insert or update on table "user_balances" violates foreign key
//	constraint "user_balances_reordered_user_id_fkey"
//
// rather than anything actionable. That is exactly what happened to a
// market-maker desk: bots' mm.Service.Create/Deposit provision the desk wallet
// via /internal/user/ensure, but mm.Service.recreditDesk (called on every
// desk enable) reached release-locks first, so a desk whose users row was
// missing — after a DB restore/clear, or a cleanup pass — failed to start with
// the FK error above and no way to tell why.
//
// Provisioning the users row here, in the same transaction, makes the balance
// row always creatable and keeps the create-on-demand contract the rest of the
// ledger relies on. ON CONFLICT DO NOTHING makes it a no-op for the common
// case (a real, already-provisioned user), so this costs one extra statement
// on the first touch of an account and nothing thereafter. wallet_type is
// recorded as 'market-maker' only as an audit hint for an id the caller did
// not already know about; a pre-existing row is never modified.
// lockBalance ensures and row-locks userID's SPOT balance row — the
// general-purpose pool every market-agnostic caller in this file operates
// on. Trading-lock call sites that need a specific market's row use
// lockBalanceMarket directly instead.
func (r *LedgerRepo) lockBalance(ctx context.Context, tx pgx.Tx, userID string) error {
	return r.lockBalanceMarket(ctx, tx, userID, "SPOT")
}

// lockBalanceMarket is lockBalance's market-aware counterpart: ensures and
// row-locks userID's balance row for the given market_type specifically
// (SPOT/FUTURES/OPTIONS), creating it on first touch exactly like
// lockBalance already does for SPOT. market must already be normalized
// (normalizeMarket) by the caller.
func (r *LedgerRepo) lockBalanceMarket(ctx context.Context, tx pgx.Tx, userID, market string) error {
	if err := ensureUsersForTx(ctx, tx, []string{userID}); err != nil {
		return fmt.Errorf("ensure user %s: %w", userID, err)
	}
	if _, err := tx.Exec(ctx, `
		INSERT INTO user_balances (user_id, market_type)
		VALUES ($1, $2)
		ON CONFLICT (user_id, market_type) DO NOTHING`, userID, market); err != nil {
		return err
	}
	var exists int
	return tx.QueryRow(ctx,
		`SELECT 1 FROM user_balances WHERE user_id = $1 AND market_type = $2 FOR UPDATE`,
		userID, market,
	).Scan(&exists)
}

// ensureUsersForTx provisions a users row for each id in a single statement, so
// a following user_balances INSERT cannot fail its foreign key to users(id).
// It is the batched counterpart to the provisioning inside lockBalance, for the
// multi-account paths (spot settlement, swaps) that lock both sides at once.
func ensureUsersForTx(ctx context.Context, tx pgx.Tx, userIDs []string) error {
	if len(userIDs) == 0 {
		return nil
	}
	_, err := tx.Exec(ctx, `
		INSERT INTO users (id, wallet_address, wallet_type)
		SELECT id, id, 'market-maker' FROM unnest($1::text[]) AS id
		ON CONFLICT (id) DO NOTHING`, userIDs)
	return err
}

// lockBalances row-locks every id's SPOT balance row — spot settlement
// (the only caller) always operates on the SPOT pool, matching the
// matching-engine's own SettleSpot wiring, which never carries a market
// parameter because spot trades are definitionally SPOT.
func (r *LedgerRepo) lockBalances(ctx context.Context, tx pgx.Tx, userIDs []string) error {
	return r.lockBalancesMarket(ctx, tx, userIDs, "SPOT")
}

// lockBalancesMarket is lockBalances' market-aware counterpart. market must
// already be normalized by the caller.
func (r *LedgerRepo) lockBalancesMarket(ctx context.Context, tx pgx.Tx, userIDs []string, market string) error {
	// Same FK hazard as lockBalance: the user_balances rows below can only be
	// auto-created once each id has a users row, and buyer/seller/sender/
	// recipient desks are exactly the synthetic ids that may not.
	if err := ensureUsersForTx(ctx, tx, userIDs); err != nil {
		return err
	}
	// One statement for every user_id instead of a per-user round trip — see
	// PERFORMANCE-CODE-REVIEW-FINDINGS.md item #7. unnest($1) expands the
	// text[] param into one row per user_id, so this is exactly equivalent
	// to the old loop's N separate "INSERT ... VALUES ($1) ON CONFLICT DO
	// NOTHING" statements, just issued as a single round trip to Postgres.
	if _, err := tx.Exec(ctx, `
		INSERT INTO user_balances (user_id, market_type)
		SELECT unnest($1::text[]), $2
		ON CONFLICT (user_id, market_type) DO NOTHING`, userIDs, market); err != nil {
		return err
	}
	rows, err := tx.Query(ctx, `
		SELECT user_id FROM user_balances
		WHERE user_id = ANY($1) AND market_type = $2
		ORDER BY user_id
		FOR UPDATE`, userIDs, market)
	if err != nil {
		return err
	}
	defer rows.Close()
	count := 0
	for rows.Next() {
		count++
	}
	if err := rows.Err(); err != nil {
		return err
	}
	if count != len(userIDs) {
		return fmt.Errorf("could not lock all user balance records")
	}
	return nil
}

func (r *LedgerRepo) creditBalanceTx(ctx context.Context, tx pgx.Tx, userID, asset, amountRaw string) error {
	return r.creditBalanceMarketTx(ctx, tx, userID, "SPOT", asset, amountRaw)
}

// creditBalanceMarketTx is creditBalanceTx against an explicit market pool —
// used by InternalCreditBalance for a Futures position-close credit, which
// is not a SPOT-default case like a deposit or swap.
func (r *LedgerRepo) creditBalanceMarketTx(ctx context.Context, tx pgx.Tx, userID, market, asset, amountRaw string) error {
	_, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	if err := validatePositiveAmount(amountRaw); err != nil {
		return err
	}
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	_, err = tx.Exec(ctx, `UPDATE user_balances SET `+column+` = `+column+` + $2::numeric, updated_at = now() WHERE user_id = $1 AND market_type = $3`, userID, amountRaw, market)
	return err
}

func (r *LedgerRepo) debitBalanceTx(ctx context.Context, tx pgx.Tx, userID, asset, amountRaw string) error {
	return r.debitBalanceMarketTx(ctx, tx, userID, "SPOT", asset, amountRaw)
}

// debitBalanceMarketTx is debitBalanceTx against an explicit market pool —
// used by InternalCreditBalance for a Futures position-close net-loss debit.
func (r *LedgerRepo) debitBalanceMarketTx(ctx context.Context, tx pgx.Tx, userID, market, asset, amountRaw string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	if err := validatePositiveAmount(amountRaw); err != nil {
		return err
	}
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	commandTag, err := tx.Exec(ctx, `UPDATE user_balances SET `+column+` = `+column+` - $2::numeric, updated_at = now() WHERE user_id = $1 AND market_type = $3 AND `+column+` >= $2::numeric`, userID, amountRaw, market)
	if err != nil {
		return err
	}
	if commandTag.RowsAffected() == 0 {
		return fmt.Errorf("insufficient %s balance", normalized)
	}
	return nil
}
func (r *LedgerRepo) pendingWithdrawalHoldTx(ctx context.Context, tx pgx.Tx, userID, normalizedToken string) (*big.Int, error) {
	var holdRaw string
	err := tx.QueryRow(ctx, `
		SELECT COALESCE(SUM(amount), 0)::text
		FROM ledger_entries
		WHERE user_id = $1
		  AND token = $2
		  AND kind = $3
		  AND status IN ($4, $5)`,
		userID,
		normalizedToken,
		models.LedgerKindWithdrawalRequest,
		models.LedgerStatusPending,
		models.LedgerStatusProcessing,
	).Scan(&holdRaw)
	if err != nil {
		return nil, err
	}
	hold, ok := new(big.Int).SetString(holdRaw, 10)
	if !ok {
		return nil, fmt.Errorf("invalid pending withdrawal amount %q", holdRaw)
	}
	return hold, nil
}

// LockBalance reserves amountRaw of asset for userID in the SPOT pool.
// Deprecated for engine-driven trading locks in favor of LockBalanceMarket —
// kept as the SPOT-only convenience wrapper most non-trading callers want.
func (r *LedgerRepo) LockBalance(ctx context.Context, userID, asset, amountRaw string) error {
	return r.LockBalanceMarket(ctx, userID, "SPOT", asset, amountRaw)
}

// LockBalanceMarket reserves amountRaw of asset for userID in the given
// market's pool (SPOT/FUTURES/OPTIONS) — the durable counterpart to the
// matching-engine's risk.Ledger.Reserve for that same market. The pending-
// withdrawal-hold guard only applies when market is SPOT: withdrawals only
// ever debit the SPOT pool (see InsertWithdrawalRequest/MarkWithdrawalConfirmed),
// so a pending withdrawal has no bearing on how much a user can lock in a
// different market's pool — those are now genuinely separate funds.
func (r *LedgerRepo) LockBalanceMarket(ctx context.Context, userID, market, asset, amountRaw string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	if err := validatePositiveAmount(amountRaw); err != nil {
		return err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	// The pending-withdrawal hold used to be read in its own round trip
	// (pendingWithdrawalHoldTx) and then substituted into this UPDATE as a
	// literal parameter. Folded into a scalar subquery instead: same value,
	// computed by Postgres inline, one fewer statement in this transaction.
	// Semantics are unchanged -- COALESCE(SUM(...), 0) is exactly what
	// pendingWithdrawalHoldTx returned. Gated to market='SPOT' per this
	// function's doc comment above.
	commandTag, err := tx.Exec(ctx,
		`UPDATE user_balances SET `+lockedColumn+` = `+lockedColumn+` + $2::numeric, updated_at = now()
		 WHERE user_id = $1 AND market_type = $7 AND `+column+` - `+lockedColumn+` - (
			SELECT CASE WHEN $7 = 'SPOT' THEN COALESCE(SUM(amount), 0) ELSE 0 END FROM ledger_entries
			WHERE user_id = $1 AND token = $3 AND kind = $4 AND status IN ($5, $6)
		 ) >= $2::numeric`,
		userID, amountRaw, normalized, models.LedgerKindWithdrawalRequest,
		models.LedgerStatusPending, models.LedgerStatusProcessing, market)
	if err != nil {
		return err
	}
	if commandTag.RowsAffected() == 0 {
		return fmt.Errorf("insufficient %s balance to lock", normalized)
	}
	return tx.Commit(ctx)
}

// LockBalanceIdempotent mirrors CreditBalanceIdempotent for LockBalance (see
// its doc comment for the guard semantics).
func (r *LedgerRepo) LockBalanceIdempotent(ctx context.Context, userID, asset, amountRaw, idempotencyKey string) error {
	return r.LockBalanceMarketIdempotent(ctx, userID, "SPOT", asset, amountRaw, idempotencyKey)
}

// LockBalanceMarketIdempotent is LockBalanceMarket guarded by idempotencyKey
// — see LockBalanceIdempotent's doc comment for the dedup semantics.
func (r *LedgerRepo) LockBalanceMarketIdempotent(ctx context.Context, userID, market, asset, amountRaw, idempotencyKey string) error {
	return r.lockBalanceMarketIdempotent(ctx, userID, market, asset, amountRaw, idempotencyKey, "")
}

// LockSpotFOKReservation proves ownership in the same transaction as the
// wallet lock. Its order identifier is also the acquisition's retry key.
func (r *LedgerRepo) LockSpotFOKReservation(ctx context.Context, userID, market, asset, amountRaw, orderID string) error {
	if strings.TrimSpace(orderID) == "" || market != "SPOT" {
		return errors.New("Spot FOK reservation requires a Spot wallet and an order ID")
	}
	return r.lockBalanceMarketIdempotent(ctx, userID, market, asset, amountRaw, orderID, orderID)
}

const balanceLockEndpoint = "/internal/balance/lock"

// walletLockFingerprint is the on-disk idempotency format for wallet locks.
// Keep the caller's asset and amount spelling for historical receipts.
func walletLockFingerprint(userID, market, asset, amountRaw string) string {
	return fmt.Sprintf("lock:%s:%s:%s:%s", userID, market, asset, amountRaw)
}

func (r *LedgerRepo) lockBalanceMarketIdempotent(ctx context.Context, userID, market, asset, amountRaw, idempotencyKey, spotFOKOrderID string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	if err := validatePositiveAmount(amountRaw); err != nil {
		return err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	fingerprint := walletLockFingerprint(userID, market, asset, amountRaw)
	endpoint := balanceLockEndpoint
	if spotFOKOrderID != "" {
		endpoint = "/internal/balance/spot-fok-lock"
	}
	found, err := claimIdempotency(ctx, tx, endpoint, idempotencyKey, fingerprint)
	if err != nil {
		return err
	}
	if found {
		return tx.Commit(ctx)
	}
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	commandTag, err := tx.Exec(ctx,
		`UPDATE user_balances SET `+lockedColumn+` = `+lockedColumn+` + $2::numeric, updated_at = now()
		 WHERE user_id = $1 AND market_type = $7 AND `+column+` - `+lockedColumn+` - (
			SELECT CASE WHEN $7 = 'SPOT' THEN COALESCE(SUM(amount), 0) ELSE 0 END FROM ledger_entries
			WHERE user_id = $1 AND token = $3 AND kind = $4 AND status IN ($5, $6)
		 ) >= $2::numeric`,
		userID, amountRaw, normalized, models.LedgerKindWithdrawalRequest,
		models.LedgerStatusPending, models.LedgerStatusProcessing, market)
	if err != nil {
		return err
	}
	if commandTag.RowsAffected() == 0 {
		return fmt.Errorf("insufficient %s balance to lock", normalized)
	}
	if spotFOKOrderID != "" {
		if _, err := tx.Exec(ctx, `INSERT INTO spot_fok_reservations
			(order_id, user_id, market_type, asset, remaining)
			VALUES ($1, $2, $3, $4, $5::numeric)`, spotFOKOrderID, userID, market, normalized, amountRaw); err != nil {
			return err
		}
	}
	return tx.Commit(ctx)
}

// UnlockBalance releases a previously locked amountRaw of asset for userID
// in the SPOT pool. See LockBalance's doc comment — kept as the SPOT-only
// convenience wrapper; engine-driven trading unlocks use UnlockBalanceMarket.
func (r *LedgerRepo) UnlockBalance(ctx context.Context, userID, asset, amountRaw string) error {
	return r.UnlockBalanceMarket(ctx, userID, "SPOT", asset, amountRaw)
}

// UnlockBalanceMarket releases a previously locked amountRaw of asset for
// userID in the given market's pool, e.g. on order cancel/rejection. Floors
// at zero locked, mirroring the matching-engine's in-memory
// risk.Ledger.Release semantics for that same market.
func (r *LedgerRepo) UnlockBalanceMarket(ctx context.Context, userID, market, asset, amountRaw string) error {
	normalized, _, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	if err := validatePositiveAmount(amountRaw); err != nil {
		return err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx,
		`UPDATE user_balances SET `+lockedColumn+` = GREATEST(0, `+lockedColumn+` - $2::numeric), updated_at = now()
		 WHERE user_id = $1 AND market_type = $3`,
		userID, amountRaw, market); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// UnlockBalanceIdempotent mirrors CreditBalanceIdempotent for UnlockBalance
// (see its doc comment for the guard semantics).
func (r *LedgerRepo) UnlockBalanceIdempotent(ctx context.Context, userID, asset, amountRaw, idempotencyKey string) error {
	return r.UnlockBalanceMarketIdempotent(ctx, userID, "SPOT", asset, amountRaw, idempotencyKey)
}

// UnlockBalanceMarketIdempotent is UnlockBalanceMarket guarded by
// idempotencyKey — see LockBalanceIdempotent's doc comment for the dedup
// semantics.
func (r *LedgerRepo) UnlockBalanceMarketIdempotent(ctx context.Context, userID, market, asset, amountRaw, idempotencyKey string) error {
	normalized, _, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	if err := validatePositiveAmount(amountRaw); err != nil {
		return err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	fingerprint := fmt.Sprintf("unlock:%s:%s:%s:%s", userID, market, asset, amountRaw)
	found, err := claimIdempotency(ctx, tx, "/internal/balance/unlock", idempotencyKey, fingerprint)
	if err != nil {
		return err
	}
	if found {
		return tx.Commit(ctx)
	}
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx,
		`UPDATE user_balances SET `+lockedColumn+` = GREATEST(0, `+lockedColumn+` - $2::numeric), updated_at = now()
		 WHERE user_id = $1 AND market_type = $3`,
		userID, amountRaw, market); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// ReplaceLocksFor atomically replaces the trading holds for a dedicated
// market-maker wallet. targets are raw integer amounts keyed by asset. It is
// deliberately an absolute replacement rather than unlock-then-lock, so a
// quote refresh cannot temporarily expose an unfunded or over-locked state.
func (r *LedgerRepo) ReplaceLocksFor(ctx context.Context, userID string, targets map[string]string) error {
	return r.ReplaceLocksForMarket(ctx, userID, "SPOT", targets)
}

// ReplaceLocksForMarket is ReplaceLocksFor against an explicit market pool
// — see ReleaseLocksForMarket's doc comment for why a Futures/Options desk
// needs this: its ladder's locked-margin figure must be checked and set
// against that same pool's row, not SPOT's (confirmed bug: a Futures desk
// topped up via TransferBetweenPools/the engine's own ledger still failed
// every requote with "insufficient balance to lock" because this function
// kept checking the SPOT row, which the desk's Futures activity never
// touched).
func (r *LedgerRepo) ReplaceLocksForMarket(ctx context.Context, userID, market string, targets map[string]string) error {
	market, err := normalizeMarket(market)
	if err != nil {
		return err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	for asset, amountRaw := range targets {
		normalized, column, err := normalizeAsset(asset)
		if err != nil {
			return err
		}
		if err := validateNonNegativeAmount(amountRaw); err != nil {
			return err
		}
		pending := new(big.Int)
		if market == "SPOT" {
			pending, err = r.pendingWithdrawalHoldTx(ctx, tx, userID, normalized)
			if err != nil {
				return err
			}
		}
		lockedColumn := lockedColumns[normalized]
		ct, err := tx.Exec(ctx, `UPDATE user_balances SET `+lockedColumn+` = $2::numeric, updated_at = now()
			WHERE user_id = $1 AND market_type = $4 AND `+column+` - $2::numeric - $3::numeric >= 0`, userID, amountRaw, pending.String(), market)
		if err != nil {
			return err
		}
		if ct.RowsAffected() == 0 {
			return fmt.Errorf("insufficient %s balance to lock", normalized)
		}
	}
	return tx.Commit(ctx)
}

// ReleaseLocksFor clears all trading locks for one internal desk wallet and
// asset in the SPOT pool, after the matching engine has restarted and
// discarded its in-memory orders. It preserves the wallet's balance.
// Deprecated for a Futures/Options desk (see ReleaseLocksForMarket) — kept
// as the SPOT-only wrapper most callers (a Spot desk, or the base leg of
// any desk, which is always SPOT-only regardless of the desk's own market
// — see legAsset in bots' mm/service.go) still want.
func (r *LedgerRepo) ReleaseLocksFor(ctx context.Context, userID, asset string) error {
	return r.ReleaseLocksForMarket(ctx, userID, "SPOT", asset)
}

// ReleaseLocksForMarket is ReleaseLocksFor against an explicit market pool.
// A desk wallet (mm:<base>:<market> account id) gets isolation from every
// OTHER desk via its own distinct userID, but a Futures/Options desk's own
// quote-leg balance still has to live under market_type='FUTURES'/'OPTIONS'
// in this same row-per-(user,market) schema — the engine's live risk ledger
// checks that pool specifically, and this table is its durable mirror
// (confirmed bug: a desk funded via the SPOT-only path here had its
// deposited collateral land in Postgres SPOT while every order it placed
// reserved against the engine's FUTURES pool, leaving FUTURES's balance
// permanently at 0 and every requote rejected "insufficient balance").
func (r *LedgerRepo) ReleaseLocksForMarket(ctx context.Context, userID, market, asset string) error {
	normalized, _, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `UPDATE user_balances SET `+lockedColumn+` = 0, updated_at = now() WHERE user_id = $1 AND market_type = $2`, userID, market); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// ResetBalanceFor clears a desk wallet's SPOT balance and trading locks for
// one asset. Deprecated for a Futures/Options desk — see
// ResetBalanceForMarket.
func (r *LedgerRepo) ResetBalanceFor(ctx context.Context, userID, asset string) error {
	return r.ResetBalanceForMarket(ctx, userID, "SPOT", asset)
}

// ResetBalanceForMarket is ResetBalanceFor against an explicit market pool
// — see ReleaseLocksForMarket's doc comment for why a Futures/Options desk
// needs this. Used only when deleting/reclaiming an internal desk wallet.
func (r *LedgerRepo) ResetBalanceForMarket(ctx context.Context, userID, market, asset string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `UPDATE user_balances SET `+column+` = 0, `+lockedColumn+` = 0, updated_at = now() WHERE user_id = $1 AND market_type = $2`, userID, market); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// SyncBalanceFor makes an internal desk wallet's durable SPOT balance match
// its authoritative desk allocation and clears trading locks. Deprecated
// for a Futures/Options desk — see SyncBalanceForMarket. Used only during
// matching-engine restart recovery, after the engine has discarded all
// in-memory orders and positions for that desk.
func (r *LedgerRepo) SyncBalanceFor(ctx context.Context, userID, asset, amountRaw string) error {
	return r.SyncBalanceForMarket(ctx, userID, "SPOT", asset, amountRaw)
}

// SyncBalanceForMarket is SyncBalanceFor against an explicit market pool —
// see ReleaseLocksForMarket's doc comment for why a Futures/Options desk
// needs this.
func (r *LedgerRepo) SyncBalanceForMarket(ctx context.Context, userID, market, asset, amountRaw string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	if err := validateNonNegativeAmount(amountRaw); err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `UPDATE user_balances SET `+column+` = $2::numeric, `+lockedColumn+` = 0, updated_at = now() WHERE user_id = $1 AND market_type = $3`, userID, amountRaw, market); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// SettleLockedDebit converts a previously locked hold into a real debit, e.g. when an
// order fills: both balance and locked amount are reduced together in one
// transaction, in the SPOT pool. Engine-driven trading settlement uses
// SettleLockedDebitMarket; this SPOT-only wrapper remains for non-trading
// callers.
func (r *LedgerRepo) SettleLockedDebit(ctx context.Context, userID, asset, amountRaw string) error {
	return r.SettleLockedDebitMarket(ctx, userID, "SPOT", asset, amountRaw)
}

// SettleLockedDebitMarket converts a previously locked hold into a real
// debit within the given market's pool, e.g. when an order fills — the
// durable counterpart to the matching-engine's risk.Ledger.Debit for that
// same market.
func (r *LedgerRepo) SettleLockedDebitMarket(ctx context.Context, userID, market, asset, amountRaw string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	if err := validatePositiveAmount(amountRaw); err != nil {
		return err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	commandTag, err := tx.Exec(ctx,
		`UPDATE user_balances
		 SET `+column+` = `+column+` - $2::numeric,
		     `+lockedColumn+` = GREATEST(0, `+lockedColumn+` - $2::numeric),
		     updated_at = now()
		 WHERE user_id = $1 AND market_type = $3 AND `+column+` >= $2::numeric`,
		userID, amountRaw, market)
	if err != nil {
		return err
	}
	if commandTag.RowsAffected() == 0 {
		return fmt.Errorf("insufficient %s balance to settle", normalized)
	}
	return tx.Commit(ctx)
}

// SettleLockedDebitIdempotent mirrors CreditBalanceIdempotent for
// SettleLockedDebit (see its doc comment for the guard semantics). Added
// alongside matching-engine's M3 durable-outbox fix: a Settle call that gets
// replayed by that outbox after an earlier attempt's response was lost must
// be safe to resend, same as Credit/SettleFee/Lock/Unlock already are.
func (r *LedgerRepo) SettleLockedDebitIdempotent(ctx context.Context, userID, asset, amountRaw, idempotencyKey string) error {
	return r.SettleLockedDebitMarketIdempotent(ctx, userID, "SPOT", asset, amountRaw, idempotencyKey)
}

// SettleLockedDebitMarketIdempotent is SettleLockedDebitMarket guarded by
// idempotencyKey — see LockBalanceIdempotent's doc comment for the dedup
// semantics.
func (r *LedgerRepo) SettleLockedDebitMarketIdempotent(ctx context.Context, userID, market, asset, amountRaw, idempotencyKey string) error {
	normalized, column, err := normalizeAsset(asset)
	if err != nil {
		return err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return err
	}
	lockedColumn := lockedColumns[normalized]
	if err := validatePositiveAmount(amountRaw); err != nil {
		return err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	fingerprint := fmt.Sprintf("settle:%s:%s:%s:%s", userID, market, asset, amountRaw)
	found, err := claimIdempotency(ctx, tx, "/internal/balance/settle", idempotencyKey, fingerprint)
	if err != nil {
		return err
	}
	if found {
		return tx.Commit(ctx)
	}
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return err
	}
	commandTag, err := tx.Exec(ctx,
		`UPDATE user_balances
		 SET `+column+` = `+column+` - $2::numeric,
		     `+lockedColumn+` = GREATEST(0, `+lockedColumn+` - $2::numeric),
		     updated_at = now()
		 WHERE user_id = $1 AND market_type = $3 AND `+column+` >= $2::numeric`,
		userID, amountRaw, market)
	if err != nil {
		return err
	}
	if commandTag.RowsAffected() == 0 {
		return fmt.Errorf("insufficient %s balance to settle", normalized)
	}
	return tx.Commit(ctx)
}

// SettleSpotTrade completes both legs of a spot fill in one database
// transaction. The buyer's quote and seller's base were already reserved by
// the matching engine; this method consumes those reservations and credits the
// received assets atomically, so a timeout cannot leave a trade half-persisted.
func (r *LedgerRepo) SettleSpotTrade(ctx context.Context, buyerID, sellerID, base, quote, baseQtyRaw, buyerQuoteRaw, sellerQuoteRaw string) error {
	return r.SettleSpotTradeIdempotent(ctx, buyerID, sellerID, base, quote, baseQtyRaw, buyerQuoteRaw, sellerQuoteRaw, "")
}

// SettleSpotTradeIdempotent is SettleSpotTrade guarded by idempotencyKey. The
// dedup row is checked and recorded in the same transaction as the balance
// change, so a retry with the same key and identical legs is a no-op, and a
// retry with the same key but different legs fails with ErrIdempotencyKeyReused.
// An empty key behaves exactly like SettleSpotTrade.
func (r *LedgerRepo) SettleSpotTradeIdempotent(ctx context.Context, buyerID, sellerID, base, quote, baseQtyRaw, buyerQuoteRaw, sellerQuoteRaw, idempotencyKey string) error {
	if buyerID == sellerID {
		return fmt.Errorf("spot trade buyer and seller must differ")
	}
	if err := validatePositiveAmount(baseQtyRaw); err != nil {
		return err
	}
	if err := validatePositiveAmount(buyerQuoteRaw); err != nil {
		return err
	}
	if err := validatePositiveAmount(sellerQuoteRaw); err != nil {
		return err
	}
	baseName, baseColumn, err := normalizeAsset(base)
	if err != nil {
		return err
	}
	quoteName, quoteColumn, err := normalizeAsset(quote)
	if err != nil {
		return err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	fingerprint := fmt.Sprintf("spot:%s:%s:%s:%s:%s:%s:%s", buyerID, sellerID, base, quote, baseQtyRaw, buyerQuoteRaw, sellerQuoteRaw)
	// Claim the key before locking or changing any balance. A concurrent
	// duplicate blocks inside claimIdempotency until this attempt commits,
	// then replays or conflicts. Balance locks are taken only by the owner.
	found, err := claimIdempotency(ctx, tx, spotSettleEndpoint, idempotencyKey, fingerprint)
	if err != nil {
		return err
	}
	if found {
		return tx.Commit(ctx)
	}
	if err := r.lockBalances(ctx, tx, []string{buyerID, sellerID}); err != nil {
		return err
	}
	baseLocked := lockedColumns[baseName]
	quoteLocked := lockedColumns[quoteName]
	// Each side used to take two separate UPDATEs (debit-locked, then a
	// later credit) — four statements total for one trade. Base and quote
	// are always different columns for a spot pair, so each side's debit and
	// credit can be folded into a single UPDATE with two independent SET
	// clauses instead: same rows touched, same values written, same
	// insufficient-funds gating (the debit side's >= checks still gate the
	// whole statement, exactly as before), just two round trips instead of
	// four inside this transaction.
	buyerTag, err := tx.Exec(ctx,
		`UPDATE user_balances SET `+quoteColumn+`=`+quoteColumn+`-$2::numeric, `+quoteLocked+`=`+quoteLocked+`-$2::numeric, `+baseColumn+`=`+baseColumn+`+$3::numeric, updated_at=now()
		 WHERE user_id=$1 AND market_type='SPOT' AND `+quoteColumn+` >= $2::numeric AND `+quoteLocked+` >= $2::numeric`,
		buyerID, buyerQuoteRaw, baseQtyRaw)
	if err != nil {
		return err
	}
	if buyerTag.RowsAffected() != 1 {
		return fmt.Errorf("insufficient locked %s for buyer", quoteName)
	}
	sellerTag, err := tx.Exec(ctx,
		`UPDATE user_balances SET `+baseColumn+`=`+baseColumn+`-$2::numeric, `+baseLocked+`=`+baseLocked+`-$2::numeric, `+quoteColumn+`=`+quoteColumn+`+$3::numeric, updated_at=now()
		 WHERE user_id=$1 AND market_type='SPOT' AND `+baseColumn+` >= $2::numeric AND `+baseLocked+` >= $2::numeric`,
		sellerID, baseQtyRaw, sellerQuoteRaw)
	if err != nil {
		return err
	}
	if sellerTag.RowsAffected() != 1 {
		return fmt.Errorf("insufficient locked %s for seller", baseName)
	}
	return tx.Commit(ctx)
}

// spotSettleEndpoint namespaces spot-settle keys in internal_idempotency_keys.
const spotSettleEndpoint = "/internal/balance/spot-settle"

func (r *LedgerRepo) CreditBalance(ctx context.Context, userID, asset, amountRaw string) error {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.creditBalanceTx(ctx, tx, userID, asset, amountRaw); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// CreditBalanceIdempotent is CreditBalance guarded by idempotencyKey: a
// retry with the same key and same (userID, asset, amountRaw) is a no-op
// that reports success without crediting again; a retry with the same key
// but different parameters fails with ErrIdempotencyKeyReused instead of
// guessing which request to honor. Pass idempotencyKey="" to skip the guard
// entirely (identical to CreditBalance).
func (r *LedgerRepo) CreditBalanceIdempotent(ctx context.Context, userID, asset, amountRaw, idempotencyKey string) error {
	return r.CreditBalanceMarketIdempotent(ctx, userID, "SPOT", asset, amountRaw, idempotencyKey)
}

// CreditBalanceMarketIdempotent is CreditBalanceIdempotent against an
// explicit market pool — used by InternalCreditBalance for a Futures
// position-close credit, which is driven by the engine's own market, not a
// SPOT-default money movement like a deposit or swap.
func (r *LedgerRepo) CreditBalanceMarketIdempotent(ctx context.Context, userID, market, asset, amountRaw, idempotencyKey string) error {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	fingerprint := fmt.Sprintf("credit:%s:%s:%s:%s", userID, market, asset, amountRaw)
	found, err := claimIdempotency(ctx, tx, "/internal/balance/credit", idempotencyKey, fingerprint)
	if err != nil {
		return err
	}
	if found {
		return tx.Commit(ctx)
	}
	if err := r.creditBalanceMarketTx(ctx, tx, userID, market, asset, amountRaw); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

func (r *LedgerRepo) DebitBalance(ctx context.Context, userID, asset, amountRaw string) error {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.debitBalanceTx(ctx, tx, userID, asset, amountRaw); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// DebitBalanceIdempotent mirrors CreditBalanceIdempotent for debits (see its
// doc comment); used for InternalCreditBalance's negative-amount branch,
// which debits rather than credits.
func (r *LedgerRepo) DebitBalanceIdempotent(ctx context.Context, userID, asset, amountRaw, idempotencyKey string) error {
	return r.DebitBalanceMarketIdempotent(ctx, userID, "SPOT", asset, amountRaw, idempotencyKey)
}

// DebitBalanceMarketIdempotent is DebitBalanceIdempotent against an explicit
// market pool — used by InternalCreditBalance for a Futures position-close
// net-loss debit.
func (r *LedgerRepo) DebitBalanceMarketIdempotent(ctx context.Context, userID, market, asset, amountRaw, idempotencyKey string) error {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	fingerprint := fmt.Sprintf("debit:%s:%s:%s:%s", userID, market, asset, amountRaw)
	found, err := claimIdempotency(ctx, tx, "/internal/balance/credit", idempotencyKey, fingerprint)
	if err != nil {
		return err
	}
	if found {
		return tx.Commit(ctx)
	}
	if err := r.debitBalanceMarketTx(ctx, tx, userID, market, asset, amountRaw); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

func (r *LedgerRepo) TransferBalance(ctx context.Context, senderID, recipientID, asset, amountRaw string) error {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if senderID == recipientID {
		return fmt.Errorf("sender and recipient must be different users")
	}
	ids := []string{senderID, recipientID}
	if strings.Compare(ids[0], ids[1]) > 0 {
		ids[0], ids[1] = ids[1], ids[0]
	}
	for _, id := range ids {
		if err := r.lockUser(ctx, tx, id); err != nil {
			return err
		}
	}
	if err := r.lockBalances(ctx, tx, ids); err != nil {
		return err
	}
	if err := r.debitBalanceTx(ctx, tx, senderID, asset, amountRaw); err != nil {
		return err
	}
	if err := r.creditBalanceTx(ctx, tx, recipientID, asset, amountRaw); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// SwapBalance moves sourceAmountRaw of sourceAsset out of userID's balance
// and credits destinationAmountRaw of destinationAsset in, atomically. When
// one side of the swap is BI2XUSD and the other is USDT/USDC, this also
// applies the swappable/reserve pool bookkeeping (see swappool.go) inside
// the SAME transaction, so a swap's user-balance movement and its
// platform-wide pool effect always commit or roll back together:
//   - USDT/USDC -> BI2XUSD: splits sourceAmountRaw 60/40 into that asset's
//     swappable/reserve pool (CreditSwapPoolSplit).
//   - BI2XUSD -> USDT/USDC: caps the payout against that asset's swappable
//     pool (DebitSwapPoolCapped, using destinationAmountRaw — the NET
//     amount the user actually receives, matching what the pool needs to
//     cover). If the pool can't cover it, this returns ErrSwapPoolInsufficient
//     and the entire transaction rolls back, including the user-side
//     debit/credit above — the caller never sees a partially-applied swap.
func (r *LedgerRepo) SwapBalance(ctx context.Context, userID, sourceAsset, sourceAmountRaw, destinationAsset, destinationAmountRaw string) error {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.debitBalanceTx(ctx, tx, userID, sourceAsset, sourceAmountRaw); err != nil {
		return err
	}
	if err := r.creditBalanceTx(ctx, tx, userID, destinationAsset, destinationAmountRaw); err != nil {
		return err
	}
	if destinationAsset == "BI2XUSD" && swapPoolAssets[sourceAsset] {
		if err := r.CreditSwapPoolSplit(ctx, tx, sourceAsset, sourceAmountRaw, userID); err != nil {
			return err
		}
	} else if sourceAsset == "BI2XUSD" && swapPoolAssets[destinationAsset] {
		if err := r.DebitSwapPoolCapped(ctx, tx, destinationAsset, destinationAmountRaw, userID); err != nil {
			return err
		}
	}
	return tx.Commit(ctx)
}

// InsertDeposit records a confirmed on-chain deposit and credits the user's
// balance in creditToken at 1:1. The listener passes the same token for both
// values so USDC/USDT deposits remain in the deposited asset until an explicit
// user-initiated swap.
func (r *LedgerRepo) InsertDeposit(ctx context.Context, userID, walletAddress, token, creditToken, amountRaw, txHash string) (bool, error) {
	normalizedToken, _, err := normalizeAsset(token)
	if err != nil {
		return false, err
	}
	normalizedCreditToken, _, err := normalizeAsset(creditToken)
	if err != nil {
		return false, err
	}
	if err := validatePositiveAmount(amountRaw); err != nil {
		return false, err
	}

	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return false, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	commandTag, err := tx.Exec(ctx,
		`INSERT INTO ledger_entries (user_id, wallet_address, kind, token, amount, tx_hash, status)
		 VALUES ($1, $2, $3, $4, $5, $6, $7)
		 ON CONFLICT (tx_hash) WHERE tx_hash IS NOT NULL DO NOTHING`,
		userID, strings.ToLower(walletAddress), models.LedgerKindDeposit, normalizedToken, amountRaw, txHash, models.LedgerStatusConfirmed,
	)
	if err != nil {
		return false, err
	}
	if commandTag.RowsAffected() > 0 {
		if err := r.creditBalanceTx(ctx, tx, userID, normalizedCreditToken, amountRaw); err != nil {
			return false, err
		}
	}
	if err := tx.Commit(ctx); err != nil {
		return false, err
	}
	return commandTag.RowsAffected() > 0, nil
}

// InsertWithdrawalRequest records a withdrawal request and reserves the amount by
// counting pending/processing requests against available balance.
func (r *LedgerRepo) InsertWithdrawalRequest(ctx context.Context, userID, walletAddress, token, amountRaw string) (string, error) {
	normalizedToken, column, err := normalizeAsset(token)
	if err != nil {
		return "", err
	}
	lockedColumn := lockedColumns[normalizedToken]
	if err := validatePositiveAmount(amountRaw); err != nil {
		return "", err
	}

	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if err := r.lockBalance(ctx, tx, userID); err != nil {
		return "", err
	}
	pendingHold, err := r.pendingWithdrawalHoldTx(ctx, tx, userID, normalizedToken)
	if err != nil {
		return "", err
	}

	var balanceRaw, lockedRaw string
	if err := tx.QueryRow(ctx, `SELECT `+column+`::text, `+lockedColumn+`::text FROM user_balances WHERE user_id = $1 AND market_type = 'SPOT'`, userID).Scan(&balanceRaw, &lockedRaw); err != nil {
		return "", err
	}
	balance, ok := new(big.Int).SetString(balanceRaw, 10)
	if !ok {
		return "", fmt.Errorf("invalid balance value %q", balanceRaw)
	}
	locked, ok := new(big.Int).SetString(lockedRaw, 10)
	if !ok {
		return "", fmt.Errorf("invalid locked value %q", lockedRaw)
	}
	amount, ok := new(big.Int).SetString(amountRaw, 10)
	if !ok {
		return "", fmt.Errorf("invalid amount value %q", amountRaw)
	}
	available := new(big.Int).Sub(balance, locked)
	available.Sub(available, pendingHold)
	if available.Cmp(amount) < 0 {
		return "", fmt.Errorf("insufficient %s available balance", normalizedToken)
	}

	var id string
	if err := tx.QueryRow(ctx,
		`INSERT INTO ledger_entries (user_id, wallet_address, kind, token, amount, status)
		 VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
		userID, strings.ToLower(walletAddress), models.LedgerKindWithdrawalRequest, normalizedToken, amountRaw, models.LedgerStatusPending,
	).Scan(&id); err != nil {
		return "", err
	}
	return id, tx.Commit(ctx)
}

// MarkWithdrawalProcessing atomically claims a withdrawal request for
// payout, from either "pending" (the normal first attempt) or "processing"
// (a retry — see AdminRecoverWithdrawal and the withdrawal watchdog). Retry
// was previously impossible: this only accepted "pending", so a request
// already stuck in "processing" (the exact state /admin/withdraw-recover's
// "retry" action and the watchdog exist to fix) always failed at this very
// first step with "withdrawal request is not pending" — the manual recovery
// endpoint's own documented purpose ("recovers withdrawals stuck in
// processing") could never actually succeed. A terminal state (confirmed/
// failed) is still correctly rejected — this only widens which non-terminal
// state counts as claimable.
func (r *LedgerRepo) MarkWithdrawalProcessing(ctx context.Context, requestID string) (*models.LedgerEntry, error) {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var e models.LedgerEntry
	err = tx.QueryRow(ctx,
		`UPDATE ledger_entries
		 SET status = $2
		 WHERE id = $1 AND kind = $3 AND status IN ($4, $2)
		 RETURNING id, user_id, wallet_address, kind, token, amount::text, tx_hash, status, created_at`,
		requestID, models.LedgerStatusProcessing, models.LedgerKindWithdrawalRequest, models.LedgerStatusPending,
	).Scan(&e.ID, &e.UserID, &e.WalletAddress, &e.Kind, &e.Token, &e.Amount, &e.TxHash, &e.Status, &e.CreatedAt)
	if err == pgx.ErrNoRows {
		return nil, fmt.Errorf("withdrawal request is not pending or processing")
	}
	if err != nil {
		return nil, err
	}
	if err := r.lockBalance(ctx, tx, e.UserID); err != nil {
		return nil, err
	}
	return &e, tx.Commit(ctx)
}

// StuckProcessingWithdrawals returns withdrawal_request rows that have sat in
// "processing" since before olderThan — candidates for the watchdog to
// retry. A normal withdrawal completes in seconds (submit + wait-for-receipt
// + a couple of fast DB writes), so a row still processing minutes later
// means the server crashed or restarted mid-flight, or a downstream call
// (the chain RPC, the engine ledger sync) hung — exactly the gap that used
// to require an admin to notice and call /admin/withdraw-recover by hand.
func (r *LedgerRepo) StuckProcessingWithdrawals(ctx context.Context, olderThan time.Time) ([]models.LedgerEntry, error) {
	rows, err := r.pool.Query(ctx,
		`SELECT id, user_id, wallet_address, kind, token, amount::text, tx_hash, status, created_at
		 FROM ledger_entries
		 WHERE kind = $1 AND status = $2 AND created_at < $3
		 ORDER BY created_at ASC`,
		models.LedgerKindWithdrawalRequest, models.LedgerStatusProcessing, olderThan,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []models.LedgerEntry
	for rows.Next() {
		var e models.LedgerEntry
		if err := rows.Scan(&e.ID, &e.UserID, &e.WalletAddress, &e.Kind, &e.Token, &e.Amount, &e.TxHash, &e.Status, &e.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

// MarkWithdrawalConfirmed stores the successful payout hash on the original request row
// and debits the user's balance. One completed withdrawal remains one ledger row.
func (r *LedgerRepo) MarkWithdrawalConfirmed(ctx context.Context, requestID, txHash string) (*models.LedgerEntry, error) {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var e models.LedgerEntry
	err = tx.QueryRow(ctx,
		`SELECT id, user_id, wallet_address, kind, token, amount::text, tx_hash, status, created_at
		 FROM ledger_entries
		 WHERE id = $1 AND kind = $2 FOR UPDATE`,
		requestID, models.LedgerKindWithdrawalRequest,
	).Scan(&e.ID, &e.UserID, &e.WalletAddress, &e.Kind, &e.Token, &e.Amount, &e.TxHash, &e.Status, &e.CreatedAt)
	if err != nil {
		return nil, err
	}
	if e.Status != models.LedgerStatusProcessing {
		return nil, fmt.Errorf("withdrawal request is not processing")
	}

	if err := r.debitBalanceTx(ctx, tx, e.UserID, e.Token, e.Amount); err != nil {
		return nil, err
	}
	if err := tx.QueryRow(ctx,
		`UPDATE ledger_entries
		 SET status = $2, tx_hash = $3
		 WHERE id = $1
		 RETURNING id, user_id, wallet_address, kind, token, amount::text, tx_hash, status, created_at`,
		requestID, models.LedgerStatusConfirmed, txHash,
	).Scan(&e.ID, &e.UserID, &e.WalletAddress, &e.Kind, &e.Token, &e.Amount, &e.TxHash, &e.Status, &e.CreatedAt); err != nil {
		return nil, err
	}
	return &e, tx.Commit(ctx)
}
func (r *LedgerRepo) MarkWithdrawalFailed(ctx context.Context, requestID string) error {
	_, err := r.pool.Exec(ctx,
		`UPDATE ledger_entries SET status = $2 WHERE id = $1 AND kind = $3 AND status = $4`,
		requestID, models.LedgerStatusFailed, models.LedgerKindWithdrawalRequest, models.LedgerStatusProcessing,
	)
	return err
}

// PendingNonce is a withdrawal request's last-submitted, not-yet-confirmed
// on-chain transaction parameters — nil fields mean no transaction has been
// submitted for this request yet (or it already confirmed/failed and was
// cleared). Used to replace a stuck transaction at the SAME nonce with a
// higher fee, instead of re-deriving a fresh nonce that would skip over it
// (H4).
type PendingNonce struct {
	Nonce     uint64
	FeeCapWei string
	TipCapWei string
}

// SavePendingNonce records the nonce/fee actually used for requestID's
// on-chain submission, before waiting for it to be mined — so a crash or
// timeout during that wait still leaves a durable record of exactly what
// was sent, for ReplaceStuckTx to build on.
func (r *LedgerRepo) SavePendingNonce(ctx context.Context, requestID string, nonce uint64, feeCapWei, tipCapWei string) error {
	_, err := r.pool.Exec(ctx,
		`UPDATE ledger_entries SET pending_nonce = $2, pending_fee_cap_wei = $3::numeric, pending_tip_cap_wei = $4::numeric WHERE id = $1`,
		requestID, nonce, feeCapWei, tipCapWei,
	)
	return err
}

// PendingNonceFor returns requestID's last-saved pending nonce/fee, or nil if
// none is recorded.
func (r *LedgerRepo) PendingNonceFor(ctx context.Context, requestID string) (*PendingNonce, error) {
	var nonce *int64
	var feeCap, tipCap *string
	err := r.pool.QueryRow(ctx,
		`SELECT pending_nonce, pending_fee_cap_wei::text, pending_tip_cap_wei::text FROM ledger_entries WHERE id = $1`,
		requestID,
	).Scan(&nonce, &feeCap, &tipCap)
	if err != nil {
		return nil, err
	}
	if nonce == nil || feeCap == nil || tipCap == nil {
		return nil, nil
	}
	return &PendingNonce{Nonce: uint64(*nonce), FeeCapWei: *feeCap, TipCapWei: *tipCap}, nil
}

// ClearPendingNonce removes requestID's saved nonce/fee once its transaction
// has reached a terminal state (confirmed or permanently failed).
func (r *LedgerRepo) ClearPendingNonce(ctx context.Context, requestID string) error {
	_, err := r.pool.Exec(ctx,
		`UPDATE ledger_entries SET pending_nonce = NULL, pending_fee_cap_wei = NULL, pending_tip_cap_wei = NULL WHERE id = $1`,
		requestID,
	)
	return err
}

func (r *LedgerRepo) RejectWithdrawalRequest(ctx context.Context, requestID string) error {
	commandTag, err := r.pool.Exec(ctx,
		`UPDATE ledger_entries SET status = $2 WHERE id = $1 AND kind = $3 AND status = $4`,
		requestID, models.LedgerStatusRejected, models.LedgerKindWithdrawalRequest, models.LedgerStatusPending,
	)
	if err != nil {
		return err
	}
	if commandTag.RowsAffected() == 0 {
		return fmt.Errorf("withdrawal request is not pending")
	}
	return nil
}

// BalanceFor returns userID's current SPOT balance for token. The frontend
// wallet display reads only the SPOT pool for now (see
// Dex New Frontend/src/lib/useWallet.ts) — surfacing Futures/Options
// balances through this same API is Phase 6 (frontend unification) of
// ~/.claude/plans/wallet-separation.md, not yet implemented.
func (r *LedgerRepo) BalanceFor(ctx context.Context, userID, token string) (string, error) {
	_, column, err := normalizeAsset(token)
	if err != nil {
		return "0", err
	}
	var balance string
	err = r.pool.QueryRow(ctx, `SELECT `+column+`::text FROM user_balances WHERE user_id = $1 AND market_type = 'SPOT'`, userID).Scan(&balance)
	if err == pgx.ErrNoRows {
		return "0", nil
	}
	if err != nil {
		return "0", err
	}
	return balance, nil
}

// zeroBalanceMap is the default all-assets-zero map, shared by BalancesFor,
// LockedBalancesFor, and PendingWithdrawalHoldsFor so their zero-value
// results always list the same complete asset set as assetColumns.
func zeroBalanceMap() map[string]string {
	return map[string]string{"BTC": "0", "BI2X": "0", "BI2XUSD": "0", "USDC": "0", "USDT": "0"}
}

// BalancesFor returns userID's SPOT balances per asset — see BalanceFor's
// doc comment on why this is SPOT-only for now.
func (r *LedgerRepo) BalancesFor(ctx context.Context, userID string) (map[string]string, error) {
	balances := map[string]string{}
	var btc, bi2x, biusd, usdc, usdt string
	err := r.pool.QueryRow(ctx, `
		SELECT "BTC"::text, "BI2X"::text, "BI2XUSD"::text, "USDC"::text, "USDT"::text
		FROM user_balances
		WHERE user_id = $1 AND market_type = 'SPOT'`, userID).Scan(&btc, &bi2x, &biusd, &usdc, &usdt)
	if err == pgx.ErrNoRows {
		return zeroBalanceMap(), nil
	}
	if err != nil {
		return nil, err
	}
	balances["BTC"] = btc
	balances["BI2X"] = bi2x
	balances["BI2XUSD"] = biusd
	balances["USDC"] = usdc
	balances["USDT"] = usdt
	return balances, nil
}

// LockedBalancesFor returns the currently locked (held/frozen) amount per
// asset for userID's SPOT pool — see BalanceFor's doc comment.
func (r *LedgerRepo) LockedBalancesFor(ctx context.Context, userID string) (map[string]string, error) {
	locked := map[string]string{}
	var btc, bi2x, biusd, usdc, usdt string
	err := r.pool.QueryRow(ctx, `
		SELECT "BTC_locked"::text, "BI2X_locked"::text, "BI2XUSD_locked"::text, "USDC_locked"::text, "USDT_locked"::text
		FROM user_balances
		WHERE user_id = $1 AND market_type = 'SPOT'`, userID).Scan(&btc, &bi2x, &biusd, &usdc, &usdt)
	if err == pgx.ErrNoRows {
		return zeroBalanceMap(), nil
	}
	if err != nil {
		return nil, err
	}
	locked["BTC"] = btc
	locked["BI2X"] = bi2x
	locked["BI2XUSD"] = biusd
	locked["USDC"] = usdc
	locked["USDT"] = usdt
	return locked, nil
}

// PendingWithdrawalHoldsFor returns pending/processing withdrawal holds per asset for userID.
func (r *LedgerRepo) PendingWithdrawalHoldsFor(ctx context.Context, userID string) (map[string]string, error) {
	holds := zeroBalanceMap()
	rows, err := r.pool.Query(ctx, `
		SELECT token, COALESCE(SUM(amount), 0)::text
		FROM ledger_entries
		WHERE user_id = $1
		  AND kind = $2
		  AND status IN ($3, $4)
		GROUP BY token`,
		userID, models.LedgerKindWithdrawalRequest, models.LedgerStatusPending, models.LedgerStatusProcessing,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var token, amount string
		if err := rows.Scan(&token, &amount); err != nil {
			return nil, err
		}
		switch token {
		case "OUR_TOKEN", "BI":
			// BI (the platform's native token, formerly "OUR_TOKEN") was
			// removed 2026-09-13 — never wired into any market. Any
			// leftover withdrawal-request rows under either legacy name
			// are skipped rather than surfaced under a key holds no
			// longer tracks.
		default:
			holds[token] = amount
		}
	}
	return holds, rows.Err()
}

// AvailableBalanceFor returns SPOT balance minus trading locks and pending
// withdrawal holds. Deprecated for a Futures/Options desk — see
// AvailableBalanceForMarket.
func (r *LedgerRepo) AvailableBalanceFor(ctx context.Context, userID, token string) (string, error) {
	return r.AvailableBalanceForMarket(ctx, userID, "SPOT", token)
}

// AvailableBalanceForMarket is AvailableBalanceFor against an explicit
// market pool — see ReleaseLocksForMarket's doc comment for why a desk
// trading Futures/Options needs this. The pending-withdrawal-hold
// deduction is gated to SPOT only, same reasoning as LockBalanceMarket's
// identical gate: withdrawals only ever debit the SPOT pool, so a pending
// withdrawal should never constrain a different market's available figure
// — not that a desk wallet can withdraw on-chain anyway, but this keeps
// the one subquery shared between both code paths correct for every
// caller.
func (r *LedgerRepo) AvailableBalanceForMarket(ctx context.Context, userID, market, token string) (string, error) {
	normalized, column, err := normalizeAsset(token)
	if err != nil {
		return "0", err
	}
	market, err = normalizeMarket(market)
	if err != nil {
		return "0", err
	}
	lockedColumn := lockedColumns[normalized]
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return "0", err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := r.lockBalanceMarket(ctx, tx, userID, market); err != nil {
		return "0", err
	}
	pendingHold := new(big.Int)
	if market == "SPOT" {
		pendingHold, err = r.pendingWithdrawalHoldTx(ctx, tx, userID, normalized)
		if err != nil {
			return "0", err
		}
	}
	var balanceRaw, lockedRaw string
	if err := tx.QueryRow(ctx, `SELECT `+column+`::text, `+lockedColumn+`::text FROM user_balances WHERE user_id = $1 AND market_type = $2`, userID, market).Scan(&balanceRaw, &lockedRaw); err != nil {
		return "0", err
	}
	balance, ok := new(big.Int).SetString(balanceRaw, 10)
	if !ok {
		return "0", fmt.Errorf("invalid balance value %q", balanceRaw)
	}
	locked, ok := new(big.Int).SetString(lockedRaw, 10)
	if !ok {
		return "0", fmt.Errorf("invalid locked value %q", lockedRaw)
	}
	available := new(big.Int).Sub(balance, locked)
	available.Sub(available, pendingHold)
	if available.Sign() < 0 {
		available.SetInt64(0)
	}
	return available.String(), tx.Commit(ctx)
}

// NonzeroBalance is one user's nonzero balance for one asset in one market
// pool.
type NonzeroBalance struct {
	UserID string
	Market string
	Asset  string
	Amount string
}

// AllNonzeroBalances returns every (user, market, asset) row with a
// positive *available* balance (total minus whatever is locked behind
// still-open orders), for one-time backfill of the matching-engine's
// in-memory ledger — across every market pool (SPOT/FUTURES/OPTIONS), since
// the engine's risk.Ledger now partitions by market too and a restart must
// restore all of them, not just SPOT.
//
// The engine's ledger represents spendable capital — it's what Reserve/Lock
// draws down for new orders — so backfilling it with the raw total column
// double-counts any amount already locked behind an order that survived the
// restart (a resting limit order, an MM quote, an armed stop). When that
// order later fills, settlement's debit fails against the real (smaller)
// locked amount in Postgres with "insufficient locked <asset> for buyer/
// seller", which the engine treats as a serious integrity fault and halts
// the whole symbol. Subtracting *_locked here keeps the backfilled figure
// consistent with what LockBalance/reconcileOrderBalance already treat as
// "available" everywhere else.
func (r *LedgerRepo) AllNonzeroBalances(ctx context.Context) ([]NonzeroBalance, error) {
	rows, err := r.pool.Query(ctx, `
		SELECT user_id, market_type, 'USDC', GREATEST("USDC" - "USDC_locked", 0)::text FROM user_balances WHERE "USDC" - "USDC_locked" > 0
		UNION ALL
		SELECT user_id, market_type, 'BTC', GREATEST("BTC" - "BTC_locked", 0)::text FROM user_balances WHERE "BTC" - "BTC_locked" > 0
		UNION ALL
		SELECT user_id, market_type, 'BI2X', GREATEST("BI2X" - "BI2X_locked", 0)::text FROM user_balances WHERE "BI2X" - "BI2X_locked" > 0
		UNION ALL
		SELECT user_id, market_type, 'USDT', GREATEST("USDT" - "USDT_locked", 0)::text FROM user_balances WHERE "USDT" - "USDT_locked" > 0
		UNION ALL
		SELECT user_id, market_type, 'BI2XUSD', GREATEST("BI2XUSD" - "BI2XUSD_locked", 0)::text FROM user_balances WHERE "BI2XUSD" - "BI2XUSD_locked" > 0`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []NonzeroBalance
	for rows.Next() {
		var b NonzeroBalance
		if err := rows.Scan(&b.UserID, &b.Market, &b.Asset, &b.Amount); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

// RecordBackfillFailure durably records that a backfill credit for
// (userID, market, asset) did not land in the engine even after
// runBackfill's own in-run retries, so a later backfill run can retry
// exactly this pool/pair without re-crediting everything else that already
// succeeded. Upserts on (user_id, market_type, asset): a repeated failure
// for the same triple bumps attempts and refreshes amount/last_error/
// last_seen_at rather than accumulating rows.
func (r *LedgerRepo) RecordBackfillFailure(ctx context.Context, userID, market, asset, amount, lastErr string) error {
	market, err := normalizeMarket(market)
	if err != nil {
		return err
	}
	_, err = r.pool.Exec(ctx, `
		INSERT INTO engine_backfill_failures (user_id, market_type, asset, amount, last_error, attempts, first_seen_at, last_seen_at)
		VALUES ($1, $2, $3, $4, $5, 1, now(), now())
		ON CONFLICT (user_id, market_type, asset) DO UPDATE SET
			amount = EXCLUDED.amount,
			last_error = EXCLUDED.last_error,
			attempts = engine_backfill_failures.attempts + 1,
			last_seen_at = now()`,
		userID, market, asset, amount, lastErr)
	return err
}

// ClearBackfillFailure removes the durable failure record for (userID,
// market, asset) after a retry finally succeeds — called from runBackfill
// once a previously-failed pool/pair credits successfully, so
// PendingBackfillFailures doesn't keep reporting one that has since been
// fixed.
func (r *LedgerRepo) ClearBackfillFailure(ctx context.Context, userID, market, asset string) error {
	market, err := normalizeMarket(market)
	if err != nil {
		return err
	}
	_, err = r.pool.Exec(ctx, `DELETE FROM engine_backfill_failures WHERE user_id = $1 AND market_type = $2 AND asset = $3`, userID, market, asset)
	return err
}

// PendingBackfillFailures returns every (user_id, market, asset) row still
// marked as failed from a previous backfill run — the accounts/pools a
// fresh backfill run should prioritize/retry, since AllNonzeroBalances
// alone can't distinguish "already synced" from "failed last time" (both
// look like a nonzero Postgres balance).
func (r *LedgerRepo) PendingBackfillFailures(ctx context.Context) ([]NonzeroBalance, error) {
	rows, err := r.pool.Query(ctx, `SELECT user_id, market_type, asset, amount FROM engine_backfill_failures`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []NonzeroBalance
	for rows.Next() {
		var b NonzeroBalance
		if err := rows.Scan(&b.UserID, &b.Market, &b.Asset, &b.Amount); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

// PendingWithdrawalRequest returns the most recent pending withdrawal request for userID, if any.
func (r *LedgerRepo) PendingWithdrawalRequest(ctx context.Context, userID string) (*models.LedgerEntry, error) {
	var e models.LedgerEntry
	err := r.pool.QueryRow(ctx,
		`SELECT id, user_id, wallet_address, kind, token, amount::text, tx_hash, status, created_at
		 FROM ledger_entries
		 WHERE user_id = $1 AND kind = $2 AND status = $3
		 ORDER BY created_at DESC LIMIT 1`,
		userID, models.LedgerKindWithdrawalRequest, models.LedgerStatusPending,
	).Scan(&e.ID, &e.UserID, &e.WalletAddress, &e.Kind, &e.Token, &e.Amount, &e.TxHash, &e.Status, &e.CreatedAt)
	if err == pgx.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &e, nil
}

// TransactionHistory merges confirmed wallet movements and external ledger entries.
func (r *LedgerRepo) TransactionHistory(ctx context.Context, userID, kind string, limit, offset int, includeAll bool) ([]models.LedgerEntry, error) {
	rows, err := r.pool.Query(ctx, `WITH history AS (
 SELECT id::text, user_id, wallet_address, kind, token, amount::text AS amount, tx_hash, status, created_at, NULL::text AS from_area, NULL::text AS to_area
 FROM ledger_entries WHERE user_id=$1 AND kind IN ('deposit','withdrawal_request','reward')
 UNION ALL
 SELECT 'transfer:'||split_part(d.key,':',1), $1, '', 'transfer', split_part(d.request,':',4), split_part(d.request,':',5), NULL::text, 'confirmed', GREATEST(d.created_at,c.created_at), split_part(d.request,':',3), split_part(c.request,':',3)
 FROM internal_idempotency_keys d JOIN internal_idempotency_keys c ON c.endpoint=d.endpoint AND c.key=replace(d.key,':transfer-debit',':transfer-credit')
 WHERE d.endpoint='/internal/balance/credit' AND d.key LIKE '%:transfer-debit'
 AND split_part(d.request,':',1)='debit' AND split_part(c.request,':',1)='credit'
 AND split_part(d.request,':',2)=$1 AND split_part(c.request,':',2)=$1
 AND split_part(d.request,':',4)=split_part(c.request,':',4) AND split_part(d.request,':',5)=split_part(c.request,':',5)
 UNION ALL
 SELECT 'p2p:'||id::text, user_id, '', 'transfer', asset, amount_raw::text, NULL::text, 'confirmed', created_at, CASE WHEN kind='main_to_p2p' THEN 'SPOT' ELSE 'P2P' END, CASE WHEN kind='main_to_p2p' THEN 'P2P' ELSE 'SPOT' END FROM p2p_wallet_entries WHERE user_id=$1 AND kind IN ('main_to_p2p','p2p_to_main')
 UNION ALL
 SELECT 'staking:'||id::text, user_id, '', 'transfer', 'BI2X', amount_raw::text, NULL::text, 'confirmed', created_at, CASE WHEN kind='main_to_staking' THEN 'SPOT' ELSE 'STAKING' END, CASE WHEN kind='main_to_staking' THEN 'STAKING' ELSE 'SPOT' END FROM staking_wallet_entries WHERE user_id=$1 AND kind IN ('main_to_staking','staking_to_main')
 UNION ALL
 SELECT 'prediction:'||id::text, user_id, '', 'transfer', 'BI2XUSD', amount_raw::text, NULL::text, 'confirmed', created_at, CASE WHEN kind='main_to_prediction' THEN 'SPOT' ELSE 'PREDICTION' END, CASE WHEN kind='main_to_prediction' THEN 'PREDICTION' ELSE 'SPOT' END FROM prediction_wallet_entries WHERE user_id=$1 AND kind IN ('main_to_prediction','prediction_to_main')
) SELECT id,user_id,wallet_address,kind,token,amount,tx_hash,status,created_at,from_area,to_area FROM history WHERE ($5::boolean OR kind IN ('deposit','withdrawal_request')) AND ($2='' OR kind=$2) ORDER BY created_at DESC,id DESC LIMIT $3 OFFSET $4`, userID, kind, limit, offset, includeAll)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]models.LedgerEntry, 0)
	for rows.Next() {
		var e models.LedgerEntry
		if err := rows.Scan(&e.ID, &e.UserID, &e.WalletAddress, &e.Kind, &e.Token, &e.Amount, &e.TxHash, &e.Status, &e.CreatedAt, &e.FromArea, &e.ToArea); err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

// CreditRewardTx posts a voucher in the same transaction that consumes it.
func (r *LedgerRepo) CreditRewardTx(ctx context.Context, tx pgx.Tx, uid, raw string) error {
	if err := r.creditBalanceTx(ctx, tx, uid, "USDC", raw); err != nil {
		return err
	}
	tag, err := tx.Exec(ctx, `INSERT INTO ledger_entries(user_id,wallet_address,kind,token,amount,status)
 SELECT id,wallet_address,'reward','USDC',$2::numeric,'confirmed' FROM users WHERE id=$1`, uid, raw)
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return pgx.ErrNoRows
	}
	return nil
}
