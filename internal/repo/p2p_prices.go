package repo

import (
	"context"
	"fmt"
	"math/big"
	"regexp"
	"strings"

	"github.com/dex/dex-backend/internal/models"
)

var p2pPricePattern = regexp.MustCompile(`^\d{1,12}(\.\d{1,8})?$`)

// CurrentPrices returns the price currently in force for every asset/currency
// pair that has one — the latest row on or before today, which is exactly what
// ad creation uses (see PriceForCurrency).
func (r *P2PRepo) CurrentPrices(ctx context.Context) ([]models.P2PPrice, error) {
	rows, err := r.pool.Query(ctx, `SELECT DISTINCT ON (asset, fiat_currency) asset,fiat_currency,price::text,price_date::text,created_at FROM p2p_price_history WHERE price_date<=CURRENT_DATE ORDER BY asset, fiat_currency, price_date DESC, created_at DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.P2PPrice{}
	for rows.Next() {
		var p models.P2PPrice
		if err = rows.Scan(&p.Asset, &p.FiatCurrency, &p.Price, &p.PriceDate, &p.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// PriceHistory returns the most recent price changes for one asset/currency,
// newest first.
func (r *P2PRepo) PriceHistory(ctx context.Context, asset, currency string, limit int) ([]models.P2PPrice, error) {
	asset, err := normalizeP2PAsset(asset)
	if err != nil {
		return nil, err
	}
	currency = strings.ToUpper(strings.TrimSpace(currency))
	if !isSupportedP2PCurrency(currency) {
		return nil, fmt.Errorf("unsupported P2P currency %q", currency)
	}
	if limit <= 0 || limit > 200 {
		limit = 30
	}
	rows, err := r.pool.Query(ctx, `SELECT asset,fiat_currency,price::text,price_date::text,created_at FROM p2p_price_history WHERE asset=$1 AND fiat_currency=$2 ORDER BY price_date DESC, created_at DESC LIMIT $3`, asset, currency, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.P2PPrice{}
	for rows.Next() {
		var p models.P2PPrice
		if err = rows.Scan(&p.Asset, &p.FiatCurrency, &p.Price, &p.PriceDate, &p.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// normalizeP2PPrice validates an admin-entered price: a positive decimal with
// at most 8 decimal places (the column's scale) and no exponent/sign.
func normalizeP2PPrice(price string) (string, error) {
	price = strings.TrimSpace(price)
	if !p2pPricePattern.MatchString(price) {
		return "", fmt.Errorf("price must be a positive number with up to 8 decimal places")
	}
	if value, ok := new(big.Rat).SetString(price); !ok || value.Sign() <= 0 {
		return "", fmt.Errorf("price must be greater than zero")
	}
	return price, nil
}

// SetPrices sets today's price for the given currency on each listed asset
// (all supported assets when none are listed) and returns the resulting rows.
// The price then stays in force until an admin sets a newer one. Setting it
// again on the same day replaces that day's row; earlier days are kept as
// history. Existing ads keep the price they were posted at.
func (r *P2PRepo) SetPrices(ctx context.Context, currency string, assets []string, price string) ([]models.P2PPrice, error) {
	currency = strings.ToUpper(strings.TrimSpace(currency))
	if !isSupportedP2PCurrency(currency) {
		return nil, fmt.Errorf("unsupported P2P currency %q", currency)
	}
	price, err := normalizeP2PPrice(price)
	if err != nil {
		return nil, err
	}
	if len(assets) == 0 {
		assets = P2PAssets
	}
	seen := map[string]bool{}
	clean := make([]string, 0, len(assets))
	for _, asset := range assets {
		asset, err = normalizeP2PAsset(asset)
		if err != nil {
			return nil, err
		}
		if !seen[asset] {
			seen[asset] = true
			clean = append(clean, asset)
		}
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	out := make([]models.P2PPrice, 0, len(clean))
	for _, asset := range clean {
		var p models.P2PPrice
		err = tx.QueryRow(ctx, `INSERT INTO p2p_price_history(asset,fiat_currency,price,price_date) VALUES($1,$2,$3::numeric,CURRENT_DATE) ON CONFLICT(asset,fiat_currency,price_date) DO UPDATE SET price=EXCLUDED.price,created_at=now() RETURNING asset,fiat_currency,price::text,price_date::text,created_at`, asset, currency, price).Scan(&p.Asset, &p.FiatCurrency, &p.Price, &p.PriceDate, &p.CreatedAt)
		if err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	if err = tx.Commit(ctx); err != nil {
		return nil, err
	}
	return out, nil
}

// P2PSupportedCurrencies lists the catalog's fiat currencies in catalog order.
func P2PSupportedCurrencies() []string { return append([]string(nil), p2pCurrencyList...) }
