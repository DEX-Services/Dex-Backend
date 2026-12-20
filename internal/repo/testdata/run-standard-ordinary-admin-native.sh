#!/bin/sh
# Owned loopback synthetic fixture. No repository .env nor existing database.
set -eu
umask 077
cd "$(dirname "$0")/../../.."
unset POSTGRES_SERVICE_URI PGHOST PGHOSTADDR PGPORT PGUSER PGPASSWORD PGDATABASE PGSERVICE PGSERVICEFILE PGOPTIONS PGDATA PGSSLMODE
pg=${BITDX_LAB_PG_BIN:-/Library/PostgreSQL/18/bin}
port=${BITDX_STANDARD_ORDINARY_TEST_PORT:-56530}
case "$port" in ''|*[!0-9]*) exit 2 ;; esac
work=$(mktemp -d /tmp/bitdx-ordinary-standard-read-XXXXXXXX)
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
CN = standard-reader-test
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
"$pg/pg_ctl" -D "$work/data" -l "$work/pg.log" -w start
"$pg/createdb" -h "$work" -p "$port" -U bitdx_fixture_owner bitdx_standard_read_fixture
password=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
"$pg/psql" -X -v ON_ERROR_STOP=1 -h "$work" -p "$port" -U bitdx_fixture_owner -d bitdx_standard_read_fixture -v readpass="$password" -f internal/repo/testdata/ordinary_admin_standard_fixture.sql >/dev/null
export DEX_STANDARD_ORDINARY_READER_TEST_DSN="host=127.0.0.1 port=$port dbname=bitdx_standard_read_fixture user=bitdx_futures_v2_ordinary_admin_reader password=$password sslmode=verify-full sslrootcert=$work/server.crt"
export DEX_STANDARD_ORDINARY_OWNER_TEST_DSN="host=$work port=$port dbname=bitdx_standard_read_fixture user=bitdx_fixture_owner sslmode=disable"
export DEX_STANDARD_ORDINARY_TEST_DIR="$work"
export DEX_ORDINARY_ADMIN_STANDARD_TEST_DSN="$DEX_STANDARD_ORDINARY_READER_TEST_DSN"
export DEX_ORDINARY_ADMIN_STANDARD_TEST_DIR="$work"
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off
if [ "${BITDX_STANDARD_WRITE_AUTHORITY_TEST:-0}" = 1 ] || [ "${BITDX_STANDARD_SETTLEMENT_ENDPOINT_TEST:-0}" = 1 ] || [ "${BITDX_NATIVE_PRIVATE_WALLET:-0}" = 1 ]; then
 treasury_password=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
 settlement_password=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
 "$pg/psql" -X -v ON_ERROR_STOP=1 -h "$work" -p "$port" -U bitdx_fixture_owner -d bitdx_standard_read_fixture   -v treasurypass="$treasury_password" -v settlementpass="$settlement_password" -f internal/repo/testdata/standard_v2_write_authority_fixture.sql >/dev/null
 export DEX_STANDARD_V2_TREASURY_TEST_DSN="host=127.0.0.1 port=$port dbname=bitdx_standard_read_fixture user=bitdx_futures_v2_treasury_caller password=$treasury_password sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_STANDARD_V2_SETTLEMENT_TEST_DSN="host=127.0.0.1 port=$port dbname=bitdx_standard_read_fixture user=bitdx_futures_v2_settlement_caller password=$settlement_password sslmode=verify-full sslrootcert=$work/server.crt"
 if [ "${BITDX_NATIVE_PRIVATE_WALLET:-0}" = 1 ]; then
  go test -race -count=1 ./cmd/futures-v2-wallet -run '^TestNativePrivateWalletListener$' -v
 elif [ "${BITDX_STANDARD_SETTLEMENT_ENDPOINT_TEST:-0}" = 1 ]; then
  # Fresh wallet/fence; the mutating repo tests intentionally do not run.
  go test -race -count=1 ./internal/api -run '^TestNativeStandardFuturesV2SettlementEndpoint$' -v
 else
  go test -race -count=1 ./internal/repo -run '^Test(Native)?StandardV2WriteAuthority' -v
 fi
fi
go test -race -count=1 ./internal/repo ./internal/api ./cmd/server -run '^Test(Native)?StandardOrdinaryClearing' -v
