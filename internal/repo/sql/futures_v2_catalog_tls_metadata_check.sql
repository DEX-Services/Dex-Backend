-- Candidate #10.3 catalog witness; never invokes a wallet routine.
-- Must be launched through the separately approved TLS verify-full connection
-- named bitdx_futures_v2_catalog_reader. The server's SSL observation is not
-- itself proof that the client checked the hostname.
\set ON_ERROR_STOP on
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL statement_timeout='2500ms';
SET LOCAL lock_timeout='500ms';
SET LOCAL search_path=pg_catalog;

WITH
me AS (
 SELECT r.oid AS role_oid,r.rolname,r.rolcanlogin,r.rolsuper,r.rolcreaterole,r.rolcreatedb,r.rolreplication,r.rolbypassrls,
       d.oid AS db_oid,d.datdba,p.ssl,p.version AS tls_version
 FROM pg_roles r JOIN pg_database d ON d.datname=current_database()
 LEFT JOIN pg_stat_ssl p ON p.pid=pg_backend_pid()
 WHERE r.rolname=current_user AND current_user=session_user
),
guard AS (
 SELECT coalesce((
  SELECT m.rolname='bitdx_futures_v2_catalog_reader' AND m.rolcanlogin AND m.ssl AND m.tls_version='TLSv1.3'
   AND current_setting('transaction_read_only')='on' AND current_setting('transaction_isolation')='repeatable read'
   AND m.role_oid<>m.datdba AND NOT(m.rolsuper OR m.rolcreaterole OR m.rolcreatedb OR m.rolreplication OR m.rolbypassrls)
   AND NOT EXISTS(SELECT FROM pg_auth_members a WHERE a.member=m.role_oid)
   AND NOT has_database_privilege(m.role_oid,m.db_oid,'TEMP')
   AND NOT EXISTS(SELECT FROM pg_namespace n WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema'
      AND has_schema_privilege(m.role_oid,n.oid,'CREATE'))
   AND NOT EXISTS(SELECT FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN('r','p','v','m','f')
      AND (has_any_column_privilege(m.role_oid,c.oid,'SELECT,INSERT,UPDATE,REFERENCES') OR
           has_table_privilege(m.role_oid,c.oid,'DELETE,TRUNCATE,TRIGGER')))
   AND NOT EXISTS(SELECT FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='bitdx_v2_authority' AND has_function_privilege(m.role_oid,p.oid,'EXECUTE'))
  FROM me m),false) AS allowed
),
wallet_owner AS (SELECT oid,rolcanlogin FROM pg_roles WHERE rolname='bitdx_futures_v2_wallet_authority'),
expected(role_name) AS (
 VALUES ('bitdx_futures_v2_wallet_authority'), ('bitdx_futures_v2_settlement_caller'),
 ('bitdx_futures_v2_opening_caller'), ('bitdx_futures_v2_owned_caller'), ('bitdx_futures_v2_opening_resolver'),
 ('bitdx_futures_v2_recovery_caller'), ('bitdx_futures_v2_gateway_issuer'),
 ('bitdx_futures_v2_cancel_resolver'), ('bitdx_futures_v2_cancel_executor'),
 ('bitdx_futures_v2_close_preparer'), ('bitdx_futures_v2_close_executor'), ('bitdx_futures_v2_close_confirmer'),
 ('bitdx_futures_v2_publication_caller'), ('bitdx_futures_v2_treasury_caller'),
 ('bitdx_futures_v2_ordinary_admin_reader'), ('bitdx_futures_v2_private_admin_reader'),
 ('bitdx_futures_v2_bi2x_held_recovery'), ('bitdx_futures_v2_bi2x_held_writer'),
 ('bitdx_futures_v2_bi2x_opening_inspector'), ('bitdx_futures_v2_bi2x_atomic_resting'),
 ('bitdx_futures_v2_bi2x_cancel_resolver'), ('bitdx_futures_v2_bi2x_cancel_executor'),
 ('bitdx_futures_v2_bi2x_close_preparer'), ('bitdx_futures_v2_bi2x_close_executor'), ('bitdx_futures_v2_bi2x_close_confirmer'),
 ('bitdx_futures_v2_bi2x_held_publisher'), ('bitdx_futures_v2_bi2x_held_importer'), ('bitdx_futures_v2_bi2x_held_observer')
),
routines(role_name,signature) AS (
 VALUES
 ('bitdx_futures_v2_settlement_caller','apply_proven_settlement_v2(text,text,bigint,bigint,text,text,text,bytea,bytea)'),
 ('bitdx_futures_v2_opening_caller','apply_owned_opening_settlement_v1(text,text,bigint,bigint,text,text,text,bytea,bytea)'),
 ('bitdx_futures_v2_owned_caller','dispatch_ordinary_owned_v1(text,bigint,text,bigint,text,bytea,text,text,text,text,text,bigint,bytea,bytea)'),
 ('bitdx_futures_v2_recovery_caller','read_ordinary_recovery_snapshot_v1(text,bigint,text,text,bigint,bytea,bigint,text)'),
 ('bitdx_futures_v2_treasury_caller','allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint)'),
 ('bitdx_futures_v2_bi2x_opening_inspector','inspect_ordinary_bi2x_resting_v1(jsonb,text,bytea,bytea,bytea)'),
 ('bitdx_futures_v2_bi2x_atomic_resting','place_ordinary_bi2x_atomic_resting_v1(jsonb,text,bytea,bytea,bytea,bytea,bytea,bytea)')
),
projections(role_name,object) AS (
 VALUES
 ('bitdx_futures_v2_settlement_caller','write_grants_v1'),
 ('bitdx_futures_v2_settlement_caller','settlement_writer_fences_v2'),
 ('bitdx_futures_v2_settlement_caller','settlement_effect_receipts_v2'),
 ('bitdx_futures_v2_opening_caller','owned_opening_write_grants_v1'),
 ('bitdx_futures_v2_opening_caller','owned_opening_writer_fences_v1'),
 ('bitdx_futures_v2_opening_caller','owned_opening_effect_receipts_v1'),
 ('bitdx_futures_v2_treasury_caller','write_grants_v1'),
 ('bitdx_futures_v2_treasury_caller','ordinary_treasury_receipts_v1'),
 ('bitdx_futures_v2_treasury_caller','ordinary_treasury_capabilities_v1')
),
role_results AS (
 SELECT e.role_name,jsonb_build_object('role',e.role_name,'present',r.oid IS NOT NULL,'login',r.rolcanlogin,
  'elevated',r.rolsuper OR r.rolcreaterole OR r.rolcreatedb OR r.rolreplication OR r.rolbypassrls,
  'ownerMembership',CASE WHEN r.oid<>(SELECT oid FROM wallet_owner) THEN pg_has_role(r.oid,(SELECT oid FROM wallet_owner),'MEMBER') END,
  'databaseTemp',has_database_privilege(r.oid,current_database(),'TEMP'),
  'authoritySchemaCreate',has_schema_privilege(r.oid,(SELECT oid FROM pg_namespace WHERE nspname='bitdx_v2_authority'),'CREATE')) AS row
 FROM expected e LEFT JOIN pg_roles r ON r.rolname=e.role_name
),
routine_results AS (
 SELECT q.role_name,q.signature,jsonb_build_object('role',q.role_name,'routine',q.signature,'present',p.oid IS NOT NULL,
  'ownedByWalletAuthority',p.proowner=(SELECT oid FROM wallet_owner),'securityDefiner',p.prosecdef,
  'publicExecute',CASE WHEN p.oid IS NOT NULL THEN EXISTS(SELECT FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
       WHERE a.grantee=0 AND a.privilege_type='EXECUTE') END,
  'directExecute',CASE WHEN p.oid IS NOT NULL AND r.oid IS NOT NULL THEN
    EXISTS(SELECT FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE a.grantee=r.oid AND a.privilege_type='EXECUTE') END,
  'effectiveExecute',has_function_privilege(r.oid,p.oid,'EXECUTE'),
  'scopedGrantPass',coalesce(p.proowner=(SELECT oid FROM wallet_owner) AND p.prosecdef
   AND NOT EXISTS(SELECT FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE a.grantee=0 AND a.privilege_type='EXECUTE')
   AND EXISTS(SELECT FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE a.grantee=r.oid AND a.privilege_type='EXECUTE')
   AND has_function_privilege(r.oid,p.oid,'EXECUTE'),false)) AS row
 FROM routines q LEFT JOIN pg_roles r ON r.rolname=q.role_name
 LEFT JOIN pg_namespace rn ON rn.nspname='bitdx_v2_authority'
 LEFT JOIN pg_proc p ON p.pronamespace=rn.oid AND p.proname=split_part(q.signature,'(',1)
  AND p.prokind='f' AND replace(oidvectortypes(p.proargtypes),' ','')=split_part(split_part(q.signature,'(',2),')',1)
),
projection_results AS (
 SELECT q.role_name,q.object,jsonb_build_object('role',q.role_name,'projection',q.object,'present',v.oid IS NOT NULL,
 'securityBarrier',CASE WHEN v.oid IS NOT NULL THEN v.relkind='v' AND coalesce(v.reloptions @> ARRAY['security_barrier=true'],false) END,
 'ownedByWalletAuthority',v.relowner=(SELECT oid FROM wallet_owner),
 'publicSelect',CASE WHEN v.oid IS NOT NULL THEN EXISTS(SELECT FROM aclexplode(coalesce(v.relacl,acldefault('r',v.relowner))) a
    WHERE a.grantee=0 AND a.privilege_type='SELECT') END,
 'directSelect',CASE WHEN v.oid IS NOT NULL AND r.oid IS NOT NULL THEN
    EXISTS(SELECT FROM aclexplode(coalesce(v.relacl,acldefault('r',v.relowner))) a WHERE a.grantee=r.oid AND a.privilege_type='SELECT') END,
 'effectiveSelect',has_table_privilege(r.oid,v.oid,'SELECT'),
 'scopedGrantPass',coalesce(v.relkind='v' AND v.reloptions @> ARRAY['security_barrier=true']
  AND v.relowner=(SELECT oid FROM wallet_owner)
  AND NOT EXISTS(SELECT FROM aclexplode(coalesce(v.relacl,acldefault('r',v.relowner))) a WHERE a.grantee=0 AND a.privilege_type='SELECT')
  AND EXISTS(SELECT FROM aclexplode(coalesce(v.relacl,acldefault('r',v.relowner))) a WHERE a.grantee=r.oid AND a.privilege_type='SELECT')
  AND has_table_privilege(r.oid,v.oid,'SELECT'),false)) AS row
 FROM projections q LEFT JOIN pg_roles r ON r.rolname=q.role_name
 LEFT JOIN pg_namespace vn ON vn.nspname='bitdx_v2_authority'
 LEFT JOIN pg_class v ON v.relnamespace=vn.oid AND v.relname=q.object
)
SELECT CASE WHEN g.allowed THEN jsonb_build_object(
 'status','CATALOG_METADATA_OBSERVED','canActivate',false,'tls13Transport',true,'readOnly',true,
 'authoritySchemaObserved',EXISTS(SELECT FROM pg_namespace n WHERE n.nspname='bitdx_v2_authority'),
 'walletOwnerNoLogin',(SELECT NOT rolcanlogin FROM wallet_owner),
 'roles',(SELECT jsonb_agg(row ORDER BY role_name) FROM role_results),
 'routines',(SELECT jsonb_agg(row ORDER BY role_name,signature) FROM routine_results),
 'projections',(SELECT jsonb_agg(row ORDER BY role_name,object) FROM projection_results))
 ELSE jsonb_build_object('status','CATALOG_PROBE_REFUSED','canActivate',false) END
FROM guard g;
ROLLBACK;
