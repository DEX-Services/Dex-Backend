#!/bin/sh
# Owned TLS loopback standard adapter/SQL fixture, no .env or existing database.
set -eu
umask 077
cd "$(dirname "$0")/../../.."
unset PGHOST PGHOSTADDR PGPORT PGUSER PGPASSWORD PGDATABASE PGSERVICE PGSERVICEFILE PGOPTIONS PGDATA PGSSLMODE
pg=${BITDX_LAB_PG_BIN:-/Library/PostgreSQL/18/bin}
port=${BITDX_CANONICAL_TREASURY_TEST_PORT:-56573}
case "$port" in ''|*[!0-9]*) exit 2 ;; esac
work=$(mktemp -d /tmp/bitdx-canonical-treasury-native-XXXXXXXX)
cleanup() {
 if [ -f "$work/data/postmaster.pid" ]; then "$pg/pg_ctl" -D "$work/data" -m immediate -w stop >/dev/null 2>&1 || return 1; fi
 rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
"$pg/initdb" -D "$work/data" -U bitdx_fixture_owner --auth-local=trust --auth-host=scram-sha-256 --no-locale -E UTF8 >/dev/null
cat >"$work/cert.conf" <<'CERT'
[req]
prompt = no
distinguished_name = dn
x509_extensions = extensions
[dn]
CN = owned-canonical-treasury-fixture
[extensions]
subjectAltName = IP:127.0.0.1
basicConstraints = critical,CA:TRUE
keyUsage = digitalSignature,keyEncipherment,keyCertSign
extendedKeyUsage = serverAuth
CERT
openssl req -x509 -nodes -newkey rsa:2048 -days 1 -config "$work/cert.conf" -keyout "$work/server.key" -out "$work/server.crt" >/dev/null 2>&1
chmod 600 "$work/server.key"
cat >>"$work/data/postgresql.conf" <<EOF2
listen_addresses = '127.0.0.1'
unix_socket_directories = '$work'
port = $port
ssl = on
ssl_cert_file = '$work/server.crt'
ssl_key_file = '$work/server.key'
EOF2
"$pg/pg_ctl" -D "$work/data" -l "$work/postgres.log" -w start >/dev/null
dbname=bitdx_canonical_treasury_fixture
"$pg/createdb" -h "$work" -p "$port" -U bitdx_fixture_owner "$dbname"
password=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
psql() {
 "$pg/psql" -X -v ON_ERROR_STOP=1 -h "$work" -p "$port" -U bitdx_fixture_owner -d "$dbname" "$@"
}
psql -v fixturepass="$password" <<'SQL'
CREATE ROLE bitdx_futures_v2_wallet_authority NOLOGIN;
CREATE ROLE bitdx_futures_v2_treasury_caller LOGIN PASSWORD :'fixturepass';
CREATE SCHEMA bitdx_v2_authority AUTHORIZATION bitdx_futures_v2_wallet_authority;
REVOKE TEMP ON DATABASE bitdx_canonical_treasury_fixture FROM PUBLIC;
CREATE TABLE public.user_balances(
 balance_id bigserial PRIMARY KEY,user_id text NOT NULL,market_type varchar(15) NOT NULL,
 "BI2XUSD" numeric(38,0) NOT NULL,"BI2XUSD_locked" numeric(38,0) NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now(),UNIQUE(user_id,market_type));
CREATE TABLE public.platform_treasury_balances(asset text PRIMARY KEY,available_raw numeric(38,0) NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT(user_id,market_type,"BI2XUSD","BI2XUSD_locked"),UPDATE("BI2XUSD","BI2XUSD_locked",updated_at)
 ON public.user_balances TO bitdx_futures_v2_wallet_authority;
GRANT TRIGGER ON public.user_balances TO bitdx_futures_v2_wallet_authority;
GRANT SELECT(asset,available_raw,updated_at),UPDATE(available_raw,updated_at)
 ON public.platform_treasury_balances TO bitdx_futures_v2_wallet_authority;
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES
 ('fixture-clearing-btc','FUTURES',0,0),('fixture-clearing-eth','FUTURES',0,0),('fixture-clearing-sol','FUTURES',0,0),
 ('fixture-clearing-btc','SPOT',400,0),('fixture-real-trader','FUTURES',47000000,20000000);
INSERT INTO public.platform_treasury_balances(asset,available_raw) VALUES('BI2XUSD',70000000),('USDT',300000000);
SQL
psql -f internal/repo/sql/futures_v2_ordinary_order_holds_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_opening_fill_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_opening_fees_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_paired_close_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_treasury_first_v1.sql
psql -f internal/repo/testdata/standard_canonical_treasury_native_seed.sql
if psql >"$work/expired-commit.log" 2>&1 <<'SQL'
\set VERBOSITY verbose
BEGIN ISOLATION LEVEL SERIALIZABLE;
UPDATE bitdx_v2_authority.ordinary_treasury_release_grants_v1
 SET expires_at=clock_timestamp()+interval '1500 milliseconds' WHERE symbol='SOL-BI2XUSD';
SET LOCAL ROLE bitdx_futures_v2_treasury_caller;
SELECT 'prepared before expiry' AS guard,
 bitdx_v2_authority.allocate_ordinary_treasury_v1('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 'admin','SOL-BI2XUSD','canonical-fixture-release',11,7000000);
SELECT pg_sleep(1.7);
COMMIT;
SQL
then
 cat "$work/expired-commit.log"; echo 'expired Treasury allocation unexpectedly committed' >&2; exit 1
fi
grep -q 'prepared before expiry' "$work/expired-commit.log"
grep -q 'P8701: Treasury first allocation custody or authority failed reconciliation at COMMIT' "$work/expired-commit.log"
echo 'PASS: actual Treasury COMMIT rejected after expiry; subsequent standard adapter verifies no leaked debit, pool or receipt'
export DEX_CANONICAL_TREASURY_TEST_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_treasury_caller password=$password sslmode=verify-full sslrootcert=$work/server.crt"
export DEX_CANONICAL_TREASURY_OWNER_DSN="host=$work port=$port dbname=$dbname user=bitdx_fixture_owner sslmode=disable"
export DEX_CANONICAL_TREASURY_TEST_DIR="$work"
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off
if [ "${BITDX_NATIVE_STANDARD_OWNED_HTTP:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_recovery_snapshot_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_owned_authority_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_owned_transport_v1.sql
 psql -f internal/repo/testdata/standard_canonical_owned_authority_seed.sql
 ownedpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
 psql -v ownedpass="$ownedpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_owned_caller LOGIN PASSWORD :'ownedpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_owned_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.dispatch_ordinary_owned_v1(text,bigint,text,bigint,text,bytea,text,text,text,text,text,bigint,bytea,bytea)
 TO bitdx_futures_v2_owned_caller;
SQL
 export DEX_CANONICAL_OWNED_HTTP_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_owned_caller password=$ownedpass sslmode=verify-full sslrootcert=$work/server.crt"
 BITDX_NATIVE_STANDARD_OWNED_HTTP=1 go test -race -count=1 ./internal/api -run '^TestNativeCanonicalFuturesV2OwnedTransport$' -v
elif [ "${BITDX_NATIVE_STANDARD_OWNED_AUTHORITY:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_recovery_snapshot_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_owned_authority_v1.sql
 psql -f internal/repo/testdata/standard_canonical_owned_authority_native.sql
 "$pg/pg_ctl" -D "$work/data" -m fast -w restart >/dev/null
 psql -f internal/repo/testdata/standard_canonical_owned_authority_restart_native.sql
elif [ "${BITDX_NATIVE_STANDARD_RECOVERY:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_recovery_snapshot_v1.sql
 readpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
 psql -v readpass="$readpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_recovery_caller LOGIN PASSWORD :'readpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_recovery_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.read_ordinary_recovery_snapshot_v1(text,bigint,text,text,bigint,bytea,bigint,text)
 TO bitdx_futures_v2_recovery_caller;
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked")
 VALUES('fixture-recovery-trader','FUTURES',100000000,0),('fixture-recovery-seller','FUTURES',100000000,0);
SQL
 export DEX_CANONICAL_RECOVERY_TEST_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_recovery_caller password=$readpass sslmode=verify-full sslrootcert=$work/server.crt"
 BITDX_NATIVE_STANDARD_RECOVERY=initial go test -race -count=1 ./internal/api -run '^TestNativeCanonicalFuturesV2Recovery$' -v
 "$pg/pg_ctl" -D "$work/data" -m fast -w restart >/dev/null
 BITDX_NATIVE_STANDARD_RECOVERY=reopen go test -race -count=1 ./internal/api -run '^TestNativeCanonicalFuturesV2Recovery$' -v
elif [ "${BITDX_NATIVE_STANDARD_TREASURY_HTTP:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_treasury_capabilities_v1.sql
 psql <<'SQL'
GRANT SELECT ON bitdx_v2_authority.ordinary_treasury_capabilities_v1 TO bitdx_futures_v2_treasury_caller;
CREATE TABLE public.admin_profiles(login_id text PRIMARY KEY,name text NOT NULL,email text NOT NULL,phone text NOT NULL,
 role text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.admin_profiles(login_id,name,email,phone,role)
 VALUES('admin','native fixture only','unused@fixture.invalid','','Super Admin');
SQL
 BITDX_NATIVE_STANDARD_TREASURY_HTTP=1 go test -race -count=1 ./internal/api -run '^TestNativeStandardTreasuryAdminRoute$' -v
else
 BITDX_NATIVE_CANONICAL_TREASURY=initial go test -race -count=1 ./internal/repo -run '^TestNativeCanonicalTreasuryFirstAllocation$' -v
 "$pg/pg_ctl" -D "$work/data" -m fast -w restart >/dev/null
 BITDX_NATIVE_CANONICAL_TREASURY=reopen go test -race -count=1 ./internal/repo -run '^TestNativeCanonicalTreasuryFirstAllocation$' -v
fi
