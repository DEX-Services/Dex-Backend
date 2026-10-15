package repo

import (
	"context"
	"errors"
	"fmt"
	"math/big"
	"regexp"
	"strings"
	"time"

	"github.com/dex/dex-backend/internal/feeconfig"
	"github.com/dex/dex-backend/internal/models"
	"github.com/dex/dex-backend/internal/storage"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/shopspring/decimal"
)

const (
	P2PStatusPendingPayment = "pending_payment"
	P2PStatusPaymentMade    = "payment_made"
	P2PStatusCompleted      = "completed"
	P2PStatusCancelled      = "cancelled"
	P2PStatusAppeal         = "appeal"
	p2pFundingWallet        = "P2P_WALLET"
	// P2P-M4: MAIN_WALLET_LEGACY/LEGACY_FIAT (the pre-P2P-wallet funding
	// source and its matching fee model) were removed after confirming no
	// listing, live or historical, still used them — every listing has
	// always been created with p2pFundingWallet/p2pFeeModelBI2XUSD since
	// before this repo's earliest commit.
	p2pFeeModelBI2XUSD = "BI2XUSD_1PCT_EACH"
)

var (
	ErrP2PNotFound       = errors.New("p2p listing not found")
	ErrP2POrderNotFound  = errors.New("p2p order not found")
	ErrP2PSelfPurchase   = errors.New("you cannot trade against your own ad")
	ErrP2PUnavailable    = errors.New("requested amount is no longer available")
	ErrP2PInvalidState   = errors.New("order is not in the required state")
	ErrP2PForbidden      = errors.New("not authorized for this p2p order")
	ErrP2PExpired        = errors.New("payment window has expired")
	ErrP2PIdempotencyKey = errors.New("idempotency key was already used for another request")
	ErrP2PPaymentAccount = errors.New("configure the selected payment method before trading")
)

var p2pUsernamePattern = regexp.MustCompile(`^[A-Za-z0-9_]{3,24}$`)
var p2pFiatLimitPattern = regexp.MustCompile(`^\d+(?:\.\d{1,2})?$`)

type P2PRepo struct {
	pool    *pgxpool.Pool
	ledger  *LedgerRepo
	fees    *feeconfig.Client
	// proofs is the object store proof files upload to (P2P-M3). Nil disables
	// object storage; AddOrderProof then falls back to storing bytes in
	// Postgres, matching pre-P2P-M3 behavior.
	proofs *storage.B2Store
}

func NewP2PRepo(pool *pgxpool.Pool) *P2PRepo {
	return &P2PRepo{pool: pool, ledger: NewLedgerRepo(pool), fees: feeconfig.New(pool)}
}

// WithProofStorage attaches an object store for payment-proof files (P2P-M3).
func (r *P2PRepo) WithProofStorage(store *storage.B2Store) *P2PRepo {
	r.proofs = store
	return r
}

func (r *P2PRepo) TodayPrice(ctx context.Context) (*models.P2PPrice, error) {
	return r.PriceFor(ctx, "BI2XUSD")
}

// P2PAssets is every asset P2P supports, in the order they should list in
// any "all assets" response (e.g. WalletBalances) — deliberately a slice,
// not just the validP2PAssets map below, since map iteration order isn't
// stable and a wallet-balance list reordering itself on every request would
// be a confusing UI flicker for no reason.
//
// USDT and USDC are pegged 1:1 with each other and with BI2XUSD for P2P
// purposes — a listing/order in USDT or USDC prices and settles exactly
// like a BI2XUSD one (see p2pFeeModelBI2XUSD's settlement math, which is
// asset-agnostic despite its BI2XUSD-specific name), just against a
// different wallet balance column and a different admin fee wallet row.
var P2PAssets = []string{"BI2XUSD", "USDT", "USDC"}

var validP2PAssets = map[string]bool{"BI2XUSD": true, "USDT": true, "USDC": true}

func normalizeP2PAsset(asset string) (string, error) {
	asset = strings.ToUpper(strings.TrimSpace(asset))
	if !validP2PAssets[asset] {
		return "", fmt.Errorf("P2P asset must be one of BI2XUSD, USDT, USDC")
	}
	return asset, nil
}

func (r *P2PRepo) PriceFor(ctx context.Context, asset string) (*models.P2PPrice, error) {
	return r.PriceForCurrency(ctx, asset, "INR")
}

// PriceForCurrency is the current price of one unit of asset in the given
// fiat currency (one of the catalog's currencies; see p2p_catalog.go): the
// most recent price an admin has set, which stays in force until a newer one is
// set (see SetPrices) rather than expiring at midnight.
func (r *P2PRepo) PriceForCurrency(ctx context.Context, asset, currency string) (*models.P2PPrice, error) {
	asset, err := normalizeP2PAsset(asset)
	if err != nil {
		return nil, err
	}
	currency = strings.ToUpper(strings.TrimSpace(currency))
	if currency == "" {
		currency = "INR"
	}
	if !isSupportedP2PCurrency(currency) {
		return nil, fmt.Errorf("unsupported P2P currency %q", currency)
	}
	var p models.P2PPrice
	err = r.pool.QueryRow(ctx, `SELECT asset,fiat_currency,price::text,price_date::text,created_at FROM p2p_price_history WHERE asset=$1 AND fiat_currency=$2 AND price_date<=CURRENT_DATE ORDER BY price_date DESC, created_at DESC LIMIT 1`, asset, currency).Scan(&p.Asset, &p.FiatCurrency, &p.Price, &p.PriceDate, &p.CreatedAt)
	if err == pgx.ErrNoRows {
		return nil, fmt.Errorf("no %s/%s P2P price has been set yet", asset, currency)
	}
	return &p, err
}

func validateP2PAmount(raw string) error {
	n, ok := new(big.Int).SetString(raw, 10)
	if !ok || n.Sign() <= 0 {
		return fmt.Errorf("amount must be a positive raw asset integer")
	}
	return nil
}

func p2pFiatValue(amountRaw, price string) (*big.Rat, error) {
	amount, ok := new(big.Int).SetString(amountRaw, 10)
	if !ok || amount.Sign() < 0 {
		return nil, fmt.Errorf("invalid P2P amount")
	}
	priceValue, ok := new(big.Rat).SetString(price)
	if !ok || priceValue.Sign() <= 0 {
		return nil, fmt.Errorf("invalid P2P price")
	}
	value := new(big.Rat).Mul(new(big.Rat).SetInt(amount), priceValue)
	return value.Quo(value, new(big.Rat).SetInt64(1_000_000)), nil
}

func validateP2POrderLimits(amountRaw, price, minOrderFiat, maxOrderFiat, currency string) (string, string, error) {
	total, err := p2pFiatValue(amountRaw, price)
	if err != nil {
		return "", "", err
	}
	totalRounded := total.FloatString(2)
	if strings.TrimSpace(minOrderFiat) == "" {
		minOrderFiat = "0.01"
	}
	if strings.TrimSpace(maxOrderFiat) == "" {
		maxOrderFiat = totalRounded
	}
	minOrderFiat, maxOrderFiat = strings.TrimSpace(minOrderFiat), strings.TrimSpace(maxOrderFiat)
	if !p2pFiatLimitPattern.MatchString(minOrderFiat) || !p2pFiatLimitPattern.MatchString(maxOrderFiat) {
		return "", "", fmt.Errorf("order limits must be positive %s amounts with up to two decimal places", currency)
	}
	minimum, minOK := new(big.Rat).SetString(minOrderFiat)
	maximum, maxOK := new(big.Rat).SetString(maxOrderFiat)
	roundedTotal, totalOK := new(big.Rat).SetString(totalRounded)
	if !minOK || !maxOK || !totalOK || minimum.Sign() <= 0 || maximum.Sign() <= 0 {
		return "", "", fmt.Errorf("order limits must be positive")
	}
	if minimum.Cmp(maximum) > 0 {
		return "", "", fmt.Errorf("minimum order limit cannot exceed maximum order limit")
	}
	if maximum.Cmp(roundedTotal) > 0 {
		return "", "", fmt.Errorf("maximum order limit cannot exceed the ad value of %s %s", currency, totalRounded)
	}
	return minOrderFiat, maxOrderFiat, nil
}

// p2pRateToBig converts a fee rate (decimal fraction, e.g. 0.0025 for 0.25%)
// into an integer basis-points value for exact big.Int arithmetic, avoiding
// float rounding on raw token amounts. Rounded to the nearest basis point —
// more precision than that is not meaningful at this fee's typical size and
// keeps the math identical in shape to swapFeeRate's existing bps approach.
func p2pRateToBig(rate decimal.Decimal) *big.Int {
	bps := rate.Mul(decimal.NewFromInt(10000)).Round(0)
	return bps.BigInt()
}

// p2pBI2XUSDSettlement returns raw-unit movements for the platform's P2P fee,
// applied independently to each side at that side's own (already
// discount-adjusted) rate — see feeconfig.Client.EffectiveRate. Any fraction
// smaller than one raw BI2XUSD unit is rounded down. The two fees are returned
// separately (buyerFeeRaw, sellerFeeRaw) since a differing discount per side
// means they are no longer guaranteed equal, unlike the old flat-1%-each
// design this replaces.
func p2pBI2XUSDSettlement(amountRaw string, buyerRate, sellerRate decimal.Decimal) (buyerFeeRaw, sellerFeeRaw, buyerCreditRaw, sellerDebitRaw string, err error) {
	amount, ok := new(big.Int).SetString(amountRaw, 10)
	if !ok || amount.Sign() <= 0 {
		return "", "", "", "", fmt.Errorf("invalid P2P amount")
	}
	buyerBps := p2pRateToBig(buyerRate)
	sellerBps := p2pRateToBig(sellerRate)

	buyerFee := new(big.Int).Mul(amount, buyerBps)
	buyerFee.Div(buyerFee, big.NewInt(10000))
	sellerFee := new(big.Int).Mul(amount, sellerBps)
	sellerFee.Div(sellerFee, big.NewInt(10000))

	buyerCredit := new(big.Int).Sub(new(big.Int).Set(amount), buyerFee)
	sellerDebit := new(big.Int).Add(new(big.Int).Set(amount), sellerFee)
	if buyerCredit.Sign() <= 0 {
		return "", "", "", "", fmt.Errorf("amount is too small after fees")
	}
	return buyerFee.String(), sellerFee.String(), buyerCredit.String(), sellerDebit.String(), nil
}

func validateIdempotencyKey(key string, required bool) (string, error) {
	key = strings.TrimSpace(key)
	if required && key == "" {
		return "", fmt.Errorf("idempotencyKey is required")
	}
	if len(key) > 128 {
		return "", fmt.Errorf("idempotencyKey must be at most 128 characters")
	}
	return key, nil
}

func (r *P2PRepo) todayPriceTx(ctx context.Context, tx pgx.Tx, asset, currency string) (string, error) {
	var price string
	err := tx.QueryRow(ctx, `SELECT price::text FROM p2p_price_history WHERE asset=$1 AND fiat_currency=$2 AND price_date<=CURRENT_DATE ORDER BY price_date DESC, created_at DESC LIMIT 1`, asset, currency).Scan(&price)
	if err == pgx.ErrNoRows {
		return "", fmt.Errorf("no %s/%s P2P price has been set yet", asset, currency)
	}
	return price, err
}

func (r *P2PRepo) lockWallet(ctx context.Context, tx pgx.Tx, userID, asset string) error {
	if _, err := tx.Exec(ctx, `INSERT INTO p2p_wallet_balances(user_id,asset) VALUES($1,$2) ON CONFLICT(user_id,asset) DO NOTHING`, userID, asset); err != nil {
		return err
	}
	var one int
	return tx.QueryRow(ctx, `SELECT 1 FROM p2p_wallet_balances WHERE user_id=$1 AND asset=$2 FOR UPDATE`, userID, asset).Scan(&one)
}

func scanWallet(row pgx.Row) (*models.P2PWalletBalance, error) {
	var b models.P2PWalletBalance
	err := row.Scan(&b.Asset, &b.AvailableRaw, &b.ReservedRaw, &b.TotalRaw)
	return &b, err
}

func (r *P2PRepo) walletTx(ctx context.Context, tx pgx.Tx, userID, asset string) (*models.P2PWalletBalance, error) {
	return scanWallet(tx.QueryRow(ctx, `SELECT asset,available_raw::text,reserved_raw::text,(available_raw+reserved_raw)::text FROM p2p_wallet_balances WHERE user_id=$1 AND asset=$2`, userID, asset))
}

func (r *P2PRepo) WalletBalance(ctx context.Context, userID string) (*models.P2PWalletBalance, error) {
	return r.WalletBalanceForAsset(ctx, userID, "BI2XUSD")
}

func (r *P2PRepo) WalletBalanceForAsset(ctx context.Context, userID, asset string) (*models.P2PWalletBalance, error) {
	asset, err := normalizeP2PAsset(asset)
	if err != nil {
		return nil, err
	}
	b, err := scanWallet(r.pool.QueryRow(ctx, `SELECT asset,available_raw::text,reserved_raw::text,(available_raw+reserved_raw)::text FROM p2p_wallet_balances WHERE user_id=$1 AND asset=$2`, userID, asset))
	if err == pgx.ErrNoRows {
		return &models.P2PWalletBalance{Asset: asset, AvailableRaw: "0", ReservedRaw: "0", TotalRaw: "0"}, nil
	}
	return b, err
}

func (r *P2PRepo) WalletBalances(ctx context.Context, userID string) ([]models.P2PWalletBalance, error) {
	out := make([]models.P2PWalletBalance, 0, len(P2PAssets))
	for _, asset := range P2PAssets {
		balance, err := r.WalletBalanceForAsset(ctx, userID, asset)
		if err != nil {
			return nil, err
		}
		out = append(out, *balance)
	}
	return out, nil
}

// FundWallet moves available main-wallet BI2XUSD into the P2P wallet atomically.
// moved=false means an identical idempotent request was already applied.
func (r *P2PRepo) FundWallet(ctx context.Context, userID, amountRaw, idempotencyKey string) (*models.P2PWalletBalance, bool, error) {
	return r.FundWalletAsset(ctx, userID, "BI2XUSD", amountRaw, idempotencyKey)
}

func (r *P2PRepo) FundWalletAsset(ctx context.Context, userID, asset, amountRaw, idempotencyKey string) (*models.P2PWalletBalance, bool, error) {
	asset, err := normalizeP2PAsset(asset)
	if err != nil {
		return nil, false, err
	}
	if err := validateP2PAmount(amountRaw); err != nil {
		return nil, false, err
	}
	key, err := validateIdempotencyKey(idempotencyKey, true)
	if err != nil {
		return nil, false, err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, false, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err = r.ledger.lockBalance(ctx, tx, userID); err != nil {
		return nil, false, err
	}
	if err = r.lockWallet(ctx, tx, userID, asset); err != nil {
		return nil, false, err
	}

	var prior string
	var priorAsset string
	err = tx.QueryRow(ctx, `SELECT asset,amount_raw::text FROM p2p_wallet_entries WHERE user_id=$1 AND kind='main_to_p2p' AND idempotency_key=$2`, userID, key).Scan(&priorAsset, &prior)
	if err == nil {
		if priorAsset != asset || prior != amountRaw {
			return nil, false, ErrP2PIdempotencyKey
		}
		b, e := r.walletTx(ctx, tx, userID, asset)
		if e != nil {
			return nil, false, e
		}
		return b, false, tx.Commit(ctx)
	}
	if err != pgx.ErrNoRows {
		return nil, false, err
	}

	_, column, err := normalizeAsset(asset)
	if err != nil {
		return nil, false, err
	}
	lockedColumn := lockedColumns[asset]
	pending, err := r.ledger.pendingWithdrawalHoldTx(ctx, tx, userID, asset)
	if err != nil {
		return nil, false, err
	}
	// market_type='SPOT' is required here, not optional: this platform's
	// user_balances has one row per (user_id, market_type) since Phase 1 of
	// ~/.claude/plans/wallet-separation.md (a user can also have a FUTURES
	// row). Without this filter the WHERE clause's own balance-sufficiency
	// check is the only thing standing between this UPDATE and silently
	// debiting the wrong pool's row — "main wallet" in this function's name
	// has always meant SPOT specifically (P2P funds from the user's
	// tradable balance, never their margin), so this makes that explicit
	// instead of relying on it happening to still be the only row that
	// matches.
	tag, err := tx.Exec(ctx, `UPDATE user_balances SET `+column+`=`+column+`-$2::numeric,updated_at=now() WHERE user_id=$1 AND market_type='SPOT' AND `+column+`-`+lockedColumn+`-$3::numeric >= $2::numeric`, userID, amountRaw, pending.String())
	if err != nil {
		return nil, false, err
	}
	if tag.RowsAffected() != 1 {
		return nil, false, fmt.Errorf("insufficient available %s in main wallet", asset)
	}
	if _, err = tx.Exec(ctx, `UPDATE p2p_wallet_balances SET available_raw=available_raw+$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2`, userID, asset, amountRaw); err != nil {
		return nil, false, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_wallet_entries(user_id,kind,asset,amount_raw,idempotency_key) VALUES($1,'main_to_p2p',$2,$3,$4)`, userID, asset, amountRaw, key); err != nil {
		return nil, false, err
	}
	b, err := r.walletTx(ctx, tx, userID, asset)
	if err != nil {
		return nil, false, err
	}
	if err = tx.Commit(ctx); err != nil {
		return nil, false, err
	}
	return b, true, nil
}

// UnfundWallet moves available P2P-wallet BI2XUSD back into the main
// (SPOT) wallet atomically. moved=false means an identical idempotent
// request was already applied.
func (r *P2PRepo) UnfundWallet(ctx context.Context, userID, amountRaw, idempotencyKey string) (*models.P2PWalletBalance, bool, error) {
	return r.UnfundWalletAsset(ctx, userID, "BI2XUSD", amountRaw, idempotencyKey)
}

func (r *P2PRepo) UnfundWalletAsset(ctx context.Context, userID, asset, amountRaw, idempotencyKey string) (*models.P2PWalletBalance, bool, error) {
	asset, err := normalizeP2PAsset(asset)
	if err != nil {
		return nil, false, err
	}
	if err := validateP2PAmount(amountRaw); err != nil {
		return nil, false, err
	}
	key, err := validateIdempotencyKey(idempotencyKey, true)
	if err != nil {
		return nil, false, err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, false, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err = r.ledger.lockBalance(ctx, tx, userID); err != nil {
		return nil, false, err
	}
	if err = r.lockWallet(ctx, tx, userID, asset); err != nil {
		return nil, false, err
	}

	var prior string
	var priorAsset string
	err = tx.QueryRow(ctx, `SELECT asset,amount_raw::text FROM p2p_wallet_entries WHERE user_id=$1 AND kind='p2p_to_main' AND idempotency_key=$2`, userID, key).Scan(&priorAsset, &prior)
	if err == nil {
		if priorAsset != asset || prior != amountRaw {
			return nil, false, ErrP2PIdempotencyKey
		}
		b, e := r.walletTx(ctx, tx, userID, asset)
		if e != nil {
			return nil, false, e
		}
		return b, false, tx.Commit(ctx)
	}
	if err != pgx.ErrNoRows {
		return nil, false, err
	}

	_, column, err := normalizeAsset(asset)
	if err != nil {
		return nil, false, err
	}
	// Debit the P2P wallet's own available_raw first (guarded by the same
	// row lock taken above via lockWallet) — mirrors FundWalletAsset's
	// ordering but in reverse: there the main wallet is debited first and
	// the P2P wallet credited second, here the P2P wallet is debited first
	// and the main (SPOT) wallet credited second.
	tag, err := tx.Exec(ctx, `UPDATE p2p_wallet_balances SET available_raw=available_raw-$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2 AND available_raw>=$3::numeric`, userID, asset, amountRaw)
	if err != nil {
		return nil, false, err
	}
	if tag.RowsAffected() != 1 {
		return nil, false, fmt.Errorf("insufficient available %s in P2P wallet", asset)
	}
	// market_type='SPOT' is required here for the same reason as in
	// FundWalletAsset above: user_balances has one row per
	// (user_id, market_type) since Phase 1 of
	// ~/.claude/plans/wallet-separation.md, and "main wallet" has always
	// meant SPOT specifically for P2P purposes.
	if _, err = tx.Exec(ctx, `UPDATE user_balances SET `+column+`=`+column+`+$2::numeric,updated_at=now() WHERE user_id=$1 AND market_type='SPOT'`, userID, amountRaw); err != nil {
		return nil, false, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_wallet_entries(user_id,kind,asset,amount_raw,idempotency_key) VALUES($1,'p2p_to_main',$2,$3,$4)`, userID, asset, amountRaw, key); err != nil {
		return nil, false, err
	}
	b, err := r.walletTx(ctx, tx, userID, asset)
	if err != nil {
		return nil, false, err
	}
	if err = tx.Commit(ctx); err != nil {
		return nil, false, err
	}
	return b, true, nil
}

func normalizeP2PSide(side string) (string, error) {
	side = strings.ToUpper(strings.TrimSpace(side))
	if side != "BUY" && side != "SELL" {
		return "", fmt.Errorf("ad side must be BUY or SELL")
	}
	return side, nil
}

func normalizePaymentMethods(methods []string) ([]string, error) {
	seen := make(map[string]bool, len(methods))
	out := make([]string, 0, len(methods))
	for _, method := range methods {
		method = strings.TrimSpace(method)
		if _, ok := p2pMethodFiat[method]; !ok {
			return nil, fmt.Errorf("unsupported payment method %q", method)
		}
		if !seen[method] {
			seen[method] = true
			out = append(out, method)
		}
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("select at least one payment method")
	}
	return out, nil
}

func (r *P2PRepo) P2PProfile(ctx context.Context, userID string) (*models.P2PProfile, error) {
	var username *string
	if err := r.pool.QueryRow(ctx, `SELECT p2p_username FROM users WHERE id=$1`, userID).Scan(&username); err != nil {
		return nil, err
	}
	profile := &models.P2PProfile{}
	if username != nil {
		profile.Username = *username
	}
	return profile, nil
}

func (r *P2PRepo) EstablishP2PUsername(ctx context.Context, userID, username string) (*models.P2PProfile, error) {
	username = strings.TrimSpace(username)
	if !p2pUsernamePattern.MatchString(username) {
		return nil, fmt.Errorf("username must be 3-24 letters, numbers, or underscores")
	}
	tag, err := r.pool.Exec(ctx, `UPDATE users SET p2p_username=$2 WHERE id=$1 AND (p2p_username IS NULL OR p2p_username=$2)`, userID, username)
	if err != nil {
		if strings.Contains(strings.ToLower(err.Error()), "unique") {
			return nil, fmt.Errorf("that P2P username is already taken")
		}
		return nil, err
	}
	if tag.RowsAffected() != 1 {
		return nil, fmt.Errorf("P2P username is permanent and cannot be changed")
	}
	return &models.P2PProfile{Username: username}, nil
}

func (r *P2PRepo) CreateListing(ctx context.Context, creatorID, amountRaw, method string) (*models.P2PListing, error) {
	return r.CreateListingWithLimits(ctx, creatorID, "SELL", "BI2XUSD", amountRaw, []string{method}, "", "", "")
}

func (r *P2PRepo) CreateListingForAsset(ctx context.Context, creatorID, asset, amountRaw, method string) (*models.P2PListing, error) {
	return r.CreateListingWithLimits(ctx, creatorID, "SELL", asset, amountRaw, []string{method}, "", "", "")
}

func (r *P2PRepo) CreateListingWithDetails(ctx context.Context, creatorID, side, asset, amountRaw string, methods []string, username string) (*models.P2PListing, error) {
	return r.CreateListingWithLimits(ctx, creatorID, side, asset, amountRaw, methods, username, "", "")
}

func (r *P2PRepo) CreateListingWithLimits(ctx context.Context, creatorID, side, asset, amountRaw string, methods []string, username, minOrderFiat, maxOrderFiat string) (*models.P2PListing, error) {
	asset, err := normalizeP2PAsset(asset)
	if err != nil {
		return nil, err
	}
	if err := validateP2PAmount(amountRaw); err != nil {
		return nil, err
	}
	side, err = normalizeP2PSide(side)
	if err != nil {
		return nil, err
	}
	methods, err = normalizePaymentMethods(methods)
	if err != nil {
		return nil, err
	}
	// The ad's fiat currency is whatever currency its payment methods belong
	// to (all selected methods must share one) — there is no separate
	// currency picker, so the two can never disagree.
	fiat, err := p2pMethodsCurrency(methods)
	if err != nil {
		return nil, err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	var established *string
	if err = tx.QueryRow(ctx, `SELECT p2p_username FROM users WHERE id=$1 FOR UPDATE`, creatorID).Scan(&established); err != nil {
		return nil, err
	}
	if established == nil {
		username = strings.TrimSpace(username)
		if !p2pUsernamePattern.MatchString(username) {
			return nil, fmt.Errorf("establish a P2P username before posting an ad")
		}
		if _, err = tx.Exec(ctx, `UPDATE users SET p2p_username=$2 WHERE id=$1`, creatorID, username); err != nil {
			if strings.Contains(strings.ToLower(err.Error()), "unique") {
				return nil, fmt.Errorf("that P2P username is already taken")
			}
			return nil, err
		}
		established = &username
	}
	price, err := r.todayPriceTx(ctx, tx, asset, fiat)
	if err != nil {
		return nil, err
	}
	minOrderFiat, maxOrderFiat, err = validateP2POrderLimits(amountRaw, price, minOrderFiat, maxOrderFiat, fiat)
	if err != nil {
		return nil, err
	}
	// Reserve at the listing creator's OWN rate — the counterparty isn't known
	// yet at listing-creation time, and this reservation is later released
	// verbatim on cancellation (see CancelListing), so it must be computed
	// the same way in both places for the same creator.
	sellerRate := r.fees.EffectiveRate(ctx, feeconfig.KeyP2PSeller, creatorID)
	_, _, _, reserveRaw, err := p2pBI2XUSDSettlement(amountRaw, decimal.Zero, sellerRate)
	if err != nil {
		return nil, err
	}
	if side == "SELL" {
		for _, method := range methods {
			var configured bool
			if err = tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM p2p_payment_accounts WHERE user_id=$1 AND method=$2)`, creatorID, method).Scan(&configured); err != nil {
				return nil, err
			}
			if !configured {
				return nil, fmt.Errorf("%w: %s", ErrP2PPaymentAccount, method)
			}
		}
		if err = r.lockWallet(ctx, tx, creatorID, asset); err != nil {
			return nil, err
		}
		tag, updateErr := tx.Exec(ctx, `UPDATE p2p_wallet_balances SET available_raw=available_raw-$3::numeric,reserved_raw=reserved_raw+$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2 AND available_raw >= $3::numeric`, creatorID, asset, reserveRaw)
		if updateErr != nil {
			return nil, updateErr
		}
		if tag.RowsAffected() != 1 {
			return nil, fmt.Errorf("insufficient available %s in P2P wallet", asset)
		}
	}
	var l models.P2PListing
	err = tx.QueryRow(ctx, `INSERT INTO p2p_listings(seller_id,side,asset,amount_raw,remaining_raw,price,fiat_currency,min_order_fiat,max_order_fiat,payment_method,payment_methods,funding_source,fee_model) VALUES($1,$2,$3,$4,$4,$5,$13,$6,$7,$8,$9,$10,$11) RETURNING id,seller_id,$12,side,asset,amount_raw::text,remaining_raw::text,price::text,fiat_currency,min_order_fiat::text,max_order_fiat::text,payment_methods,status,0,'0',0,'0',0,created_at,updated_at`, creatorID, side, asset, amountRaw, price, minOrderFiat, maxOrderFiat, methods[0], methods, p2pFundingWallet, p2pFeeModelBI2XUSD, *established, fiat).Scan(&l.ID, &l.CreatorID, &l.Username, &l.Side, &l.Asset, &l.AmountRaw, &l.RemainingRaw, &l.Price, &l.FiatCurrency, &l.MinOrderFiat, &l.MaxOrderFiat, &l.PaymentMethods, &l.Status, &l.CompletedOrders, &l.CompletedAmountRaw, &l.CompletedOrders30d, &l.CompletionRate30d, &l.RatedOrders30d, &l.CreatedAt, &l.UpdatedAt)
	if err != nil {
		return nil, err
	}
	if side == "SELL" {
		if _, err = tx.Exec(ctx, `INSERT INTO p2p_wallet_entries(user_id,listing_id,kind,asset,amount_raw) VALUES($1,$2,'listing_reserve',$3,$4)`, creatorID, l.ID, asset, reserveRaw); err != nil {
			return nil, err
		}
	}
	if err = tx.Commit(ctx); err != nil {
		return nil, err
	}
	return &l, nil
}

const listingSelect = `SELECT l.id,l.seller_id,COALESCE(u.p2p_username,''),l.side,l.asset,l.amount_raw::text,l.remaining_raw::text,l.price::text,l.fiat_currency,l.min_order_fiat::text,l.max_order_fiat::text,l.payment_methods,l.status,
	COALESCE(ad_stats.completed_orders,0)::int,COALESCE(ad_stats.completed_amount_raw,0)::text,
	COALESCE(user_stats.completed_orders_30d,0)::int,COALESCE(user_stats.completion_rate_30d,0)::text,COALESCE(user_stats.rated_orders_30d,0)::int,
	l.created_at,l.updated_at
	FROM p2p_listings l JOIN users u ON u.id=l.seller_id
	LEFT JOIN LATERAL (
		SELECT COUNT(*) FILTER (WHERE status='completed') AS completed_orders,
			COALESCE(SUM(amount_raw) FILTER (WHERE status='completed'),0) AS completed_amount_raw
		FROM p2p_orders WHERE listing_id=l.id
	) ad_stats ON true
	LEFT JOIN LATERAL (
		SELECT COUNT(*) FILTER (WHERE status='completed') AS completed_orders_30d,
			COUNT(*) FILTER (WHERE status='completed' OR (status='cancelled' AND cancelled_by=l.seller_id)) AS rated_orders_30d,
			CASE WHEN COUNT(*) FILTER (WHERE status='completed' OR (status='cancelled' AND cancelled_by=l.seller_id))=0 THEN 0
			ELSE round(100.0*COUNT(*) FILTER (WHERE status='completed')/COUNT(*) FILTER (WHERE status='completed' OR (status='cancelled' AND cancelled_by=l.seller_id)),2) END AS completion_rate_30d
		FROM p2p_orders WHERE (buyer_id=l.seller_id OR seller_id=l.seller_id) AND updated_at>=now()-interval '30 days'
	) user_stats ON true`

func scanListing(row pgx.Row) (*models.P2PListing, error) {
	var l models.P2PListing
	err := row.Scan(&l.ID, &l.CreatorID, &l.Username, &l.Side, &l.Asset, &l.AmountRaw, &l.RemainingRaw, &l.Price, &l.FiatCurrency, &l.MinOrderFiat, &l.MaxOrderFiat, &l.PaymentMethods, &l.Status, &l.CompletedOrders, &l.CompletedAmountRaw, &l.CompletedOrders30d, &l.CompletionRate30d, &l.RatedOrders30d, &l.CreatedAt, &l.UpdatedAt)
	return &l, err
}

// Listings does NOT call ExpirePendingOrders (P2P-M1): this is the public
// marketplace endpoint, polled by every visitor including logged-out ones —
// triggering an expiry write on every single read here was hot-path write
// amplification at scale. Expiry is already handled by main.go's dedicated
// 30s background ticker; a listing being momentarily stale by at most that
// interval is a fine tradeoff against turning every page load into a write.
func (r *P2PRepo) Listings(ctx context.Context, sellerID string, activeOnly bool) ([]models.P2PListing, error) {
	query, args := listingSelect+` WHERE 1=1`, []any{}
	if sellerID != "" {
		args = append(args, sellerID)
		query += fmt.Sprintf(" AND l.seller_id=$%d", len(args))
	}
	if activeOnly {
		query += ` AND l.status='ACTIVE' AND l.remaining_raw>0 AND u.p2p_username IS NOT NULL`
	}
	rows, err := r.pool.Query(ctx, query+` ORDER BY l.created_at DESC`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.P2PListing{}
	for rows.Next() {
		l, e := scanListing(rows)
		if e != nil {
			return nil, e
		}
		out = append(out, *l)
	}
	return out, rows.Err()
}

// p2pListingsMaxLimit caps a single page (P2P-L1): the public marketplace
// endpoint previously returned every active listing in one unbounded
// response, growing without limit as ads accumulate.
const p2pListingsMaxLimit = 100

// ListingsPage is Listings' paginated counterpart, used by the public
// marketplace endpoint. limit<=0 or limit>p2pListingsMaxLimit is clamped to
// p2pListingsMaxLimit; offset<0 is clamped to 0. Returns the page alongside
// the total matching row count, so the frontend can render "page N of M" /
// disable a "next" control without a second round trip.
// asset, when non-empty, must already be normalizeP2PAsset-clean — callers
// (the API handler) are responsible for validating/uppercasing it before
// it reaches this filter, same as every other asset-taking repo function.
func (r *P2PRepo) ListingsPage(ctx context.Context, sellerID, asset, currency, paymentMethod string, activeOnly bool, limit, offset int) ([]models.P2PListing, int, error) {
	if limit <= 0 || limit > p2pListingsMaxLimit {
		limit = p2pListingsMaxLimit
	}
	if offset < 0 {
		offset = 0
	}
	// Built independently of listingSelect: that query's per-listing stats
	// (lateral joins for completed-order counts) are irrelevant to a plain
	// row count and would need to be computed for every row just to be
	// thrown away.
	whereClause, args := ` WHERE 1=1`, []any{}
	if sellerID != "" {
		args = append(args, sellerID)
		whereClause += fmt.Sprintf(" AND l.seller_id=$%d", len(args))
	}
	if asset != "" {
		args = append(args, asset)
		whereClause += fmt.Sprintf(" AND l.asset=$%d", len(args))
	}
	if currency != "" {
		args = append(args, currency)
		whereClause += fmt.Sprintf(" AND l.fiat_currency=$%d", len(args))
	}
	if paymentMethod != "" {
		args = append(args, paymentMethod)
		whereClause += fmt.Sprintf(" AND $%d = ANY(l.payment_methods)", len(args))
	}
	if activeOnly {
		whereClause += ` AND l.status='ACTIVE' AND l.remaining_raw>0 AND u.p2p_username IS NOT NULL`
	}

	var total int
	countQuery := `SELECT count(*) FROM p2p_listings l JOIN users u ON u.id=l.seller_id` + whereClause
	if err := r.pool.QueryRow(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	pageArgs := append(append([]any{}, args...), limit, offset)
	pagedQuery := listingSelect + whereClause + fmt.Sprintf(" ORDER BY l.created_at DESC LIMIT $%d OFFSET $%d", len(pageArgs)-1, len(pageArgs))
	rows, err := r.pool.Query(ctx, pagedQuery, pageArgs...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	out := []models.P2PListing{}
	for rows.Next() {
		l, e := scanListing(rows)
		if e != nil {
			return nil, 0, e
		}
		out = append(out, *l)
	}
	return out, total, rows.Err()
}

const orderSelect = `SELECT id,listing_id,seller_id,buyer_id,asset,amount_raw::text,escrow_raw::text,price::text,fiat_currency,gross_amount::text,buyer_fee::text,seller_fee::text,buyer_payable::text,seller_receivable::text,buyer_fee_raw::text,seller_fee_raw::text,buyer_credit_raw::text,seller_debit_raw::text,payment_method,payment_account_name,payment_account_identifier,payment_bank_name,payment_ifsc_code,payment_instructions,status,expires_at,payment_marked_at,buyer_own_account_attested,appeal_available_at,COALESCE(appealed_by,''),COALESCE(appeal_reason,''),appealed_at,updated_at,COALESCE(cancellation_reason,''),completed_at,created_at,payment_details FROM p2p_orders`

func scanOrder(row pgx.Row) (*models.P2POrder, error) {
	var o models.P2POrder
	err := row.Scan(&o.ID, &o.ListingID, &o.SellerID, &o.BuyerID, &o.Asset, &o.AmountRaw, &o.EscrowRaw, &o.Price, &o.FiatCurrency, &o.GrossAmount, &o.BuyerFee, &o.SellerFee, &o.BuyerPayable, &o.SellerReceivable, &o.BuyerFeeRaw, &o.SellerFeeRaw, &o.BuyerCreditRaw, &o.SellerDebitRaw, &o.PaymentMethod, &o.PaymentAccountName, &o.PaymentAccountID, &o.PaymentBankName, &o.PaymentIFSCCode, &o.PaymentInstructions, &o.Status, &o.ExpiresAt, &o.PaymentMarkedAt, &o.BuyerOwnAccountAttested, &o.AppealAvailableAt, &o.AppealedBy, &o.AppealReason, &o.AppealedAt, &o.UpdatedAt, &o.CancellationReason, &o.CompletedAt, &o.CreatedAt, &o.PaymentDetails)
	return &o, err
}

func (r *P2PRepo) CreateOrder(ctx context.Context, takerID, listingID, amountRaw, idempotencyKey string) (*models.P2POrder, error) {
	return r.CreateOrderWithPayment(ctx, takerID, listingID, amountRaw, "", idempotencyKey)
}

func (r *P2PRepo) CreateOrderWithPayment(ctx context.Context, takerID, listingID, amountRaw, selectedMethod, idempotencyKey string) (*models.P2POrder, error) {
	if err := validateP2PAmount(amountRaw); err != nil {
		return nil, err
	}
	key, err := validateIdempotencyKey(idempotencyKey, false)
	if err != nil {
		return nil, err
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err = r.ledger.lockUser(ctx, tx, takerID); err != nil {
		return nil, err
	}
	if key != "" {
		existing, e := scanOrder(tx.QueryRow(ctx, orderSelect+` WHERE taker_id=$1 AND idempotency_key=$2`, takerID, key))
		if e == nil {
			if existing.ListingID != listingID || existing.AmountRaw != amountRaw {
				return nil, ErrP2PIdempotencyKey
			}
			if err = tx.Commit(ctx); err != nil {
				return nil, err
			}
			return existing, nil
		}
		if e != pgx.ErrNoRows {
			return nil, e
		}
	}

	var creatorID, side, asset, remaining, price, fiat, minOrderFiat, maxOrderFiat, status, source, feeModel string
	var methods []string
	err = tx.QueryRow(ctx, `SELECT seller_id,side,asset,remaining_raw::text,price::text,fiat_currency,min_order_fiat::text,max_order_fiat::text,payment_methods,status,funding_source,fee_model FROM p2p_listings WHERE id=$1 FOR UPDATE`, listingID).Scan(&creatorID, &side, &asset, &remaining, &price, &fiat, &minOrderFiat, &maxOrderFiat, &methods, &status, &source, &feeModel)
	if err == pgx.ErrNoRows {
		return nil, ErrP2PNotFound
	}
	if err != nil {
		return nil, err
	}
	if takerID == creatorID {
		return nil, ErrP2PSelfPurchase
	}
	if selectedMethod == "" && len(methods) > 0 {
		selectedMethod = methods[0]
	}
	allowedMethod := false
	for _, method := range methods {
		if method == selectedMethod {
			allowedMethod = true
			break
		}
	}
	if !allowedMethod {
		return nil, fmt.Errorf("select one of the ad's payment methods")
	}
	have, _ := new(big.Int).SetString(remaining, 10)
	want, _ := new(big.Int).SetString(amountRaw, 10)
	if status != "ACTIVE" || have.Cmp(want) < 0 {
		return nil, ErrP2PUnavailable
	}
	orderFiat, err := p2pFiatValue(amountRaw, price)
	if err != nil {
		return nil, err
	}
	orderFiat, _ = new(big.Rat).SetString(orderFiat.FloatString(2))
	minimum, _ := new(big.Rat).SetString(minOrderFiat)
	maximum, _ := new(big.Rat).SetString(maxOrderFiat)
	if orderFiat.Cmp(minimum) < 0 || orderFiat.Cmp(maximum) > 0 {
		return nil, fmt.Errorf("order value must be between %s %s and %s %s", fiat, minOrderFiat, fiat, maxOrderFiat)
	}
	remainingAfter := new(big.Int).Sub(new(big.Int).Set(have), want)
	if remainingAfter.Sign() > 0 {
		remainingFiat, valueErr := p2pFiatValue(remainingAfter.String(), price)
		if valueErr != nil {
			return nil, valueErr
		}
		remainingFiat, _ = new(big.Rat).SetString(remainingFiat.FloatString(2))
		if remainingFiat.Cmp(minimum) < 0 {
			return nil, fmt.Errorf("order would leave less than the ad's minimum; take the full remaining amount")
		}
	}

	sellerID, buyerID := creatorID, takerID
	if side == "BUY" {
		sellerID, buyerID = takerID, creatorID
	}
	var paymentAccountName, paymentAccountID, paymentBankName, paymentIFSCCode, paymentInstructions string
	var paymentDetails map[string]string
	if err = tx.QueryRow(ctx, `SELECT account_name,account_identifier,bank_name,ifsc_code,instructions,details FROM p2p_payment_accounts WHERE user_id=$1 AND method=$2`, sellerID, selectedMethod).Scan(&paymentAccountName, &paymentAccountID, &paymentBankName, &paymentIFSCCode, &paymentInstructions, &paymentDetails); err == pgx.ErrNoRows {
		return nil, fmt.Errorf("%w: %s", ErrP2PPaymentAccount, selectedMethod)
	} else if err != nil {
		return nil, err
	}
	buyerFeeRaw, sellerFeeRaw, buyerCreditRaw, sellerDebitRaw := "0", "0", amountRaw, amountRaw
	if feeModel == p2pFeeModelBI2XUSD {
		buyerRate := r.fees.EffectiveRate(ctx, feeconfig.KeyP2PBuyer, buyerID)
		sellerRate := r.fees.EffectiveRate(ctx, feeconfig.KeyP2PSeller, sellerID)
		buyerFeeRaw, sellerFeeRaw, buyerCreditRaw, sellerDebitRaw, err = p2pBI2XUSDSettlement(amountRaw, buyerRate, sellerRate)
		if err != nil {
			return nil, err
		}
	}
	if side == "BUY" {
		if err = r.lockWallet(ctx, tx, sellerID, asset); err != nil {
			return nil, err
		}
		tag, e := tx.Exec(ctx, `UPDATE p2p_wallet_balances SET available_raw=available_raw-$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2 AND available_raw >= $3::numeric`, sellerID, asset, sellerDebitRaw)
		if e != nil {
			return nil, e
		}
		if tag.RowsAffected() != 1 {
			return nil, fmt.Errorf("insufficient available %s in P2P wallet", asset)
		}
	} else if source == p2pFundingWallet {
		if err = r.lockWallet(ctx, tx, sellerID, asset); err != nil {
			return nil, err
		}
		tag, e := tx.Exec(ctx, `UPDATE p2p_wallet_balances SET reserved_raw=reserved_raw-$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2 AND reserved_raw >= $3::numeric`, sellerID, asset, sellerDebitRaw)
		if e != nil {
			return nil, e
		}
		if tag.RowsAffected() != 1 {
			return nil, fmt.Errorf("seller P2P %s is not reserved for this listing", asset)
		}
	} else {
		// P2P-M4: the MAIN_WALLET_LEGACY branch was removed here after
		// confirming no listing still uses that pre-P2P-wallet funding
		// source (see CancelListing's matching removal for the same reason).
		return nil, fmt.Errorf("unsupported P2P listing funding source")
	}

	if _, err = tx.Exec(ctx, `UPDATE p2p_listings SET remaining_raw=remaining_raw-$2::numeric,status=CASE WHEN remaining_raw-$2::numeric=0 THEN 'FILLED' ELSE status END,updated_at=now() WHERE id=$1`, listingID, amountRaw); err != nil {
		return nil, err
	}
	order, err := r.insertOrder(ctx, tx, listingID, sellerID, buyerID, takerID, asset, amountRaw, buyerFeeRaw, sellerFeeRaw, buyerCreditRaw, sellerDebitRaw, feeModel, price, fiat, selectedMethod, paymentAccountName, paymentAccountID, paymentBankName, paymentIFSCCode, paymentInstructions, paymentDetails, key)
	if err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_wallet_entries(user_id,listing_id,order_id,kind,asset,amount_raw) VALUES($1,$2,$3,'p2p_to_order',$4,$5)`, sellerID, listingID, order.ID, asset, sellerDebitRaw); err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_order_events(order_id,actor_id,kind,metadata) VALUES($1,$2,'order_created',jsonb_build_object('paymentMethod',$3::text))`, order.ID, takerID, selectedMethod); err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_order_messages(order_id,body,is_system) VALUES($1,'Order created. Complete payment before the deadline.',true)`, order.ID); err != nil {
		return nil, err
	}
	if err = tx.Commit(ctx); err != nil {
		return nil, err
	}
	return order, nil
}

func (r *P2PRepo) insertOrder(ctx context.Context, tx pgx.Tx, listingID, sellerID, buyerID, takerID, asset, amountRaw, buyerFeeRaw, sellerFeeRaw, buyerCreditRaw, sellerDebitRaw, feeModel, price, fiat, method, paymentAccountName, paymentAccountID, paymentBankName, paymentIFSCCode, paymentInstructions string, paymentDetails map[string]string, key string) (*models.P2POrder, error) {
	if paymentDetails == nil {
		paymentDetails = map[string]string{}
	}
	var dbKey any
	if key != "" {
		dbKey = key
	}
	// buyer_fee_raw and seller_fee_raw are bound separately ($7, $8) rather
	// than sharing one placeholder — a per-side discount means the two fees
	// are no longer guaranteed equal (see p2pBI2XUSDSettlement).
	q := `WITH amounts AS (SELECT round(($6::numeric/1000000)*$12::numeric,8) AS gross)
	INSERT INTO p2p_orders(listing_id,seller_id,buyer_id,taker_id,asset,amount_raw,escrow_raw,price,fiat_currency,gross_amount,buyer_fee,seller_fee,buyer_payable,seller_receivable,buyer_fee_raw,seller_fee_raw,buyer_credit_raw,seller_debit_raw,fee_model,payment_method,payment_account_name,payment_account_identifier,payment_bank_name,payment_ifsc_code,payment_instructions,buyer_credit,seller_debit,fiat_amount,buyer_fee_fiat,seller_fee_fiat,buyer_pays_fiat,seller_receives_fiat,status,idempotency_key,expires_at,payment_details)
	SELECT $1,$2,$3,$4,$5,$6,$10,$12,$13,gross,0,0,gross,gross,$7,$8,$9,$10,$11,$14,$15,$16,$17,$18,$19,$9,$10,gross,0,0,gross,gross,'pending_payment',$20,$21,$22::jsonb FROM amounts
	RETURNING id,listing_id,seller_id,buyer_id,asset,amount_raw::text,escrow_raw::text,price::text,fiat_currency,gross_amount::text,buyer_fee::text,seller_fee::text,buyer_payable::text,seller_receivable::text,buyer_fee_raw::text,seller_fee_raw::text,buyer_credit_raw::text,seller_debit_raw::text,payment_method,payment_account_name,payment_account_identifier,payment_bank_name,payment_ifsc_code,payment_instructions,status,expires_at,payment_marked_at,buyer_own_account_attested,appeal_available_at,COALESCE(appealed_by,''),COALESCE(appeal_reason,''),appealed_at,updated_at,COALESCE(cancellation_reason,''),completed_at,created_at,payment_details`
	return scanOrder(tx.QueryRow(ctx, q, listingID, sellerID, buyerID, takerID, asset, amountRaw, buyerFeeRaw, sellerFeeRaw, buyerCreditRaw, sellerDebitRaw, feeModel, price, fiat, method, paymentAccountName, paymentAccountID, paymentBankName, paymentIFSCCode, paymentInstructions, dbKey, time.Now().Add(15*time.Minute), paymentDetails))
}

func (r *P2PRepo) Orders(ctx context.Context, userID string) ([]models.P2POrder, error) {
	if err := r.ExpirePendingOrders(ctx, 50); err != nil {
		return nil, err
	}
	rows, err := r.pool.Query(ctx, orderSelect+` WHERE buyer_id=$1 OR seller_id=$1 ORDER BY created_at DESC`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.P2POrder{}
	for rows.Next() {
		o, e := scanOrder(rows)
		if e != nil {
			return nil, e
		}
		out = append(out, *o)
	}
	return out, rows.Err()
}

func (r *P2PRepo) MarkPaid(ctx context.Context, buyerID, orderID string) (*models.P2POrder, error) {
	return r.MarkPaidWithAttestation(ctx, buyerID, orderID, true)
}

func (r *P2PRepo) MarkPaidWithAttestation(ctx context.Context, buyerID, orderID string, attested bool) (*models.P2POrder, error) {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	o, err := scanOrder(tx.QueryRow(ctx, orderSelect+` WHERE id=$1 FOR UPDATE`, orderID))
	if err == pgx.ErrNoRows {
		return nil, ErrP2POrderNotFound
	}
	if err != nil {
		return nil, err
	}
	if o.BuyerID != buyerID {
		return nil, ErrP2PForbidden
	}
	if o.Status == P2PStatusPaymentMade {
		return o, tx.Commit(ctx)
	}
	if o.Status != P2PStatusPendingPayment {
		return nil, ErrP2PInvalidState
	}
	if !attested {
		return nil, fmt.Errorf("confirm that payment was made from your own account")
	}
	var proofCount int
	if err = tx.QueryRow(ctx, `SELECT COUNT(*) FROM p2p_order_proofs WHERE order_id=$1 AND uploader_id=$2`, orderID, buyerID).Scan(&proofCount); err != nil {
		return nil, err
	}
	if proofCount == 0 {
		return nil, fmt.Errorf("upload at least one payment proof before marking paid")
	}
	if !time.Now().Before(o.ExpiresAt) {
		if _, err = r.refundTx(ctx, tx, o, P2PStatusCancelled, "payment window expired", buyerID); err != nil {
			return nil, err
		}
		if err = tx.Commit(ctx); err != nil {
			return nil, err
		}
		return nil, ErrP2PExpired
	}
	if _, err = tx.Exec(ctx, `UPDATE p2p_orders SET status='payment_made',buyer_own_account_attested=true,payment_marked_at=now(),appeal_available_at=now()+interval '10 minutes',updated_at=now() WHERE id=$1`, orderID); err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_order_events(order_id,actor_id,kind) VALUES($1,$2,'payment_marked')`, orderID, buyerID); err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_order_messages(order_id,body,is_system) VALUES($1,'Buyer marked the payment as completed. Seller must verify receipt before release.',true)`, orderID); err != nil {
		return nil, err
	}
	o, err = scanOrder(tx.QueryRow(ctx, orderSelect+` WHERE id=$1`, orderID))
	if err != nil {
		return nil, err
	}
	return o, tx.Commit(ctx)
}

// ReleaseOrder settles the escrow atomically. For new orders, the seller has
// escrowed 101%, the buyer receives 99%, and both 1% BI2XUSD fees go to the
// system-owned admin P2P wallet.
func (r *P2PRepo) ReleaseOrder(ctx context.Context, sellerID, orderID string) (*models.P2POrder, error) {
	return r.releaseOrder(ctx, sellerID, orderID, false)
}

func (r *P2PRepo) releaseOrder(ctx context.Context, sellerID, orderID string, admin bool) (*models.P2POrder, error) {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	o, err := scanOrder(tx.QueryRow(ctx, orderSelect+` WHERE id=$1 FOR UPDATE`, orderID))
	if err == pgx.ErrNoRows {
		return nil, ErrP2POrderNotFound
	}
	if err != nil {
		return nil, err
	}
	if !admin && o.SellerID != sellerID {
		return nil, ErrP2PForbidden
	}
	if o.Status == P2PStatusCompleted {
		return o, tx.Commit(ctx)
	}
	allowedStatus := (!admin && o.Status == P2PStatusPaymentMade) || (admin && o.Status == P2PStatusAppeal)
	if !allowedStatus || o.EscrowRaw == "0" {
		return nil, ErrP2PInvalidState
	}
	if err = r.lockWallet(ctx, tx, o.BuyerID, o.Asset); err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `UPDATE p2p_wallet_balances SET available_raw=available_raw+$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2`, o.BuyerID, o.Asset, o.BuyerCreditRaw); err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_wallet_entries(user_id,listing_id,order_id,kind,asset,amount_raw) VALUES($1,$2,$3,'order_to_buyer',$4,$5)`, o.BuyerID, o.ListingID, o.ID, o.Asset, o.BuyerCreditRaw); err != nil {
		return nil, err
	}
	feeTotal := new(big.Int)
	buyerFee, buyerFeeOK := new(big.Int).SetString(o.BuyerFeeRaw, 10)
	sellerFee, sellerFeeOK := new(big.Int).SetString(o.SellerFeeRaw, 10)
	if !buyerFeeOK || !sellerFeeOK {
		return nil, fmt.Errorf("invalid P2P fee accounting")
	}
	feeTotal.Add(buyerFee, sellerFee)
	if feeTotal.Sign() > 0 {
		if _, err = tx.Exec(ctx, `UPDATE p2p_admin_wallet_balances SET available_raw=available_raw+$2::numeric,updated_at=now() WHERE asset=$1`, o.Asset, feeTotal.String()); err != nil {
			return nil, err
		}
		if _, err = tx.Exec(ctx, `INSERT INTO p2p_admin_wallet_entries(order_id,asset,buyer_fee_raw,seller_fee_raw,amount_raw) VALUES($1,$2,$3,$4,$5)`, o.ID, o.Asset, o.BuyerFeeRaw, o.SellerFeeRaw, feeTotal.String()); err != nil {
			return nil, err
		}
	}
	if _, err = tx.Exec(ctx, `UPDATE p2p_orders SET escrow_raw=0,status='completed',completed_at=now(),updated_at=now() WHERE id=$1`, orderID); err != nil {
		return nil, err
	}
	var actor any
	if !admin {
		actor = sellerID
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_order_events(order_id,actor_id,kind,metadata) VALUES($1,$2,'order_released',jsonb_build_object('adminResolution',$3::boolean))`, orderID, actor, admin); err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_order_messages(order_id,body,is_system) VALUES($1,'BI2XUSD was released to the buyer and fees were credited to the admin P2P wallet.',true)`, orderID); err != nil {
		return nil, err
	}
	o, err = scanOrder(tx.QueryRow(ctx, orderSelect+` WHERE id=$1`, orderID))
	if err != nil {
		return nil, err
	}
	return o, tx.Commit(ctx)
}

func (r *P2PRepo) CancelOrder(ctx context.Context, buyerID, orderID string) (*models.P2POrder, error) {
	return r.cancelOrder(ctx, buyerID, orderID, false, "cancelled by buyer")
}

func (r *P2PRepo) CancelOrderWithReason(ctx context.Context, buyerID, orderID, reason string) (*models.P2POrder, error) {
	reason = strings.TrimSpace(reason)
	if len(reason) < 3 || len(reason) > 300 {
		return nil, fmt.Errorf("cancellation reason must be 3-300 characters")
	}
	return r.cancelOrder(ctx, buyerID, orderID, false, reason)
}

func (r *P2PRepo) cancelOrder(ctx context.Context, actorID, orderID string, system bool, reason string) (*models.P2POrder, error) {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	o, err := scanOrder(tx.QueryRow(ctx, orderSelect+` WHERE id=$1 FOR UPDATE`, orderID))
	if err == pgx.ErrNoRows {
		return nil, ErrP2POrderNotFound
	}
	if err != nil {
		return nil, err
	}
	if !system && o.BuyerID != actorID {
		return nil, ErrP2PForbidden
	}
	if o.Status == P2PStatusCancelled {
		return o, tx.Commit(ctx)
	}
	if o.Status != P2PStatusPendingPayment {
		return nil, ErrP2PInvalidState
	}
	cancelledBy := actorID
	if system {
		cancelledBy = o.BuyerID
	}
	o, err = r.refundTx(ctx, tx, o, P2PStatusCancelled, reason, cancelledBy)
	if err != nil {
		return nil, err
	}
	return o, tx.Commit(ctx)
}

// refundTx is the failure path: empty escrow and return it to the seller's P2P wallet.
func (r *P2PRepo) refundTx(ctx context.Context, tx pgx.Tx, o *models.P2POrder, finalStatus, reason, cancelledBy string) (*models.P2POrder, error) {
	if o.EscrowRaw == "0" {
		return nil, ErrP2PInvalidState
	}
	var listingStatus, source, side string
	if err := tx.QueryRow(ctx, `SELECT status,funding_source,side FROM p2p_listings WHERE id=$1 FOR UPDATE`, o.ListingID).Scan(&listingStatus, &source, &side); err != nil {
		return nil, err
	}
	if err := r.lockWallet(ctx, tx, o.SellerID, o.Asset); err != nil {
		return nil, err
	}
	if side == "SELL" && source == p2pFundingWallet && listingStatus != "CANCELLED" {
		if _, err := tx.Exec(ctx, `UPDATE p2p_wallet_balances SET reserved_raw=reserved_raw+$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2`, o.SellerID, o.Asset, o.EscrowRaw); err != nil {
			return nil, err
		}
		if _, err := tx.Exec(ctx, `UPDATE p2p_listings SET remaining_raw=remaining_raw+$2::numeric,status='ACTIVE',updated_at=now() WHERE id=$1`, o.ListingID, o.AmountRaw); err != nil {
			return nil, err
		}
	} else {
		if _, err := tx.Exec(ctx, `UPDATE p2p_wallet_balances SET available_raw=available_raw+$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2`, o.SellerID, o.Asset, o.EscrowRaw); err != nil {
			return nil, err
		}
		if side == "BUY" && listingStatus != "CANCELLED" {
			if _, err := tx.Exec(ctx, `UPDATE p2p_listings SET remaining_raw=remaining_raw+$2::numeric,status='ACTIVE',updated_at=now() WHERE id=$1`, o.ListingID, o.AmountRaw); err != nil {
				return nil, err
			}
		}
	}
	if _, err := tx.Exec(ctx, `INSERT INTO p2p_wallet_entries(user_id,listing_id,order_id,kind,asset,amount_raw) VALUES($1,$2,$3,'order_refund',$4,$5)`, o.SellerID, o.ListingID, o.ID, o.Asset, o.EscrowRaw); err != nil {
		return nil, err
	}
	var cancelledByValue any
	if cancelledBy != "" {
		cancelledByValue = cancelledBy
	}
	if _, err := tx.Exec(ctx, `UPDATE p2p_orders SET escrow_raw=0,status=$2,cancellation_reason=$3,cancelled_by=$4,updated_at=now() WHERE id=$1`, o.ID, finalStatus, reason, cancelledByValue); err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx, `INSERT INTO p2p_order_events(order_id,actor_id,kind,metadata) VALUES($1,$2,$3,jsonb_build_object('reason',$4::text))`, o.ID, cancelledByValue, finalStatus, reason); err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx, `INSERT INTO p2p_order_messages(order_id,body,is_system) VALUES($1,$2,true)`, o.ID, "Order "+finalStatus+": "+reason); err != nil {
		return nil, err
	}
	return scanOrder(tx.QueryRow(ctx, orderSelect+` WHERE id=$1`, o.ID))
}

func (r *P2PRepo) ResolveAppeal(ctx context.Context, orderID, resolution string) (*models.P2POrder, error) {
	resolution = strings.ToUpper(strings.TrimSpace(resolution))
	if resolution == "RELEASE" {
		return r.releaseOrder(ctx, "", orderID, true)
	}
	if resolution != "REFUND" {
		return nil, fmt.Errorf("resolution must be RELEASE or REFUND")
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	o, err := scanOrder(tx.QueryRow(ctx, orderSelect+` WHERE id=$1 FOR UPDATE`, orderID))
	if err == pgx.ErrNoRows {
		return nil, ErrP2POrderNotFound
	}
	if err != nil {
		return nil, err
	}
	if o.Status != P2PStatusAppeal {
		return nil, ErrP2PInvalidState
	}
	o, err = r.refundTx(ctx, tx, o, P2PStatusCancelled, "admin resolved appeal in seller's favor", "")
	if err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO p2p_order_events(order_id,kind,metadata) VALUES($1,'appeal_resolved',jsonb_build_object('resolution','REFUND'))`, orderID); err != nil {
		return nil, err
	}
	return o, tx.Commit(ctx)
}

func (r *P2PRepo) ExpirePendingOrders(ctx context.Context, limit int) error {
	rows, err := r.pool.Query(ctx, `SELECT id::text FROM p2p_orders WHERE status='pending_payment' AND expires_at<=now() ORDER BY expires_at LIMIT $1`, limit)
	if err != nil {
		return err
	}
	var ids []string
	for rows.Next() {
		var id string
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for _, id := range ids {
		if _, err = r.cancelOrder(ctx, "", id, true, "payment window expired"); err != nil && !errors.Is(err, ErrP2PInvalidState) {
			return err
		}
	}
	return nil
}

func (r *P2PRepo) CancelListing(ctx context.Context, sellerID, listingID string) error {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	var asset, remaining, source, side, feeModel string
	err = tx.QueryRow(ctx, `SELECT asset,remaining_raw::text,funding_source,side,fee_model FROM p2p_listings WHERE id=$1 AND seller_id=$2 AND status='ACTIVE' FOR UPDATE`, listingID, sellerID).Scan(&asset, &remaining, &source, &side, &feeModel)
	if err == pgx.ErrNoRows {
		return ErrP2PNotFound
	}
	if err != nil {
		return err
	}
	if side == "BUY" {
		// Buy ads do not reserve the creator's BI2XUSD. A counterparty seller only
		// moves funds into escrow when accepting the ad.
	} else if source == p2pFundingWallet {
		releaseRaw := remaining
		if feeModel == p2pFeeModelBI2XUSD {
			// Release exactly what was reserved at listing-creation time: that
			// reservation used only the seller's OWN rate (buyer unknown at
			// listing time — see CreateListingWithLimits), so mirror that here
			// rather than the two-sided rate used once an order actually exists.
			sellerRate := r.fees.EffectiveRate(ctx, feeconfig.KeyP2PSeller, sellerID)
			_, _, _, releaseRaw, err = p2pBI2XUSDSettlement(remaining, decimal.Zero, sellerRate)
			if err != nil {
				return err
			}
		}
		if err = r.lockWallet(ctx, tx, sellerID, asset); err != nil {
			return err
		}
		tag, e := tx.Exec(ctx, `UPDATE p2p_wallet_balances SET reserved_raw=reserved_raw-$3::numeric,available_raw=available_raw+$3::numeric,updated_at=now() WHERE user_id=$1 AND asset=$2 AND reserved_raw >= $3::numeric`, sellerID, asset, releaseRaw)
		if e != nil {
			return e
		}
		if tag.RowsAffected() != 1 {
			return fmt.Errorf("seller P2P reservation is inconsistent")
		}
		if remaining != "0" {
			if _, err = tx.Exec(ctx, `INSERT INTO p2p_wallet_entries(user_id,listing_id,kind,asset,amount_raw) VALUES($1,$2,'listing_release',$3,$4)`, sellerID, listingID, asset, releaseRaw); err != nil {
				return err
			}
		}
	} else {
		// P2P-M4: this was the MAIN_WALLET_LEGACY funding-source branch,
		// removed after confirming no listing (live or historical) still
		// uses that pre-P2P-wallet funding source — every listing has been
		// created with p2pFundingWallet since CreateListing stopped ever
		// writing MAIN_WALLET_LEGACY. An unrecognized funding_source here
		// now means data corruption, not a legitimate legacy case.
		return fmt.Errorf("unrecognized P2P listing funding source %q", source)
	}
	if _, err = tx.Exec(ctx, `UPDATE p2p_listings SET status='CANCELLED',updated_at=now() WHERE id=$1`, listingID); err != nil {
		return err
	}
	return tx.Commit(ctx)
}
