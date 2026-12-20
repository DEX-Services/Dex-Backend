#!/bin/sh
# Native candidate migration rehearsal on a dedicated local PostgreSQL cluster.
# Does not source .env, connect over TCP or discover any existing database.
set -eu
umask 077
cd "$(dirname "$0")/../../.."
pg=${BITDX_LAB_PG_BIN:-/Library/PostgreSQL/18/bin}
work=$(mktemp -d /tmp/bitdx-ordinary-holds-XXXXXXXX)
cleanup() {
  if [ -f "$work/data/postmaster.pid" ]; then
    "$pg/pg_ctl" -D "$work/data" -m immediate -w stop >/dev/null 2>&1 || return 1
  fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
"$pg/initdb" -D "$work/data" -U bitdx_hold_fixture_owner --auth-local=trust --auth-host=reject --no-locale -E UTF8 >/dev/null
cat >>"$work/data/postgresql.conf" <<EOF2
listen_addresses = ''
unix_socket_directories = '$work'
port = 56571
EOF2
"$pg/pg_ctl" -D "$work/data" -l "$work/postgres.log" -w start >/dev/null
psql() {
  env -i PATH="$PATH" "$pg/psql" -X -v ON_ERROR_STOP=1 -h "$work" -p 56571     -U bitdx_hold_fixture_owner -d postgres "$@"
}
psql <<'SQL'
CREATE ROLE bitdx_futures_v2_wallet_authority NOLOGIN;
CREATE ROLE bitdx_hold_fixture_caller NOLOGIN;
CREATE ROLE bitdx_hold_fixture_legacy NOLOGIN;
CREATE SCHEMA bitdx_v2_authority AUTHORIZATION bitdx_futures_v2_wallet_authority;
REVOKE TEMP ON DATABASE postgres FROM PUBLIC;
CREATE TABLE public.user_balances(
 balance_id bigserial PRIMARY KEY, user_id text NOT NULL, market_type varchar(15) NOT NULL,
 "BI2XUSD" numeric(38,0) NOT NULL, "BI2XUSD_locked" numeric(38,0) NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE(user_id,market_type));
GRANT SELECT(user_id, market_type, "BI2XUSD", "BI2XUSD_locked"),
  UPDATE("BI2XUSD_locked", updated_at) ON public.user_balances TO bitdx_futures_v2_wallet_authority;
GRANT TRIGGER ON public.user_balances TO bitdx_futures_v2_wallet_authority;
GRANT SELECT,UPDATE,DELETE ON public.user_balances TO bitdx_hold_fixture_legacy;
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_hold_fixture_caller;
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES
('fixture-alice','FUTURES',100000000,0),('fixture-alice','SPOT',7000000,0),
('fixture-bob','FUTURES',1000000,0),('fixture-legacy','FUTURES',9000000,100),
('fixture-race','FUTURES',70000000,0),('fixture-seller','FUTURES',100000000,0);
SQL
psql -f internal/repo/sql/futures_v2_ordinary_order_holds_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_opening_fill_v1.sql
if [ "${BITDX_TEST_OPENING_FEE_ESCROW:-0}" = 1 ] || [ "${BITDX_TEST_PAIRED_CLOSE:-0}" = 1 ]; then
 psql <<'SQL'
GRANT UPDATE("BI2XUSD") ON public.user_balances TO bitdx_futures_v2_wallet_authority;
SQL
 psql -f internal/repo/sql/futures_v2_ordinary_opening_fees_v1.sql
fi
psql -f internal/repo/testdata/standard_order_holds_native.sql
# Failed COMMIT must exit psql and leave no intermediate cash or receipt changes.
if psql >"$work/late.log" 2>&1 <<'SQL'
\set VERBOSITY verbose
BEGIN ISOLATION LEVEL SERIALIZABLE;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_hold_leases_v1 SET lease_expires_at=clock_timestamp()+interval '1500 milliseconds';
SELECT fixture.assert_true((fixture.effect('reserve-late')->>'version')::int=1,'prepared before fence expiry');
SELECT pg_sleep(1.7);
COMMIT;
SQL
then
  cat "$work/late.log"; echo 'expired hold committed' >&2; exit 1
fi
grep -q 'prepared before fence expiry' "$work/late.log"
grep -q 'P8701: order hold writer is not currently authorized' "$work/late.log"
echo 'PASS: actual COMMIT denial after in-flight expiry rolled back order hold'
psql <<'SQL'
SET ROLE bitdx_futures_v2_wallet_authority;
SELECT fixture.assert_true(NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id='order-z')
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id='reserve-late')
 AND NOT EXISTS(SELECT FROM bitdx_v2_authority.ordinary_hold_balance_permits_v1)
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='fixture-alice' AND market_type='FUTURES'
          AND "BI2XUSD"=100000000 AND "BI2XUSD_locked"=24000000),'failed COMMIT left no cash, hold, receipt or permit change');
SQL

# Both sessions start with the same wallet inventory. A single funded reserve
# may succeed; the loser gets serialization retry or unfunded, never credit.
race() {
  psql -v effect="$1" <<'SQL'
\set VERBOSITY verbose
BEGIN ISOLATION LEVEL SERIALIZABLE;
SET LOCAL ROLE bitdx_hold_fixture_caller;
SELECT pg_sleep(0.25);
SELECT fixture.caller_effect(:'effect');
SELECT pg_sleep(0.25);
COMMIT;
SQL
}
race reserve-race-one >"$work/race1" 2>&1 & p1=$!
race reserve-race-two >"$work/race2" 2>&1 & p2=$!
f1=0 f2=0
wait "$p1" || f1=$?
wait "$p2" || f2=$?
if [ "$f1" -eq 0 ] && [ "$f2" -ne 0 ]; then loser="$work/race2"
elif [ "$f2" -eq 0 ] && [ "$f1" -ne 0 ]; then loser="$work/race1"
else cat "$work/race1" "$work/race2"; echo 'must have exactly one winning wallet reserve' >&2; exit 1
fi
grep -Eq '(40001:|P8702:)' "$loser"
psql <<'SQL'
SET ROLE bitdx_futures_v2_wallet_authority;
SELECT fixture.assert_true((SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id LIKE 'reserve-race-%')=1
 AND EXISTS(SELECT FROM public.user_balances WHERE user_id='fixture-race' AND market_type='FUTURES'
          AND "BI2XUSD"=70000000 AND "BI2XUSD_locked"=48000000),'two callers and one real winning receipt; remaining custody exactly 22');
SQL
"$pg/pg_ctl" -D "$work/data" -m fast -w restart >/dev/null
psql -f internal/repo/testdata/standard_order_holds_restart_native.sql
if [ "${BITDX_TEST_OPENING_FEE_ESCROW:-0}" = 1 ]; then
 psql -f internal/repo/testdata/standard_order_opening_fee_native.sql
 if psql >"$work/fee-expiry.log" 2>&1 <<'SQL'
\set VERBOSITY verbose
BEGIN ISOLATION LEVEL SERIALIZABLE;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_opening_fee_escrows_v1
 SET approved_until=clock_timestamp()+interval '1500 milliseconds' WHERE symbol='BTC-BI2XUSD';
SELECT fixture.assert_true((fixture.fee_effect()->>'revenueRaw')::bigint=140002,'fee hold prepared before custody approval expiry');
SELECT pg_sleep(1.7);
COMMIT;
SQL
 then
  cat "$work/fee-expiry.log"; echo 'expired fee custody approval admitted COMMIT' >&2; exit 1
 fi
 grep -q 'fee hold prepared before custody approval expiry' "$work/fee-expiry.log"
 grep -q 'P8701: fee escrow custody approval expired before commit' "$work/fee-expiry.log"
 echo 'PASS: actual fee escrow COMMIT expiry rolled back both payer debits, fill and escrow'
 psql -f internal/repo/testdata/standard_order_opening_fee_commit_native.sql
 if psql >"$work/unbacked-fee.log" 2>&1 <<'SQL'
\set VERBOSITY verbose
BEGIN ISOLATION LEVEL SERIALIZABLE;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_opening_fee_escrows_v1
 SET credited_raw=credited_raw+1 WHERE symbol='BTC-BI2XUSD';
COMMIT;
SQL
 then
  cat "$work/unbacked-fee.log"; echo 'unbacked escrow credit admitted COMMIT' >&2; exit 1
 fi
 grep -q 'P8701: fee custody credit lacks a balanced audited settlement' "$work/unbacked-fee.log"
 echo 'PASS: actual COMMIT rejected escrow-only credit without matching wallet transfer and receipt'
 psql -f internal/repo/testdata/standard_order_opening_fee_partial_native.sql
 "$pg/pg_ctl" -D "$work/data" -m fast -w restart >/dev/null
 psql -f internal/repo/testdata/standard_order_opening_fee_restart_native.sql
fi
if [ "${BITDX_TEST_PAIRED_CLOSE:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_paired_close_v1.sql
 psql -f internal/repo/testdata/standard_paired_close_native.sql
 if psql >"$work/unauthorized-close-pool.log" 2>&1 <<'SQL'
\set VERBOSITY verbose
BEGIN ISOLATION LEVEL SERIALIZABLE;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_close_pools_v1 SET principal_raw=principal_raw+1 WHERE symbol='BTC-BI2XUSD';
COMMIT;
SQL
 then
  cat "$work/unauthorized-close-pool.log"; echo 'naked clearing pool credit admitted COMMIT' >&2; exit 1
 fi
 grep -q 'P8701: ordinary pool commit custody does not reconcile' "$work/unauthorized-close-pool.log"
 echo 'PASS: actual COMMIT denied clearing bookkeeping credit without actual funds and a paired close receipt'
 "$pg/pg_ctl" -D "$work/data" -m fast -w restart >/dev/null
 psql -f internal/repo/testdata/standard_paired_close_restart_native.sql
fi
echo 'Native standard order-hold candidate passes (isolated Unix socket; no live or external database)'
