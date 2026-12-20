# Optional private standard Futures V2 recovery read

This candidate is local/default-off, separately installed, and **not** the
complete matcher authority. It adds no admission, reservation approval,
gateway authorization, order sealing, outbox publisher, funding, V1 import,
V1 fallback, or live activation. The public backend and browser never
register this API.

## Records and boundaries

- Wallet-owned ordinary recovery placement records seal the exact order,
  account, client ID, reserve effect and scope. Canonical reserve rows alone
  lack client identity and cannot be exposed as accepted book orders. An
  open but unbound order blocks the snapshot; it is not hidden.
- One read-only serializable PostgreSQL transaction checks the exact active
  contract/release/writer/lease, then chooses only the greatest immutable
  checkpoint sequence. The reader matches the requested checkpoint
  reference and minimum sequence; it does not fall back when the newest
  checkpoint is stale, missing or corrupt. The old writer cannot read this
  as a current snapshot after takeover.
- The snapshot contains resting ordinary opening orders, owned position
  records, immutable reserve/cancel/open/close receipt references and
  digests, and canonical outbox references. A held reserve must have a
  matching recorded effect; owned wallet locks must reconcile to all active
  holds/positions of those accounts without exposing all-contract wallet
  totals. Outbox references attest that the records exist, not that Kafka
  or clients received them. An unresolved independent intent or fill
  proof is denied unless it has a matching committed receipt or a separately
  sourced terminal resolution. Expiry alone is not a resolution.
- An independent approver pins a short-lived Ed25519-signed manifest to the
  exact PostgreSQL snapshot bytes, release, contract, generation, sequence
  and checkpoint, with asserted drained V1 quantities/cash locks/no pending
  V1 effects. The reader verifies the approved public key and signed digest
  through the standard Go library and requires zero unresolved projected
  effects. The application does not sign, submit a checkpoint, declare V1
  drained on its own, or accept request-supplied proof/approval.
- Support is bounded to 512 resting orders, 1,024 positions, 2,048 receipt
  and outbox references each, and a 1 MiB snapshot. Oversized markets remain
  unavailable here; no truncation or partial book is installed. Plan a
  separately reviewed, complete checkpoint pagination/archive protocol if
  production would exceed that bound. No load or recovery throughput
  approval follows from this native proof.

## Private transport and installation

- Optional JSON object in the protected `futures-v2-wallet` listener
  config: `recovery: {enabled, databaseDSNFile, signerPublicKeyFile}`. Absent
  or false leaves it off. The public key is the approved canonical
  base64-encoded 32-byte Ed25519 public key in a protected file. Never place
  its private counterpart, a lease token, or a DB password in evidence or
  chat. The standard wallet listener still validates its original scoped
  configuration; startup recovery check verifies only the separate role and
  procedure. It does not obtain a live writer lease.
- Use the optional owner-installed `futures_v2_ordinary_recovery_snapshot_v1.sql`
  after canonical wallet hold/opening/fee/close candidates. Explicitly grant
  the dedicated `bitdx_futures_v2_recovery_caller` only schema USAGE and
  EXECUTE on the exact read procedure. Require verify-full PostgreSQL TLS
  with no fallback, no direct SELECT/DML on business data, no TEMP/CREATE
  or extra private procedure grant, and NOLOGIN authority ownership.
- Separate TLS 1.3/mTLS listener, independently approved matcher URI and
  writer for each exact contract. No browser origin, cookie, bearer
  authorization or forwarded identity. Only POST
  `/internal/v2/futures/recovery/snapshot`; it is a **read-only** action.
  Use canonical JSON `{symbol,checkpointRef,minimumSequence}` and exactly
  one each of `X-BitDx-Writer`, `X-BitDx-Writer-Epoch` (writer generation, not
  release epoch) and `X-BitDx-Lease-Token`. Request scopes are authenticated
  against the configured mTLS map, not input privileges.
- Response fields: `sequence`, and base64 `snapshot`, `manifest` and
  `signature` carrying original bytes. Snapshot fields:
  `symbol,releaseRef,releaseEpoch,orders,positions,effects,outbox,custodyReconciled,unresolvedEffects`.
  The caller still needs its own durable high-water sequence and the
  independent current-writer recheck after reconstruction. This transport
  is not a matcher cutover, candidate-approval or publication authority.

## Native fixture and real release blockers

```sh
BITDX_NATIVE_STANDARD_RECOVERY=1 /bin/sh internal/repo/testdata/run-standard-canonical-treasury-native.sh
```

Disposable native checks use isolated TLS PostgreSQL and private mTLS with
synthetic approvals. A real canonical reserve, partial opening and cancel
produce the scoped contents; wrong writer generation/token/certificate scope,
a broad role, unsealed placement, stale contents and rollback to an older
checkpoint are denied. Restart retains the newest recorded sequence. An
invalid signature on the newest head is a hard refusal, not a fallback.

Before a live candidate, independently verify (1) actual production custody,
V1 drain and supported scope, approved recovery-signing public key and
attestation issuer; (2) authorized placement identity/terminal resolution
and exact independently controlled gateway/proof issuers plus actual
publication and recovery ownership; (3) actual exclusive current writer,
TLS/network and DB grants, proof receipt/cash reconciliation, and exact
single-server enable/restart/rollback in the approved topology. The matcher
does not adopt this endpoint as a whole authority merely because the read
works. No live funds, market/feed settings, database tuning or deployment
were touched.
