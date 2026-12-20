# Canonical Futures V2 gateway issuer (unmounted)

The optional owner-installed issuer can exchange a pre-existing, independently
verified account intent into the exact short-lived approval already understood
by canonical owned admission. It is not an account authenticator, a deployed
service, or a replacement for the separate account-consent owner, signed
recovery checkpoint, and trading rollout. Standard commands do not start
it or install the migration. No roles, grants, issuer identities, consent,
funds or legacy permissions are created by the migration.

## Scope and privilege

- The operations owner approves a dedicated least-privilege issuer database
  login, exact release and epoch, market, issuer identifier and key reference,
  issuer generation, pinned independent consent verifier, expiration and maximum notional. The role must have
  only schema usage and execute for the pinned issuer procedure. The normal
  backend, matcher, and settlement roles must not have this authority.
- The independent consent ingestion owner must authenticate ownership,
  verify actual account consent and the reviewed exact policy, and stage their
  immutable evidence and digest. They alone supply the pre-approved contract,
  current checkpoint, account and client order ID, ordinary isolated limit
  mode, quantity and price/ceiling, leverage and approved maker/taker, reserve
  and maintenance rates. The intake accepts an already-verified artifact
  reference, not a bearer login or requester assertion. The Go issuer only
  accepts the identity and digest of this staged intent; callers cannot
  supply policy or monetary values.
- The SQL issuer checks current release and independent issuer grant,
  exact account enrollment, current checkpoint, approved scope, notional
  ceiling, fee and risk math, and consent. The approval and immutable issue
  receipt commit together. An approval expires at the earliest of 45
  seconds, consent expiration, or issuer expiration. Issuance never touches
  balances or submits an order. Only the matching workflow can present the
  opaque ticket alongside the exact canonical command to the existing
  owned-admission procedure.
- The unmounted Go adapter reconstructs the same opaque token on exact retry
  with a separately provisioned protected secret and a scoped HMAC; SQL
  receives only its SHA-256 digest. It verifies the durable original command
  digest, identifiers and generation before returning after commit. A changed
  key, account, client order ID, consent digest or superseded grant does not
  regenerate a different approval under the old identity. Never log or persist
  raw ticket or signing key in SQL.
- After issuance and before fresh wallet admission, terminal consent
  revocation, superseded/expired issuer grant and expired ticket stop
  the custody transaction at COMMIT. The immutable verified account intent
  row is shared with issuance and admission to serialize revocation; no
  reopening of revoked consent. This does not undo an already committed
  admission or replace that order's explicit cancel workflow. Older
  separately owner-provisioned approvals are not silently converted to the
  issuer model by this optional migration.

This component does not mount a user endpoint or read an account auth
provider. Before production, separately review the actual consent/policy
verification authority, originating authenticated gateway and evidence replay
rules; exact custody checkpoint, release, contract, rate and cap approvals;
protected key provisioning/rotation, role grants and verify-full PostgreSQL
trust; authenticated gateway transport and matcher handoff; and exact
release-image restart/rollback. Test records or a legacy login are not
production consent.

## Disposable PostgreSQL test

```sh
BITDX_NATIVE_STANDARD_GATEWAY_ISSUER=1 \
  /bin/sh internal/repo/testdata/run-standard-canonical-treasury-native.sh
```

Uses two restricted verify-full TLS logins, issuer and existing canonical
owned-wallet authority. Independently staged **synthetic** consent produces
an actual approved fee-bearing reserve request, then the wallet consumes that
ticket and seals a real disposable order. Missing/changed consent or an unapproved verifier, changed
account/key, cap violation and revoked SQL grants fail. Exact replay preserves
the original ticket and approval; terminal consent revocation or expiry at
actual COMMIT gives no orphan reserve or returned ticket. No production
authority, credentials, balances, public route or broker took part.


## Signed consent → private owned wallet handoff

`BITDX_NATIVE_STANDARD_OWNED_HTTP=1` with
`BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF=1` selects an additional fixture:
a separately generated test consent signer is pinned by the test-only
verifier, and both exact signed account intents are verified before they
are staged. Wrong signer, borrower account and altered signed quantity are
rejected. The standard issuer produces the exact maker and taker input for
the native mTLS endpoint without placing anything. The test then uses those
tickets, applies the exact proof through the authenticated isolated settlement
endpoint and checks one audit and exact replay. The initial held lane can
use independently signed empty canonical SQL bytes, not matcher-created
custody.

The optional same-lineage composition accepts external matcher and isolated
Kafka probe overlays only in the disposable runner. It stages the sole actual
committed wallet effect for the two issued order IDs, never the prior fixed
SQL-only fixture trade. These are operator-purpose test hooks, not public
routes or activation of an actual production normal order permission.
