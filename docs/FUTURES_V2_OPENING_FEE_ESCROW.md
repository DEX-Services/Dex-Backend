# Optional ordinary Futures V2 opening-fee escrow candidate

This is a wallet-owner-only third migration after the order-hold and opening
fill candidates. No service installs it, receives Execute grants, reads it as
ordinary trading liquidity or activates a Futures contract as a result.
Do not install or enable it on the basis of these local tests.

## Scope and conservation

- Both legs are independently proof-backed ordinary Isolated Limit GTC
  **opening** orders in the approved crypto contracts, not BI2X. The wallet
  selects each order's original approved maker or taker rate, computes its fee
  from actual executed notional rounded up to individual BI2XUSD atoms, and
  uses only that order's prefunded opening-fee hold. No hard-coded assumed live
  fee rate, no double discount and no borrowing from position margin or the
  bankruptcy fee hold. Partial execution preserves the exact opening-fee
  hold needed for the remainder. An unsafe rounding/hold combination fails
  atomically rather than consuming another balance.
- Under explicit, unexpired per-release/contract approval, matching payer
  debits enter a separate, initially empty, **nonspendable fee escrow**. Gross
  fee receipt `revenueRaw` is what the two traders paid, not distributable
  platform revenue. The cash receipts and escrow watermark reconcile at
  Commit. Missing or expired custody approval, a transaction with a bare
  escrow credit, an escrow debit, or changed replay does not become an
  accepted value transfer. Zero-fee orders still do not require an escrow.
- Escrow is not ordinary clearing, insurance, bankruptcy reserve or general
  Treasury. It has no spend/withdraw/distribute function. The existing
  referral/affiliate and platform Treasury policies are unchanged. The wallet
  owner's incremental total-balance column grant for actual fee debits must
  be independently reviewed. The matcher, legacy app and ordinary clearing
  callers do not receive it, and the account-wide V2 custody fence remains in
  force on enrolled Futures wallets.

## What still blocks production

1. Production fee custody and coin identity reconciliation, approved rate and
   fee policy provenance, audited release approvals, independent DB and mTLS
   roles, and enrollment only after exclusive account ownership/V1 drain. An
   escrow approval reference is not proof of actual custody or lawful
   availability.
2. Reviewed allocation of escrowed funds to the existing authorized
   referral/affiliate/Treasury destinations. Where the standard wallet shares a
   Futures fee, route only the approved amounts, once, with independent backing
   and audit. Do not reinterpret gross fee as cleared revenue or direct
   Treasury top-up. An operational process must reconcile unknown outcomes.
3. Canonical ordinary closing policy, distinct from opening: owned lot version
   and exact signed prior/remaining entry and collateral, each side's realized
   P&L and closing fee, funds actually collected, the approved prefunded
   same-contract ordinary clearing source and limits, deterministic surplus
   accounting, and one atomic immutable receipt. Existing tagged implementations
   and this opening escrow are not that proof. No additional controls are
   supplied for recovery withdrawals, ADL, bankruptcy, Market/Cross or BI2X.
4. Verified production authority and fund segregation, complete matcher/wallet
   admission and recovery, and enable/restart/rollback on the exact current
   single-server release before any live activation. Do not allow users to open
   positions in a lane without an approved and tested close/exit path.

## Verification

```sh
BITDX_TEST_OPENING_FEE_ESCROW=1 /bin/sh internal/repo/testdata/run-standard-order-holds-native.sh
```

This runs the unchanged zero-fee reserve/open/partial cancel/replay cases plus
the optional fee extension on a fresh private Unix-socket PostgreSQL cluster.
In the rounded full-fill case 0.050001 BI2XUSD maker fee plus 0.090001 BI2XUSD
taker fee matched a 0.140002 BI2XUSD escrow credit. A second, partially filled
maker order retained its unused opening-fee hold until exact-version cancel.
Existing position holds and both collected fees were preserved. An actual
Commit after fee approval expiry reverted both legs, and a direct unmatched
escrow increase failed at Commit. PostgreSQL restart replay neither charged
nor credited again. The run has local synthetic custody and rate approvals
only; no production funds moved.
