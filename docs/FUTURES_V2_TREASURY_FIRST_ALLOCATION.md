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
