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
