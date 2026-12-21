# BI2X held scope on the same canonical Futures ledger

This optional additive database candidate retains the nine existing markets,
their roles, their wallet book, and their same-ledger balance rules. It
installs no roles, new grants, default activation or public routing. It adds
one specific BI2X conditional lane, not a general alias or market allowlist.
Both normal launch binaries remain unchanged. No deploy, production read,
Treasury transfer, or feed change is part of its rehearsal.

Install only after canonical recovery, owned authority transport, standard
opening settlement binding, and opening confirmation schema. The migration
runs in one transaction: it installs the new exact BI2X active-lease guard
before replacing the finite contract CHECK, and never rewrites the original
nine rows. Before adopting on a real schema, a wallet owner must verify the
pre-existing function revisions and contract constraint match this candidate,
and use the same release reference and epoch for account-wide Futures
custody, not a second BI2X wallet balance ledger.

The BI2X scope admits only `BI2X-BI2XUSD`, `BI2XUSD` cash,
`v2mark:BI2X` and `bitdxfeed:BI2X`. It requires an independent held
runtime identity, separate market, writer, checkpoint and custody approvals,
clock-valid exact writer-token digest, an approved checkpoint anchor and its
pinned signer, and an existing BI2X-only custody allotment with matching
immutable funding receipt and actual locked cash. BTC/ETH prefund is never
substituted. A latest signed checkpoint can advance beyond the approved
anchor, but caller's requested checkpoint must match the current one.
Revocation is monotonic, serialized with writes, and rechecked by the
database clock on held writes and deferred receipt guards.

The held writer's only draft wallet operations are independently authorized
owned admission, sealing, opening preparation, exact audited opening
execution, and receipt confirmation. The distinct recovery role is
read-only and verifies the signature and current snapshot under the
independently pinned signer. It has no raw custody grants, cannot recover
other books, and the existing standard recovery role cannot recover BI2X.
An exact committed opening must next use the immutable confirmation read,
not a repeat debit. Receipts are wallet/outbox evidence, not proof of Kafka
receipt. The candidate does not install or invoke cancel, paired close,
Treasury allocation, broker publication or public trading for BI2X.

## Isolated proof

```sh
BITDX_BI2X_SHARED_TEST_PORT=56674 /bin/sh internal/repo/testdata/run-bi2x-held-shared-native.sh
```

The harness generates a disposable PostgreSQL instance and demo roles. It
first settles an owned BTC opening and preserves all nine original lease
rows and existing BTC cash/receipts. It then installs the migration in the
same schema/database. It denies unapproved leases, rejects BTC funding as
BI2X backing, stages dedicated BI2X demo cash and independent synthetic
approval references, and exercises one real held BI2X opening. Two owned
positions, the remaining resting order, an independently signed snapshot
and the immutable receipt survive a real PostgreSQL restart. The separate
stock role and stale/revoked BI2X evidence are denied.

## Real release dependencies

This candidate is not a signer or a custody importer. The external operator
must supply approved real BI2X mark and isolated policy, canonical same-ledger
V1 drain/reconciliation and a BI2X-only verified BI2XUSD custody allocation,
an independently pinned key and signed runtime authority, narrowly
provisioned writer/recovery credentials, and an independent broker receiving
proof. The held matcher and private wallet listeners must explicitly consume
these authorities on the same release artifact; the generic nine-contract
interfaces stay closed to BI2X. Then test actual same-build enable, restart,
drain, settlement, protected cancel/close and rollback with public trading
closed and no real orders. Draft SQL or synthetic signed evidence does not
authorize any deployment, real funding or public opening.

The optional private `/internal/v2/futures/bi2x/held/recovery` constructor
uses a single BI2X grant and the separately scoped reader with the exact
canonical recovery envelope. The native fixture proves it across verified
mTLS to the same shared ledger after PostgreSQL restart. Wrong writer,
standard path, and alternate market are denied. It remains unmounted by
normal startup and does not provide a public or wallet-write route.

## Optional held cancellation

After the base held migration and standard owned-cancel authority, the
BI2X-specific cancellation migration adds distinct read-only resolver and
executor roles. Apply no generic grants. It resolves exact independently
staged owner, order, order version, consent, and command, under current
held checkpoint/runtime and documented BI2X-only custody. Ordinary
stock/cancellation roles and the BI2X opening role do not acquire broader
rights. Browser session alone does not generate approval. None of this
mounts a public or normal private route.

Set `BITDX_BI2X_HELD_CANCEL_NATIVE=1` for the same shared-ledger
rehearsal. The demo one-unit remainder releases 20 BI2XUSD once; the
filled position retains 20 BI2XUSD. Wrong owner, changed order version,
wrong runtime, ordinary stock resolver and absent consent are denied.
Cold restart returns the original receipt and audit, and the new signed
snapshot retains positions without the cancelled open remainder.

## Optional held full-lot paired close

After canonical independently approved paired close and the BI2X held-cancel
composition, the optional close migration adds separately scoped prepare,
execute and confirm roles. It requires the existing isolated Limit/GTC
scope, two exact independently approved voluntary reduce-only full-lot
consents, the same contract, and a separate pinned pair approval signer
which cannot be the recovery signer. The reviewed fee policy permits zero
closing fees only. The wallet still owns all size, version, custody and
release checks; the new bridge grants no Treasury, generic close, route,
broker or other-market permissions. Independent close policy expiration
and revocation are also checked during deferred native commits.

Run the dedicated fixture with `BITDX_BI2X_HELD_CANCEL_NATIVE=1` and
`BITDX_BI2X_HELD_CLOSE_NATIVE=1`. The fixture opens actual positions at
80, 100, and 140 on the same demo ten-contract ledger, then checks one
funded independent pair at 110. The long gains 30, the short loses 10,
and only the BI2X pool draws 20 (40 to 20); BTC stays at 70. A real cold
database restart returns the same original receipt, trade and timestamp
without a second debit. Another pair requires 40 while BI2X has only 20:
both wallets and both positions remain unchanged, BTC is not touched, and
no second paired-close receipt, audit or outbox is created. Its unresolved
preparation keeps recovery held for explicit reconciliation. Partial,
cross-margin, market, nonzero closing fee, bad-signature, absent-policy and
wrong-authority cases are not accepted.

This is local draft evidence and an isolated rehearsal, not a public or
production release. The normal applications do not mount BI2X cancel/close
or activate these roles; approved real scope, signed evidence, funds,
delivery and a combined cutover/rollback rehearsal remain separate.

The dedicated BI2X private cancellation constructors are also available for
held integration rehearsal only: `/internal/v2/futures/bi2x/held/cancel/resolve`
and `/internal/v2/futures/bi2x/held/cancel/execute`. They require explicit held
configuration, exact single-market mTLS identity and lease plus the distinct
native resolver/executor. The stock paths remain closed to BI2X. Private HTTP
tests reach native SQL for the actual first refund and cold exact replay,
then require a new independently signed sequence to restore the book without
the cancelled remainder. These constructors do not mount themselves.

The dedicated held paired-close transport exposes only
`/internal/v2/futures/bi2x/held/close/{prepare,execute,confirm}` when an
explicit private fixture and singleton BI2X grant mount its constructor.
The canonical approval, trade candidate and result envelopes are unchanged.
The native harness exercises the actual first funded commit, original cold
receipt and refused underfunded case through verified mTLS, with wrong
writer, stock path, and foreign market denied. No normal binary mounts it.
