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
run_publication_http() {
 psql -f internal/repo/sql/futures_v2_ordinary_publication_journal_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_publication_transport_v1.sql
 pubpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
 psql -v publisher_password="$pubpass" -f internal/repo/testdata/standard_canonical_publication_journal_setup.sql
 psql -v pubpass="$pubpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_publication_caller LOGIN PASSWORD :'pubpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_publication_caller;
GRANT EXECUTE ON FUNCTION
 bitdx_v2_authority.dispatch_ordinary_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea)
 TO bitdx_futures_v2_publication_caller;
SET ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_publication_grants_v1 SET publisher_role='bitdx_futures_v2_publication_caller',
 grant_epoch=2,grant_digest=sha256('fixture-publication-native-token-02'::bytea),approval_ref='native-publication-fixture-2',
 expires_at=clock_timestamp()+interval '5 minutes' WHERE symbol='BTC-BI2XUSD';
SQL
 export DEX_CANONICAL_PUBLICATION_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_publication_caller password=$pubpass sslmode=verify-full sslrootcert=$work/server.crt"
 go test -race -count=1 ./internal/api -run '^TestNativeCanonicalFuturesV2PublicationTransport$' -v
}
if [ "${BITDX_NATIVE_COMBINED_GATEWAY_KAFKA:-0}" = 1 ]; then
 [ "${BITDX_NATIVE_STANDARD_OWNED_HTTP:-0}" = 1 ] &&
 [ -n "${BITDX_NATIVE_OWNED_MATCHER_PROBE:-}" ] &&
 [ -n "${BITDX_NATIVE_PUBLICATION_MATCHER_PROBE:-}" ] &&
 [ -n "${BITDX_NATIVE_PUBLICATION_OVERLAY:-}" ] &&
 [ -n "${BITDX_KAFKA_COMBINED_FIXTURE:-}" ] || {
  echo 'combined fixture requires owned matcher, journal matcher, and isolated Kafka probes' >&2
  exit 2
 }
 export BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF=1
fi
if [ "${BITDX_NATIVE_STANDARD_OWNED_HTTP:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_recovery_snapshot_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_owned_authority_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_owned_transport_v1.sql
 psql -f internal/repo/testdata/standard_canonical_owned_authority_seed.sql
 if [ "${BITDX_NATIVE_OWNED_CANCEL_AUTHORITY:-0}" = 1 ]; then
  psql -f internal/repo/sql/futures_v2_ordinary_owned_cancel_transport_v1.sql
  cancelread=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
  cancelwrite=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
  psql -v cancelread="$cancelread" -v cancelwrite="$cancelwrite" <<'SQL'
CREATE ROLE bitdx_futures_v2_cancel_resolver LOGIN PASSWORD :'cancelread';
CREATE ROLE bitdx_futures_v2_cancel_executor LOGIN PASSWORD :'cancelwrite';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_cancel_resolver,bitdx_futures_v2_cancel_executor;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.resolve_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea) TO bitdx_futures_v2_cancel_resolver;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.execute_ordinary_owned_cancel_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea) TO bitdx_futures_v2_cancel_executor;
SQL
  export DEX_CANONICAL_CANCEL_RESOLVER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_cancel_resolver password=$cancelread sslmode=verify-full sslrootcert=$work/server.crt"
  export DEX_CANONICAL_CANCEL_EXECUTOR_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_cancel_executor password=$cancelwrite sslmode=verify-full sslrootcert=$work/server.crt"
 fi
 ownedpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
 psql -v ownedpass="$ownedpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_owned_caller LOGIN PASSWORD :'ownedpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_owned_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.dispatch_ordinary_owned_v1(text,bigint,text,bigint,text,bytea,text,text,text,text,text,bigint,bytea,bytea)
 TO bitdx_futures_v2_owned_caller;
SQL
 export DEX_CANONICAL_OWNED_HTTP_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_owned_caller password=$ownedpass sslmode=verify-full sslrootcert=$work/server.crt"
 if [ "${BITDX_NATIVE_OWNED_OPENING_SETTLEMENT:-0}" = 1 ]; then
  [ "${BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF:-0}" = 1 ] || exit 2
  psql -f internal/repo/sql/futures_v2_ordinary_opening_settlement_binding_v1.sql
  psql -f internal/repo/sql/futures_v2_ordinary_owned_opening_confirmation_v1.sql
  openingpass=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
  psql -v openingpass="$openingpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_opening_caller LOGIN PASSWORD :'openingpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_opening_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea)
 TO bitdx_futures_v2_opening_caller;
GRANT SELECT ON bitdx_v2_authority.owned_opening_write_grants_v1,
 bitdx_v2_authority.owned_opening_writer_fences_v1,bitdx_v2_authority.owned_opening_effect_receipts_v1
 TO bitdx_futures_v2_opening_caller;
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.owned_opening_release_v1
 (release_ref,release_epoch,symbol,approval_ref,custody_ref,cash_reconciliation_ref,recovery_ref,procedure_review_ref,
  approved_at,expires_at,authority_verified,custody_verified,cash_reconciled,writer_fenced,recovery_verified,procedures_verified)
 VALUES('canonical-fixture-release',11,'BTC-BI2XUSD','fixture-opening-approval','fixture-opening-custody',
  'fixture-cash','fixture-recovery','fixture-proc',clock_timestamp(),clock_timestamp()+interval '5 minutes',
  true,true,true,true,true,true);
SQL
  # The full matcher probe begins settlement before control returns to the
  # Go test. Only enable its already approved, isolated fixture here; the
  # standalone wallet test separately asserts default-inactive behavior.
  if [ -n "${BITDX_NATIVE_OWNED_MATCHER_PROBE:-}" ]; then
   psql -c "UPDATE bitdx_v2_authority.owned_opening_release_v1 SET active=true WHERE symbol='BTC-BI2XUSD'"
  fi
  export DEX_CANONICAL_OPENING_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_opening_caller password=$openingpass sslmode=verify-full sslrootcert=$work/server.crt"
 fi
 if [ "${BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF:-0}" = 1 ]; then
  psql -f internal/repo/sql/futures_v2_ordinary_gateway_issuer_v1.sql
  issuerpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
  psql -v issuerpass="$issuerpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_gateway_issuer LOGIN PASSWORD :'issuerpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_gateway_issuer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.issue_ordinary_gateway_ticket_v1(text,bigint,text,text,text,bigint,text,text,text,bytea,bytea)
 TO bitdx_futures_v2_gateway_issuer;
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_gateway_issuer_grants_v1
 VALUES('canonical-fixture-release',11,'BTC-BI2XUSD','bitdx_futures_v2_gateway_issuer',
  'fixture-independent-issuer','fixture-pinned-crypto-key','fixture-consent-signer','fixture-gateway-handoff-scope',1,250000000,true,
  clock_timestamp()+interval '5 minutes');
SQL
  export DEX_CANONICAL_GATEWAY_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_gateway_issuer password=$issuerpass sslmode=verify-full sslrootcert=$work/server.crt"
  if [ "${BITDX_NATIVE_OPENING_RESOLVER_HTTP:-0}" = 1 ]; then
   psql -f internal/repo/sql/futures_v2_ordinary_opening_ticket_resolver_v1.sql
   resolverpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
   psql -v resolverpass="$resolverpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_opening_resolver LOGIN PASSWORD :'resolverpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_opening_resolver;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.resolve_ordinary_opening_ticket_v1(text,bigint,text,bigint,text,bytea,bytea,text,text,text,bigint,bigint,bigint)
 TO bitdx_futures_v2_opening_resolver;
SQL
   export DEX_CANONICAL_OPENING_RESOLVER_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_opening_resolver password=$resolverpass sslmode=verify-full sslrootcert=$work/server.crt"
  fi
 fi
 BITDX_NATIVE_STANDARD_OWNED_HTTP=1 go test -race -count=1 ./internal/api -run '^TestNativeCanonicalFuturesV2OwnedTransport$' -v
 if [ "${BITDX_NATIVE_COMBINED_GATEWAY_KAFKA:-0}" = 1 ]; then
  # The native matcher test retired the old fixture writer during replay.
  # Open only a fresh fence for this same synthetic release, no trade lane.
  psql <<'SQL'
SET ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_hold_leases_v1
 SET generation=16,token_digest=sha256('fixture-final-same-scope-publication-fence'::bytea),active=true,
  lease_expires_at=clock_timestamp()+interval '5 minutes' WHERE symbol='BTC-BI2XUSD';
SQL
  export BITDX_NATIVE_STANDARD_PUBLICATION_HTTP=1
  export BITDX_NATIVE_COMBINED_WALLET_TOKEN=fixture-final-same-scope-publication-fence
  GOFLAGS="-overlay=$BITDX_NATIVE_PUBLICATION_OVERLAY" run_publication_http
 fi
elif [ "${BITDX_NATIVE_STANDARD_GATEWAY_ISSUER:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_recovery_snapshot_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_owned_authority_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_owned_transport_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_gateway_issuer_v1.sql
 psql -f internal/repo/testdata/standard_canonical_owned_authority_seed.sql
 issuerpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
 ownedpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
 psql -v issuerpass="$issuerpass" -v ownedpass="$ownedpass" <<'SQL'
CREATE ROLE bitdx_futures_v2_gateway_issuer LOGIN PASSWORD :'issuerpass';
CREATE ROLE bitdx_futures_v2_owned_caller LOGIN PASSWORD :'ownedpass';
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_gateway_issuer,bitdx_futures_v2_owned_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.issue_ordinary_gateway_ticket_v1(text,bigint,text,text,text,bigint,text,text,text,bytea,bytea)
 TO bitdx_futures_v2_gateway_issuer;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.dispatch_ordinary_owned_v1(text,bigint,text,bigint,text,bytea,text,text,text,text,text,bigint,bytea,bytea)
 TO bitdx_futures_v2_owned_caller;
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_gateway_issuer_grants_v1
 VALUES('canonical-fixture-release',11,'BTC-BI2XUSD','bitdx_futures_v2_gateway_issuer',
  'fixture-independent-issuer','fixture-pinned-crypto-key','fixture-consent-signer','fixture-independent-scope-approval',1,150000000,true,clock_timestamp()+interval '5 minutes');
SQL
 export DEX_CANONICAL_GATEWAY_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_gateway_issuer password=$issuerpass sslmode=verify-full sslrootcert=$work/server.crt"
 export DEX_CANONICAL_GATEWAY_RESERVE_DSN="host=127.0.0.1 port=$port dbname=$dbname user=bitdx_futures_v2_owned_caller password=$ownedpass sslmode=verify-full sslrootcert=$work/server.crt"
 go test -race -count=1 ./internal/repo -run '^TestNativeCanonicalFuturesV2GatewayIssuer$' -v
elif [ "${BITDX_NATIVE_STANDARD_OWNED_AUTHORITY:-0}" = 1 ] || [ "${BITDX_NATIVE_STANDARD_PUBLICATION:-0}" = 1 ] ||
     [ "${BITDX_NATIVE_STANDARD_PUBLICATION_HTTP:-0}" = 1 ]; then
 psql -f internal/repo/sql/futures_v2_ordinary_recovery_snapshot_v1.sql
 psql -f internal/repo/sql/futures_v2_ordinary_owned_authority_v1.sql
 psql -f internal/repo/testdata/standard_canonical_owned_authority_native.sql
 if [ "${BITDX_NATIVE_STANDARD_PUBLICATION_HTTP:-0}" = 1 ]; then
  run_publication_http
 fi
 if [ "${BITDX_NATIVE_STANDARD_PUBLICATION:-0}" = 1 ]; then
  psql -f internal/repo/sql/futures_v2_ordinary_publication_journal_v1.sql
  publisherpass=$(python3 -c 'import secrets;print(secrets.token_hex(24))')
  psql -v publisher_password="$publisherpass" -f internal/repo/testdata/standard_canonical_publication_journal_setup.sql
  publisher_psql() {
   PGPASSWORD="$publisherpass" "$pg/psql" -X -v ON_ERROR_STOP=1     "host=127.0.0.1 port=$port dbname=$dbname user=bitdx_fixture_publication_caller sslmode=verify-full sslrootcert=$work/server.crt" "$@"
  }
  publisher_psql -f internal/repo/testdata/standard_canonical_publication_journal_deny.sql
  checked=$(psql -At -c "SELECT effect_id,encode(event_digest,'hex') FROM bitdx_v2_authority.ordinary_publication_events_v1")
  eventid=${checked%%|*}
  eventdigest=${checked#*|}
  psql <<'SQL'
SET ROLE bitdx_futures_v2_wallet_authority;
INSERT INTO bitdx_v2_authority.ordinary_publication_attestations_v1
 SELECT release_ref,release_epoch,symbol,dispatch_no,'fixture-destination-reconciler',effect_id,event_digest,
  'fixture-destination-offset-17','fixture-independent-evidence-reviewer',
  sha256('fixture-verified-native-attestation'::bytea)
 FROM bitdx_v2_authority.ordinary_publication_events_v1;
UPDATE bitdx_v2_authority.ordinary_publication_grants_v1 SET grant_epoch=2,
 grant_digest=sha256('fixture-current-publication-token-v2'::bytea), approval_ref='fixture-publisher-expiry-test',
 expires_at=clock_timestamp()+interval '3 seconds' WHERE symbol='BTC-BI2XUSD';
SQL
  if publisher_psql -v eid="$eventid" -v digest="$eventdigest" >"$work/publication-expired-commit.log" 2>&1 <<'SQL'
\set VERBOSITY verbose
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT bitdx_v2_authority.ack_ordinary_publication_v1('canonical-fixture-release',11,'BTC-BI2XUSD',2,
 sha256('fixture-current-publication-token-v2'::bytea),1,:'eid',decode(:'digest','hex'),
 'fixture-destination-offset-17',sha256('fixture-verified-native-attestation'::bytea));
SELECT pg_sleep(3.1);
COMMIT;
SQL
  then
   echo 'expired publisher unexpectedly committed'; exit 1
  fi
  grep -q '"replayed": false' "$work/publication-expired-commit.log"
  grep -q 'P8701: publication grant not current' "$work/publication-expired-commit.log"
  echo 'PASS: publication grant expiry at actual COMMIT rolls back ack and cursor'
  psql <<'SQL'
SET ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_publication_grants_v1 SET grant_epoch=3,
 grant_digest=sha256('fixture-current-publication-token-v3'::bytea),approval_ref='fixture-approved-publisher-3',
 expires_at=clock_timestamp()+interval '5 minutes' WHERE symbol='BTC-BI2XUSD';
SQL
  publisher_psql -f internal/repo/testdata/standard_canonical_publication_journal_ack.sql
 fi
 "$pg/pg_ctl" -D "$work/data" -m fast -w restart >/dev/null
 psql -f internal/repo/testdata/standard_canonical_owned_authority_restart_native.sql
 if [ "${BITDX_NATIVE_STANDARD_PUBLICATION:-0}" = 1 ]; then
  psql <<'SQL'
SET ROLE bitdx_futures_v2_wallet_authority;
UPDATE bitdx_v2_authority.ordinary_publication_grants_v1 SET grant_epoch=4,
 grant_digest=sha256('fixture-current-publication-token-v4'::bytea),approval_ref='fixture-approved-publisher-4',
 expires_at=clock_timestamp()+interval '5 minutes' WHERE symbol='BTC-BI2XUSD';
SQL
  publisher_psql -v event_id="$eventid" -v event_digest="$eventdigest"    -f internal/repo/testdata/standard_canonical_publication_journal_restart.sql
  psql <<'SQL'
DO $$ BEGIN
 IF (SELECT count(*) FROM bitdx_v2_authority.ordinary_publication_acks_v1)<>1
 OR (SELECT count(*) FROM bitdx_v2_authority.ordinary_opening_fill_receipts_v1)<>1
 OR (SELECT acknowledged FROM bitdx_v2_authority.ordinary_publication_cursor_v1)<>1
 THEN RAISE EXCEPTION 'publication replay duplicated canonical financial or delivery evidence'; END IF;
END $$;
SQL
 fi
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
