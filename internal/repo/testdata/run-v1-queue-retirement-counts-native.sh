#!/usr/bin/env bash
set -euo pipefail
umask 077
base="$(pwd -P)"
[[ "$base" =~ ^/tmp/bitdx-syd-v1-queue-count-[[:alnum:]]{8}$ ]]
[ "$(stat -c '%u:%a' "$base")" = '1000:700' ] && [ "$(id -u)" = '1000' ] && [ -x "$base/bin/repo.test" ]
pg="${BITDX_LAB_PG_BIN:?verified isolated portable PG18 is required}"
port="${BITDX_QUEUE_RETIREMENT_TEST_PORT:?isolated loopback port is required}"
[[ "$port" =~ ^[0-9]{4,5}$ && -x "$pg/postgres" ]]
work="$(mktemp -d /tmp/bitdx-v1-queue-count-native-XXXXXXXX)"
cleanup(){
 if [ -f "$work/data/postmaster.pid" ]; then "$pg/pg_ctl" -D "$work/data" -m immediate -w stop >/dev/null 2>&1 || return 1; fi
 rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
cd "$base"
"$pg/initdb" -D "$work/data" -U bitdx_fixture_owner --auth-local=trust --auth-host=scram-sha-256 --no-locale -E UTF8 >/dev/null
openssl genpkey -algorithm ED25519 -out "$work/ca.key" >/dev/null 2>&1
openssl req -new -x509 -key "$work/ca.key" -out "$work/ca.pem" -days 1 -subj '/CN=isolated-queue-count-ca' -addext 'basicConstraints=critical,CA:TRUE' >/dev/null 2>&1
openssl genpkey -algorithm ED25519 -out "$work/server.key" >/dev/null 2>&1
openssl req -new -key "$work/server.key" -out "$work/server.csr" -subj '/CN=127.0.0.1' >/dev/null 2>&1
printf '%s\n' 'subjectAltName=IP:127.0.0.1' 'extendedKeyUsage=serverAuth' > "$work/server.ext"
openssl x509 -req -in "$work/server.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -CAcreateserial -days 1 -extfile "$work/server.ext" -out "$work/server.pem" >/dev/null 2>&1
openssl genpkey -algorithm ED25519 -out "$work/client.key" >/dev/null 2>&1
openssl req -new -key "$work/client.key" -out "$work/client.csr" -subj '/CN=bitdx_v1_queue_retirement_reader' >/dev/null 2>&1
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
hostssl bitdx_v1_queue_retirement_fixture bitdx_v1_queue_retirement_reader 127.0.0.1/32 cert
host all all all reject
HBA
"$pg/pg_ctl" -D "$work/data" -l "$work/postgres.log" -w start >/dev/null
dbname=bitdx_v1_queue_retirement_fixture
"$pg/createdb" -h "$work" -p "$port" -U bitdx_fixture_owner "$dbname"
psql() { "$pg/psql" -X -v ON_ERROR_STOP=1 -h "$work" -p "$port" -U bitdx_fixture_owner -d "$dbname" "$@"; }
psql <<'SQL'
CREATE ROLE bitdx_v1_queue_retirement_owner NOLOGIN;
CREATE ROLE bitdx_v1_queue_retirement_reader LOGIN;
CREATE SCHEMA bitdx_v1_queue_retirement AUTHORIZATION bitdx_v1_queue_retirement_owner;
REVOKE TEMP ON DATABASE bitdx_v1_queue_retirement_fixture FROM PUBLIC;
CREATE TABLE public.engine_state_meta(id smallint PRIMARY KEY CHECK(id=1), tracking_since timestamptz NOT NULL DEFAULT now(),
 generation bigint NOT NULL DEFAULT 0,last_flush_at timestamptz);
CREATE TABLE public.settlement_journal(effect_id text PRIMARY KEY,account_ids text[] NOT NULL,fingerprint text NOT NULL,payload text NOT NULL,
 state text NOT NULL CHECK(state IN('pending','applied','blocked','aborted')),detail text,created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.attachment_outbox(id text PRIMARY KEY,effect_id text NOT NULL REFERENCES public.settlement_journal(effect_id),account_id text NOT NULL,
 symbol text NOT NULL,body jsonb NOT NULL,state text NOT NULL CHECK(state IN('pending','installing','done','blocked')),detail text,
 created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.event_outbox(id bigserial PRIMARY KEY,payload jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.pending_backend_sync(id bigserial PRIMARY KEY,op text NOT NULL,account_id text NOT NULL,asset text NOT NULL,
 amount text NOT NULL,category text,idempotency_key text NOT NULL,attempts int NOT NULL DEFAULT 0,last_error text,
 created_at timestamptz NOT NULL DEFAULT now(),market text NOT NULL DEFAULT '');
CREATE TABLE public.engine_backfill_failures(user_id text NOT NULL,asset text NOT NULL,amount text NOT NULL,last_error text NOT NULL,
 attempts int NOT NULL DEFAULT 1,first_seen_at timestamptz NOT NULL DEFAULT now(),last_seen_at timestamptz NOT NULL DEFAULT now(),
 market_type text NOT NULL DEFAULT 'SPOT' CHECK(market_type IN('SPOT','FUTURES','OPTIONS')),PRIMARY KEY(user_id,market_type,asset));
GRANT SELECT ON public.engine_state_meta,public.settlement_journal,public.attachment_outbox,public.event_outbox,
 public.pending_backend_sync,public.engine_backfill_failures TO bitdx_v1_queue_retirement_owner;
GRANT USAGE ON SCHEMA bitdx_v1_queue_retirement TO bitdx_v1_queue_retirement_reader;
SQL
psql -f internal/repo/sql/futures_v1_queue_retirement_counts_v1.sql
psql <<'SQL'
GRANT EXECUTE ON FUNCTION bitdx_v1_queue_retirement.observe_queue_counts_v1() TO bitdx_v1_queue_retirement_reader;
SQL
export BITDX_QUEUE_RETIREMENT_NATIVE=1
export BITDX_QUEUE_RETIREMENT_TEST_DIR="$work"
export DEX_V1_QUEUE_RETIREMENT_OWNER_DSN="host=$work port=$port dbname=$dbname user=bitdx_fixture_owner sslmode=disable"
export DEX_V1_QUEUE_RETIREMENT_READER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_v1_queue_retirement_reader sslmode=verify-full sslrootcert=$work/ca.pem sslcert=$work/client.pem sslkey=$work/client.key"
"$base/bin/repo.test" -test.run '^TestNativeV1RetirementQueueCountsSeparateDurableAndUnknown$' -test.v -test.timeout 45s
