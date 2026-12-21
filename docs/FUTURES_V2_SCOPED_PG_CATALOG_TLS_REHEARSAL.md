# #10.3 production catalogue TLS control, isolated rehearsal only

The production application's current PostgreSQL connection explicitly uses
`sslmode=disable`. That fact did not authorize running the live catalogue
query. This rehearsal uses an independent disposable PostgreSQL 18 cluster;
its test identities, database, CA, and names are not production inputs.

## Bounded observer

The SQL check opens an explicit READ ONLY transaction, with short statement
and lock limits and only catalog queries. The new aggregate identity has no
ordinary tables, executable authority routines, memberships, schema creation,
database TEMP, ownership or elevated flags. It reports metadata solely for
named V2 roles and the listed exact routine/view projections; it does not
read records, invoke wallet routines, reconcile balances, grant permissions
or certify rollout. Unknown or absent items stay unknown/absent in the
report. A required direct grant is not inferred from an inherited effective
grant. Server-side TLS metadata is only a transport witness. The approved
client itself must use an exact server name and trusted CA with
`sslmode=verify-full`. Read-only setting alone is not the security boundary:
the login also lacks application privileges.

## Separate proposal for an authorized production DBA

1. Record existing application configuration without copying secrets. Establish
   a DB certificate with an approved SAN, trusted CA and protected key, and
   choose a narrow TLS-only entry for a new catalogue identity from the
   application-management source. Do not change the legacy client's DSN,
   certificates, HBA line or application role. Do not replace existing
   general rules with `hostssl` or turn off TLS for other users.
2. Review the exact additive database-side change and preserve its previous
   sequence/reload configuration. Grant the separate identity only access
   to the chosen database, with no owner, inherited application privileges,
   TEMP, schema CREATE, raw grants, or procedure invocation. Use current
   operator-controlled provisioning rather than copying fixture identities.
   If an existing DB-level PUBLIC grant prevents separation, stop rather
   than revoke it globally in this change.
3. With separate production change approval, verify certificate identity,
   effective host rule scope and the client configuration independently.
   Only run the read-only catalogue probe from the approved app path after
   that verification. This is not the stock wallet's settlement login.
4. Roll back the rehearsal/control access by withdrawing its exact new
   scoped admission and disabling only its probe identity, not changing
   the legacy route or globally toggling server TLS. Record neither
   credentials nor private key material. Keep V2 off until independently
   approved wallet, roles, migration, scope, funding and recovery are proven.

The fixture demonstrates additive TLS capability, wrong hostname and wrong
CA rejection, exact role identity, no invocation/raw access, missing direct
privilege and overly broad inherited-access refusals, and exact local
admission rollback while its legacy client remains unchanged. PostgreSQL
reload behavior observed here is not a promise about live infrastructure.
