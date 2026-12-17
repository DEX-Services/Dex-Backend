// Package db sets up the Postgres pool and schema for the auth service.
package db

import (
	"context"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const schema = `
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE SEQUENCE IF NOT EXISTS dex_user_seq;

CREATE TABLE IF NOT EXISTS reward_campaign (
    singleton BOOLEAN PRIMARY KEY DEFAULT true CHECK (singleton),
    terms JSONB NOT NULL,
    revision INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS reward_campaigns (
    campaign_id TEXT PRIMARY KEY,
    terms JSONB NOT NULL,
    revision INTEGER NOT NULL DEFAULT 1
);
INSERT INTO reward_campaigns(campaign_id,terms,revision)
SELECT terms->>'ID',terms,revision FROM reward_campaign
WHERE coalesce(terms->>'ID','') <> ''
ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS users (
	id TEXT PRIMARY KEY DEFAULT ('DEXUSER_' || nextval('dex_user_seq')),
	wallet_address TEXT NOT NULL UNIQUE,
	wallet_type TEXT NOT NULL,
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	last_login_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS reward_activations (
 user_id TEXT REFERENCES users(id),
 campaign_id TEXT NOT NULL,
 terms JSONB NOT NULL,
 tier INTEGER NOT NULL,
 activated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
 claimed_at TIMESTAMPTZ,
 bonus_raw NUMERIC(38,0),
 PRIMARY KEY(user_id,campaign_id)
);

CREATE TABLE IF NOT EXISTS user_sessions (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
	user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	wallet_address TEXT NOT NULL,
	login_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	logout_at TIMESTAMPTZ,
	ip_address TEXT,
	user_agent TEXT
);

CREATE INDEX IF NOT EXISTS idx_users_wallet_address ON users(wallet_address);
CREATE INDEX IF NOT EXISTS idx_sessions_user_id ON user_sessions(user_id);

CREATE TABLE IF NOT EXISTS ledger_entries (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
	user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	wallet_address TEXT NOT NULL,
	kind TEXT NOT NULL,
	token TEXT NOT NULL,
	amount NUMERIC(38,0) NOT NULL,
	tx_hash TEXT,
	status TEXT NOT NULL DEFAULT 'confirmed',
	created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_ledger_tx_hash ON ledger_entries(tx_hash) WHERE tx_hash IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ledger_user_id ON ledger_entries(user_id);

-- H4: nonce-replacement for stuck withdrawal transactions. A withdrawal that
-- gets stuck waiting to be mined (network congestion, a restart mid-wait)
-- used to be retried by asking the chain for a fresh nonce — which SKIPS the
-- still-pending nonce rather than freeing it, permanently jamming every
-- withdrawal after it. Persisting the exact nonce/fee actually submitted
-- lets a retry resubmit at that SAME nonce with a higher fee (the standard
-- "speed up/replace" pattern), which is the only way to actually unstick it.
ALTER TABLE ledger_entries ADD COLUMN IF NOT EXISTS pending_nonce BIGINT;
ALTER TABLE ledger_entries ADD COLUMN IF NOT EXISTS pending_fee_cap_wei NUMERIC(78,0);
ALTER TABLE ledger_entries ADD COLUMN IF NOT EXISTS pending_tip_cap_wei NUMERIC(78,0);

CREATE TABLE IF NOT EXISTS chain_cursor (
	key TEXT PRIMARY KEY,
	block_number BIGINT NOT NULL
);

CREATE TABLE IF NOT EXISTS admin_profiles (
	login_id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	email TEXT NOT NULL,
	phone TEXT NOT NULL,
	role TEXT NOT NULL,
	updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO admin_profiles (login_id, name, email, phone, role)
VALUES ('admin', 'DEX Admin', 'admin@dex.ai', '+91 00000 00000', 'Super Admin')
ON CONFLICT (login_id) DO NOTHING;
`

// New connects to Postgres and ensures the auth schema exists.
func New(ctx context.Context, connString string) (*pgxpool.Pool, error) {
	// Startup DDL can wait behind transactions from another running instance.
	// Cancel that wait before the launcher times out and kills this process.
	ctx, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()
	slog.Info("initializing postgres", "timeout", "60s")
	// Explicitly cap pool size: four services share one Aiven Postgres
	// instance with a hard 25-connection limit (dropped from 100 — Aiven
	// plan downgrade, 2026-10-06). Without an explicit MaxConns, pgxpool
	// defaults to max(4, NumCPU()) per process, which is unbounded relative
	// to the shared limit on larger deploy hosts — exactly what caused
	// repeated "remaining connection slots are reserved for roles with the
	// SUPERUSER attribute" exhaustion the same day the limit dropped.
	// matching-engine caps at 6, bots at 4, prediction-service at 2
	// (previously completely uncapped — a second real contributor to that
	// exhaustion, not just this service); backend (heaviest HTTP/auth
	// traffic) gets 8: 8+6+4+2 = 20, leaving 5 of the 25 for Aiven's reserved
	// slots and manual psql/diagnostic sessions.
	cfg, err := pgxpool.ParseConfig(connString)
	if err != nil {
		return nil, err
	}
	cfg.MaxConns = 8
	// Release idle connections quickly so they don't sit against the limit.
	cfg.MaxConnIdleTime = 30 * time.Second
	// Safe behind PgBouncer in transaction mode: cache statement
	// descriptions client-side instead of server-side prepared statements
	// (which a transaction-mode pooler can't pin to one backend connection).
	// Works identically against a direct Postgres connection.
	cfg.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeCacheDescribe
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, err
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		return nil, fmt.Errorf("postgres connection: %w", err)
	}
	for _, migration := range []struct{ name, sql string }{
		{"legacy user IDs", migrateLegacyIDColumn},
		{"base schema", schema},
		{"user ID defaults", ensureIDDefault},
		{"wallet balances", ensureUserBalancesTable},
		{"P2P tables", ensureP2PTables},
		{"USDT to BI2XUSD", migrateUSDTToBI2XUSD},
		{"fee config tables", ensureFeeConfigTables},
		{"fee_model BIUSDB to BI2XUSD", migrateFeeModelBI2XUSD},
		{"fee_tiers biusdb_value to bi2xusd_value", migrateFeeTiersBI2XUSDValueColumn},
		{"user_balances BIUSDB to BI2XUSD", migrateUserBalancesBI2XUSDColumn},
		{"referral and affiliate tables", ensureReferralTables},
		{"platform_treasury_entries category column", ensureTreasuryEntryCategory},
		{"BI2X allocation tables", ensureBI2XAllocationTables},
		{"staking tables", ensureStakingTables},
		{"platform_treasury_entries prediction category", ensureTreasuryEntryPredictionCategory},
		{"internal balance idempotency keys table", ensureInternalIdempotencyKeysTable},
		{"prop-firm purchases table", ensurePropFirmPurchasesTable},
		{"prop-firm purchases refund automation columns", ensurePropFirmPurchaseRefundColumns},
		{"platform_treasury_entries propfirm category", ensureTreasuryEntryPropFirmCategory},
		{"engine backfill failures table", ensureEngineBackfillFailuresTable},
		{"swap pool balances tables", ensureSwapPoolTables},
		{"partner profit share tables", ensurePartnerProfitShareTables},
		{"seed partner accounts", seedPartnerAccounts},
		{"P2P multi-asset support (USDT/USDC)", ensureP2PMultiAssetSupport},
		{"user_balances market-type partition (Spot/Futures/Options)", ensureUserBalancesMarketType},
		{"Spot FOK order reservations", ensureSpotFOKReservations},
		{"engine_backfill_failures market-type partition", ensureEngineBackfillFailuresMarketType},
		{"staking wallet tables", ensureStakingWalletTables},
		{"prediction wallet tables", ensurePredictionWalletTables},
		{"P2P wallet unfund idempotency", ensureP2PWalletUnfundIdempotency},
		{"SIP/SWP plan tables", ensureSipSwpTables},
		{"P2P multi-currency support", ensureP2PMultiCurrency},
	} {
		slog.Info("running database migration", "migration", migration.name)
		if _, err := pool.Exec(ctx, migration.sql); err != nil {
			pool.Close()
			return nil, fmt.Errorf("database migration %q failed (check for blocking transactions if timed out): %w", migration.name, err)
		}
	}
	slog.Info("postgres initialization complete")
	return pool, nil
}

const ensureP2PTables = `
ALTER TABLE users ADD COLUMN IF NOT EXISTS p2p_username TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS idx_users_p2p_username_unique ON users (lower(p2p_username)) WHERE p2p_username IS NOT NULL;
CREATE OR REPLACE FUNCTION prevent_p2p_username_change() RETURNS trigger AS $$
BEGIN
	IF OLD.p2p_username IS NOT NULL AND NEW.p2p_username IS DISTINCT FROM OLD.p2p_username THEN
		RAISE EXCEPTION 'P2P username cannot be changed';
	END IF;
	RETURN NEW;
END;
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS trg_users_p2p_username_immutable ON users;
CREATE TRIGGER trg_users_p2p_username_immutable BEFORE UPDATE OF p2p_username ON users
	FOR EACH ROW EXECUTE FUNCTION prevent_p2p_username_change();

CREATE TABLE IF NOT EXISTS p2p_price_history (
	id BIGSERIAL PRIMARY KEY,
	asset TEXT NOT NULL,
	fiat_currency TEXT NOT NULL DEFAULT 'INR',
	price NUMERIC(38,8) NOT NULL CHECK (price > 0),
	price_date DATE NOT NULL DEFAULT CURRENT_DATE,
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	UNIQUE (asset, fiat_currency, price_date)
);
-- Seed an INR price only when none exists at all: prices now stay in force
-- until an admin sets a newer one (see P2PRepo.PriceForCurrency), so seeding
-- "for today" on every boot would silently override the admin's price with 100.
INSERT INTO p2p_price_history (asset, fiat_currency, price, price_date)
SELECT 'USDC', 'INR', 100, CURRENT_DATE
WHERE NOT EXISTS (SELECT 1 FROM p2p_price_history WHERE asset='USDC' AND fiat_currency='INR');
INSERT INTO p2p_price_history (asset, fiat_currency, price, price_date)
SELECT 'BI2XUSD', 'INR', 100, CURRENT_DATE
WHERE NOT EXISTS (SELECT 1 FROM p2p_price_history WHERE asset='BI2XUSD' AND fiat_currency='INR');
-- Historical price rows recorded under the pre-rename asset name. No CHECK
-- constraint here to violate (this table has none on asset), so this is a
-- data-consistency cleanup rather than a required fix — old rows would
-- otherwise just sit under the old name forever.
UPDATE p2p_price_history SET asset = 'BI2XUSD' WHERE asset = 'BIUSDB';
CREATE TABLE IF NOT EXISTS p2p_listings (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(), seller_id TEXT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
	asset TEXT NOT NULL DEFAULT 'USDC' CHECK (asset IN ('USDC','BI2XUSD')), amount_raw NUMERIC(38,0) NOT NULL CHECK (amount_raw > 0),
	remaining_raw NUMERIC(38,0) NOT NULL CHECK (remaining_raw >= 0), price NUMERIC(38,8) NOT NULL CHECK (price > 0),
	fiat_currency TEXT NOT NULL DEFAULT 'INR', payment_method TEXT NOT NULL,
	status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'FILLED', 'CANCELLED')),
	funding_source TEXT NOT NULL DEFAULT 'P2P_WALLET' CHECK (funding_source IN ('P2P_WALLET', 'MAIN_WALLET_LEGACY')),
	fee_model TEXT NOT NULL DEFAULT 'BI2XUSD_1PCT_EACH' CHECK (fee_model IN ('LEGACY_FIAT','BI2XUSD_1PCT_EACH')),
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE p2p_listings ADD COLUMN IF NOT EXISTS side TEXT NOT NULL DEFAULT 'SELL';
ALTER TABLE p2p_listings ADD COLUMN IF NOT EXISTS fee_model TEXT;
UPDATE p2p_listings SET fee_model='LEGACY_FIAT' WHERE fee_model IS NULL;
ALTER TABLE p2p_listings ALTER COLUMN fee_model SET DEFAULT 'BI2XUSD_1PCT_EACH';
ALTER TABLE p2p_listings ALTER COLUMN fee_model SET NOT NULL;
-- Must run before the CHECK constraint below is (re)added: any row still
-- holding the pre-rename 'BIUSDB_1PCT_EACH' value would fail validation
-- against a constraint that only allows the new value. This makes the data
-- fix a prerequisite of the constraint, not a follow-up migration.
UPDATE p2p_listings SET fee_model = 'BI2XUSD_1PCT_EACH' WHERE fee_model = 'BIUSDB_1PCT_EACH';
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_fee_model_check;
ALTER TABLE p2p_listings ADD CONSTRAINT p2p_listings_fee_model_check CHECK (fee_model IN ('LEGACY_FIAT','BI2XUSD_1PCT_EACH'));
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_side_check;
ALTER TABLE p2p_listings ADD CONSTRAINT p2p_listings_side_check CHECK (side IN ('BUY','SELL'));
ALTER TABLE p2p_listings ADD COLUMN IF NOT EXISTS payment_methods TEXT[];
UPDATE p2p_listings SET payment_methods=ARRAY[payment_method] WHERE payment_methods IS NULL OR cardinality(payment_methods)=0;
ALTER TABLE p2p_listings ALTER COLUMN payment_methods SET NOT NULL;
ALTER TABLE p2p_listings ADD COLUMN IF NOT EXISTS min_order_fiat NUMERIC(38,8);
ALTER TABLE p2p_listings ADD COLUMN IF NOT EXISTS max_order_fiat NUMERIC(38,8);
UPDATE p2p_listings SET
	min_order_fiat=COALESCE(min_order_fiat,LEAST(0.01,round((amount_raw/1000000)*price,2))),
	max_order_fiat=COALESCE(max_order_fiat,round((amount_raw/1000000)*price,2));
ALTER TABLE p2p_listings ALTER COLUMN min_order_fiat SET NOT NULL;
ALTER TABLE p2p_listings ALTER COLUMN max_order_fiat SET NOT NULL;
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_order_limits_check;
ALTER TABLE p2p_listings ADD CONSTRAINT p2p_listings_order_limits_check CHECK (
	min_order_fiat > 0 AND max_order_fiat >= min_order_fiat
	AND max_order_fiat <= round((amount_raw/1000000)*price,2)
);
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_payment_method_check;
-- The allowed payment-method set is no longer a CHECK constraint: methods now
-- span many countries (see repo/p2p_catalog.go, which is the single source of
-- truth and validates on every write), and re-adding a hard-coded list here on
-- every boot would fail as soon as a row used a newer method.
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_payment_methods_check;
ALTER TABLE p2p_listings ADD CONSTRAINT p2p_listings_payment_methods_check CHECK (cardinality(payment_methods) > 0);
CREATE INDEX IF NOT EXISTS idx_p2p_listings_active ON p2p_listings (created_at DESC) WHERE status = 'ACTIVE';
CREATE INDEX IF NOT EXISTS idx_p2p_listings_seller ON p2p_listings (seller_id, created_at DESC);
CREATE TABLE IF NOT EXISTS p2p_orders (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(), listing_id UUID NOT NULL REFERENCES p2p_listings(id) ON DELETE RESTRICT,
	seller_id TEXT NOT NULL REFERENCES users(id) ON DELETE RESTRICT, buyer_id TEXT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
	asset TEXT NOT NULL, amount_raw NUMERIC(38,0) NOT NULL CHECK (amount_raw > 0), price NUMERIC(38,8) NOT NULL CHECK (price > 0),
	fiat_currency TEXT NOT NULL, gross_amount NUMERIC(38,8) NOT NULL, buyer_fee NUMERIC(38,8) NOT NULL,
	seller_fee NUMERIC(38,8) NOT NULL, buyer_payable NUMERIC(38,8) NOT NULL, seller_receivable NUMERIC(38,8) NOT NULL,
	payment_method TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending_payment',
	escrow_raw NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (escrow_raw >= 0),
	buyer_fee_raw NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (buyer_fee_raw >= 0),
	seller_fee_raw NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (seller_fee_raw >= 0),
	buyer_credit_raw NUMERIC(38,0) NOT NULL DEFAULT 1 CHECK (buyer_credit_raw > 0),
	seller_debit_raw NUMERIC(38,0) NOT NULL DEFAULT 1 CHECK (seller_debit_raw > 0),
	fee_model TEXT NOT NULL DEFAULT 'BI2XUSD_1PCT_EACH' CHECK (fee_model IN ('LEGACY_FIAT','BI2XUSD_1PCT_EACH')),
	idempotency_key TEXT, expires_at TIMESTAMPTZ NOT NULL DEFAULT (now() + interval '15 minutes'),
	cancellation_reason TEXT, completed_at TIMESTAMPTZ,
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now(), CHECK (buyer_id <> seller_id)
);
CREATE INDEX IF NOT EXISTS idx_p2p_orders_buyer ON p2p_orders (buyer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_p2p_orders_seller ON p2p_orders (seller_id, created_at DESC);

-- Compatibility for the P2P order table that existed before listings were introduced.
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS listing_id UUID REFERENCES p2p_listings(id) ON DELETE RESTRICT;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS amount_raw NUMERIC(38,0);
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS fiat_currency TEXT DEFAULT 'INR';
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS buyer_payable NUMERIC(38,8);
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS seller_receivable NUMERIC(38,8);
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS buyer_credit NUMERIC(38,0) NOT NULL DEFAULT 1;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS seller_debit NUMERIC(38,0) NOT NULL DEFAULT 1;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS fiat_amount NUMERIC(38,8);
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS buyer_fee_fiat NUMERIC(38,8) NOT NULL DEFAULT 0;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS seller_fee_fiat NUMERIC(38,8) NOT NULL DEFAULT 0;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS buyer_pays_fiat NUMERIC(38,8) NOT NULL DEFAULT 0;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS seller_receives_fiat NUMERIC(38,8) NOT NULL DEFAULT 0;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS escrow_raw NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS idempotency_key TEXT;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ NOT NULL DEFAULT (now() + interval '15 minutes');
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS cancellation_reason TEXT;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS cancelled_by TEXT REFERENCES users(id) ON DELETE RESTRICT;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS payment_account_name TEXT NOT NULL DEFAULT '';
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS payment_account_identifier TEXT NOT NULL DEFAULT '';
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS payment_bank_name TEXT NOT NULL DEFAULT '';
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS payment_ifsc_code TEXT NOT NULL DEFAULT '';
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS payment_instructions TEXT NOT NULL DEFAULT '';
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS payment_marked_at TIMESTAMPTZ;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS buyer_own_account_attested BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS appeal_available_at TIMESTAMPTZ;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS appealed_by TEXT REFERENCES users(id) ON DELETE RESTRICT;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS appeal_reason TEXT;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS appealed_at TIMESTAMPTZ;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS buyer_fee_raw NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS seller_fee_raw NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS buyer_credit_raw NUMERIC(38,0);
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS seller_debit_raw NUMERIC(38,0);
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS fee_model TEXT;
UPDATE p2p_orders SET fee_model='LEGACY_FIAT' WHERE fee_model IS NULL;
UPDATE p2p_orders SET buyer_credit_raw=COALESCE(buyer_credit_raw,amount_raw,buyer_credit),seller_debit_raw=COALESCE(seller_debit_raw,escrow_raw,amount_raw,seller_debit);
ALTER TABLE p2p_orders ALTER COLUMN buyer_credit_raw SET NOT NULL;
ALTER TABLE p2p_orders ALTER COLUMN seller_debit_raw SET NOT NULL;
ALTER TABLE p2p_orders ALTER COLUMN fee_model SET DEFAULT 'BI2XUSD_1PCT_EACH';
ALTER TABLE p2p_orders ALTER COLUMN fee_model SET NOT NULL;
-- Must run before the CHECK constraint below is (re)added — see the
-- identical comment on p2p_listings above.
UPDATE p2p_orders SET fee_model = 'BI2XUSD_1PCT_EACH' WHERE fee_model = 'BIUSDB_1PCT_EACH';
ALTER TABLE p2p_orders DROP CONSTRAINT IF EXISTS p2p_orders_fee_model_check;
ALTER TABLE p2p_orders ADD CONSTRAINT p2p_orders_fee_model_check CHECK (fee_model IN ('LEGACY_FIAT','BI2XUSD_1PCT_EACH'));
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS taker_id TEXT REFERENCES users(id) ON DELETE RESTRICT;
UPDATE p2p_orders o SET taker_id=CASE WHEN l.side='BUY' THEN o.seller_id ELSE o.buyer_id END
	FROM p2p_listings l WHERE o.listing_id=l.id AND o.taker_id IS NULL;
-- A short-lived P2P implementation used initiator_id for the same actor now
-- represented by taker_id. Preserve its values, then remove the stale NOT
-- NULL column so current order inserts are not rejected.
DO $legacy_initiator$
BEGIN
	IF EXISTS (
		SELECT 1 FROM information_schema.columns
		WHERE table_schema=current_schema() AND table_name='p2p_orders' AND column_name='initiator_id'
	) THEN
		EXECUTE 'UPDATE p2p_orders SET taker_id=COALESCE(taker_id,initiator_id::text) WHERE taker_id IS NULL';
		EXECUTE 'ALTER TABLE p2p_orders DROP COLUMN initiator_id';
	END IF;
END $legacy_initiator$;

-- Listings created before the dedicated P2P wallet existed still reserve
-- user_balances.USDC_locked. Keep that funding source explicit so they can
-- finish or cancel safely without silently treating those funds as P2P funds.
ALTER TABLE p2p_listings ADD COLUMN IF NOT EXISTS funding_source TEXT;
UPDATE p2p_listings SET funding_source='MAIN_WALLET_LEGACY' WHERE funding_source IS NULL;
ALTER TABLE p2p_listings ALTER COLUMN funding_source SET DEFAULT 'P2P_WALLET';
ALTER TABLE p2p_listings ALTER COLUMN funding_source SET NOT NULL;
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_funding_source_check;
ALTER TABLE p2p_listings ADD CONSTRAINT p2p_listings_funding_source_check
	CHECK (funding_source IN ('P2P_WALLET','MAIN_WALLET_LEGACY'));
-- Must run before the CHECK constraint below: any row still holding the raw
-- pre-rename literal 'BIUSDB' in its asset column would fail validation
-- against a constraint that only allows 'BI2XUSD'.
UPDATE p2p_listings SET asset = 'BI2XUSD' WHERE asset = 'BIUSDB';
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_asset_check;
ALTER TABLE p2p_listings ADD CONSTRAINT p2p_listings_asset_check CHECK (asset IN ('USDC','BI2XUSD'));

UPDATE p2p_orders SET
	amount_raw = COALESCE(amount_raw, buyer_credit, seller_debit, gross_amount),
	fiat_currency = COALESCE(fiat_currency, 'INR'),
	fiat_amount = COALESCE(fiat_amount, round((COALESCE(amount_raw, buyer_credit, seller_debit, gross_amount) / 1000000) * price, 8)),
	buyer_payable = COALESCE(buyer_payable, NULLIF(buyer_pays_fiat, 0), round(((COALESCE(amount_raw, buyer_credit, seller_debit, gross_amount) / 1000000) * price) * 1.01, 8)),
	seller_receivable = COALESCE(seller_receivable, NULLIF(seller_receives_fiat, 0), round(((COALESCE(amount_raw, buyer_credit, seller_debit, gross_amount) / 1000000) * price) * .99, 8));

UPDATE p2p_orders SET
	gross_amount = fiat_amount,
	buyer_fee = COALESCE(NULLIF(buyer_fee_fiat, 0), round(fiat_amount * .01, 8)),
	seller_fee = COALESCE(NULLIF(seller_fee_fiat, 0), round(fiat_amount * .01, 8)),
	buyer_fee_fiat = COALESCE(NULLIF(buyer_fee_fiat, 0), round(fiat_amount * .01, 8)),
	seller_fee_fiat = COALESCE(NULLIF(seller_fee_fiat, 0), round(fiat_amount * .01, 8)),
	buyer_pays_fiat = buyer_payable,
	seller_receives_fiat = seller_receivable;

ALTER TABLE p2p_orders ALTER COLUMN amount_raw SET NOT NULL;
ALTER TABLE p2p_orders ALTER COLUMN fiat_currency SET NOT NULL;
ALTER TABLE p2p_orders ALTER COLUMN buyer_payable SET NOT NULL;
ALTER TABLE p2p_orders ALTER COLUMN seller_receivable SET NOT NULL;
-- Must run before the CHECK constraint below — see the identical comment on
-- p2p_listings above.
UPDATE p2p_orders SET asset = 'BI2XUSD' WHERE asset = 'BIUSDB';
ALTER TABLE p2p_orders DROP CONSTRAINT IF EXISTS p2p_orders_asset_check;
ALTER TABLE p2p_orders ADD CONSTRAINT p2p_orders_asset_check CHECK (asset IN ('USDC','BI2XUSD'));
ALTER TABLE p2p_orders DROP CONSTRAINT IF EXISTS p2p_orders_payment_method_check;
-- (no CHECK re-added: payment methods are validated against repo/p2p_catalog.go)
ALTER TABLE p2p_orders DROP CONSTRAINT IF EXISTS p2p_orders_status_check;
UPDATE p2p_orders SET status='completed',completed_at=COALESCE(completed_at,created_at),escrow_raw=0
	WHERE status='COMPLETED';
ALTER TABLE p2p_orders ADD CONSTRAINT p2p_orders_status_check
	CHECK (status IN ('completed','pending_payment','payment_made','cancelled','appeal'));
ALTER TABLE p2p_orders DROP CONSTRAINT IF EXISTS p2p_orders_escrow_raw_check;
ALTER TABLE p2p_orders ADD CONSTRAINT p2p_orders_escrow_raw_check CHECK (escrow_raw >= 0);
CREATE UNIQUE INDEX IF NOT EXISTS idx_p2p_orders_idempotency
	ON p2p_orders (buyer_id,idempotency_key) WHERE idempotency_key IS NOT NULL;
DROP INDEX IF EXISTS idx_p2p_orders_idempotency;
CREATE UNIQUE INDEX IF NOT EXISTS idx_p2p_orders_taker_idempotency
	ON p2p_orders (taker_id,idempotency_key) WHERE taker_id IS NOT NULL AND idempotency_key IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_p2p_orders_expiry
	ON p2p_orders (expires_at) WHERE status='pending_payment';

CREATE TABLE IF NOT EXISTS p2p_wallet_balances (
	user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	asset TEXT NOT NULL DEFAULT 'USDC' CHECK (asset IN ('USDC','BI2XUSD')),
	available_raw NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (available_raw >= 0),
	reserved_raw NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (reserved_raw >= 0),
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	PRIMARY KEY (user_id,asset)
);

CREATE TABLE IF NOT EXISTS p2p_wallet_entries (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
	user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	listing_id UUID REFERENCES p2p_listings(id) ON DELETE SET NULL,
	order_id UUID REFERENCES p2p_orders(id) ON DELETE SET NULL,
	kind TEXT NOT NULL,
	asset TEXT NOT NULL DEFAULT 'USDC' CHECK (asset IN ('USDC','BI2XUSD')),
	amount_raw NUMERIC(38,0) NOT NULL CHECK (amount_raw > 0),
	idempotency_key TEXT,
	created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_p2p_wallet_entries_user
	ON p2p_wallet_entries (user_id,created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS idx_p2p_wallet_fund_idempotency
	ON p2p_wallet_entries (user_id,kind,idempotency_key)
	WHERE kind='main_to_p2p' AND idempotency_key IS NOT NULL;
-- Must run before the CHECK constraints below — see the identical comment
-- on p2p_listings above.
UPDATE p2p_wallet_balances SET asset = 'BI2XUSD' WHERE asset = 'BIUSDB';
UPDATE p2p_wallet_entries SET asset = 'BI2XUSD' WHERE asset = 'BIUSDB';
ALTER TABLE p2p_wallet_balances DROP CONSTRAINT IF EXISTS p2p_wallet_balances_asset_check;
ALTER TABLE p2p_wallet_balances ADD CONSTRAINT p2p_wallet_balances_asset_check CHECK (asset IN ('USDC','BI2XUSD'));
ALTER TABLE p2p_wallet_entries DROP CONSTRAINT IF EXISTS p2p_wallet_entries_asset_check;
ALTER TABLE p2p_wallet_entries ADD CONSTRAINT p2p_wallet_entries_asset_check CHECK (asset IN ('USDC','BI2XUSD'));

-- System-owned fee wallet. It deliberately has no user_id: customers cannot
-- authenticate as or spend from this account through the P2P wallet APIs.
CREATE TABLE IF NOT EXISTS p2p_admin_wallet_balances (
	asset TEXT PRIMARY KEY CHECK (asset = 'BI2XUSD'),
	available_raw NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (available_raw >= 0),
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS p2p_admin_wallet_entries (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
	order_id UUID NOT NULL REFERENCES p2p_orders(id) ON DELETE RESTRICT,
	asset TEXT NOT NULL CHECK (asset = 'BI2XUSD'),
	buyer_fee_raw NUMERIC(38,0) NOT NULL CHECK (buyer_fee_raw >= 0),
	seller_fee_raw NUMERIC(38,0) NOT NULL CHECK (seller_fee_raw >= 0),
	amount_raw NUMERIC(38,0) NOT NULL CHECK (amount_raw > 0),
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	UNIQUE(order_id)
);
-- The two CREATE TABLE IF NOT EXISTS above are no-ops on a database where
-- these tables already exist from before the rename — their CHECK
-- constraints (baked into the column definition, not added separately)
-- still require the literal 'BIUSDB' on such a database, and the existing
-- admin-wallet row's primary key is still literally 'BIUSDB'. Both must be
-- fixed explicitly: rename the row's data first, then swap the constraint,
-- exactly the same ordering requirement as every other asset-check rename
-- above (data before constraint, or the ADD CONSTRAINT fails validation).
--
-- Widened to also allow 'USDC'/'USDT' here (not just 'BI2XUSD') so this
-- step — which re-runs, unconditionally, on every single db.New call, not
-- just once — stays consistent with ensureP2PMultiAssetSupport's later,
-- final widening of the same two constraints. Before this fix, every
-- subsequent app restart silently re-narrowed the constraint straight back
-- to 'BI2XUSD'-only immediately after ensureP2PMultiAssetSupport had just
-- widened it, which was harmless only until a USDT/USDC row actually
-- existed — at that point this line made every future migration run fail
-- outright (confirmed via TestP2PWalletBI2XUSDEscrowSuccess, which
-- deliberately re-runs db.New a second time against an already-migrated
-- schema, exactly the scenario this line broke).
ALTER TABLE p2p_admin_wallet_balances DROP CONSTRAINT IF EXISTS p2p_admin_wallet_balances_asset_check;
UPDATE p2p_admin_wallet_balances SET asset = 'BI2XUSD' WHERE asset = 'BIUSDB';
ALTER TABLE p2p_admin_wallet_balances ADD CONSTRAINT p2p_admin_wallet_balances_asset_check CHECK (asset IN ('USDC','USDT','BI2XUSD'));
ALTER TABLE p2p_admin_wallet_entries DROP CONSTRAINT IF EXISTS p2p_admin_wallet_entries_asset_check;
UPDATE p2p_admin_wallet_entries SET asset = 'BI2XUSD' WHERE asset = 'BIUSDB';
ALTER TABLE p2p_admin_wallet_entries ADD CONSTRAINT p2p_admin_wallet_entries_asset_check CHECK (asset IN ('USDC','USDT','BI2XUSD'));
INSERT INTO p2p_admin_wallet_balances(asset) VALUES('BI2XUSD') ON CONFLICT(asset) DO NOTHING;

CREATE TABLE IF NOT EXISTS p2p_payment_accounts (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
	user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	method TEXT NOT NULL,
	account_name TEXT NOT NULL CHECK (char_length(account_name) BETWEEN 2 AND 100),
	account_identifier TEXT NOT NULL CHECK (char_length(account_identifier) BETWEEN 2 AND 200),
	bank_name TEXT NOT NULL DEFAULT '',
	ifsc_code TEXT NOT NULL DEFAULT '',
	instructions TEXT NOT NULL DEFAULT '' CHECK (char_length(instructions) <= 500),
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	UNIQUE(user_id,method)
);
ALTER TABLE p2p_payment_accounts ADD COLUMN IF NOT EXISTS bank_name TEXT NOT NULL DEFAULT '';
ALTER TABLE p2p_payment_accounts ADD COLUMN IF NOT EXISTS ifsc_code TEXT NOT NULL DEFAULT '';
ALTER TABLE p2p_payment_accounts DROP CONSTRAINT IF EXISTS p2p_payment_accounts_bank_details_check;
ALTER TABLE p2p_payment_accounts ADD CONSTRAINT p2p_payment_accounts_bank_details_check CHECK (
	method NOT IN ('Bank Transfer','NEFT','IMPS') OR (
		char_length(bank_name) BETWEEN 2 AND 100
		AND ifsc_code ~ '^[A-Z]{4}0[A-Z0-9]{6}$'
	)
);

CREATE TABLE IF NOT EXISTS p2p_order_proofs (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
	order_id UUID NOT NULL REFERENCES p2p_orders(id) ON DELETE RESTRICT,
	uploader_id TEXT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
	file_name TEXT NOT NULL,
	mime_type TEXT NOT NULL CHECK (mime_type IN ('image/jpeg','image/png','image/webp','application/pdf')),
	file_data BYTEA,
	storage_key TEXT,
	size_bytes BIGINT NOT NULL CHECK (size_bytes > 0 AND size_bytes <= 5242880),
	created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_p2p_order_proofs_order ON p2p_order_proofs(order_id,created_at);
-- P2P-M3: proofs now upload to object storage (Backblaze B2); file_data stays
-- nullable so existing rows keep working while storage_key is used for new ones.
ALTER TABLE p2p_order_proofs ALTER COLUMN file_data DROP NOT NULL;
ALTER TABLE p2p_order_proofs ADD COLUMN IF NOT EXISTS storage_key TEXT;

CREATE TABLE IF NOT EXISTS p2p_order_messages (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
	order_id UUID NOT NULL REFERENCES p2p_orders(id) ON DELETE RESTRICT,
	sender_id TEXT REFERENCES users(id) ON DELETE RESTRICT,
	body TEXT NOT NULL CHECK (char_length(body) BETWEEN 1 AND 1000),
	is_system BOOLEAN NOT NULL DEFAULT false,
	created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_p2p_order_messages_order ON p2p_order_messages(order_id,created_at);

CREATE TABLE IF NOT EXISTS p2p_order_events (
	id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
	order_id UUID NOT NULL REFERENCES p2p_orders(id) ON DELETE RESTRICT,
	actor_id TEXT REFERENCES users(id) ON DELETE RESTRICT,
	kind TEXT NOT NULL,
	metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
	created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_p2p_order_events_order ON p2p_order_events(order_id,created_at);
`

// ensureIDDefault (re)applies the DEXUSER_N default on users.id. Needed because
// the UUID->TEXT migration drops any prior default, and CREATE TABLE IF NOT EXISTS
// does not add a default to an already-existing column.
const ensureIDDefault = `
ALTER TABLE users ALTER COLUMN id SET DEFAULT ('DEXUSER_' || nextval('dex_user_seq'));
`

const ensureUserBalancesTable = `
ALTER TABLE users
	DROP COLUMN IF EXISTS "USDC",
	DROP COLUMN IF EXISTS "USDT",
	DROP COLUMN IF EXISTS "BI";

-- Every "BI"/"BI_locked" reference below (CREATE TABLE, ADD COLUMN, and the
-- legacy $wallet$ migration further down that still writes into it) must
-- stay intact: the platform's native "BI" token column is finally dropped
-- for good at the END of this migration (see the DROP COLUMN there), after
-- that legacy migration has had the chance to run on any database still
-- upgrading from the old wide-table schema. Removing it earlier here would
-- break that migration on such a database.
CREATE TABLE IF NOT EXISTS user_balances (
	balance_id BIGSERIAL PRIMARY KEY,
	user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	"USDC" NUMERIC(38,0) NOT NULL DEFAULT 0,
	"USDT" NUMERIC(38,0) NOT NULL DEFAULT 0,
	"BI" NUMERIC(38,0) NOT NULL DEFAULT 0,
	created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
	updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE user_balances ALTER COLUMN user_id TYPE TEXT USING user_id::text;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "USDC" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "USDT" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "BTC" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "BI" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "USDC_locked" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "USDT_locked" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "BTC_locked" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "BI_locked" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- BI2XUSD: the platform's internal stable quote currency, pegged 1:1 to USDT.
-- It has no on-chain contract; every market's quote leg trades in BI2XUSD.
-- USDT and USDC remain separate wallet balances until explicitly swapped.
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "BI2XUSD" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "BI2XUSD_locked" NUMERIC(38,0) NOT NULL DEFAULT 0;

-- BUSD removed: it was a dormant deposit-intake balance column never wired
-- into any market, deposit path, or swap conversion — fully retired. Any
-- lingering "BUSD"/"BUSD_locked" columns and their balances are folded into
-- BI2XUSD (the platform's real stable-quote balance) before being dropped.
DO $drop_busd$
BEGIN
	IF EXISTS (
		SELECT 1 FROM information_schema.columns
		WHERE table_schema = 'public' AND table_name = 'user_balances' AND column_name = 'BUSD'
	) THEN
		UPDATE user_balances SET "BI2XUSD" = "BI2XUSD" + "BUSD", "BI2XUSD_locked" = "BI2XUSD_locked" + "BUSD_locked";
		ALTER TABLE user_balances DROP COLUMN "BUSD";
		ALTER TABLE user_balances DROP COLUMN IF EXISTS "BUSD_locked";
	END IF;
END $drop_busd$;

-- ETH, SOL, and BNB columns removed: the SPOT markets they backed
-- (ETH-BI2XUSD/SOL-BI2XUSD/BNB-BI2XUSD) were removed in the 2026-09-12
-- restructure — ETH and SOL now trade FUTURES-only (settled entirely in
-- BI2XUSD, never touching a base-asset column; see
-- matching-engine/internal/settlement/futures.go), and BNB has no market at
-- all any more. Unlike BUSD above, there is no equivalent asset to fold
-- these into (ETH/SOL/BNB are not interchangeable with BI2XUSD), so this
-- drops them outright rather than attempting a conversion.
ALTER TABLE user_balances DROP COLUMN IF EXISTS "ETH";
ALTER TABLE user_balances DROP COLUMN IF EXISTS "ETH_locked";
ALTER TABLE user_balances DROP COLUMN IF EXISTS "SOL";
ALTER TABLE user_balances DROP COLUMN IF EXISTS "SOL_locked";
ALTER TABLE user_balances DROP COLUMN IF EXISTS "BNB";
ALTER TABLE user_balances DROP COLUMN IF EXISTS "BNB_locked";

-- BI2X: base asset for the BI2X-BI2XUSD spot/futures pair (added 2026-09-12,
-- matching-engine's currentMarkets). Added alongside the market's own
-- registration, so deposits/MM funding never hit "unsupported asset" the way
-- ETH/SOL/BNB briefly did before their columns existed (see the ETH/SOL/BNB
-- ADD-then-DROP history below — those columns backed SPOT markets that were
-- later removed in the 2026-09-12 restructure, so the ADD is gone from here
-- and only the DROP remains).
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "BI2X" NUMERIC(38,0) NOT NULL DEFAULT 0;
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS "BI2X_locked" NUMERIC(38,0) NOT NULL DEFAULT 0;

DO $wallet$
BEGIN
	IF EXISTS (
		SELECT 1 FROM information_schema.columns
		WHERE table_schema = 'public' AND table_name = 'user_balances' AND column_name = 'asset'
	) THEN
		DROP INDEX IF EXISTS user_balances_user_asset_uidx;

		EXECUTE $migration$
			WITH migrated AS (
				SELECT
					user_id,
					MIN(balance_id) AS keep_id,
					COALESCE(SUM(CASE WHEN UPPER(REPLACE(asset, '-', '_')) = 'USDC' THEN total ELSE 0 END), 0) AS usdc,
					COALESCE(SUM(CASE WHEN UPPER(REPLACE(asset, '-', '_')) = 'USDT' THEN total ELSE 0 END), 0) AS usdt,
					COALESCE(SUM(CASE WHEN UPPER(REPLACE(asset, '-', '_')) = 'BI2XUSD' THEN total ELSE 0 END), 0) AS biusd,
					COALESCE(SUM(CASE WHEN UPPER(REPLACE(asset, '-', '_')) IN ('OUR_TOKEN', 'OURTOKEN') THEN total ELSE 0 END), 0) AS our_token,
					MIN(updated_at) AS created_at,
					MAX(updated_at) AS updated_at
				FROM user_balances
				GROUP BY user_id
			)
			UPDATE user_balances ub
			SET "USDC" = migrated.usdc,
				"USDT" = migrated.usdt,
				"BI2XUSD" = migrated.biusd,
				"BI" = migrated.our_token,
				created_at = migrated.created_at,
				updated_at = migrated.updated_at
			FROM migrated
			WHERE ub.balance_id = migrated.keep_id
		$migration$;

		EXECUTE $deduplicate$
			DELETE FROM user_balances duplicate
			USING user_balances keeper
			WHERE duplicate.user_id = keeper.user_id
				AND duplicate.balance_id > keeper.balance_id
		$deduplicate$;

		ALTER TABLE user_balances
			DROP COLUMN asset,
			DROP COLUMN available,
			DROP COLUMN locked,
			DROP COLUMN total;
	END IF;
END $wallet$;

-- Guarded by market_type's absence: ensureUserBalancesMarketType (below,
-- in the migration list) drops this exact index and replaces it with
-- user_balances_user_id_market_uidx (user_id, market_type) the moment a
-- user_balances row can legitimately have more than one row per user_id
-- (one per market pool) — see that migration's own doc comment. Once that
-- has run even once, creating THIS single-column unique index again is not
-- just redundant, it's actively wrong: real per-market rows make user_id
-- non-unique by design, and attempting to (re-)create a unique index over
-- it fails outright on that duplication (confirmed live: "could not create
-- unique index ... SQLSTATE 23505" blocked this service from starting at
-- all on an otherwise-healthy, already-migrated database — this migration
-- ran unconditionally on every single process boot, not just once, with no
-- guard against the schema having already moved past what it assumes).
DO $wallet$
BEGIN
	IF NOT EXISTS (
		SELECT 1 FROM information_schema.columns
		WHERE table_schema = 'public' AND table_name = 'user_balances' AND column_name = 'market_type'
	) THEN
		CREATE UNIQUE INDEX IF NOT EXISTS user_balances_user_id_uidx ON user_balances (user_id);
	END IF;
END $wallet$;

DO $wallet$
BEGIN
	IF NOT EXISTS (
		SELECT 1 FROM pg_constraint
		WHERE conrelid = 'user_balances'::regclass AND contype = 'f'
	) THEN
		ALTER TABLE user_balances ADD CONSTRAINT user_balances_user_id_fkey
			FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;
	END IF;
END $wallet$;

-- BI (the platform's own native token, formerly migrated from an older
-- "OUR_TOKEN"/"OURTOKEN" naming — see the $wallet$ migration block above,
-- which still needs this column to exist when it runs) removed 2026-09-13:
-- never wired into any matching-engine market, a wallet/ledger column with
-- nothing behind it, same as ETH/SOL/BNB before their removal. This drop
-- must stay AFTER the migration block above, since that block still writes
-- into "BI" on databases upgrading from the old wide-table schema.
ALTER TABLE user_balances DROP COLUMN IF EXISTS "BI";
ALTER TABLE user_balances DROP COLUMN IF EXISTS "BI_locked";
`

// migrateLegacyIDColumn converts users.id / user_sessions.user_id from UUID to TEXT
// in place (one-time, idempotent) so the new sequential DEXUSER_N id scheme fits.
// No-op once the columns are already TEXT.
const migrateLegacyIDColumn = `
DO $$
BEGIN
	IF EXISTS (
		SELECT 1 FROM information_schema.columns
		WHERE table_name = 'users' AND column_name = 'id' AND data_type = 'uuid'
	) THEN
		ALTER TABLE user_sessions DROP CONSTRAINT IF EXISTS user_sessions_user_id_fkey;
		ALTER TABLE users ALTER COLUMN id DROP DEFAULT;
		ALTER TABLE users ALTER COLUMN id TYPE TEXT USING id::text;
		ALTER TABLE user_sessions ALTER COLUMN user_id TYPE TEXT USING user_id::text;
		ALTER TABLE user_sessions ADD CONSTRAINT user_sessions_user_id_fkey
			FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;
	END IF;
END $$;
`

// migrateUSDTToBI2XUSD is the one-time conversion for the USDT→BI2XUSD currency
// switch: every market's quote leg now trades in BI2XUSD (pegged 1:1 to USDT,
// no on-chain contract of its own), so a balance sitting in the old
// tradable USDT column must move to BI2XUSD or it becomes permanently
// inaccessible to trading. Converts at 1:1 and zeroes the USDT columns.
//
// Idempotent by construction, not by a migration-log flag: it only touches
// rows where USDT (or USDT_locked) is still nonzero, which is false after
// the first successful run, so re-running on every boot is a no-op. Must
// run after `schema` has created the BI2XUSD columns.
const migrateUSDTToBI2XUSD = `
UPDATE user_balances SET
	"BI2XUSD" = "BI2XUSD" + "USDT",
	"BI2XUSD_locked" = "BI2XUSD_locked" + "USDT_locked",
	"USDT" = 0,
	"USDT_locked" = 0,
	updated_at = now()
WHERE "USDT" > 0 OR "USDT_locked" > 0;
`

// ensureFeeConfigTables creates and seeds fee_config, fee_tiers, and
// user_fee_subscriptions — the same three tables matching-engine's
// internal/feeconfig and internal/discounts packages own (see
// FEE-TIER-SYSTEM-PLAN.md). Both services share one Postgres instance and
// either may boot first, so this is written identically idempotent
// (CREATE TABLE IF NOT EXISTS, ON CONFLICT DO NOTHING) — whichever service
// starts first creates the tables/seeds the defaults, and the other just
// finds them already there.
const ensureFeeConfigTables = `
CREATE TABLE IF NOT EXISTS fee_config (
    key        TEXT PRIMARY KEY,
    rate       NUMERIC(10,6) NOT NULL,
    updated_by TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO fee_config (key, rate) VALUES
    ('spot.maker', '0.0015'),
    ('spot.taker', '0.0045'),
    ('futures.maker', '0.00015'),
    ('futures.taker', '0.00045'),
    ('p2p.buyer', '0.0025'),
    ('p2p.seller', '0.0025'),
    ('swap.in', '0'),
    ('swap.out', '0.01'),
    ('liquidation', '0.02')
ON CONFLICT (key) DO NOTHING;

CREATE TABLE IF NOT EXISTS fee_tiers (
    tier          INT PRIMARY KEY,
    bi2xusd_value NUMERIC(20,2) NOT NULL,
    discount_pct  NUMERIC(5,2) NOT NULL,
    active        BOOLEAN NOT NULL DEFAULT true
);

INSERT INTO fee_tiers (tier, bi2xusd_value, discount_pct) VALUES
    (1, '500', '5'),
    (2, '1000', '10'),
    (3, '5000', '15'),
    (4, '10000', '20'),
    (5, '20000', '25'),
    (6, '40000', '30'),
    (7, '60000', '35'),
    (8, '80000', '40'),
    (9, '100000', '45'),
    (10, '200000', '50')
ON CONFLICT (tier) DO NOTHING;

CREATE TABLE IF NOT EXISTS user_fee_subscriptions (
    id                  BIGSERIAL PRIMARY KEY,
    user_id             TEXT NOT NULL,
    tier                INT NOT NULL REFERENCES fee_tiers(tier),
    bi2x_price_snapshot NUMERIC(20,8) NOT NULL,
    bi2x_amount_paid    NUMERIC(38,0) NOT NULL,
    purchased_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at          TIMESTAMPTZ NOT NULL,
    status              TEXT NOT NULL DEFAULT 'active',
    created_by_admin    BOOLEAN NOT NULL DEFAULT false
);
CREATE INDEX IF NOT EXISTS idx_user_fee_subscriptions_lookup
    ON user_fee_subscriptions (user_id, status, expires_at);
`

// migrateFeeModelBI2XUSD is the one-time rename of the fee_model enum value
// BIUSDB_1PCT_EACH -> BI2XUSD_1PCT_EACH (part of the BIUSDB -> BI2XUSD
// identifier rename). The Go-level constant/string literal was renamed
// alongside this migration; existing rows still holding the old enum string
// must be updated too, since the CHECK constraints on both tables now only
// allow the new value.
//
// Idempotent by construction: the UPDATE only matches rows still holding the
// old value, which is none after the first successful run.
const migrateFeeModelBI2XUSD = `
UPDATE p2p_listings SET fee_model = 'BI2XUSD_1PCT_EACH' WHERE fee_model = 'BIUSDB_1PCT_EACH';
UPDATE p2p_orders SET fee_model = 'BI2XUSD_1PCT_EACH' WHERE fee_model = 'BIUSDB_1PCT_EACH';
`

// migrateFeeTiersBI2XUSDValueColumn renames fee_tiers.biusdb_value to
// bi2xusd_value (part of the BIUSDB -> BI2XUSD identifier rename). Guarded so
// it only runs if the old column still exists, so it is safe against a fresh
// database whose CREATE TABLE already used the new column name, and safe to
// re-run.
const migrateFeeTiersBI2XUSDValueColumn = `
DO $rename_fee_tiers_bi2xusd_value$
BEGIN
	IF EXISTS (
		SELECT 1 FROM information_schema.columns
		WHERE table_schema = 'public' AND table_name = 'fee_tiers' AND column_name = 'biusdb_value'
	) THEN
		ALTER TABLE public.fee_tiers RENAME COLUMN biusdb_value TO bi2xusd_value;
	END IF;
END $rename_fee_tiers_bi2xusd_value$;
`

// migrateUserBalancesBI2XUSDColumn renames the user_balances "BIUSDB" and
// "BIUSDB_locked" columns (holding real user balance data) to "BI2XUSD" and
// "BI2XUSD_locked" (part of the BIUSDB -> BI2XUSD identifier rename). Guarded
// so it only runs if the old columns still exist, so it is safe against a
// fresh database whose CREATE TABLE already used the new column names, and
// safe to re-run.
//
// Also handles a split state where BOTH "BIUSDB" (still holding the real
// data) and an empty "BI2XUSD" already coexist — this can happen if another
// service sharing this table (e.g. matching-engine, which also runs its own
// ADD COLUMN IF NOT EXISTS "BI2XUSD" as part of its own schema-ensure step)
// creates the new empty column before this migration gets a chance to
// rename the old one over it. A plain RENAME COLUMN would fail with
// "column already exists" in that case, so the empty new-name column (and
// its _locked twin) is dropped first if it holds no data, making room for
// the real rename.
const migrateUserBalancesBI2XUSDColumn = `
DO $rename_user_balances_bi2xusd$
BEGIN
	IF EXISTS (
		SELECT 1 FROM information_schema.columns
		WHERE table_schema = 'public' AND table_name = 'user_balances' AND column_name = 'BIUSDB'
	) THEN
		IF EXISTS (
			SELECT 1 FROM information_schema.columns
			WHERE table_schema = 'public' AND table_name = 'user_balances' AND column_name = 'BI2XUSD'
		) THEN
			IF (SELECT COALESCE(SUM("BI2XUSD"), 0) + COALESCE(SUM("BI2XUSD_locked"), 0) FROM public.user_balances) = 0 THEN
				ALTER TABLE public.user_balances DROP COLUMN "BI2XUSD";
				ALTER TABLE public.user_balances DROP COLUMN IF EXISTS "BI2XUSD_locked";
			ELSE
				RAISE EXCEPTION 'user_balances has both "BIUSDB" and a non-empty "BI2XUSD" column; manual reconciliation required before this migration can proceed safely';
			END IF;
		END IF;
		ALTER TABLE public.user_balances RENAME COLUMN "BIUSDB" TO "BI2XUSD";
		ALTER TABLE public.user_balances RENAME COLUMN "BIUSDB_locked" TO "BI2XUSD_locked";
	END IF;
END $rename_user_balances_bi2xusd$;
`

// ensureReferralTables creates the schema for the referral/affiliate
// revenue-share feature (see REFERRAL-AFFILIATE-PLAN.md) and the platform
// treasury tables that make it possible: spot/futures trading fees
// previously had nowhere to go once debited from the paying user (a pure
// burn) — platform_treasury_balances/entries is the first real destination
// for that revenue, and referral_codes/affiliate_links/user_referral_links/
// referral_config layer the revenue-split on top of it.
const ensureReferralTables = `
-- The platform's own fee-revenue account. All spot/futures trading fees
-- land here (minus any referral/affiliate share carved out at the same
-- moment) instead of vanishing. Mirrors p2p_admin_wallet_balances'
-- existing shape/role for P2P fees.
CREATE TABLE IF NOT EXISTS platform_treasury_balances (
    asset         TEXT PRIMARY KEY,
    available_raw NUMERIC(38,0) NOT NULL DEFAULT 0,
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO platform_treasury_balances (asset) VALUES ('BI2XUSD') ON CONFLICT (asset) DO NOTHING;

-- Audit trail: every fee collected and every referral/affiliate payout, so
-- "why does the treasury balance say X" and "why did this user's balance
-- just go up" both have a real record, not just an opaque balance change.
CREATE TABLE IF NOT EXISTS platform_treasury_entries (
    id         BIGSERIAL PRIMARY KEY,
    kind       TEXT NOT NULL CHECK (kind IN ('trading_fee', 'referral_payout', 'affiliate_payout')),
    asset      TEXT NOT NULL,
    amount_raw NUMERIC(38,0) NOT NULL,
    account_id TEXT REFERENCES users(id),
    trade_ref  TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_platform_treasury_entries_account
    ON platform_treasury_entries (account_id, created_at DESC);

-- The one global referral percentage (fixed 20% by default, admin-editable
-- for FUTURE referrals only -- see user_referral_links.share_pct, which
-- snapshots this value at signup so a later change never rewrites an
-- existing referral's terms).
CREATE TABLE IF NOT EXISTS referral_config (
    key        TEXT PRIMARY KEY,
    value      NUMERIC(5,2) NOT NULL,
    updated_by TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO referral_config (key, value) VALUES ('referral_share_pct', 20) ON CONFLICT (key) DO NOTHING;

-- One personal referral code per user, generated lazily on first request
-- (most users never share their link) rather than for every signup.
CREATE TABLE IF NOT EXISTS referral_codes (
    user_id    TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    code       TEXT NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Admin-created affiliate links, each with its own admin-chosen percentage.
-- One owner may hold multiple links (nothing in the requirements makes it
-- one-per-user, and admin-created is naturally many-to-one).
CREATE TABLE IF NOT EXISTS affiliate_links (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code          TEXT NOT NULL UNIQUE,
    owner_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    share_pct     NUMERIC(5,2) NOT NULL CHECK (share_pct >= 0 AND share_pct <= 100),
    active        BOOLEAN NOT NULL DEFAULT true,
    created_by    TEXT,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- The permanent, exclusive signup-time link: at most one earning source per
-- user, set once (during FindOrCreate's user-creation branch), never
-- updated afterward. share_pct is snapshotted at signup for the same reason
-- user_fee_subscriptions.bi2x_price_snapshot freezes a value at purchase --
-- a later admin change to referral_config or an affiliate_links.share_pct
-- must not retroactively rewrite an existing user's terms.
CREATE TABLE IF NOT EXISTS user_referral_links (
    user_id           TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    source_type       TEXT NOT NULL CHECK (source_type IN ('referral', 'affiliate')),
    referrer_id       TEXT REFERENCES users(id),
    affiliate_link_id UUID REFERENCES affiliate_links(id),
    share_pct         NUMERIC(5,2) NOT NULL,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_user_referral_links_referrer ON user_referral_links (referrer_id);
CREATE INDEX IF NOT EXISTS idx_user_referral_links_affiliate ON user_referral_links (affiliate_link_id);
`

// ensureTreasuryEntryCategory adds the category column the admin Fee Revenue
// page breaks totals down by (spot/futures/liquidation/swap) — separate from
// `kind`, which only distinguishes a trading fee from a referral/affiliate
// payout, not which trading surface the fee came from. NULL for rows written
// before this column existed (none in practice: this ships in the same
// release as the referral tables, so platform_treasury_entries is always
// empty the first time this runs) and for referral_payout/affiliate_payout
// rows, which aren't a fee-revenue category of their own.
const ensureTreasuryEntryCategory = `
DO $add_treasury_entry_category$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'platform_treasury_entries' AND column_name = 'category'
    ) THEN
        ALTER TABLE public.platform_treasury_entries ADD COLUMN category TEXT
            CHECK (category IS NULL OR category IN ('spot', 'futures', 'liquidation', 'swap'));
        CREATE INDEX IF NOT EXISTS idx_platform_treasury_entries_category
            ON public.platform_treasury_entries (category, created_at DESC);
    END IF;
END $add_treasury_entry_category$;
`

// ensureBI2XAllocationTables creates the schema for the admin-facing BI2X
// token allocation feature: a running "remaining quantity" per allocation
// category (Initial Burn, Team Reserve, Community, Airdrop, Marketing,
// Treasury Reserve, Initial Liquidity, Staking Reward), seeded from the
// fixed 500,000,000 total supply at the original 6/5/2/3/4/4/2/74 percent
// split, plus a permanent history log of every burn/distribution recorded
// against a category (each of which also decrements that category's
// remaining total — see repo.BI2XAllocationRepo.AddHistoryEntry).
//
// Plain whole-token NUMERIC, not the raw-integer-scaled NUMERIC(38,0) used
// for on-chain-mirrored wallet balances elsewhere (e.g.
// platform_treasury_balances.available_raw, user_balances) — this table is
// an admin bookkeeping/display feature over a fixed, already-minted supply,
// not a real on-chain or ledger balance subject to RawToHumanUnits-style
// unit conversion, so introducing that scale here would be a false
// consistency with a system this table isn't actually part of.
const ensureBI2XAllocationTables = `
CREATE TABLE IF NOT EXISTS bi2x_allocation_balances (
    category      TEXT PRIMARY KEY,
    remaining_qty NUMERIC(20,0) NOT NULL,
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 500,000,000 total supply at 6/5/2/3/4/4/2/74 percent -- sums to exactly
-- 500,000,000. Seeded once; ON CONFLICT DO NOTHING means a later admin
-- distribution recorded against a category (which decrements this row) is
-- never overwritten back to its starting value by a subsequent restart.
INSERT INTO bi2x_allocation_balances (category, remaining_qty) VALUES
    ('Initial Burn', 30000000),
    ('Team Reserve', 25000000),
    ('Community', 10000000),
    ('Airdrop', 15000000),
    ('Marketing', 20000000),
    ('Treasury Reserve', 20000000),
    ('Initial Liquidity', 10000000),
    ('Staking Reward', 370000000)
ON CONFLICT (category) DO NOTHING;

-- Permanent audit trail: every burn/distribution an admin records against a
-- category, so "why is Staking Reward's remaining total lower than 370M"
-- always has a real, dated answer instead of just an opaque running number.
CREATE TABLE IF NOT EXISTS bi2x_allocation_history (
    id         BIGSERIAL PRIMARY KEY,
    category   TEXT NOT NULL REFERENCES bi2x_allocation_balances(category),
    amount_qty NUMERIC(20,0) NOT NULL CHECK (amount_qty > 0),
    event_date TIMESTAMPTZ NOT NULL DEFAULT now(),
    note       TEXT,
    created_by TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_bi2x_allocation_history_category
    ON bi2x_allocation_history (category, event_date DESC);
`

// ensureStakingTables creates the schema for BI2X staking: 5% APR simple
// interest, no lock-up period, BI2X-only. A user's stake is debited straight
// out of their tradable BI2X wallet balance (see LedgerRepo.StakeBI2X) into
// a separate staking_positions row — NOT the same "locked" column used by
// order reservations elsewhere, since staked BI2X is meant to be entirely
// out of the tradable wallet, not merely held against an open order.
//
// Interest is deliberately NOT stored/accrued as a running column: simple
// interest at a fixed 5% APR is fully determined by principal_raw and
// started_at alone (interest = principal * 0.05 * hours_elapsed / 8760), so
// it's computed on demand — by the frontend for live display (see
// stakingApi.ts), and authoritatively by the backend at redeem time
// (LedgerRepo.RedeemBI2X) — rather than needing a background job to credit
// it hourly into a stored column. "Credited every hour" is satisfied by the
// number being live-recalculated continuously, not by a scheduled write.
//
// A partial redemption reduces principal_raw and pays out that portion's
// accrued interest, but leaves started_at UNCHANGED for the remainder — the
// remaining principal keeps accruing from its original start time,
// uninterrupted, per product decision (2026-09-16).
const ensureStakingTables = `
CREATE TABLE IF NOT EXISTS staking_positions (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id       TEXT NOT NULL REFERENCES users(id),
    asset         TEXT NOT NULL DEFAULT 'BI2X' CHECK (asset = 'BI2X'),
    principal_raw NUMERIC(38,0) NOT NULL CHECK (principal_raw > 0),
    apr_bps       INTEGER NOT NULL DEFAULT 500, -- 500 basis points = 5.00% APR, fixed at stake time so a later admin rate change never rewrites an existing stake's terms
    started_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    status        TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'redeemed')),
    closed_at     TIMESTAMPTZ,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_staking_positions_user
    ON staking_positions (user_id, status, started_at DESC);

-- Permanent audit trail: every stake and every (partial or full) redemption,
-- so "why did my staking position's principal change" and "how much
-- interest have I actually been paid" both have a real, dated record.
CREATE TABLE IF NOT EXISTS staking_events (
    id              BIGSERIAL PRIMARY KEY,
    position_id     UUID NOT NULL REFERENCES staking_positions(id),
    user_id         TEXT NOT NULL REFERENCES users(id),
    kind            TEXT NOT NULL CHECK (kind IN ('stake', 'redeem')),
    principal_raw   NUMERIC(38,0) NOT NULL, -- amount staked, or amount of principal redeemed
    interest_raw    NUMERIC(38,0) NOT NULL DEFAULT 0, -- 0 for 'stake' events; the interest paid out for 'redeem' events
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_staking_events_user
    ON staking_events (user_id, created_at DESC);
`

// ensureStakingWalletTables adds a dedicated staking wallet (Phase 3 of
// ~/.claude/plans/wallet-separation.md), a structural copy of P2P's own
// wallet pattern (p2p_wallet_balances/p2p_wallet_entries/FundWalletAsset in
// internal/repo/p2p.go) — staking's debit/credit activity is already
// arm's-length from the live matching engine, so it gets the simpler
// Postgres-wallet-plus-funding-transfer treatment rather than an
// engine-ledger pool like Spot/Futures (Category B vs Category A in the
// plan doc).
//
// staking_wallet_balances is single-asset (BI2X) by design — unlike P2P's
// multi-asset table, staking has never supported anything else (see
// ensureStakingTables' asset CHECK) — so it's keyed by user_id alone rather
// than (user_id, asset), with no asset column to mismatch. available_raw
// is funds moved in from the main wallet but not yet staked (fundable back
// out, or stakeable); reserved_raw mirrors P2P's naming for the amount
// currently locked into open staking_positions, kept even though nothing
// else currently reads it, so a future partial-unstake-request feature (if
// ever added) has the same reserve/release shape P2P already uses rather
// than needing its own.
//
// Stake now draws directly from this wallet's available_raw instead of
// debiting user_balances directly — a user funds the staking wallet first
// (FundStakingWalletAsset, main -> staking, mirrors FundWalletAsset), then
// Stake/Redeem move funds between this wallet's available/reserved columns
// the same way P2P's order flow does with its own wallet. Redeemed
// principal+interest lands back in this wallet's available_raw, not
// straight back into user_balances — withdrawing it to the main wallet is
// a separate, explicit transfer (FundStakingWalletAsset's logical reverse),
// consistent with the plan's "funding-transfer" pattern rather than
// Stake/Redeem silently crossing wallet boundaries on their own.
const ensureStakingWalletTables = `
CREATE TABLE IF NOT EXISTS staking_wallet_balances (
    user_id       TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    available_raw NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (available_raw >= 0),
    reserved_raw  NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (reserved_raw >= 0),
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id)
);

CREATE TABLE IF NOT EXISTS staking_wallet_entries (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    position_id     UUID REFERENCES staking_positions(id) ON DELETE SET NULL,
    kind            TEXT NOT NULL CHECK (kind IN ('main_to_staking', 'staking_to_main', 'stake', 'redeem')),
    amount_raw      NUMERIC(38,0) NOT NULL CHECK (amount_raw > 0),
    idempotency_key TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_staking_wallet_entries_user
    ON staking_wallet_entries (user_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS idx_staking_wallet_fund_idempotency
    ON staking_wallet_entries (user_id, kind, idempotency_key)
    WHERE kind IN ('main_to_staking', 'staking_to_main') AND idempotency_key IS NOT NULL;
`

// ensurePredictionWalletTables adds a dedicated prediction-market wallet
// (Phase 4 of ~/.claude/plans/wallet-separation.md) — another Category B
// wallet, same structural copy of P2P's pattern as staking's (Phase 3,
// ensureStakingWalletTables), BI2XUSD-only like staking since prediction
// markets have never supported another asset.
//
// Unlike staking, prediction-service's order flow genuinely needs a
// reserve/release cycle through this wallet's own lifetime (an order locks
// its cost, a match consumes part of the lock via a debit, an unmatched
// remainder unlocks at window-lock time) rather than staking's simpler
// single stake-then-redeem shape — so this wallet's kind values mirror the
// full P2P vocabulary (lock/unlock/debit/credit) instead of staking's
// narrower stake/redeem pair. fee_entries records each maker/taker fee
// charged, kept separate from amount_raw's CHECK(>0) on the main entries
// table so a fee of exactly 0 (no fee configured) doesn't need a workaround.
//
// position_ref is a free-text tag (prediction-service's own order/fill id),
// not a foreign key — this wallet has no reason to depend on
// prediction-service's schema, which lives in a separate database/service
// entirely (unlike staking, which lives in this same database and can
// reference staking_positions directly).
const ensurePredictionWalletTables = `
CREATE TABLE IF NOT EXISTS prediction_wallet_balances (
    user_id       TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    available_raw NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (available_raw >= 0),
    reserved_raw  NUMERIC(38,0) NOT NULL DEFAULT 0 CHECK (reserved_raw >= 0),
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id)
);

CREATE TABLE IF NOT EXISTS prediction_wallet_entries (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    position_ref    TEXT,
    kind            TEXT NOT NULL CHECK (kind IN ('main_to_prediction', 'prediction_to_main', 'lock', 'unlock', 'debit', 'credit', 'fee')),
    amount_raw      NUMERIC(38,0) NOT NULL CHECK (amount_raw > 0),
    idempotency_key TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_prediction_wallet_entries_user
    ON prediction_wallet_entries (user_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS idx_prediction_wallet_fund_idempotency
    ON prediction_wallet_entries (user_id, kind, idempotency_key)
    WHERE kind IN ('main_to_prediction', 'prediction_to_main') AND idempotency_key IS NOT NULL;
-- Every trading-flow kind (lock/unlock/debit/credit/fee) is driven by
-- prediction-service, which already generates a globally unique
-- idempotency key per logical operation (pf.IdempotencyKey + a role
-- suffix) — unique across ALL users, not just scoped to one, unlike the
-- fund/unfund kinds above which are scoped per (user_id, kind). A separate
-- unique index (not reusing idx_prediction_wallet_fund_idempotency's
-- per-user shape) since collapsing to (kind, idempotency_key) alone is
-- sufficient and marginally cheaper to check.
CREATE UNIQUE INDEX IF NOT EXISTS idx_prediction_wallet_trade_idempotency
    ON prediction_wallet_entries (kind, idempotency_key)
    WHERE kind IN ('lock', 'unlock', 'debit', 'credit', 'fee') AND idempotency_key IS NOT NULL;
`

// ensureTreasuryEntryPredictionCategory widens platform_treasury_entries'
// category CHECK constraint (added by ensureTreasuryEntryCategory above,
// originally 'spot'|'futures'|'liquidation'|'swap') to also accept
// 'prediction', so the new prediction-service can route its maker/taker fee
// revenue into this same shared treasury ledger with its own honest
// category label instead of being silently miscounted as a different
// market's fee revenue.
//
// The original constraint was added inline via ALTER TABLE ... ADD COLUMN
// ... CHECK (...) with no explicit name, so Postgres auto-generated one.
// This migration looks that name up from the system catalog rather than
// guessing/hardcoding it, drops it, and adds the widened one — idempotent
// and safe to re-run (checks the constraint's current definition first, so
// it never re-runs the drop+add after the first successful application).
// ensureInternalIdempotencyKeysTable backs dedup on the internal balance
// endpoints (/internal/balance/{credit,fee,lock,unlock}) that matching-engine,
// the futures engine, and prediction-service all call. A caller may retry
// one of these calls after losing the response to a timeout/network error
// without knowing whether the original attempt actually landed; without this
// table a retry just re-applies the balance change a second time. Callers
// that opt in send an Idempotency-Key header; the key (scoped by endpoint,
// since the same key string must not collide across different call types)
// is checked and inserted inside the SAME transaction as the balance
// mutation, so a retry either finds the already-committed row and skips the
// mutation, or the whole thing rolls back together on failure.
const ensureInternalIdempotencyKeysTable = `
CREATE TABLE IF NOT EXISTS internal_idempotency_keys (
    endpoint    TEXT NOT NULL,
    key         TEXT NOT NULL,
    request     TEXT NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (endpoint, key)
);
`

// No reservation is inferred from a historical pooled balance.
const ensureSpotFOKReservations = `
CREATE TABLE IF NOT EXISTS spot_fok_reservations (
    order_id TEXT PRIMARY KEY CHECK (order_id <> ''),
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    market_type TEXT NOT NULL CHECK (market_type = 'SPOT'),
    asset TEXT NOT NULL,
    remaining NUMERIC NOT NULL CHECK (remaining >= 0 AND scale(remaining) = 0)
);
CREATE INDEX IF NOT EXISTS spot_fok_reservations_active
    ON spot_fok_reservations (user_id, market_type, asset) WHERE remaining > 0;

-- Ordinary pooled balance writes must not spend active order-owned reserves.
-- The owned effect lowers its proof row first, in the same transaction.
CREATE OR REPLACE FUNCTION keep_spot_fok_reservations() RETURNS trigger AS $keep_spot_fok_reservations$
DECLARE
    active record;
    balance jsonb := to_jsonb(NEW);
BEGIN
    FOR active IN
        SELECT asset, SUM(remaining) AS amount
        FROM spot_fok_reservations
        WHERE user_id = NEW.user_id AND market_type = NEW.market_type AND remaining > 0
        GROUP BY asset
    LOOP
        IF COALESCE((balance ->> (active.asset || '_locked'))::numeric, 0) < active.amount THEN
            RAISE EXCEPTION 'Spot locked amount cannot drop below active order reservations';
        END IF;
    END LOOP;
    RETURN NEW;
END;
$keep_spot_fok_reservations$ LANGUAGE plpgsql;

DO $spot_fok_trigger$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger
        WHERE tgrelid = 'user_balances'::regclass AND tgname = 'keep_spot_fok_reservations') THEN
        CREATE TRIGGER keep_spot_fok_reservations
            BEFORE UPDATE ON user_balances FOR EACH ROW
            WHEN (NEW.market_type = 'SPOT' AND
                (NEW."BTC_locked" < OLD."BTC_locked" OR NEW."USDC_locked" < OLD."USDC_locked" OR
                 NEW."USDT_locked" < OLD."USDT_locked" OR NEW."BI2XUSD_locked" < OLD."BI2XUSD_locked" OR
                 NEW."BI2X_locked" < OLD."BI2X_locked"))
            EXECUTE FUNCTION keep_spot_fok_reservations();
    END IF;
END;
$spot_fok_trigger$;
`

const ensureTreasuryEntryPredictionCategory = `
DO $widen_treasury_entry_category$
DECLARE
    constraint_name TEXT;
BEGIN
    SELECT con.conname INTO constraint_name
    FROM pg_constraint con
    JOIN pg_class rel ON rel.oid = con.conrelid
    WHERE rel.relname = 'platform_treasury_entries'
      AND con.contype = 'c'
      AND pg_get_constraintdef(con.oid) LIKE '%category%'
      AND pg_get_constraintdef(con.oid) NOT LIKE '%prediction%';
    IF constraint_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.platform_treasury_entries DROP CONSTRAINT %I', constraint_name);
        ALTER TABLE public.platform_treasury_entries ADD CONSTRAINT platform_treasury_entries_category_check
            CHECK (category IS NULL OR category IN ('spot', 'futures', 'liquidation', 'swap', 'prediction'));
    END IF;
END $widen_treasury_entry_category$;
`

// ensureTreasuryEntryPropFirmCategory widens platform_treasury_entries'
// category CHECK once more to accept 'propfirm', so PropFirm Backend's real
// 20% share of a funded trader's realized live profit (PROP_FIRM_PLAN.md
// §11) can be recorded honestly as its own revenue line via the new
// POST /internal/treasury/credit endpoint — CreditTreasuryFee's existing
// kind='trading_fee' plus this new category matches the same shape
// FeeRevenueTotals already reads for other categories, so no new admin
// aggregation code is needed once this category exists.
const ensureTreasuryEntryPropFirmCategory = `
DO $widen_treasury_entry_category_propfirm$
DECLARE
    constraint_name TEXT;
BEGIN
    SELECT con.conname INTO constraint_name
    FROM pg_constraint con
    JOIN pg_class rel ON rel.oid = con.conrelid
    WHERE rel.relname = 'platform_treasury_entries'
      AND con.contype = 'c'
      AND pg_get_constraintdef(con.oid) LIKE '%category%'
      AND pg_get_constraintdef(con.oid) NOT LIKE '%propfirm%';
    IF constraint_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.platform_treasury_entries DROP CONSTRAINT %I', constraint_name);
        ALTER TABLE public.platform_treasury_entries ADD CONSTRAINT platform_treasury_entries_category_check
            CHECK (category IS NULL OR category IN ('spot', 'futures', 'liquidation', 'swap', 'prediction', 'propfirm'));
    END IF;
END $widen_treasury_entry_category_propfirm$;
`

// ensurePropFirmPurchasesTable backs POST /prop-firm/purchase
// (PROP_FIRM_PLAN.md section 3, the exchange side of the one integration
// point with the standalone BitDX Prop Firm backend). This is deliberately
// a SEPARATE table from that backend's own pf_purchases — this row is the
// exchange's own record that "user X paid Y BI2XUSD for package Z", created
// and updated entirely within this database/service, independent of
// whatever the prop-firm backend does with the externalRef afterwards.
//
// id is what's sent as externalRef to POST /internal/provision: generating
// it BEFORE calling that endpoint (status starts 'pending') means a crash
// or timeout between the debit and the provision call leaves a durable,
// idempotency-key-able record to retry against, rather than a debited
// wallet with no trace of what it paid for.
const ensurePropFirmPurchasesTable = `
CREATE TABLE IF NOT EXISTS prop_firm_purchases (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         TEXT NOT NULL REFERENCES users(id),
    package_id      TEXT NOT NULL,
    price_bi2xusd   NUMERIC(38,0) NOT NULL,
    status          TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'fulfilled', 'failed', 'refund_needed')),
    prop_firm_account_id TEXT,
    fail_reason     TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_prop_firm_purchases_user ON prop_firm_purchases (user_id, created_at DESC);
`

// ensurePropFirmPurchaseRefundColumns backs the retry-then-refund background
// job (PROP_FIRM_PLAN.md §3's previously-open "pending/retry/refund
// bookkeeping" gap): retry_count/last_retry_at let the job give up after a
// bounded number of attempts instead of retrying forever, and 'refunded' is
// a new terminal status distinct from 'refund_needed' (still-owed) so a
// completed refund is never mistaken for one still pending. Widening the
// status CHECK follows the same DO-block pattern already used for
// platform_treasury_entries' category constraint.
const ensurePropFirmPurchaseRefundColumns = `
ALTER TABLE prop_firm_purchases ADD COLUMN IF NOT EXISTS retry_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE prop_firm_purchases ADD COLUMN IF NOT EXISTS last_retry_at TIMESTAMPTZ;

DO $widen_prop_firm_purchase_status$
DECLARE
    constraint_name TEXT;
BEGIN
    SELECT con.conname INTO constraint_name
    FROM pg_constraint con
    JOIN pg_class rel ON rel.oid = con.conrelid
    WHERE rel.relname = 'prop_firm_purchases'
      AND con.contype = 'c'
      AND pg_get_constraintdef(con.oid) LIKE '%status%'
      AND pg_get_constraintdef(con.oid) NOT LIKE '%refunded%';
    IF constraint_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.prop_firm_purchases DROP CONSTRAINT %I', constraint_name);
        ALTER TABLE public.prop_firm_purchases ADD CONSTRAINT prop_firm_purchases_status_check
            CHECK (status IN ('pending', 'fulfilled', 'failed', 'refund_needed', 'refunded'));
    END IF;
END $widen_prop_firm_purchase_status$;
`

// ensureEngineBackfillFailuresTable backs runBackfill's durable failure
// tracking (internal/api/wallet.go): a credit that fails even after
// runBackfill's own in-run retries (e.g. the engine was down for the whole
// backfill, not just rate-limited) is recorded here instead of only logged,
// so a later backfill run retries exactly the accounts that are still
// desynced — without re-crediting every account that already succeeded,
// which engineclient.Credit's per-call requestId would NOT dedupe against
// (a fresh backfill run generates a new requestId per call, so re-running
// backfill wholesale is not itself idempotent against a previous
// successful run). One row per (user_id, asset): a later failure for the
// same pair overwrites rather than accumulates, since only the latest
// pending amount/attempt matters for a retry.
const ensureEngineBackfillFailuresTable = `
CREATE TABLE IF NOT EXISTS engine_backfill_failures (
    user_id      TEXT        NOT NULL,
    asset        TEXT        NOT NULL,
    amount       TEXT        NOT NULL,
    last_error   TEXT        NOT NULL,
    attempts     INTEGER     NOT NULL DEFAULT 1,
    first_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, asset)
);
`

// ensureSwapPoolTables backs the swappable/reserve split for USDT/USDC<->
// BI2XUSD swaps: every USDT/USDC -> BI2XUSD swap splits the incoming raw
// stablecoin amount 60% into swappable_raw (available to pay out on the
// reverse BI2XUSD -> USDT/USDC direction) and 40% into reserve_raw (a
// one-way admin-only accumulation — admin can top up swappable directly,
// but nothing in this codebase moves reserve_raw back into swappable_raw,
// by design). Both columns are pure bookkeeping: the underlying funds stay
// in the same platform wallet/custody as every other balance in
// user_balances, this table only tracks how much of it is earmarked for
// swap-out liquidity right now. Two independent pools (USDT, USDC), never
// combined. swap_pool_entries is the audit trail, mirroring
// platform_treasury_entries' kind/amount/account_id/created_at shape (see
// ensureReferralTables below) — every split-credit, admin top-up, and
// user-triggered debit is recorded here so "why is swappable_raw at X"
// always has a real answer, not just an opaque running total.
const ensureSwapPoolTables = `
CREATE TABLE IF NOT EXISTS swap_pool_balances (
    asset          TEXT PRIMARY KEY,
    swappable_raw  NUMERIC(38,0) NOT NULL DEFAULT 0,
    reserve_raw    NUMERIC(38,0) NOT NULL DEFAULT 0,
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO swap_pool_balances (asset) VALUES ('USDT') ON CONFLICT (asset) DO NOTHING;
INSERT INTO swap_pool_balances (asset) VALUES ('USDC') ON CONFLICT (asset) DO NOTHING;

CREATE TABLE IF NOT EXISTS swap_pool_entries (
    id                  BIGSERIAL PRIMARY KEY,
    kind                TEXT NOT NULL CHECK (kind IN ('split_credit', 'admin_topup', 'user_debit')),
    asset               TEXT NOT NULL,
    swappable_delta_raw NUMERIC(38,0) NOT NULL DEFAULT 0,
    reserve_delta_raw   NUMERIC(38,0) NOT NULL DEFAULT 0,
    account_id          TEXT REFERENCES users(id),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_swap_pool_entries_asset ON swap_pool_entries (asset, created_at DESC);
`

// ensurePartnerProfitShareTables backs the partner profit-sharing feature:
// a fixed set of "partner" admin logins (distinct from the single env-var
// owner admin — see AdminServer.Login) who can only view their own share of
// the platform's daily profit, never the full dashboard and never a
// withdrawal. partner_accounts stores their login credentials the same way
// admin_profiles stores the owner's profile (bcrypt hash, not env-driven,
// since there's more than one). partner_profit_splits is the daily,
// idempotent record of "how much did partner X earn on day Y" — one row per
// partner per UTC day, written once by RunDailyPartnerProfitSplit
// (internal/api/partner_profit_split.go) and never mutated afterward, so a
// partner's history is a fixed ledger, not a live-recomputed number that
// could drift if fee data changes retroactively. The unique (partner_id,
// profit_date) constraint is what makes the daily job safe to run more than
// once for the same day (an hourly ticker checking "already split today?"
// is the intended caller, not a precise midnight-only trigger).
//
// p2p_admin_wallet_entries never had a created_at index (see
// FeeRevenueTotals's comment on why P2P is tracked separately from
// platform_treasury_entries) — the daily split's per-day range query over
// this table would otherwise be a full sequential scan every run.
const ensurePartnerProfitShareTables = `
CREATE INDEX IF NOT EXISTS idx_p2p_admin_wallet_entries_created_at ON p2p_admin_wallet_entries (created_at);

CREATE TABLE IF NOT EXISTS partner_accounts (
    login_id      TEXT PRIMARY KEY,
    password_hash TEXT NOT NULL,
    name          TEXT NOT NULL,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS partner_profit_splits (
    id                BIGSERIAL PRIMARY KEY,
    partner_id        TEXT NOT NULL REFERENCES partner_accounts(login_id),
    profit_date       DATE NOT NULL,
    share_raw         NUMERIC(38,0) NOT NULL,
    source_total_raw  NUMERIC(38,0) NOT NULL,
    partner_count     INTEGER NOT NULL,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (partner_id, profit_date)
);
CREATE INDEX IF NOT EXISTS idx_partner_profit_splits_partner ON partner_profit_splits (partner_id, profit_date DESC);
`

// seedPartnerAccounts creates the 3 initial partner logins. Bcrypt hashes
// were generated once, out-of-band, from randomly-generated passwords
// handed to the user directly (never logged, never stored in plaintext
// anywhere) — this migration only ever inserts the hash, and ON CONFLICT DO
// NOTHING means re-running it is a no-op once the rows exist, so rotating a
// partner's password later is a separate UPDATE, not a re-run of this
// migration.
const seedPartnerAccounts = `
INSERT INTO partner_accounts (login_id, password_hash, name) VALUES
    ('partner1', '$2a$10$RGCjipw1WX07mK6G0QA6ru.OnAkOgyiPWr2Vxp.hTNRTeCopVQ/Wu', 'Partner 1'),
    ('partner2', '$2a$10$lOhHCpxzBuwAxyaZulVqpOxmZfvMNNhPsfMCOjcfVn8oRcEpr2wbm', 'Partner 2'),
    ('partner3', '$2a$10$RovD979ZHFfVhBwJn0XhrOf6uliF8yOIn/m.HCJUeGKuBLOVTSHSG', 'Partner 3')
ON CONFLICT (login_id) DO NOTHING;
`

// ensureP2PMultiAssetSupport widens P2P from BI2XUSD-only to also accept
// USDT and USDC (pegged 1:1 with BI2XUSD and each other for P2P purposes —
// see normalizeP2PAsset in internal/repo/p2p.go). Every CHECK constraint
// this touches already had 'USDC' in its allowlist from before P2P settled
// exclusively on BI2XUSD (that's how "USDC" ended up as several tables'
// DEFAULT, despite it never actually being reachable through
// normalizeP2PAsset until now) — this migration adds 'USDT' alongside it,
// and separately widens the two admin fee-wallet tables, which were
// hard-locked to the single literal 'BI2XUSD' rather than an allowlist.
//
// The admin fee wallet gets its own row per asset (not a single converted
// BI2XUSD total) so a USDT fee and a USDC fee are never conflated into one
// number — same reasoning as swap_pool_balances tracking USDT/USDC as two
// independent pools rather than combining them.
const ensureP2PMultiAssetSupport = `
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_asset_check;
ALTER TABLE p2p_listings ADD CONSTRAINT p2p_listings_asset_check CHECK (asset IN ('USDC','USDT','BI2XUSD'));

ALTER TABLE p2p_orders DROP CONSTRAINT IF EXISTS p2p_orders_asset_check;
ALTER TABLE p2p_orders ADD CONSTRAINT p2p_orders_asset_check CHECK (asset IN ('USDC','USDT','BI2XUSD'));

ALTER TABLE p2p_wallet_balances DROP CONSTRAINT IF EXISTS p2p_wallet_balances_asset_check;
ALTER TABLE p2p_wallet_balances ADD CONSTRAINT p2p_wallet_balances_asset_check CHECK (asset IN ('USDC','USDT','BI2XUSD'));

ALTER TABLE p2p_wallet_entries DROP CONSTRAINT IF EXISTS p2p_wallet_entries_asset_check;
ALTER TABLE p2p_wallet_entries ADD CONSTRAINT p2p_wallet_entries_asset_check CHECK (asset IN ('USDC','USDT','BI2XUSD'));

ALTER TABLE p2p_admin_wallet_balances DROP CONSTRAINT IF EXISTS p2p_admin_wallet_balances_asset_check;
ALTER TABLE p2p_admin_wallet_balances ADD CONSTRAINT p2p_admin_wallet_balances_asset_check CHECK (asset IN ('USDC','USDT','BI2XUSD'));
INSERT INTO p2p_admin_wallet_balances(asset) VALUES('USDT') ON CONFLICT(asset) DO NOTHING;
INSERT INTO p2p_admin_wallet_balances(asset) VALUES('USDC') ON CONFLICT(asset) DO NOTHING;

ALTER TABLE p2p_admin_wallet_entries DROP CONSTRAINT IF EXISTS p2p_admin_wallet_entries_asset_check;
ALTER TABLE p2p_admin_wallet_entries ADD CONSTRAINT p2p_admin_wallet_entries_asset_check CHECK (asset IN ('USDC','USDT','BI2XUSD'));

-- p2p_price_history has no CHECK on asset at all, so USDT needs only a seed
-- row, matching the existing USDC/BI2XUSD seed rows above it in
-- ensureP2PTables — see PriceFor's 1:1-peg comment in p2p.go for why this
-- is a fixed value, not a live feed.
INSERT INTO p2p_price_history (asset, fiat_currency, price, price_date)
SELECT 'USDT', 'INR', 100, CURRENT_DATE
WHERE NOT EXISTS (SELECT 1 FROM p2p_price_history WHERE asset='USDT' AND fiat_currency='INR');
`

// ensureP2PWalletUnfundIdempotency adds a real unique-constraint-backed
// idempotency guarantee for the new P2P-to-main "unfund" direction
// (kind='p2p_to_main'), mirroring idx_p2p_wallet_fund_idempotency's
// existing guarantee for kind='main_to_p2p'. The original index was scoped
// to only 'main_to_p2p' because unfund didn't exist yet; rather than widen
// that index's WHERE clause (which would require dropping and recreating
// it — same net effect, more ceremony), this adds a second partial unique
// index scoped to 'p2p_to_main' specifically. Without this, a retried
// unfund request's idempotency check would only be an app-level
// SELECT-before-INSERT, not a real DB constraint — a race condition under
// concurrent retries, same class of bug the original index prevents for
// funding.
const ensureP2PWalletUnfundIdempotency = `
CREATE UNIQUE INDEX IF NOT EXISTS idx_p2p_wallet_unfund_idempotency
    ON p2p_wallet_entries (user_id,kind,idempotency_key)
    WHERE kind='p2p_to_main' AND idempotency_key IS NOT NULL;
`

// ensureSipSwpTables adds real scheduled Spot execution for SIP
// (Systematic Investment Plan) and SWP (Systematic Withdrawal Plan) —
// previously src/pages/SIP.tsx was 100% frontend mock data with no backend
// at all. A plan is pure metadata/audit (never a balance pool itself, so no
// engine mirror needed, unlike user_balances): a SIP buys amount_usd_raw's
// worth of `asset` via a real Spot MARKET order against the user's own
// quote_asset balance on each scheduled date; a SWP sells amount_usd_raw's
// worth of `asset` the same way, crediting quote_asset back. See
// internal/sipswp's worker for the actual scheduling/execution logic this
// schema supports.
//
// next_run_date is the scheduling key a background worker polls
// (idx_sip_swp_plans_due) rather than a precise cron time, since a plan's
// cadence is day-granularity ("the 5th of every month") not time-of-day —
// the worker just needs to notice "today" has arrived for a plan sometime
// during that day, so a brief restart never causes a missed cycle.
//
// sip_swp_executions' UNIQUE(plan_id, scheduled_date) is the worker's own
// idempotency guard: a crash-and-retry mid-tick can't double-execute the
// same day's cycle, since the second insert attempt for the same pair
// simply fails the constraint and the worker treats that as "already
// handled, move on" rather than placing a second real order.
const ensureSipSwpTables = `
CREATE TABLE IF NOT EXISTS sip_swp_plans (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind            TEXT NOT NULL CHECK (kind IN ('SIP','SWP')),
    name            TEXT NOT NULL,
    asset           TEXT NOT NULL,
    quote_asset     TEXT NOT NULL DEFAULT 'BI2XUSD',
    amount_usd_raw  NUMERIC(38,0) NOT NULL CHECK (amount_usd_raw > 0),
    frequency       TEXT NOT NULL CHECK (frequency IN ('DAILY','WEEKLY','MONTHLY','YEARLY')),
    day_of_period   INT,
    start_date      DATE NOT NULL,
    end_date        DATE,
    status          TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','paused','cancelled','completed')),
    next_run_date   DATE NOT NULL,
    executions_completed INT NOT NULL DEFAULT 0,
    total_usd_raw   NUMERIC(38,0) NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_sip_swp_plans_user ON sip_swp_plans (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_sip_swp_plans_due ON sip_swp_plans (next_run_date) WHERE status = 'active';

CREATE TABLE IF NOT EXISTS sip_swp_executions (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plan_id         UUID NOT NULL REFERENCES sip_swp_plans(id) ON DELETE CASCADE,
    user_id         TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    scheduled_date  DATE NOT NULL,
    status          TEXT NOT NULL CHECK (status IN ('completed','skipped','failed')),
    order_id        TEXT,
    amount_usd_raw  NUMERIC(38,0) NOT NULL,
    qty_raw         NUMERIC(38,0),
    price           NUMERIC(38,18),
    skip_reason     TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (plan_id, scheduled_date)
);
CREATE INDEX IF NOT EXISTS idx_sip_swp_executions_plan ON sip_swp_executions (plan_id, scheduled_date DESC);
`

// ensureEngineBackfillFailuresMarketType adds the same market_type
// partition to engine_backfill_failures that ensureUserBalancesMarketType
// adds to user_balances — a failed backfill retry needs to know which
// market pool to retry crediting into now that AllNonzeroBalances returns
// per-market rows, and a user can have independent backfill failures for
// the same asset in two different markets (e.g. SPOT BI2XUSD succeeds,
// FUTURES BI2XUSD fails). Existing rows (all pre-dating any market
// concept) are pre-Spot/Futures-split data and get 'SPOT' — consistent
// with user_balances' own backfill default.
const ensureEngineBackfillFailuresMarketType = `
ALTER TABLE engine_backfill_failures ADD COLUMN IF NOT EXISTS market_type TEXT NOT NULL DEFAULT 'SPOT'
	CHECK (market_type IN ('SPOT', 'FUTURES', 'OPTIONS'));
ALTER TABLE engine_backfill_failures DROP CONSTRAINT IF EXISTS engine_backfill_failures_pkey;
ALTER TABLE engine_backfill_failures ADD PRIMARY KEY (user_id, market_type, asset);
`

// ensureUserBalancesMarketType reshapes user_balances from "one row per
// user" to "one row per (user, market_type)" — the Postgres durable-log
// counterpart to the matching-engine's risk.Ledger partition by
// models.MarketType (Spot/Futures/Options), which closed a confirmed
// production bug: a futures liquidation's debit could silently consume
// funds a resting spot order had already reserved, since both lived in one
// shared balance pool with only a soft reservation convention.
//
// Confirmed via direct code research before this migration was written:
// user_balances today has NO existing per-market data to preserve — futures
// margin was always a pure in-engine-memory concept, debited through the
// exact same generic "<ASSET>_locked" column a spot order's hold uses, with
// zero durable Postgres representation of "this portion is futures margin."
// So every existing row is unambiguously the general/Spot pool; this
// migration is additive new schema, not a data-splitting migration — see
// the one-time backfill below, which simply stamps every pre-existing row
// 'SPOT' and leaves its values untouched.
//
// Scope: only the TRADING-LOCK mechanics (LockBalance, SettleLockedDebit,
// ReplaceLocksFor, the AllNonzeroBalances engine-backfill query) become
// market-aware, matching exactly which engine operations now carry a
// models.MarketType. Deposits, withdrawals, swaps, admin credits/debits,
// and P2P/staking fund transfers are inherently market-agnostic money
// movement and always target 'SPOT' explicitly — the general-purpose
// wallet funds land in by default, same rationale already applied on the
// matching-engine side for /internal/ledger/sync and /admin/balance.
const ensureUserBalancesMarketType = `
ALTER TABLE user_balances ADD COLUMN IF NOT EXISTS market_type TEXT NOT NULL DEFAULT 'SPOT'
	CHECK (market_type IN ('SPOT', 'FUTURES', 'OPTIONS'));

-- The old one-row-per-user unique index/FK no longer match the new
-- per-market shape — every existing row becomes that user's SPOT row
-- (see the doc comment above: there is nothing to split, only to label).
DROP INDEX IF EXISTS user_balances_user_id_uidx;
CREATE UNIQUE INDEX IF NOT EXISTS user_balances_user_id_market_uidx ON user_balances (user_id, market_type);

CREATE INDEX IF NOT EXISTS user_balances_market_type_idx ON user_balances (market_type);
`

// ensureP2PMultiCurrency extends P2P beyond INR/India: free-form per-method
// account details (a country's bank/wallet fields differ), a snapshot of those
// details on each order, and default prices for every supported currency.
//
// The set of valid payment methods is defined in repo/p2p_catalog.go and is
// enforced there, not by CHECK constraints (see ensureP2PTables), so the old
// method CHECKs are dropped here for databases created before that change.
//
// Seed rates are the price of one pegged stable unit (BI2XUSD/USDT/USDC) per
// currency. India's 100 is the platform's own rate; every other currency is
// that same 100 INR converted at the mid-market rate on 2026-10-15
// (exchangerate-api.com: 1 USD = 95.26 INR), so one unit is worth the same
// real value in every country. Exchange rates move — update them from
// Admin > P2P Prices. They are only inserted when an asset/currency has no price at all;
// from then on the price in force is whatever an admin last set (Admin > P2P
// Prices) and it stays in force until they set a new one. Keep this currency
// list in sync with p2p_catalog.go.
const ensureP2PMultiCurrency = `
ALTER TABLE p2p_listings DROP CONSTRAINT IF EXISTS p2p_listings_payment_method_check;
ALTER TABLE p2p_orders DROP CONSTRAINT IF EXISTS p2p_orders_payment_method_check;
ALTER TABLE p2p_payment_accounts DROP CONSTRAINT IF EXISTS p2p_payment_accounts_method_check;
ALTER TABLE p2p_payment_accounts ADD COLUMN IF NOT EXISTS details JSONB NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE p2p_orders ADD COLUMN IF NOT EXISTS payment_details JSONB NOT NULL DEFAULT '{}'::jsonb;

INSERT INTO p2p_price_history (asset, fiat_currency, price, price_date)
SELECT a.asset, c.currency, c.rate, CURRENT_DATE
FROM (VALUES ('BI2XUSD'), ('USDT'), ('USDC')) AS a(asset)
CROSS JOIN (VALUES
	('INR', 100::numeric), ('PKR', 291.01), ('BDT', 129.77), ('AED', 3.8555), ('SGD', 1.3493), ('MYR', 4.2909),
	('GBP', 0.7951), ('THB', 35.35), ('EUR', 0.9409), ('USD', 1.0498), ('CNY', 7.0246), ('HKD', 8.2484)
) AS c(currency, rate)
WHERE NOT EXISTS (
	SELECT 1 FROM p2p_price_history h WHERE h.asset = a.asset AND h.fiat_currency = c.currency
);
`
