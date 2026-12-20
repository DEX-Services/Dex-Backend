# Ordinary V2 wallet hold and cancellation candidate

The wallet-owner SQL under
`internal/repo/sql/futures_v2_ordinary_order_holds_v1.sql` implements two
custody primitives for ordinary isolated crypto Futures Limit GTC, excluding
BI2X. It is not installed by any service. It grants no caller/write endpoint,
changes no release flag, and does not enable an order book. Test only on a
new, disposable PostgreSQL database.

## What it protects

- Custody remains `public.user_balances`, using existing **BI2XUSD** wallet atoms
  (six decimals) in the Futures row. No extra wallet or minted supply. An
  enrolled account is protected across its entire Futures quote wallet, since
  its quote amount is aggregate across markets. Unenrolled Futures wallets and
  Spot are not fenced by enrolling a Futures wallet.
- Enroll only after separately proving V1 halted and drained for that account,
  with zero aggregate legacy locks, no pending effects and resolved balances.
  The migration itself does not validate external V1 orders or positions.
  Enrollment locks and versions the custody row and has **no** automatic
  unquarantine path. A DB trigger denies direct balance changes or deletion;
  the private wallet helper issues an exact, single-transaction permit for a
  permitted locked-balance change. The actual part of wallet custody tied to
  orders/positions must match aggregate locks before another effect is allowed.
- Reserve requires an independent, immutable wallet-owned intent bound to the
  exact canonical command digest, released market, account and order. Compute
  notional, risk/fee/opening reserve with integer quotient rounding from
  approved limit/ceiling, quantity, leverage and rates. Client claims must
  match; available custody is checked under lock. No debit to account total.
- Cancel requires an independently approved exact command, the same owned
  account/order, and its current version. It releases only the order's
  remaining holds, preserving position collateral and cumulative filled
  quantity. Separate reserve and cancel receipts and balance deltas are sealed
  atomically. The occurrence (position opening) comes from a separately
  authoritative execution transaction; reserve/cancel do not synthesize a fill.
- Exact sealed replays do not write money again. The authority checks the
  active release, writer identity and token digest under DB lock; a deferred
  DB-clock check protects the actual commit. A newer writer generation requires
  a new fence token. Absent or expired authority does not admit a replay.
  The outer canonical procedure must hold success until SQL Commit confirms;
  the internal helper's result is not by itself a committed receipt.

## Narrow opening fill candidate

The companion SQL `internal/repo/sql/futures_v2_ordinary_opening_fill_v1.sql`
consumes exact, independently provisioned two-order fill evidence under the
same wallet-owned lease. Both legs must be ordinary **openings** on fully
backed owned orders, with both current versions and cumulative fills, distinct
accounts, execution inside the owned limits and at the resting maker's limit,
and policy maker and taker execution rates exactly zero on both legs. Actual
fill price and quantity determine entry risk and fee reserve; a leg and its
remainder may not consume more than its own holds. It creates two true owned
position holds, updates both orders, reconciles each aggregate custody balance
and seals the immutable receipt/outbox in one transaction. No cash changes
owners and no opening execution fee is collected in this narrow scope.

No API or matcher can invoke it by installing these files. Neither opening
trading nor custody enrollment should be enabled without fully supported and
verified close/exit and recovery paths. This candidate is **not a complete
trading lane**: it does not process standard fee-bearing opens, reductions or
closing P&L, nor use or allocate any prefunded ordinary clearing balance.
Independent proof provenance and the production release manifest are not
provided by these primitives; the fixture deposits synthetic approval records,
not synthetic post-fill wallet inventory.

## Required operator evidence, not provided by installing SQL

1. Reviewed canonical database migration/schema exports, matching role and
   exact storage layout, named wallet-operator custody and rollout owners,
   and V1 account quarantine/drain/recovery. This migration temporarily
   requires the NOLOGIN wallet owner to have trigger installation permission on
   the aggregate table and the minimum select/update rights on needed columns;
   the deployment owner reviews these and revokes installation permission after
   installation. No public execute, no direct role at the approved matcher, no
   legacy bypass through role inheritance, replication settings, truncate,
   owner membership or privileged changes. Do not install in production as an
   experiment: enrollment would intentionally block unsupported writes.
2. Actual authoritative account and order authentication/intent producer,
   independently signed pricing and effective fee policy, canonical exact
   release approval, and ownership fence linked to the one standard matcher
   release. The new lease inventory must not become a competing second writer
   fence. The direct SQL helper is owner-only; the separate mTLS wallet endpoint
   has not been routed to it.
3. Verified canonical standard execute, fees, collateral transfer, any
   realized P&L, ordinary clearing allocation/funding, and restart, settlement,
   reconciliation and rollback for all approved order and contract types.
   Funding is not made available by this migration. Neither Market/Cross nor
   BI2X, liquidation, ADL and bankruptcy are enabled. Do not erase cohort/hold
   state or fall back to V1 to make an unsupported workflow pass.

## Local proof

```sh
/bin/sh internal/repo/testdata/run-standard-order-holds-native.sh
```

The script allocates a fresh private Unix socket and PostgreSQL cluster and
loads the candidate migration against standard-shape disposable wallet rows.
Tests cover exact hold, cash/position reconciliation, denied legacy writes,
preservation of other accounts and Spot, two distinct contending reservations
for one wallet with one durable winner, actual transaction Commit failure when
the writer's lease expires, original receipts after a PostgreSQL restart and
changed/replayed command parity. The half-fill comparison now invokes the
wallet execution procedure using two actual reserved orders. One BUY is half
filled, the SELL fills, the cancel releases only the BUY remainder, both
position holds remain unchanged and one committed outbox record survives.
A stale SELL version on the second leg rolls back the BUY leg as well. Test
identities, funds and independent proof are synthetic; no real matcher
publication, customer flow or supported closing policy is implied.
