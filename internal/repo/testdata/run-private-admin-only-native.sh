#!/bin/sh
# Owned TLS loopback standard adapter/SQL fixture, no .env or existing database.
set -eu
umask 077
cd "$(dirname "$0")/../../.."
unset PGHOST PGHOSTADDR PGPORT PGUSER PGPASSWORD PGDATABASE PGSERVICE PGSERVICEFILE PGOPTIONS PGDATA PGSSLMODE
pg=${BITDX_LAB_PG_BIN:?approved isolated verified portable PG18 bin required}
test "$(id -u)" = 1000 && test "$(uname -m)" = x86_64
case "$PWD" in /tmp/bitdx-syd-private-admin-????????) ;; *) exit 2 ;; esac
test "$(stat -c '%u:%a' "$PWD")" = '1000:700'
case "$pg" in "$PWD"/postgres/*/pg18-private.*/usr/lib/postgresql/18/bin) ;; *) exit 2 ;; esac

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
max_connections = 25
shared_buffers = '24MB'
work_mem = '1MB'
maintenance_work_mem = '8MB'
jit = off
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
psql -f internal/repo/sql/futures_v2_ordinary_treasury_capabilities_v1.sql
rolepass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
readpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
psql -v rolepass="$rolepass" -v readpass="$readpass" <<'SQL'
GRANT SELECT ON bitdx_v2_authority.ordinary_treasury_capabilities_v1 TO bitdx_futures_v2_treasury_caller;
CREATE ROLE bitdx_futures_v2_private_admin_role_owner NOLOGIN;
CREATE ROLE bitdx_futures_v2_private_admin_reader LOGIN PASSWORD :'rolepass';
CREATE ROLE bitdx_futures_v2_ordinary_admin_reader LOGIN PASSWORD :'readpass';
CREATE TABLE public.admin_profiles(login_id text PRIMARY KEY,name text NOT NULL,email text NOT NULL,phone text NOT NULL,
 role text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.admin_profiles(login_id,name,email,phone,role) VALUES('admin','native private fixture only','unused@fixture.invalid','','Super Admin');
GRANT SELECT(login_id,role) ON public.admin_profiles TO bitdx_futures_v2_private_admin_role_owner;
CREATE VIEW public.bitdx_futures_v2_ordinary_admin_v1 WITH (security_barrier=true) AS
SELECT DISTINCT s.symbol,'canonical-fixture-release'::text release_ref,1::integer contract_version,
 'standard-wallet-v2'::text ledger_mode,'BI2XUSD'::text currency, true healthy,
 p.symbol IS NOT NULL configured,p.funded_raw prefunded_raw,p.principal_raw remaining_raw,
 p.surplus_raw,(p.funded_raw-p.principal_raw)::numeric total_advanced_raw,
 CASE WHEN p.symbol IS NOT NULL THEN 0::numeric END total_repaid_raw,
 CASE WHEN p.symbol IS NOT NULL THEN transaction_timestamp() END last_activity_at
 FROM (VALUES ('BTC-BI2XUSD')) s(symbol)
 LEFT JOIN bitdx_v2_authority.ordinary_close_pools_v1 p ON p.symbol=s.symbol AND p.release_ref='canonical-fixture-release' AND p.release_epoch=11;
ALTER VIEW public.bitdx_futures_v2_ordinary_admin_v1 OWNER TO bitdx_futures_v2_wallet_authority;
REVOKE ALL ON public.bitdx_futures_v2_ordinary_admin_v1 FROM PUBLIC;
GRANT SELECT ON public.bitdx_futures_v2_ordinary_admin_v1 TO bitdx_futures_v2_ordinary_admin_reader;
SQL
psql -f internal/repo/sql/futures_v2_ordinary_admin_private_role_v1.sql
psql -c 'GRANT SELECT ON public.bitdx_futures_v2_private_admin_role_v1 TO bitdx_futures_v2_private_admin_reader;'
export DEX_CANONICAL_TREASURY_TEST_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_treasury_caller password=$password sslmode=verify-full sslrootcert=$work/server.crt"
export DEX_CANONICAL_TREASURY_OWNER_DSN="host=$work port=$port dbname=$dbname user=bitdx_fixture_owner sslmode=disable"
export BITDX_PRIVATE_ADMIN_READER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_ordinary_admin_reader password=$readpass sslmode=verify-full sslrootcert=$work/server.crt"
export BITDX_PRIVATE_ADMIN_ROLE_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_private_admin_reader password=$rolepass sslmode=verify-full sslrootcert=$work/server.crt"
export BITDX_PRIVATE_ADMIN_NATIVE_DIR="$work"
export BITDX_PRIVATE_ADMIN_NATIVE="approved-synthetic-user-owned-sydney"
test -x "$PWD/bin/admin-only" && test -x "$PWD/bin/admin-only.test"
"$PWD/bin/admin-only" | cat 
"$PWD/bin/admin-only.test" -test.run '^(TestPrivateOrdinaryAdminOffByDefault|TestNativeIsolatedPrivateOrdinaryAdminListener)$' -test.v -test.timeout 55s
