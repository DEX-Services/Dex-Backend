# Futures V2: optional owned-opening settlement binding

This local candidate binds the existing private mTLS wallet endpoint to the
canonical, already implemented independently prepared dual-opening
PostgreSQL procedure. It is not a rollout or complete order lifecycle.
The private CLI remains off by default. This binding cannot execute direct
reserves, cancellations, realized P&L closes, any drain, liquidation, or
Treasury transfer. Owned reserve and proof preparation remain on the separate
owned gateway. Existing V1 and generic settlement readers are unchanged
in behavior; the new path does not fall back to them.

The optional SQL is under
`internal/repo/sql/futures_v2_ordinary_opening_settlement_binding_v1.sql`.
It requires canonical wallet custody, holds, opening fees, signed recovery,
owned proof and admission already present and reviewed. It is installed only
by an approved operator, never through application startup. It creates no
login, grants no privileges, and creates no approval or funding records.
The new caller is distinct from Treasury, recovery, owned admission, and
publication. A reviewed operator may provision the new caller with schema
USAGE, SELECT on exactly the three owned-opening projections, and EXECUTE on
exactly the owned-opening ABI. Nothing in this candidate approves those
grants for a real environment. The adapter refuses excess privileges,
an insecure connection, and missing or inactive, expired or ambiguous scope.

A protected private listener configuration selects this ABI explicitly with
`ownedOpeningSettlement: true`, the restricted caller DSN, and both owned and
recovery services enabled. The existing private listener remains protected
by its independent top-level enable flag and mTLS grants. The opt-in release
rows start inactive and require explicit custody, cash reconciliation, writer,
recovery and procedure evidence. Operator evidence references are not
substitutes for those independent checks. The owner, active lease, release
approval, exact SQL-prepared command and independently prepared effect must
agree. The wallet commits both position/cash effects and immutable audit
together; the lease and release must still be valid at commit. Readback under
the current writer can return the immutable earlier receipt without replaying
the wallet effect.

## Disposable native reproduction

Run the existing temporary loopback PostgreSQL harness with
`BITDX_NATIVE_STANDARD_OWNED_HTTP=1`,
`BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF=1`, and
`BITDX_NATIVE_OWNED_OPENING_SETTLEMENT=1`. It exercises the private mTLS
wallet entry point with synthetic signed consent. It verifies default-off,
denied direct reserve and changed proof, excess PostgreSQL grant rejection,
release expiry at COMMIT without a position or receipt, exact replay and
writer succession. This is not proof of production Kafka, actual custody
or Treasury, normal startup enablement, or safe V1 handback after V2 writes.

## Exact candidate evidence and next review

| Evidence | Source and result |
|---|---|
| Wallet source | Backend code commit e957b3aa7640921a36524c2cba9885e07492843b, based on 3df4447. This follow-up updates test orchestration and this handoff, not wallet binary code. |
| Release artifacts | Local Linux amd64 private-wallet binary SHA-256 b23ef4ef9593964996afeced763a4e60fd55cbcf664a761e2cb27b764de57a77; arm64 SHA-256 360948bf79f46e9f4835138ed2f2cb3f3ef69e6057d206db04de1c744e908c13. Not published or installed. |
| Native wallet | Disposable PostgreSQL 18, verified TLS restricted SQL role plus private HTTP mTLS, synthetic signed account consent. Actual expiry at COMMIT left no position, receipt or audit. A changed proof, direct reserve, wrong authority and broader SQL grant denied; exact replay returned the original receipt. |
| Native matcher composition | Matcher 0298e6c780707333a87d45a0dd9f24c5d05b1164, real authenticated loopback POST /order, independent synthetic tickets, held BTC Isolated Limit GTC Book, new dedicated wallet binding, one committed fill and one wallet outbox, terminal seal. Successor writer 15 retained original generation 14. No V1 fallback. This run ends at the wallet outbox; it does not verify Kafka delivery for this newer binding. |
| Regression | Full backend Go suite passed. Independent native standard settlement, Treasury adapter and ordinary Admin read regressions passed on disposable TLS PostgreSQL. |

To reproduce the integrated row, use the above clean matcher commit and this
backend worktree. Set BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF=1 and
BITDX_NATIVE_OWNED_OPENING_SETTLEMENT=1 and run the matcher's
test/run-standard-wallet-owned-transport-native.sh with the backend worktree
as its argument. It creates only a local loopback test server and temporary
PostgreSQL resources.

**Live blockers, not fixture failures:**

1. The real public backend TradeServer.Order uses authenticated session claims
   with the legacy wallet reconciliation and standard Engine.SubmitOrder.
   It has no normal V2 independent intent verifier, staged approval issuer,
   or owned order handoff. Do not mint an approval from a legacy login.
2. Normal matcher startup still supplies no V2 activation provider. A verified
   separate release route, exclusive writer, read-only V1/custody reconciliation,
   safe exits, independent recovery approval, and approved delivery must exist
   before lifting the deny guard. The isolated held dispatcher is not startup.
3. Canonical cancel can release the remaining owned hold with an independently
   approved exact order/account/current-version intent. The native SQL
   primitive exists, but the approved normal cancellation intent producer
   and wallet/matcher cancellation handoff are missing. User normal cancellation
   authority cannot be replaced by a wallet fixture owner.
4. The paired close takes independent exact close proof for two voluntary,
   already-owned whole lots and zero closing fees. It is not a producer of
   those proofs; the production matcher/issuer and approved cash policy for
   real fees, partial or mixed closes, liquidation/ADL, and post-write recovery
   are not provided. Do not open new exposure when exit handling is incomplete.
5. Actual reconciled noncustomer BI2XUSD Treasury funding, per-contract
   allocations and limits, operator-reviewed database roles, release/TLS
   identities and Kafka scoped published/consumed receipt evidence are not
   proved by the native test. Reconcile drained V1 before activation. After a
   V2 effect commits, keep the contract fenced and recover forward unless a
   signed, reconciled handback is independently proved.

### Default-off normal HTTP bridge

The normal POST /trade/order handler now has an optional opening bridge. There
is no standard startup registration: the production server leaves the injected
bridge nil. Enabling it requires code-level operator assembly of an exact
release/epoch market allowlist, the existing role-scoped independently approved
issuer, and a held-only matcher sink. A public login or a browser-created
ticket is never approval. A browser may reference only an already staged
verified consent by its intent ID and digest; the gateway supplies the owner
from its authenticated session. The issuer's canonical approval and order
IDs and the exact normalized amount, limit price, direction and leverage
must match the pinned release, client order and account. Credentials are
not returned. A held-scope V2 request cannot call legacy balance reconciliation
or order submission, even when consent is unavailable, an outcome is unknown
or a receiver rejects it.

Assembly remains blocked: the production matcher has no real private
ticket-to-canonical-attestation resolver and main starts without a full
activation provider. The future sink must not be the generic legacy engine
client. Its approved receiver must independently resolve the exact opaque
ticket over a reviewed protected boundary using the active release and writer,
recheck the canonical owner/order/consent and exact normalized terms, reject
unheld scope and return only a durable bound outcome. No frontend change,
production route enablement, cancellation, closing, or fresh custody proof
is supplied by this bridge. The normal HTTP tests use an injected sink to
test routing and fail-closed behavior, not to claim real transport is ready.
