-- DRAFT (not applied to dexdb). Reviewed before any live use.
-- Creates the durable reservation table used by the matching engine
-- (matching-engine/internal/clientorder/postgres.go, Schema) to enforce
-- (account_id, client_order_id) uniqueness before matching.
--
-- Safe to run once on an empty namespace: the table is new, so no existing
-- table is altered. IF NOT EXISTS makes a retry after a partial failure safe.
-- The engine's EnsureSchema runs the same statements at startup, so this
-- migration must be applied before, or identically to, that startup path.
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
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (account_id, client_order_id)
);

CREATE INDEX IF NOT EXISTS client_order_reservations_pending
    ON client_order_reservations (created_at) WHERE state = 'pending';

COMMIT;
