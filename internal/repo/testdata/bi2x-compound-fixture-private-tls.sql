-- Native transport evidence for this disposable positive fixture only.
-- Do not grant a role access to global PostgreSQL connection statistics.
BEGIN;
DO $fixture$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture' OR current_user<>'bitdx_fixture_owner'
 OR inet_server_addr() IS NOT NULL OR pg_is_in_recovery() THEN
  RAISE EXCEPTION 'private TLS demonstration only on the owned disposable cluster' USING ERRCODE='P8747'; END IF;
END $fixture$;
CREATE SCHEMA bitdx_fixture_tls_private AUTHORIZATION bitdx_futures_v2_wallet_authority;
REVOKE ALL ON SCHEMA bitdx_fixture_tls_private FROM PUBLIC;
CREATE EXTENSION sslinfo WITH SCHEMA bitdx_fixture_tls_private;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA bitdx_fixture_tls_private FROM PUBLIC;
GRANT EXECUTE ON FUNCTION bitdx_fixture_tls_private.ssl_is_used(),bitdx_fixture_tls_private.ssl_version()
 TO bitdx_futures_v2_wallet_authority;
SET LOCAL ROLE bitdx_futures_v2_wallet_authority;

-- Narrow diagnostic (removed before any money phase). Contrast actual
-- backend TLS with visibility through a definer-role stats view. The
-- stats result is deliberately informational, never authorization.
CREATE FUNCTION bitdx_fixture_tls_private.definer_connection_unit()
RETURNS text LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,bitdx_fixture_tls_private,pg_temp AS $check$
BEGIN
 IF current_database()<>'bitdx_bi2x_shared_fixture'
 OR session_user<>'bitdx_fixture_compound_signed_importer'
 OR current_user<>'bitdx_futures_v2_wallet_authority'
 OR inet_client_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR bitdx_fixture_tls_private.ssl_is_used() IS DISTINCT FROM true THEN
  RAISE EXCEPTION 'fixture probe requires its independently authenticated loopback TLS importer' USING ERRCODE='P8747'; END IF;
 RETURN bitdx_fixture_tls_private.ssl_version()||'|'||CASE WHEN EXISTS(
    SELECT FROM pg_stat_ssl x WHERE x.pid=pg_backend_pid() AND x.ssl AND x.version='TLSv1.3')
   THEN 'visible' ELSE 'hidden' END;
END $check$;
REVOKE ALL ON FUNCTION bitdx_fixture_tls_private.definer_connection_unit() FROM PUBLIC;
COMMIT;
