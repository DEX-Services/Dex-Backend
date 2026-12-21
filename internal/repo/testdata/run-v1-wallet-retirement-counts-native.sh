#!/usr/bin/env bash
set -euo pipefail
umask 077
base="$(pwd -P)"
[[ "$base" =~ ^/tmp/bitdx-syd-v1-wallet-count-[[:alnum:]]{8}$ ]]
[ "$(stat -c '%u:%a' "$base")" = '1000:700' ] && [ "$(id -u)" = '1000' ] && [ -x "$base/bin/repo.test" ]
pg="${BITDX_LAB_PG_BIN:?verified isolated portable PG18 is required}"
port="${BITDX_WALLET_RETIREMENT_TEST_PORT:?isolated loopback port is required}"
[[ "$port" =~ ^[0-9]{4,5}$ && -x "$pg/postgres" ]]
work="$(mktemp -d /tmp/bitdx-v1-wallet-count-native-XXXXXXXX)"
cleanup(){
 if [ -f "$work/data/postmaster.pid" ]; then "$pg/pg_ctl" -D "$work/data" -m immediate -w stop >/dev/null 2>&1 || return 1; fi
 rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
cd "$base"
"$pg/initdb" -D "$work/data" -U bitdx_fixture_owner --auth-local=trust --auth-host=scram-sha-256 --no-locale -E UTF8 >/dev/null
openssl genpkey -algorithm ED25519 -out "$work/ca.key" >/dev/null 2>&1
openssl req -new -x509 -key "$work/ca.key" -out "$work/ca.pem" -days 1 -subj '/CN=isolated-wallet-count-ca' -addext 'basicConstraints=critical,CA:TRUE' >/dev/null 2>&1
openssl genpkey -algorithm ED25519 -out "$work/server.key" >/dev/null 2>&1
openssl req -new -key "$work/server.key" -out "$work/server.csr" -subj '/CN=127.0.0.1' >/dev/null 2>&1
printf '%s\n' 'subjectAltName=IP:127.0.0.1' 'extendedKeyUsage=serverAuth' > "$work/server.ext"
openssl x509 -req -in "$work/server.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -CAcreateserial -days 1 -extfile "$work/server.ext" -out "$work/server.pem" >/dev/null 2>&1
openssl genpkey -algorithm ED25519 -out "$work/client.key" >/dev/null 2>&1
openssl req -new -key "$work/client.key" -out "$work/client.csr" -subj '/CN=bitdx_v1_wallet_retirement_reader' >/dev/null 2>&1
printf '%s\n' 'extendedKeyUsage=clientAuth' > "$work/client.ext"
openssl x509 -req -in "$work/client.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -days 1 -extfile "$work/client.ext" -out "$work/client.pem" >/dev/null 2>&1
chmod 600 "$work/server.key" "$work/client.key"
cat >> "$work/data/postgresql.conf" <<EOF
listen_addresses='127.0.0.1'
unix_socket_directories='$work'
port=$port
ssl=on
ssl_cert_file='$work/server.pem'
ssl_key_file='$work/server.key'
ssl_ca_file='$work/ca.pem'
ssl_min_protocol_version='TLSv1.3'
max_connections=20
shared_buffers=32MB
work_mem=1MB
maintenance_work_mem=16MB
jit=off
EOF
cat > "$work/data/pg_hba.conf" <<'HBA'
local all all trust
hostssl bitdx_v1_wallet_retirement_fixture bitdx_v1_wallet_retirement_reader 127.0.0.1/32 cert
host all all all reject
HBA
"$pg/pg_ctl" -D "$work/data" -l "$work/postgres.log" -w start >/dev/null
dbname=bitdx_v1_wallet_retirement_fixture
"$pg/createdb" -h "$work" -p "$port" -U bitdx_fixture_owner "$dbname"
psql() { "$pg/psql" -X -v ON_ERROR_STOP=1 -h "$work" -p "$port" -U bitdx_fixture_owner -d "$dbname" "$@"; }
psql <<'SQL'
CREATE ROLE bitdx_v1_wallet_retirement_owner NOLOGIN;
CREATE ROLE bitdx_v1_wallet_retirement_reader LOGIN;
CREATE SCHEMA bitdx_v1_wallet_retirement AUTHORIZATION bitdx_v1_wallet_retirement_owner;
REVOKE TEMP ON DATABASE bitdx_v1_wallet_retirement_fixture FROM PUBLIC;
CREATE TABLE public.user_balances (
  user_id text NOT NULL,market_type text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now(),
  "BI2X" numeric(38,0) NOT NULL DEFAULT 0,"BI2X_locked" numeric(38,0) NOT NULL DEFAULT 0,
  "BI2XUSD" numeric(38,0) NOT NULL DEFAULT 0,"BI2XUSD_locked" numeric(38,0) NOT NULL DEFAULT 0,
  "BTC" numeric(38,0) NOT NULL DEFAULT 0,"BTC_locked" numeric(38,0) NOT NULL DEFAULT 0,
  "USDC" numeric(38,0) NOT NULL DEFAULT 0,"USDC_locked" numeric(38,0) NOT NULL DEFAULT 0,
  "USDT" numeric(38,0) NOT NULL DEFAULT 0,"USDT_locked" numeric(38,0) NOT NULL DEFAULT 0,
  UNIQUE(user_id,market_type)
);
CREATE TABLE public.internal_idempotency_keys (
 endpoint text NOT NULL, key text NOT NULL, request text NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(endpoint,key)
);
GRANT SELECT ON public.user_balances,public.internal_idempotency_keys TO bitdx_v1_wallet_retirement_owner;
GRANT USAGE ON SCHEMA bitdx_v1_wallet_retirement TO bitdx_v1_wallet_retirement_reader;
SQL
psql -f internal/repo/sql/futures_v1_wallet_retirement_counts_v1.sql
psql <<'SQL'
GRANT EXECUTE ON FUNCTION bitdx_v1_wallet_retirement.observe_wallet_counts_v1() TO bitdx_v1_wallet_retirement_reader;
SQL
export BITDX_WALLET_RETIREMENT_NATIVE=1
export BITDX_WALLET_RETIREMENT_TEST_DIR="$work"
export DEX_V1_WALLET_RETIREMENT_OWNER_DSN="host=$work port=$port dbname=$dbname user=bitdx_fixture_owner sslmode=disable"
export DEX_V1_WALLET_RETIREMENT_READER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_v1_wallet_retirement_reader sslmode=verify-full sslrootcert=$work/ca.pem sslcert=$work/client.pem sslkey=$work/client.key"
"$base/bin/repo.test" -test.run '^TestNativeV1WalletRetirementSourceCountsPreserveUnknown$' -test.v -test.timeout 45s
