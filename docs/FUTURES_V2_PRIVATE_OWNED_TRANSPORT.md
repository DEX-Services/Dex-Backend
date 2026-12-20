# Optional private standard V2 owned authority transport

This candidate exposes the bounded owner-provisioned ordinary placement/seal
and opening-proof procedures only on the **default-off** separate wallet
listener. It is not a public login, user gateway issuer, production
admission approval, order publication receipt, or trading activation.
It neither funds wallets nor installs DDL/grants on startup.

## Provisioning, private transport and authority

- Explicit `ownedAuthority: {enabled, databaseDSNFile}` optional block in the
  protected private wallet listener config. Absent or false leaves this path
  unregistered. The whole listener itself remains separately default-off.
  A malformed or unverified role/procedure fails startup rather than using a
  legacy, shared service, Treasury or synthetic fallback.
- Separately install/review the canonical custody, recovery, owned authority
  and `futures_v2_ordinary_owned_transport_v1.sql` candidates. Grant the
  approved `bitdx_futures_v2_owned_caller` only schema USAGE and EXECUTE on
  the exact `dispatch_ordinary_owned_v1` signature. Keep NOLOGIN schema/
  procedure ownership, pinned search path and verify-full PostgreSQL TLS;
  no direct private table SELECT/write, broader function, TEMP/CREATE or
  authority membership. The existing recovery or settlement login is not
  the owned caller. Do not provision a login or grant to ordinary customers.
- One exact allowlisted matcher URI on dedicated TLS 1.3 mTLS, explicit
  writer/release/contract/generation/opaque active lease and fixed
  `LIMIT_GTC` ordinary opening lane. HTTP path is
  `POST /internal/v2/futures/owned-authority`. No public mux, browser
  cookies/Origin, public bearer session, reverse proxy identity header,
  query parameters or fallback. Presentation headers are one each of
  `X-BitDx-Writer`, `X-BitDx-Writer-Epoch` and `X-BitDx-Lease-Token`.
  The writer epoch means generation, never deployment release epoch.
- Canonical envelope `{operation,symbol,approvalId?,orderId?,account?,
  clientId?,version?,payload?}` preserves exact reserve or opening candidate
  bytes as base64 in `payload`. The operation-specific fields not used
  must be omitted. `admit` also requires exactly one independently issued
  opaque `X-BitDx-Gateway-Ticket`, confined to the approved account, client
  ID, scope, immutable order/reserve bytes, policy/ownership evidence and
  expiry. The raw ticket is neither returned nor written to SQL; the DB
  checks the digest against independently authorized approval facts. No
  route/operation creates or asserts authentic approvals from a browser
  claim. No ticket is accepted for seal or prepare.
- `admit` returns the exact durable reserve receipt with nested
  `receipt.commandDigest` (SHA-256 hex of original canonical reserve bytes) and
  `receipt.writerEpoch` (original writer generation, even on exact retry under
  a newer current generation). It does not declare the order placed or published; `seal` reads exact owned order/account/client/version and returns
  the acknowledged canonical resting or terminal outcome; `prepare`
  returns the deterministic effect/evidence/candidate digest and exact
  replay flag. This does not apply the trade. Wallet settlement is separate
  and the publication path must independently verify actual receipt/outbox
  and delivery. Go checks returned semantic identity and responds only
  once Commit is confirmed. An unavailable/unknown response does not mean
  money never moved; reconcile or retry the exact identity only.

## Native proof and deployment boundary

```sh
BITDX_NATIVE_STANDARD_OWNED_HTTP=1 \
  /bin/sh internal/repo/testdata/run-standard-canonical-treasury-native.sh
```

The runner starts owned loopback TLS PostgreSQL and exercises real private
Go mTLS endpoints with synthetic independent approvals. It refuses wrong
workload/contract, stale or withdrawn lease, public login credentials and a
different gateway ticket, and returns exact approved reservation and proof
on retries. The existing independent canonical wallet consumes the approved
opening proof and produces exactly one receipt/outbox reference. No broker,
WebSocket client receipt or live proof issuer is implied.

Before activation, independently verify the real upstream signed
checkpoint, gateway identity and current account authorization/consent,
policy/price and disclosure authority, pinned network/certificate and
least-privilege release permissions, matcher-client integration and
startup, complete close/recovery plus authorized event delivery, and exact
single-server enable/restart/rollback. No active use of the real standard
service, BI2X, money, infrastructure or deployments occurred in these tests.
