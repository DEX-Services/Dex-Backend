-- DRAFT — NOT APPLIED. Review before running against any database.
--
-- Purpose: make (account_id, client_order_id) unique for orders that carry a
-- client order ID, and store the request fingerprint used for conflict
-- detection (a retry with the same ID but different order details must be
-- rejected, not replayed).
--
-- Live state checked read-only on dexdb (2026-12-15):
--   orders rows: 45; every row has client_order_id = '' (no caller sends one).
--   duplicate (account_id, client_order_id) groups among non-empty IDs: 0.
--
-- Plan for existing duplicates: none exist today. If a future run finds any,
-- do NOT delete rows. Re-run the pre-check below; stop and review the listed
-- rows, then decide per row which order keeps the ID (the others get NULL).
--
-- ---------------------------------------------------------------------------
-- Step 0: pre-check (read-only). Enforced: psql exits non-zero when duplicates
-- exist (requires running with -v ON_ERROR_STOP=1, as the test harness does).
SELECT count(*) AS dup_groups FROM (
    SELECT account_id, client_order_id
    FROM orders
    WHERE client_order_id IS NOT NULL AND client_order_id <> ''
    GROUP BY account_id, client_order_id
    HAVING count(*) > 1
) d \gset
\if :dup_groups
  DO $$ BEGIN RAISE EXCEPTION 'ABORT: duplicate (account_id, client_order_id) groups exist; review before migrating'; END $$;
\endif

-- ---------------------------------------------------------------------------
-- Step 1: fingerprint column. Nullable with no default, so on PostgreSQL 11+
-- this is a catalog-only change and does not rewrite the table. Existing rows
-- keep NULL and are treated as "no fingerprint recorded".
ALTER TABLE orders ADD COLUMN IF NOT EXISTS client_order_fingerprint TEXT;

-- ---------------------------------------------------------------------------
-- Step 1b: guard against a previously failed CONCURRENTLY build. IF NOT EXISTS
-- silently skips an INVALID index with the same name, so a retry would report
-- success without a usable index. This query must return 0 rows, otherwise run
--   DROP INDEX CONCURRENTLY orders_account_client_order_id_uq;
-- (after the duplicate pre-check in Step 0 is clean) and then continue.
SELECT c.relname AS invalid_index
FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
WHERE c.relname = 'orders_account_client_order_id_uq' AND NOT i.indisvalid;

-- ---------------------------------------------------------------------------
-- Step 2: partial unique index. CONCURRENTLY avoids blocking writes but cannot
-- run inside a transaction, so it must be run as its own statement and not
-- from db.New's DDL batch. Partial predicate means empty-ID rows never conflict.
CREATE UNIQUE INDEX CONCURRENTLY orders_account_client_order_id_uq
    ON orders (account_id, client_order_id)
    WHERE client_order_id IS NOT NULL AND client_order_id <> '';
-- No IF NOT EXISTS on purpose: a retry must fail loudly if the index already
-- exists (valid or INVALID) instead of silently succeeding. Before re-running
-- this step, check the Step 1b guard and the validity query below.

-- Effects on running services:
--   * Existing inserts with '' are unaffected (outside the partial predicate).
--   * An insert with a non-empty ID that duplicates an existing one for the
--     same account fails with SQLSTATE 23505. Callers must treat that as an
--     outcome lookup, not as a new order. No current caller sends an ID, so
--     nothing fails today.
--   * If CONCURRENTLY fails midway it leaves an INVALID index. Check with
--     pg_index.indisvalid and DROP INDEX CONCURRENTLY before retrying.
--
-- Verification after step 2:
--   SELECT indisvalid FROM pg_index
--   WHERE indexrelid = 'orders_account_client_order_id_uq'::regclass;   -- must be true
--
-- Rollback: DROP INDEX CONCURRENTLY IF EXISTS orders_account_client_order_id_uq;
--           ALTER TABLE orders DROP COLUMN IF EXISTS client_order_fingerprint;
--
-- Preconditions before applying (not yet met):
--   1. Engine and backend write paths that persist client_order_id must set the
--      fingerprint (see docs/durable-settlement-design.md) — otherwise the
--      column is always NULL and conflict detection relies on the index only.
--   2. Caller migration plan implemented (frontend, backend, bots, MM, PropFirm).
