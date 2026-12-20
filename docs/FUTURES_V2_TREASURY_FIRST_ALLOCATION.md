# Standard ordinary Futures clearing: first Treasury allocation candidate

`internal/repo/sql/futures_v2_ordinary_treasury_first_v1.sql` is an opt-in
wallet-owner migration after the paired-close candidate. No service runs it,
creates Treasury roles, grants live execution, enables a contract, or
automatically transfers funds. It implements the existing standard
`allocate_ordinary_treasury_v1(uuid,text,text,text,bigint,bigint)` ABI, with
the standard non-updatable release/receipt projections. A separate approved
admin endpoint and verified Treasury authorization are still required.

## Exact movement

- A verified admin supplies one UUID, exact approved symbol and positive
  amount. The procedure derives both source and receiver from wallet-owned
  independent approvals, not from submitted IDs or a manually entered
  transaction hash. Asset is exactly **BI2XUSD**. This does not equate a
  BI2XUSDB name with the currency or include the separate BI2X Futures feed.
- The approval records actor, contract, currency, release/epoch, exact
  maximum, bounded reconciled source evidence, effective approval times and
  exclusive system custody. Both the current row and independently reconciled
  proof are needed: the available general Treasury must cover the amount, and
  the current source cannot rely on a later increase outside the reconciled
  snapshot. Table presence, escrow or referral balances, insurance and other
  currencies are not eligible money.
- In the same serializable transaction, debit the existing spendable general
  Treasury amount and credit **and lock** exactly the same raw atoms in the
  independently approved empty same-contract Futures custody wallet. The
  initial ordinary pool records that principal and zero surplus. No market
  goes live as a result. Source and receiver IDs stay out of the standard
  receipt projection; operator audit records before/after balances, immutable
  approved references, asset and request. No platform fee-entry classification
  is rewritten. General Treasury reporting must separately reconcile this
  canonical outflow when operators approve an integration.
- The procedure supports only the first allocation for a contract, not
  top-ups, reallocations or transfers back. Exact retries are idempotent;
  changed parameters, missing scopes, invalid roles, insufficient current
  backing, cap violations or expired grants do not post money. The database
  verifies approval, source, destination, the bound pool and trigger permit
  at Commit. An uncertain reply requires reconciliation or exact same-ID
  retry, rather than creating a second request.
- The caller role is separate from the NOLOGIN wallet owner. Grant the
  approved caller only the standard API's two views and exact procedure,
  never the private Treasury balance, fee escrow, custody ledger, approval
  table, raw wallet role or schema/database CREATE/TEMP. No browser contract
  can insert approvals or force the owner procedure. The optional DDL refuses
  to replace a pre-existing `write_grants_v1`: any shared catalog with settlement
  requires separately reviewed read-only composition against
  `ordinary_treasury_grants_v1` without changing authority or exposing data.

## Local test and remaining live gates

```sh
/bin/sh internal/repo/testdata/run-standard-canonical-treasury-native.sh
```

The runner creates a fresh verified-TLS loopback PostgreSQL and loads the
candidate SQL against standard-shape isolated wallet and general Treasury
rows. The existing standard Go adapter is the caller. It tests exact
20.000001 BI2XUSD out of the Treasury and fully locked into BTC, one sealed
receipt, safe racing exact retries, scope and cap checks, a one-atom ETH
shortfall, revoked authority, independently unreconciled source increase,
and actual expired Commit rollback. USDT, Spot, other markets, fee escrow,
customer wallets and V2 writer activation do not change. Restarting
PostgreSQL returns the original receipt without another debit.

Still required before any live step: independently authenticated actual
Treasury custody/accounting and its spendable limit; the approved exact
asset, contract amount and dedicated receiving account proof; actual
operator role and secure route/catalog registration; and the release's
verified end-to-end settlement, recovery and rollback. This candidate
does not attest to current production balances or make authorizations
on an operator's behalf. Funding and deployment were not performed.

## Default-off standard Admin HTTP candidate

The ordinary clearing balance GET is unchanged. The normal production-build
router now separately registers private browser admin GET/POST and explicit
CORS OPTIONS at `/admin/futures-v2/ordinary-clearing/treasury-allocations`.
These routes are inactive by default. Use the independent reviewed read-only
SQL `futures_v2_ordinary_treasury_capabilities_v1.sql` after the first
allocation candidate, and explicitly grant the existing restricted Treasury
caller SELECT on that view only. Do not grant any source, fee escrow, wallet
or approval table access. No app startup applies these migrations or grants.

GET is an authenticated capability probe, not a Treasury balance query. It
returns exactly `currency`, `available`, `markets[{symbol,maximumAmount}]`,
`retryAvailable` and `retryMarkets`. Only a currently valid, eligible,
physically funded first-allocation appears in `markets`; the published cap
is the lower of the exact operator and approved contract maxima. A used pool
does not appear eligible for a second allocation. An exact same request
may still be reconciled under a current grant. The retry list authorizes
attempting reconciliation in a scope, not proof of any existing receipt.
Grant revocation removes both fresh eligibility and retry for that market.

POST uses only the exact UUID, contract and string amount. The
Treasury writer still revalidates the fresh grant, atom amount, current
cash custody and any exact previous receipt in its atomic DB transaction.
The response gives the request, contract, exact amount, status and replay
indicator only. A conflict is not evidence that an ambiguous older attempt
never committed; reconcile it using its original payload.

Before an approved release, configure the independent server values below.
There is no fallback to an old reader, shared application DSN or default
capital/amount. An invalid configuration does not offer allocation.

- `FUTURES_V2_ORDINARY_TREASURY_ADMIN_ENABLED=true`, exact HTTPS
  `FUTURES_V2_ORDINARY_TREASURY_ADMIN_ORIGIN`, allowlisted scope
  `FUTURES_V2_ORDINARY_TREASURY_ADMIN_SYMBOLS` and explicit exact decimal
  `FUTURES_V2_ORDINARY_TREASURY_ADMIN_MAX_AMOUNT`.
- `FUTURES_V2_ORDINARY_TREASURY_ADMIN_RELEASE_REF`,
  `FUTURES_V2_ORDINARY_TREASURY_ADMIN_RELEASE_EPOCH` and dedicated
  verify-full `FUTURES_V2_ORDINARY_TREASURY_ADMIN_DSN`.
- Native HTTPS is preferred; an upstream-terminated service is only accepted
  with the exact private/loopback
  `FUTURES_V2_ORDINARY_TREASURY_ADMIN_TLS_PROXY_IP` matching the server's
  existing `TRUSTED_PROXY` and
  `FUTURES_V2_ORDINARY_TREASURY_ADMIN_TLS_PROXY_REWRITE_VERIFIED=true`.
  That flag is the operator's explicit attestation, not proof of live proxy
  behavior. Verify that the real edge strips and replaces incoming forwarding
  headers and that the backend cannot be accessed as that peer by clients.
  Requests with ambiguous headers, untrusted immediate peer or non-HTTPS
  forwarding are denied. Never set this as a workaround for cleartext.

HTTPS origin is mandatory for the admin request. The route uses bearer
authorization plus a fresh database role check for **Super Admin**, no cookie
authentication, and a strict route-specific preflight without credentialed
global CORS. It neither enrolls wallets nor makes funds available without the
already approved canonical procedure.

Local standard HTTPS AdminServer login/router plus canonical verify-full
PostgreSQL round trip:

```sh
BITDX_NATIVE_STANDARD_TREASURY_HTTP=1 \
  /bin/sh internal/repo/testdata/run-standard-canonical-treasury-native.sh
```

This verifies denied no-effect states, exact scope and limits, backed
allocation, idempotent HTTP retry, revoked grant or missing capability
projection permission, and before/after cash audit. It uses no real operator
credential or finance system and does not itself prove the frontend, public
reverse-proxy topology, real approvals, or live deployment.
