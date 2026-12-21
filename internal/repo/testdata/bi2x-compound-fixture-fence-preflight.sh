# Sourced only in a private Cloud clone by the fixture runner. Authorized
# dummy inputs check role/funding/lease boundaries; no payout or publishing.
compound_fixture_fence_preflight() {
  case "$PWD" in /workspace/scratch/*) ;; *) return 2 ;; esac
  psql <<'SQL'
BEGIN ISOLATION LEVEL SERIALIZABLE;
INSERT INTO bitdx_v2_authority.ordinary_bi2x_held_approvals_v1
 VALUES('fence-cpu-demo',91,'BI2X-BI2XUSD','BI2XUSD','v2mark:BI2X','bitdxfeed:BI2X','fence-demo-writer',33,
  sha256(convert_to('fence-demo-token','UTF8')),'fence-demo-anchor',sha256(convert_to('fixture-recovery-key-pin','UTF8')),
  sha256(convert_to('fixture-runtime-pin','UTF8')),'fence-market-pin','fence-writer-pin','fence-custody-pin',
  'fence-checkpoint-pin','fixture-bi2x-ordinary','fence-prefund-pin',clock_timestamp()-interval '1 sec',
  clock_timestamp()+interval '9 minutes','HELD',false);
INSERT INTO bitdx_v2_authority.ordinary_hold_leases_v1
 VALUES('fence-cpu-demo',91,'BI2X-BI2XUSD','fence-demo-writer',33,sha256(convert_to('fence-demo-token','UTF8')),
  clock_timestamp()+interval '7 minutes',clock_timestamp()+interval '6 minutes',true);
INSERT INTO bitdx_v2_authority.ordinary_recovery_checkpoints_v1
 VALUES('fence-cpu-demo',91,'BI2X-BI2XUSD',1,'fence-demo-anchor',convert_to('unit no real checkpoint','UTF8'),decode(repeat('01',64),'hex'));
INSERT INTO bitdx_v2_authority.ordinary_close_allocation_proofs_v1
 VALUES('fence-cpu-demo',91,'BI2X-BI2XUSD','fixture-bi2x-ordinary','BI2XUSD',40000000,40000000,
 'fence-prefund-pin','fence-custody-pin',clock_timestamp()+interval '8 minutes',true);
SELECT bitdx_v2_authority.register_ordinary_close_pool_v1('fence-cpu-demo',91,'BI2X-BI2XUSD');
INSERT INTO bitdx_v2_authority.ordinary_compound_demo_intake_pins_v2
 VALUES('fence-demo-grant',sha256(convert_to('fixture-envelope','UTF8')),sha256(convert_to('slice','UTF8')),
 sha256(convert_to('terminal','UTF8')),'bitdx_fixture_compound_signed_importer','fence-cpu-demo',91,'BI2X-BI2XUSD',
 'fence-demo-writer',33,sha256(convert_to('fence-demo-token','UTF8')),'fence-demo-anchor',1,'fence-operator',
 'long-private-fixture','short-private-fixture',sha256(convert_to('fixture-recovery-key-pin','UTF8')),
 sha256(convert_to('fixture-writer-key-pin','UTF8')),'fence-custody-pin','fence-prefund-pin',clock_timestamp()+interval '7 minutes');
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;
CREATE FUNCTION bitdx_v2_authority.compound_fence_ephemeral_unit_only(v text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,bitdx_v2_authority,pg_temp AS $unit$
BEGIN
 IF v='legacy' THEN
  PERFORM bitdx_v2_authority.require_ordinary_hold_lease_v1('fence-cpu-demo',91,'BI2X-BI2XUSD',33,'fence-demo-writer',
   sha256(convert_to('fence-demo-token','UTF8')));
 ELSE
  PERFORM bitdx_v2_authority.require_ordinary_compound_fixture_fence_v2('fence-cpu-demo',91,'BI2X-BI2XUSD',33,
   'fence-demo-writer',sha256(convert_to(v,'UTF8')));
 END IF;
 RETURN 'checked';
END $unit$;
REVOKE ALL ON FUNCTION bitdx_v2_authority.compound_fence_ephemeral_unit_only(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION bitdx_v2_authority.compound_fence_ephemeral_unit_only(text)
 TO bitdx_fixture_compound_signed_importer,bitdx_fixture_compound_demo_writer,bitdx_futures_v2_bi2x_held_writer;
COMMIT;
SQL
  exec_fixture_fence() {
    user=$1 pw=$2 mode=$3 token=$4
    PGPASSWORD="$pw" "$pg/psql" -X -qAt -v ON_ERROR_STOP=1 -v VERBOSITY=verbose \
     "host=127.0.0.1 port=$port dbname=$dbname user=$user sslmode=$mode sslrootcert=$work/server.crt" \
     -c "BEGIN ISOLATION LEVEL SERIALIZABLE; SELECT bitdx_v2_authority.compound_fence_ephemeral_unit_only('$token'); ROLLBACK;"
  }
  ok=$(exec_fixture_fence bitdx_fixture_compound_signed_importer "$ip" verify-full fence-demo-token)
  [ "$ok" = checked ] || return 2
  deny_fixture_fence() {
    want=$1; shift
    if exec_fixture_fence "$@" >"$work/fence-native-negative.log" 2>&1; then
      echo 'Unexpected fixture role/scope approval' >&2
      return 2
    fi
    grep -E "(ERROR|FATAL): +$want:" "$work/fence-native-negative.log" >/dev/null || {
      cat "$work/fence-native-negative.log" >&2
      return 2
    }
  }
  deny_fixture_fence P8701 bitdx_fixture_compound_signed_importer "$ip" verify-full legacy
  deny_fixture_fence P8747 bitdx_fixture_compound_signed_importer "$ip" verify-full invalid-unit-token
  deny_fixture_fence 28000 bitdx_fixture_compound_signed_importer "$ip" disable fence-demo-token
  deny_fixture_fence P8747 bitdx_fixture_compound_demo_writer "$wp" verify-full fence-demo-token
  deny_fixture_fence P8747 bitdx_futures_v2_bi2x_held_writer "$writerpass" verify-full fence-demo-token
  [ "$(exec_fixture_fence bitdx_futures_v2_bi2x_held_writer "$writerpass" verify-full legacy)" = checked ] || return 2
  psql <<'SQL'
DO $assert$
DECLARE inaccessible boolean;
BEGIN
 inaccessible:=NOT has_function_privilege('bitdx_fixture_compound_signed_importer','bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1(text,bigint,text,bigint,bytea,text,bytea,text,text,text,text,text,bigint,bytea,bytea)','EXECUTE')
  AND NOT has_function_privilege('bitdx_fixture_compound_demo_writer','bitdx_v2_authority.dispatch_ordinary_bi2x_held_v1(text,bigint,text,bigint,bytea,text,bytea,text,text,text,text,text,bigint,bytea,bytea)','EXECUTE')
  AND NOT has_function_privilege('bitdx_fixture_compound_demo_writer','bitdx_v2_authority.import_ordinary_compound_demo_grant_v2(bytea,bytea,bytea,bytea)','EXECUTE');
 IF inaccessible IS DISTINCT FROM true OR
 EXISTS(SELECT FROM bitdx_v2_authority.ordinary_compound_demo_outbox_v2) OR
 EXISTS(SELECT FROM bitdx_v2_authority.ordinary_compound_demo_transactions_v2) OR
 EXISTS(SELECT FROM bitdx_v2_authority.ordinary_paired_close_receipts_v1) THEN
  RAISE EXCEPTION 'preflight isolation invariant failed'; END IF;
END $assert$;
SQL
  printf '%s\n' CLOUD_V2_ONLY_TLS_LEASE_ROLE_AND_V1_SEPARATION_PREFLIGHT_PASS
}
