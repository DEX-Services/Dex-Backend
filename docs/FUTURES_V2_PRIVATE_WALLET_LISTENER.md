# Private standard Futures V2 wallet listener

This is separate from the public backend, and does not change V1 or register any
route in `cmd/server`. It builds without lab tags. The only listener handler is
`POST /internal/v2/futures/settlement`: isolated ordinary Limit GTC V2 reserve,
cancel and proven execution for the configured crypto contracts. This does **not**
register Treasury, ADL, bankruptcy/recovery or BI2X trading, or change any price
feed. Do not use it as a public service or reverse-proxy endpoint.

## Explicit opt-in

- No arguments or `serve -config /absolute/wallet.json` with `enabled:false`
  exits normally without reading keys, opening a database connection or binding
  a socket.
- `check -config /absolute/wallet.json` verifies TLS files/identity, DB role and
  standard wallet authority for **each** listed contract. It uses read-only
  serializable DB transactions and never binds, even with `enabled:true`.
- `serve -config /absolute/wallet.json` with `enabled:true` additionally binds
  a private literal IPv4 address only after the same checks. No wildcard, public
  address, DNS bind, TLS terminator, forwarded identity, plaintext, auto-schema,
  lab migration, default DB authority, V1 fallback, Treasury write or public
  health route. Keep the bind loopback for a same-host matcher. If a separately
  approved private NIC is used, firewall access to the matched service only.
- On termination the dedicated listener drains bounded requests and releases its
  DB pool. Stop it as part of disabling V2 admissions and draining V2 orders in
  the matcher; never silently fall back to V1 for an owned V2 contract. A stopped
  listener does not roll back committed payments or release wallet reserves.
  Preserve receipts and reconcile committed/pending effects before resuming.

Example **off** config (placeholders, not a provisioned service):

```json
{
  "version": 1,
  "enabled": false,
  "listen": "127.0.0.1:9444",
  "serverName": "wallet.internal.example",
  "serverURI": "spiffe://bitdx.internal/futures-v2-wallet",
  "certificateFile": "/etc/bitdx/v2-wallet/server.pem",
  "privateKeyFile": "/etc/bitdx/v2-wallet/server-key.pem",
  "serverCAFile": "/etc/bitdx/v2-wallet/wallet-ca.pem",
  "clientCAFile": "/etc/bitdx/v2-wallet/matcher-ca.pem",
  "databaseDSNFile": "/etc/bitdx/v2-wallet/database.secret",
  "grants": [
    {
      "contract": "BTC-BI2XUSD",
      "writer": "matcher-instance",
      "clientURI": "spiffe://bitdx.internal/matcher-instance",
      "releaseRef": "approved-release-reference",
      "releaseEpoch": 1
    }
  ]
}
```

Files must be regular files owned by the service user or root in trusted
directories; config, DB connection file and private key must not grant group or
other access. No config or credential path may itself be a symbolic link.
Certificate and CA files must not be writable by group or other. For matcher-to-listener TLS 1.3, use a server certificate matching the name/IP plus the single configured
URI SAN, and separate wallet-server and matcher-client trust roots. Clients
should independently pin the expected wallet service identity and trust roots.
Configure different trust keys, not just different PEM filenames. The database
file must contain an explicit single-host `postgresql://` URL for
`bitdx_futures_v2_settlement_caller` with an explicit port, database, password
and only `sslmode=verify-full` and absolute `sslrootcert` parameters. Start
without ambient `PG*` variables. Do not place credentials or private keys in
release evidence or paste them into chat.

## Non-secret, operator-owned release evidence still needed

The application cannot prove release approval, custody or the true wallet
implementation from SQL catalog shape or grant flags alone. Before any live
activation, have the owners produce these separately and verify them against the
same release/build:

1. Reviewed canonical wallet migration checksum/revision, installation evidence
   and schema/role-grant report. It must provision the independently owned
   `bitdx_v2_authority.apply_proven_settlement_v2(text,text,bigint,bigint,text,text,text,bytea,bytea)`
   under the NOLOGIN wallet role, the read-only security-barrier projections
   `write_grants_v1`, `settlement_writer_fences_v2`,
   `settlement_effect_receipts_v2` and the least-privilege login. No caller
   table access, inherited owner, PUBLIC procedure grant, other guarded
   procedures, schema CREATE or database TEMP. The SQL under `testdata` is
   disposable and **not** a production migration. Do not copy its cash/proof
   tables or install it into a real wallet.
2. Release/approval reference, epoch, active grant expiry, granted contracts,
   order scope and the operator mapping of each approved matcher workload URI
   to its writer ID and DB-owned fence. Provide public certificate SANs,
   expiry and CA identities, delivery/rotation placement and network policy
   evidence, not passwords, tokens, keys or identifiable customer data. The
   startup check does not obtain or validate a current writer's secret lease;
   individual writes perform that check independently.
3. Evidence that canonical wallet procedures reconcile actual custody, use
   canonical independently verified fill/ownership proof, apply real
   reserve/cancel/settlement policy, atomically conserve and audit wallet cash,
   and return an immutable receipt only after commit under the current
   writer fence. No manual or out-of-band wallet writes during activation:
   funding, admission, and order/receipt reconciliation must use their audited
   authorized workflows. The existing Treasury authority is a separate
   feature; this listener does not allocate funds or attest that allocations
   exist. Verify actual prefunded ordinary clearing and contractual limits
   independently; an approved grant or a configured target is not money.
4. Single-server rollout and rollback rehearsal on the exact release binaries
   and schema, including V1/V2 routing ownership, standard matcher admission,
   reserve/fill/cancel, publication, process restart/replay, and crash/rollback
   reconciliation. Confirm BI2X stays on its existing path and unsupported
   scopes fail closed. Do not publish the frontend or enable trading merely
   because the private preflight passes.

## Local proof

Run the owned fixture only (fresh local PostgreSQL cluster, test credentials,
no repository production configuration):

```sh
BITDX_NATIVE_PRIVATE_WALLET=1 BITDX_STANDARD_ORDINARY_TEST_PORT=56568 \
  /bin/sh internal/repo/testdata/run-standard-ordinary-admin-native.sh
```

It exercises default-off unit checks separately and the actual standard
listener startup with native TLS PostgreSQL, authenticated TLS POST, rejection
of unapproved clients and stale fences, exact replay across listener and DB
pool restart, clean stop, and revocation before and after restart. The wallet
procedure under the test remains a disposable fixture. This is not proof of
production schema, credentials, custody, V2 frontend, matcher ownership or
live cutover.
