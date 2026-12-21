#!/bin/sh
# Fresh shared canonical ledger: nine original contracts plus exact BI2X held scope, all demo funds.
set -eu
umask 077
cd "$(dirname "$0")/../../.."
unset PGHOST PGHOSTADDR PGPORT PGUSER PGPASSWORD PGDATABASE PGSERVICE PGSERVICEFILE PGOPTIONS PGDATA PGSSLMODE
pg=${BITDX_LAB_PG_BIN:-/Library/PostgreSQL/18/bin}
port=${BITDX_BI2X_SHARED_TEST_PORT:-56674}
case "$port" in ''|*[!0-9]*) exit 2 ;; esac
work=$(mktemp -d /tmp/bitdx-bi2x-shared-native-XXXXXXXX)
cleanup() {
 if [ -n "${compound_kafka_pid:-}" ]; then
  kill -TERM "$compound_kafka_pid" 2>/dev/null || :
  wait "$compound_kafka_pid" 2>/dev/null || :
 fi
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
max_connections = 40
shared_buffers = 32MB
work_mem = 1MB
maintenance_work_mem = 16MB
jit = off
EOF2
if [ "${BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE:-0}" = 1 ]; then
 # Dedicated test credentials authenticate only over loopback TLS.
 # The exact named roles do not inherit any legacy capabilities.
 cp "$work/data/pg_hba.conf" "$work/hba-original"
 cat >"$work/data/pg_hba.conf" <<'HBA'
hostnossl bitdx_bi2x_shared_fixture bitdx_fixture_compound_signed_importer,bitdx_fixture_compound_demo_writer,bitdx_fixture_compound_recovery_reader,bitdx_fixture_compound_kafka_observer 127.0.0.1/32 reject
hostssl   bitdx_bi2x_shared_fixture bitdx_fixture_compound_signed_importer,bitdx_fixture_compound_demo_writer,bitdx_fixture_compound_recovery_reader,bitdx_fixture_compound_kafka_observer 127.0.0.1/32 scram-sha-256
HBA
 cat "$work/hba-original" >>"$work/data/pg_hba.conf"
fi
"$pg/pg_ctl" -D "$work/data" -l "$work/postgres.log" -w start >/dev/null
dbname=bitdx_bi2x_shared_fixture
"$pg/createdb" -h "$work" -p "$port" -U bitdx_fixture_owner "$dbname"
password=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
psql() {
 "$pg/psql" -X -v ON_ERROR_STOP=1 -h "$work" -p "$port" -U bitdx_fixture_owner -d "$dbname" "$@"
}
psql -v fixturepass="$password" <<'SQL'
CREATE ROLE bitdx_futures_v2_wallet_authority NOLOGIN;
CREATE ROLE bitdx_futures_v2_treasury_caller NOLOGIN;
CREATE SCHEMA bitdx_v2_authority AUTHORIZATION bitdx_futures_v2_wallet_authority;
REVOKE TEMP ON DATABASE bitdx_bi2x_shared_fixture FROM PUBLIC;
CREATE TABLE public.user_balances(
 balance_id bigserial PRIMARY KEY,user_id text NOT NULL,market_type varchar(15) NOT NULL,
 "BI2XUSD" numeric(38,0) NOT NULL,"BI2XUSD_locked" numeric(38,0) NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now(),UNIQUE(user_id,market_type));
GRANT SELECT(user_id,market_type,"BI2XUSD","BI2XUSD_locked"),UPDATE("BI2XUSD","BI2XUSD_locked",updated_at)
 ON public.user_balances TO bitdx_futures_v2_wallet_authority;
GRANT TRIGGER ON public.user_balances TO bitdx_futures_v2_wallet_authority;
SQL
psql -f internal/repo/sql/futures_v2_ordinary_order_holds_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_opening_fill_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_opening_fees_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_paired_close_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_recovery_snapshot_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_owned_authority_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_owned_transport_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_opening_settlement_binding_v1.sql
psql -f internal/repo/sql/futures_v2_ordinary_owned_opening_confirmation_v1.sql
fundRaw=40000000
if [ "${BITDX_BI2X_COMPOUND_TEST_SHORTFALL:-0}" = 1 ]; then
 [ "${BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE:-0}" = 1 ] || exit 2
 fundRaw=19999999
fi
psql -v fundraw="$fundRaw" <<'SQL'
INSERT INTO public.user_balances(user_id,market_type,"BI2XUSD","BI2XUSD_locked") VALUES
 ('fixture-btc-ordinary','FUTURES',70000000,0),('fixture-bi2x-ordinary','FUTURES',:'fundraw'::bigint,0);
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
SELECT 'canonical-fixture-release',11,s,'wallet-fixture-writer',13,sha256(convert_to(s||'initial-synthetic-lease','UTF8')),
 clock_timestamp()+interval '15 minutes',clock_timestamp()+interval '10 minutes',s<>'BTC-BI2XUSD'
FROM unnest(ARRAY['BTC-BI2XUSD','ETH-BI2XUSD','AVAX-BI2XUSD','LINK-BI2XUSD','SOL-BI2XUSD','DOGE-BI2XUSD','TAO-BI2XUSD','ADA-BI2XUSD','XRP-BI2XUSD']) s;
INSERT INTO bitdx_v2_authority.ordinary_close_allocation_proofs_v1 VALUES
 ('canonical-fixture-release',11,'BTC-BI2XUSD','fixture-btc-ordinary','BI2XUSD',70000000,70000000,
  'fixture-btc-cash-receipt','fixture-btc-custody-approval',clock_timestamp()+interval '10 minutes',true);
BEGIN ISOLATION LEVEL SERIALIZABLE;
 SELECT bitdx_v2_authority.register_ordinary_close_pool_v1('canonical-fixture-release',11,'BTC-BI2XUSD');
COMMIT;
SQL
psql -f internal/repo/testdata/standard_canonical_owned_authority_native.sql
psql -f internal/repo/sql/futures_v2_ordinary_bi2x_shared_held_v1.sql
writerpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
readpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
stockpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
psql -v writerpass="$writerpass" -v readpass="$readpass" -v stockpass="$stockpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_bi2x_held_writer LOGIN PASSWORD :'writerpass';
CREATE ROLE bitdx_futures_v2_bi2x_held_recovery LOGIN PASSWORD :'readpass';
CREATE ROLE bitdx_futures_v2_recovery_caller LOGIN PASSWORD :'stockpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_bi2x_held_writer,bitdx_futures_v2_bi2x_held_recovery,bitdx_futures_v2_recovery_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1(text,bigint,text,bigint,text,bytea,text,bytea,text,text,text,text,text,bigint,bytea,bytea)
 TO bitdx_futures_v2_bi2x_held_writer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.read_ordinary_bi2x_held_v1(text,bigint,text,text,bigint,bytea,bigint,text,bytea,bytea)
 TO bitdx_futures_v2_bi2x_held_recovery;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.read_ordinary_recovery_snapshot_v1(text,bigint,text,text,bigint,bytea,bigint,text)
 TO bitdx_futures_v2_recovery_caller;
SQL
if [ "${BITDX_BI2X_HELD_CANCEL_NATIVE:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_owned_cancel_transport_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_bi2x_held_cancel_v1.sql
 cancelread=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 cancelwrite=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 stockcancel=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 psql -v cancelread="$cancelread" -v cancelwrite="$cancelwrite" -v stockcancel="$stockcancel" <<'SQL'
CREATE ROLE bitdx_futures_v2_bi2x_cancel_resolver LOGIN PASSWORD :'cancelread';
CREATE ROLE bitdx_futures_v2_bi2x_cancel_executor LOGIN PASSWORD :'cancelwrite';
CREATE ROLE bitdx_futures_v2_cancel_resolver LOGIN PASSWORD :'stockcancel';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_bi2x_cancel_resolver,bitdx_futures_v2_bi2x_cancel_executor,bitdx_futures_v2_cancel_resolver;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.resolve_ordinary_bi2x_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,text,bytea)
 TO bitdx_futures_v2_bi2x_cancel_resolver;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.execute_ordinary_bi2x_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,text,bytea)
 TO bitdx_futures_v2_bi2x_cancel_executor;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.resolve_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea)
 TO bitdx_futures_v2_cancel_resolver;
SQL
 export DEX_BI2X_CANCEL_READ_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_cancel_resolver password=$cancelread sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_BI2X_CANCEL_WRITE_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_cancel_executor password=$cancelwrite sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_BI2X_STOCK_CANCEL_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_cancel_resolver password=$stockcancel sslmode=verify-full sslrootcert=$work/server.crt"
fi
if [ "${BITDX_BI2X_HELD_CLOSE_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_HELD_CANCEL_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_approved_paired_close_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_bi2x_held_close_v1.sql
 closeprepare=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 closeexecute=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 closeconfirm=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 psql -v closeprepare="$closeprepare" -v closeexecute="$closeexecute" -v closeconfirm="$closeconfirm" <<'SQL'
CREATE ROLE bitdx_futures_v2_bi2x_close_preparer LOGIN PASSWORD :'closeprepare';
CREATE ROLE bitdx_futures_v2_bi2x_close_executor LOGIN PASSWORD :'closeexecute';
CREATE ROLE bitdx_futures_v2_bi2x_close_confirmer LOGIN PASSWORD :'closeconfirm';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_bi2x_close_preparer,bitdx_futures_v2_bi2x_close_executor,bitdx_futures_v2_bi2x_close_confirmer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.prepare_ordinary_bi2x_held_close_v1(text,bigint,text,bigint,text,bytea,bytea,bytea,bytea,text,bytea,bytea)
 TO bitdx_futures_v2_bi2x_close_preparer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.execute_ordinary_bi2x_held_close_v1(text,bigint,text,bigint,text,bytea,text,bytea,text,bytea,bytea)
 TO bitdx_futures_v2_bi2x_close_executor;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.confirm_ordinary_bi2x_held_close_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,text,bytea,bytea)
 TO bitdx_futures_v2_bi2x_close_confirmer;
SQL
 export DEX_BI2X_CLOSE_PREPARE_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_close_preparer password=$closeprepare sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_BI2X_CLOSE_EXECUTE_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_close_executor password=$closeexecute sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_BI2X_CLOSE_CONFIRM_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_close_confirmer password=$closeconfirm sslmode=verify-full sslrootcert=$work/server.crt"
fi
if [ "${BITDX_BI2X_HELD_PARTIAL_PREVIEW_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_HELD_CLOSE_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_partial_pair_preview_v2.sql
 preview=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 psql -v preview="$preview" <<'SQL'
CREATE ROLE bitdx_futures_v2_bi2x_partial_previewer LOGIN PASSWORD :'preview';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_bi2x_partial_previewer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.propose_ordinary_partial_projection_v2(text,text,bigint,text,bigint,text,bytea,bytea)
 TO bitdx_futures_v2_bi2x_partial_previewer;
SQL
 export DEX_BI2X_PARTIAL_PREVIEW_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_partial_previewer password=$preview sslmode=verify-full sslrootcert=$work/server.crt"
fi
if [ "${BITDX_BI2X_PARTIAL_POSTED_AUDIT_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_HELD_PARTIAL_PREVIEW_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_partial_posted_audit_v2.sql
fi
if [ "${BITDX_BI2X_RESIDUAL_LINEAGE_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_PARTIAL_POSTED_AUDIT_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_residual_lineage_v2.sql
fi
if [ "${BITDX_BI2X_PARTIAL_CASH_PERMITS_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_RESIDUAL_LINEAGE_NATIVE:-0}" = 1 ] || exit 2
 guard_fp_sql="SELECT encode(sha256(convert_to(
   pg_get_functiondef('bitdx_v2_authority.guard_ordinary_hold_custody_v1()'::regprocedure)||
   pg_get_functiondef('bitdx_v2_authority.verify_ordinary_close_pool_commit_v1()'::regprocedure),'UTF8')),'hex')"
 before_guard_fp="$(psql -Atc "$guard_fp_sql")"
 [ "${#before_guard_fp}" -eq 64 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_partial_cash_permits_v2.sql
 [ "$(psql -Atc "$guard_fp_sql")" = "$before_guard_fp" ] || exit 2
 printf '%s\n' 'NATIVE_BI2X_4D_V1_CUSTODY_AND_POOL_GUARD_DEFINITIONS_IDENTICAL'
fi
if [ "${BITDX_BI2X_NATIVE_RESIDUAL_HEADS_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_PARTIAL_CASH_PERMITS_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_native_residual_heads_v2.sql
fi
if [ "${BITDX_BI2X_NATIVE_COMPOUND_CONTRACT_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_NATIVE_RESIDUAL_HEADS_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_compound_close_contract_v2.sql
fi
if [ "${BITDX_BI2X_NATIVE_TERMINAL_PERMITS_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_NATIVE_COMPOUND_CONTRACT_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_native_terminal_permits_v2.sql
 psql -f internal/repo/testdata/bi2x_native_compound_wallet_bridge.sql
fi
# The positive fixture has its own narrow principals. Never install these in
# production or fall back to the pre-existing held wallet/writer principals.
if [ "${BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_NATIVE_TERMINAL_PERMITS_NATIVE:-0}" = 1 ] && [ "${BITDX_BI2X_HELD_CLOSE_NATIVE:-0}" = 1 ] || exit 2
 [ -n "${BITDX_BI2X_NATIVE_PREBUILT_DIR:-}" ] || exit 2
 psql -f internal/repo/testdata/bi2x-compound-fixture-private-tls.sql
 for part in intake action_intake execution kafka_receipts; do
  psql -f "internal/repo/sql/futures_v2_ordinary_compound_demo_${part}_v2.sql"
 done
 ip=$(openssl rand -hex 24)
 wp=$(openssl rand -hex 24)
 rp=$(openssl rand -hex 24)
 kp=$(openssl rand -hex 24)
 psql -v ip="$ip" -v wp="$wp" -v rp="$rp" -v kp="$kp" <<'SQL'
CREATE ROLE bitdx_fixture_compound_signed_importer LOGIN PASSWORD :'ip';
CREATE ROLE bitdx_fixture_compound_demo_writer LOGIN PASSWORD :'wp';
CREATE ROLE bitdx_fixture_compound_recovery_reader LOGIN PASSWORD :'rp';
CREATE ROLE bitdx_fixture_compound_kafka_observer LOGIN PASSWORD :'kp';
GRANT USAGE ON SCHEMA bitdx_fixture_tls_private TO bitdx_fixture_compound_signed_importer;
GRANT EXECUTE ON FUNCTION bitdx_fixture_tls_private.definer_connection_unit() TO bitdx_fixture_compound_signed_importer;
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_fixture_compound_signed_importer,
 bitdx_fixture_compound_demo_writer,bitdx_fixture_compound_recovery_reader,bitdx_fixture_compound_kafka_observer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.import_ordinary_compound_demo_grant_v2(bytea,bytea,bytea,bytea),
 bitdx_v2_authority.import_ordinary_compound_demo_action_v2(bytea,bytea) TO bitdx_fixture_compound_signed_importer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.execute_ordinary_compound_demo_v2(text,bytea,bytea,text)
 TO bitdx_fixture_compound_demo_writer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.read_ordinary_compound_demo_snapshot_v2(text,bytea)
 TO bitdx_fixture_compound_recovery_reader;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.import_ordinary_compound_demo_kafka_receipt_v2(text,bytea,bytea,bytea)
 TO bitdx_fixture_compound_kafka_observer;
SQL
 export DEX_BI2X_COMPOUND_IMPORT_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_fixture_compound_signed_importer password=$ip sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_BI2X_COMPOUND_WRITE_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_fixture_compound_demo_writer password=$wp sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_BI2X_COMPOUND_READ_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_fixture_compound_recovery_reader password=$rp sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_BI2X_COMPOUND_KAFKA_OBSERVER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_fixture_compound_kafka_observer password=$kp sslmode=verify-full sslrootcert=$work/server.crt"
 if [ "${BITDX_BI2X_COMPOUND_FENCE_PREFLIGHT_ONLY:-0}" = 1 ]; then
  . internal/repo/testdata/bi2x-compound-fixture-fence-preflight.sh
  compound_fixture_fence_preflight
  exit 0
 fi
 tls_actual=$(PGPASSWORD="$ip" "$pg/psql" -X -qAt -v ON_ERROR_STOP=1   "host=127.0.0.1 port=$port dbname=$dbname user=bitdx_fixture_compound_signed_importer sslmode=verify-full sslrootcert=$work/server.crt"   -c 'SELECT bitdx_fixture_tls_private.definer_connection_unit()')
 case "$tls_actual" in
 'TLSv1.3|hidden') printf '%s\n' SYDNEY_4D_DEFINER_TLS_NATIVE_TRUE_STATS_FIELDS_HIDDEN ;;
 'TLSv1.3|visible') printf '%s\n' SYDNEY_4D_DEFINER_TLS_NATIVE_TRUE_STATS_FIELDS_VISIBLE ;;
 *) echo 'compound fixture native TLS witness did not establish TLS 1.3' >&2; exit 2 ;;
 esac
 if PGPASSWORD="$ip" "$pg/psql" -X -qAt -v ON_ERROR_STOP=1 -v VERBOSITY=verbose   "host=127.0.0.1 port=$port dbname=$dbname user=bitdx_fixture_compound_signed_importer sslmode=disable"   -c 'SELECT 1' >"$work/plaintext-denial.log" 2>&1; then
  echo 'plaintext V2 fixture connection was unexpectedly accepted' >&2; exit 2
 fi
 grep -E 'pg_hba.conf rejects connection.*no encryption' "$work/plaintext-denial.log" >/dev/null
 psql <<'SQL'
DROP FUNCTION bitdx_fixture_tls_private.definer_connection_unit();
REVOKE USAGE ON SCHEMA bitdx_fixture_tls_private FROM bitdx_fixture_compound_signed_importer;
SQL
 unset ip wp rp kp
 if [ "${BITDX_BI2X_COMPOUND_TEST_SHORTFALL:-0}" != 1 ]; then
  . internal/repo/testdata/bi2x-compound-fixture-kafka.sh
  compound_kafka_start
 fi
fi
if [ "${BITDX_BI2X_HELD_PUBLICATION_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_HELD_CLOSE_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_publication_journal_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_publication_transport_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_close_publication_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_bi2x_held_publication_v1.sql
 pp=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 pi=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 psql -v pp="$pp" -v pi="$pi" <<'SQL'
CREATE ROLE bitdx_futures_v2_bi2x_held_publisher LOGIN PASSWORD :'pp';
CREATE ROLE bitdx_futures_v2_bi2x_held_importer LOGIN PASSWORD :'pi';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_bi2x_held_publisher,bitdx_futures_v2_bi2x_held_importer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.dispatch_ordinary_bi2x_held_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea)
 TO bitdx_futures_v2_bi2x_held_publisher;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.import_ordinary_bi2x_held_publication_v1(text,bigint,text,bytea,bytea,bytea)
 TO bitdx_futures_v2_bi2x_held_importer;
SQL
 export DEX_BI2X_HELD_PUBLISHER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_held_publisher password=$pp sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_BI2X_HELD_IMPORTER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_held_importer password=$pi sslmode=verify-full sslrootcert=$work/server.crt"
fi
if [ "${BITDX_BI2X_HELD_ARCHIVE_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_HELD_PUBLICATION_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_bi2x_held_publication_archive_v1.sql
 op=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 psql -v op="$op" <<'SQL'
CREATE ROLE bitdx_futures_v2_bi2x_held_observer LOGIN PASSWORD :'op';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_bi2x_held_observer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.read_bi2x_held_publication_archive_v1(
 text,bigint,text,text,bigint,bytea,text,text,text,bigint,text,bytea,bytea,bytea)
 TO bitdx_futures_v2_bi2x_held_observer;
SQL
 export DEX_BI2X_HELD_OBSERVER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_held_observer password=$op sslmode=verify-full sslrootcert=$work/server.crt"
fi
if [ "${BITDX_BI2X_RESTING_INSPECTION_NATIVE:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_bi2x_resting_inspection_v1.sql
 scout=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 psql -v scout="$scout" <<'SQL'
CREATE ROLE bitdx_futures_v2_bi2x_opening_inspector LOGIN PASSWORD :'scout';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_bi2x_opening_inspector;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.inspect_ordinary_bi2x_resting_v1(jsonb,text,bytea,bytea,bytea)
 TO bitdx_futures_v2_bi2x_opening_inspector;
SQL
 export DEX_BI2X_HELD_OPENING_INSPECTOR_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_opening_inspector password=$scout sslmode=verify-full sslrootcert=$work/server.crt"
fi
if [ "${BITDX_BI2X_ATOMIC_RESTING_NATIVE:-0}" = 1 ]; then
 [ "${BITDX_BI2X_RESTING_INSPECTION_NATIVE:-0}" = 1 ] || exit 2
 psql -f internal/repo/sql/futures_v2_ordinary_owned_cancel_transport_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_bi2x_held_cancel_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_approved_paired_close_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_bi2x_held_close_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_bi2x_atomic_resting_v1.sql
 atomicpass=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
 psql -v atomicpass="$atomicpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_bi2x_atomic_resting LOGIN PASSWORD :'atomicpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_bi2x_atomic_resting;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.place_ordinary_bi2x_atomic_resting_v1(jsonb,text,bytea,bytea,bytea,bytea,bytea,bytea)
 TO bitdx_futures_v2_bi2x_atomic_resting;
SQL
 export DEX_BI2X_HELD_ATOMIC_RESTING_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_atomic_resting password=$atomicpass sslmode=verify-full sslrootcert=$work/server.crt"
fi
export BITDX_BI2X_SHARED_NATIVE=1
export DEX_BI2X_SHARED_OWNER_DSN="host=$work port=$port dbname=$dbname user=bitdx_fixture_owner sslmode=disable"
export DEX_BI2X_SHARED_WRITER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_held_writer password=$writerpass sslmode=verify-full sslrootcert=$work/server.crt"
export DEX_BI2X_SHARED_READER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_bi2x_held_recovery password=$readpass sslmode=verify-full sslrootcert=$work/server.crt"
export DEX_BI2X_SHARED_STOCK_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_recovery_caller password=$stockpass sslmode=verify-full sslrootcert=$work/server.crt"
export DEX_BI2X_SHARED_TEST_DIR="$work"
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off
if [ -n "${BITDX_BI2X_NATIVE_PREBUILT_DIR:-}" ]; then
 case "$BITDX_BI2X_NATIVE_PREBUILT_DIR" in /tmp/bitdx-*) ;; *) exit 2 ;; esac
 for x in api.test repo.test; do
   [ -f "$BITDX_BI2X_NATIVE_PREBUILT_DIR/$x" ] && [ ! -L "$BITDX_BI2X_NATIVE_PREBUILT_DIR/$x" ] &&
   [ -x "$BITDX_BI2X_NATIVE_PREBUILT_DIR/$x" ] || exit 2
 done
 cp "$BITDX_BI2X_NATIVE_PREBUILT_DIR/api.test" "$work/bi2x-shared-https-probe"
 chmod 700 "$work/bi2x-shared-https-probe"
 duration=90s
 [ "${BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE:-0}" != 1 ] || duration=180s
 (cd internal/repo; "$BITDX_BI2X_NATIVE_PREBUILT_DIR/repo.test" -test.run '^TestNativeBI2XHeldSharedCanonicalLedger$' -test.v -test.timeout "$duration")
else
 go test -race -c -o "$work/bi2x-shared-https-probe" ./internal/api
 chmod 700 "$work/bi2x-shared-https-probe"
 go test -race -count=1 ./internal/repo -run '^TestNativeBI2XHeldSharedCanonicalLedger$' -v
fi
# Compatibility cases intentionally expect all new execution capabilities
# to be refused. They run in the first, fresh phase of the same batch.
if [ "${BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE:-0}" = 1 ]; then exit 0; fi
if [ "${BITDX_BI2X_PARTIAL_POSTED_AUDIT_NATIVE:-0}" = 1 ]; then
 psql -f internal/repo/testdata/bi2x_partial_posted_audit_native.sql
fi
if [ "${BITDX_BI2X_RESIDUAL_LINEAGE_NATIVE:-0}" = 1 ]; then
 psql -f internal/repo/testdata/bi2x_residual_lineage_native.sql
fi
if [ "${BITDX_BI2X_PARTIAL_CASH_PERMITS_NATIVE:-0}" = 1 ]; then
 psql -f internal/repo/testdata/bi2x_partial_cash_permits_native.sql
fi
if [ "${BITDX_BI2X_NATIVE_RESIDUAL_HEADS_NATIVE:-0}" = 1 ]; then
 psql -v cold_residual=false -f internal/repo/testdata/bi2x_native_residual_heads_fixture.sql
 "$pg/pg_ctl" -D "$work/data" -l "$work/postgres.log" -m fast -w restart >/dev/null
 psql -v cold_residual=true -f internal/repo/testdata/bi2x_native_residual_heads_fixture.sql
fi
if [ "${BITDX_BI2X_NATIVE_COMPOUND_CONTRACT_NATIVE:-0}" = 1 ]; then
 psql -f internal/repo/testdata/bi2x_native_compound_contract_fixture.sql
fi
if [ "${BITDX_BI2X_NATIVE_TERMINAL_PERMITS_NATIVE:-0}" = 1 ]; then
 psql -f internal/repo/testdata/bi2x_native_terminal_permits_fixture.sql
fi
