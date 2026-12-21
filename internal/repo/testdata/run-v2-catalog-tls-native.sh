#!/usr/bin/env bash
set -euo pipefail
umask 077
base="$(pwd -P)"
[[ "$base" =~ ^/tmp/bitdx-syd-v2-catalogtls-[[:alnum:]]{8}$ ]]
[ "$(stat -c '%u:%a' "$base")" = '1000:700' ] && [ "$(id -u)" = 1000 ]
pg="${BITDX_LAB_PG_BIN:?trusted disposable PG18 required}"
port="${BITDX_CATALOG_TLS_TEST_PORT:?local lab port required}"
[[ "$port" =~ ^[0-9]{4,5}$ && -x "$pg/postgres" && -x "$pg/psql" ]]
w="$(mktemp -d /tmp/bitdx-v2-catalog-tls-native-XXXXXXXX)"
cleanup(){
 if [ -f "$w/data/postmaster.pid" ]; then "$pg/pg_ctl" -D "$w/data" -m immediate -w stop >/dev/null 2>&1 || return 1; fi
 rm -rf -- "$w"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
"$pg/initdb" -D "$w/data" -U bitdx_fixture_owner --auth-local=trust --auth-host=scram-sha-256 --no-locale -E UTF8 >/dev/null
for ca in ca wrong-ca; do
 openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$w/$ca.key" >/dev/null 2>&1
 openssl req -new -x509 -sha256 -key "$w/$ca.key" -out "$w/$ca.pem" -days 1 -subj "/CN=fixture-$ca" -addext 'basicConstraints=critical,CA:TRUE' >/dev/null 2>&1
done
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$w/server.key" >/dev/null 2>&1
openssl req -new -key "$w/server.key" -out "$w/server.csr" -subj '/CN=wallet-catalog.fixture.local' >/dev/null 2>&1
printf '%s\n' 'subjectAltName=DNS:wallet-catalog.fixture.local' 'extendedKeyUsage=serverAuth' > "$w/server.ext"
openssl x509 -req -sha256 -in "$w/server.csr" -CA "$w/ca.pem" -CAkey "$w/ca.key" -CAcreateserial -extfile "$w/server.ext" -days 1 -out "$w/server.pem" >/dev/null 2>&1
chmod 600 "$w/server.key"
cat >> "$w/data/postgresql.conf" <<EOF
listen_addresses='127.0.0.1'
unix_socket_directories='$w'
port=$port
ssl=off
ssl_cert_file='$w/server.pem'
ssl_key_file='$w/server.key'
ssl_min_protocol_version='TLSv1.3'
max_connections=15
shared_buffers=32MB
work_mem=1MB
jit=off
include_if_exists='$w/isolated-v2-tls.conf'
EOF
cat > "$w/legacy.hba" <<'HBA'
local all all trust
host bitdx_catalog_tls_fixture bitdx_fixture_legacy 127.0.0.1/32 scram-sha-256
host all all all reject
HBA
cp "$w/legacy.hba" "$w/data/pg_hba.conf"
"$pg/pg_ctl" -D "$w/data" -l "$w/postgres.log" -w start >/dev/null
pid="$(head -n1 "$w/data/postmaster.pid")"
db=bitdx_catalog_tls_fixture
"$pg/createdb" -h "$w" -p "$port" -U bitdx_fixture_owner "$db"
owner(){ "$pg/psql" -XqAt -v ON_ERROR_STOP=1 -h "$w" -p "$port" -U bitdx_fixture_owner -d "$db" "$@"; }
old_pw="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
meta_pw="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
owner -v legacy="$old_pw" -v meta="$meta_pw" <<'SQL'
CREATE ROLE bitdx_fixture_legacy LOGIN PASSWORD :'legacy';
CREATE ROLE bitdx_futures_v2_catalog_reader LOGIN PASSWORD :'meta';
CREATE ROLE bitdx_futures_v2_wallet_authority NOLOGIN;
CREATE ROLE bitdx_futures_v2_opening_caller LOGIN;
CREATE ROLE bitdx_fixture_metadata_group NOLOGIN;
CREATE SCHEMA bitdx_v2_authority AUTHORIZATION bitdx_futures_v2_wallet_authority;
REVOKE TEMP ON DATABASE bitdx_catalog_tls_fixture FROM PUBLIC;
ALTER ROLE bitdx_futures_v2_catalog_reader IN DATABASE bitdx_catalog_tls_fixture SET default_transaction_read_only TO on;
SET ROLE bitdx_futures_v2_wallet_authority;
CREATE TABLE bitdx_v2_authority.fixture_catalog_privacy_canary(do_not_read text);
CREATE VIEW bitdx_v2_authority.owned_opening_write_grants_v1 WITH (security_barrier=true) AS SELECT false AS fixture_inert;
CREATE FUNCTION bitdx_v2_authority.apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea)
 RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $$SELECT 'ISOLATED INERT CATALOG SHAPE ONLY'::text$$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea) FROM PUBLIC;
REVOKE ALL ON TABLE bitdx_v2_authority.owned_opening_write_grants_v1 FROM PUBLIC;
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_futures_v2_opening_caller;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea)
 TO bitdx_futures_v2_opening_caller;
GRANT SELECT ON bitdx_v2_authority.owned_opening_write_grants_v1 TO bitdx_futures_v2_opening_caller;
RESET ROLE;
SQL
legacy(){
 PGPASSWORD="$old_pw" "$pg/psql" -XqAt -v ON_ERROR_STOP=1 "host=127.0.0.1 port=$port user=bitdx_fixture_legacy dbname=$db sslmode=disable connect_timeout=3" "$@"
}
probe(){
 local host="$1" ca="$2" role="$3" secret="$4"; shift 4
 PGPASSWORD="$secret" PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=2500 -c lock_timeout=500' \
 "$pg/psql" -XqAt -v ON_ERROR_STOP=1 "host=$host hostaddr=127.0.0.1 port=$port user=$role dbname=$db sslmode=verify-full sslrootcert=$ca channel_binding=require connect_timeout=3" "$@"
}
meta(){ probe wallet-catalog.fixture.local "$w/ca.pem" bitdx_futures_v2_catalog_reader "$meta_pw" "$@"; }
legacy_ok(){ [ "$(legacy -c 'SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()')" = 'f' ]; }
same_pid(){ [ "$(head -n1 "$w/data/postmaster.pid")" = "$pid" ]; }
negative(){
 local label="$1";shift
 if "$@" >"$w/refused.out" 2>"$w/refused.err"; then echo "EXPECTED_REFUSAL_MISSING=$label" >&2;exit 6;fi
 echo "NATIVE_EXPECTED_REFUSAL=$label"
}
sql="$base/internal/repo/sql/futures_v2_catalog_tls_metadata_check.sql"
[ -f "$sql" ] && [ ! -L "$sql" ]
report(){
 meta -f "$sql" >"$w/report.json"
 python3 - "$w/report.json" "$1" <<'PROBEASSERT'
import json,sys
p=json.load(open(sys.argv[1]))
mode=sys.argv[2]
if mode=="reader-inherited":
 assert p=={"status":"CATALOG_PROBE_REFUSED","canActivate":False}
else:
 assert p["status"]=="CATALOG_METADATA_OBSERVED" and p["canActivate"] is False and p["readOnly"] is True and p["tls13Transport"] is True
 assert p["walletOwnerNoLogin"] is True
 a=next(r for r in p["routines"] if r["role"]=="bitdx_futures_v2_opening_caller")
 default=next(r for r in p["routines"] if r["role"]=="bitdx_futures_v2_settlement_caller")
 v=next(r for r in p["projections"] if r["projection"]=="owned_opening_write_grants_v1")
 assert a["present"] is True and a["ownedByWalletAuthority"] is True and a["securityDefiner"] is True and a["publicExecute"] is False
 assert default["present"] is False and default["scopedGrantPass"] is False
 assert v["present"] is True and v["securityBarrier"] is True and v["directSelect"] is True and v["scopedGrantPass"] is True
 wanted={"positive":(True,True,True),"missing":(False,False,False),"inherited-only":(False,True,False)}
 assert (a["directExecute"],a["effectiveExecute"],a["scopedGrantPass"])==wanted[mode]
 assert "fixture_catalog_privacy_canary" not in json.dumps(p)
print("NATIVE_CATALOG_ASSERTED="+mode)
PROBEASSERT
}
legacy_ok
[ "$(owner -c 'SHOW ssl')" = 'off' ]
echo LEGACY_SSL_DISABLED_BASELINE_OK
negative TLS_NOT_YET_STAGED meta -f "$sql"
{ printf '%s\n' 'hostssl bitdx_catalog_tls_fixture bitdx_futures_v2_catalog_reader 127.0.0.1/32 scram-sha-256'; cat "$w/legacy.hba"; } > "$w/new.hba"
mv "$w/new.hba" "$w/data/pg_hba.conf"
printf 'ssl=on\n' > "$w/isolated-v2-tls.conf"
"$pg/pg_ctl" -D "$w/data" reload >/dev/null
for i in 1 2 3 4 5 6; do
 [ "$(owner -c 'SHOW ssl')" = 'on' ] && break
 sleep 0.2
done
[ "$(owner -c 'SHOW ssl')" = 'on' ]
same_pid
legacy_ok
echo ADDITIVE_TLS_LEGACY_UNCHANGED_NO_RESTART_OK
report positive
negative WRONG_HOST probe wrong.fixture.local "$w/ca.pem" bitdx_futures_v2_catalog_reader "$meta_pw" -f "$sql"
grep -Eqi 'does not match|hostname mismatch' "$w/refused.err"
negative WRONG_CA probe wallet-catalog.fixture.local "$w/wrong-ca.pem" bitdx_futures_v2_catalog_reader "$meta_pw" -f "$sql"
grep -Eqi 'certificate verify failed|unknown ca|self.signed certificate' "$w/refused.err"
negative CATALOG_CLEARTEXT_BLOCKED env PGPASSWORD="$meta_pw" "$pg/psql" -XqAt -v ON_ERROR_STOP=1 \
 "host=127.0.0.1 port=$port user=bitdx_futures_v2_catalog_reader dbname=$db sslmode=disable connect_timeout=3" -f "$sql"
probe wallet-catalog.fixture.local "$w/ca.pem" bitdx_fixture_legacy "$old_pw" -f "$sql" > "$w/wrong-role.json"
python3 - "$w/wrong-role.json" <<'ROLEASSERT'
import json,sys
assert json.load(open(sys.argv[1]))=={"status":"CATALOG_PROBE_REFUSED","canActivate":False}
print("NATIVE_EXPECTED_REFUSAL=WRONG_ROLE")
ROLEASSERT
negative RAW_AUTHORITY_TABLE_READ_BLOCKED meta -c 'SELECT do_not_read FROM bitdx_v2_authority.fixture_catalog_privacy_canary'
negative AUTHORITY_FUNCTION_INVOCATION_BLOCKED meta -c 'SELECT bitdx_v2_authority.apply_owned_opening_settlement_v1(NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL)'
owner <<'SQL'
REVOKE EXECUTE ON FUNCTION bitdx_v2_authority.apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea)
 FROM bitdx_futures_v2_opening_caller;
SQL
report missing
owner <<'SQL'
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea)
 TO bitdx_fixture_metadata_group;
GRANT bitdx_fixture_metadata_group TO bitdx_futures_v2_opening_caller;
SQL
report inherited-only
owner <<'SQL'
GRANT USAGE ON SCHEMA bitdx_v2_authority TO bitdx_fixture_metadata_group;
GRANT SELECT ON bitdx_v2_authority.fixture_catalog_privacy_canary TO bitdx_fixture_metadata_group;
GRANT bitdx_fixture_metadata_group TO bitdx_futures_v2_catalog_reader;
SQL
report reader-inherited
owner -c 'REVOKE bitdx_fixture_metadata_group FROM bitdx_futures_v2_catalog_reader'
report inherited-only
cp "$w/legacy.hba" "$w/new.hba"
mv "$w/new.hba" "$w/data/pg_hba.conf"
cmp -s "$w/legacy.hba" "$w/data/pg_hba.conf"
"$pg/pg_ctl" -D "$w/data" reload >/dev/null
for i in 1 2 3 4 5 6; do
 if ! meta -f "$sql" >"$w/removed.out" 2>"$w/removed.err"; then break; fi
 sleep 0.2
done
negative SCOPED_TLS_ADMISSION_REMOVED meta -f "$sql"
[ "$(owner -c 'SHOW ssl')" = 'on' ]
same_pid
legacy_ok
echo SCOPED_ROLLBACK_LEGACY_UNCHANGED_TLS_NOT_GLOBALLY_DISABLED_OK
echo NATIVE_BITDX_WALLET_CATALOG_VERIFY_FULL_CONTROL_PASS
