-- DRAFT (not applied to dexdb). Reviewed before any live use.
-- Creates the durable reservation table used by the matching engine
-- (matching-engine/internal/clientorder/postgres.go, Schema) to enforce
-- (account_id, client_order_id) uniqueness before matching.
--
-- Fresh install: CREATE TABLE creates response_body directly.
-- Upgrade: a table created by the earlier draft (without response_body) is
-- kept by CREATE TABLE IF NOT EXISTS, which does not add columns. The
-- ALTER TABLE ... ADD COLUMN IF NOT EXISTS below adds it. Both paths end
-- with the same column set, which the engine's VerifySchema checks.
--
-- The engine does not run this at startup. It only verifies the schema
-- read-only (clientorder.VerifySchema). Apply this file explicitly, after
-- review, before enabling protected client-order IDs.
--
-- Rollback: DROP TABLE client_order_reservations; (only after no engine
-- instance requires client-ID protection; dropping loses all reservations).

BEGIN;

CREATE TABLE IF NOT EXISTS client_order_reservations (
    account_id      TEXT        NOT NULL,
    client_order_id TEXT        NOT NULL,
    fingerprint     TEXT        NOT NULL,
    state           TEXT        NOT NULL CHECK (state IN ('pending', 'done')),
    order_id        TEXT,
    http_status     INTEGER,
    error_text      TEXT,
    order_json      TEXT,
    response_body  TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (account_id, client_order_id)
);

-- Upgrade path for the earlier draft (table exists without response_body).
ALTER TABLE client_order_reservations
    ADD COLUMN IF NOT EXISTS response_body TEXT;

CREATE INDEX IF NOT EXISTS client_order_reservations_pending
    ON client_order_reservations (created_at) WHERE state = 'pending';

COMMIT;
