# Optional ordinary Futures V2 paired closing and funded P&L candidate

`internal/repo/sql/futures_v2_ordinary_paired_close_v1.sql` is an opt-in,
wallet-owner-only candidate after the hold, opening-fill and fee-escrow
migrations. No server invokes it at startup, no matcher/public endpoint is
registered by it, and it grants no live caller. Do not use it by itself to enable
trading or to release funds.

## Narrow scope and committed effects

- Two previously funded, owned, opposite **whole lots** of exactly the same
  quantity on one approved crypto Futures contract. Two independent voluntary
  isolated Limit close order references, exact lot versions and owner/release
  identity, actual execution price/quantity at the resting limit, and the
  expected audited fill command digest are mandatory. Both selected closing
  rates under the pinned order policies must be exactly zero. No liquidation,
  bankruptcy, ADL, Market/Cross, partial/mixed close, BI2X, funding rate,
  simulated mark-price profit or realized loss beyond that lot's risk
  collateral. This deliberately does not close the fee-bearing production lane.
- Wallet accounting derives exact entry and exit notionals from authoritative
  lot and fill atoms. It applies each trader's actual P&L and releases the
  selected lot collateral, with no touch to unrelated held amounts. In one
  serializable transaction the remaining net uses or replenishes the approved
  same-contract ordinary clearing wallet. The immutable match audit records
  both parties, exact collateral released, balance before/after, and principal
  and surplus before/after. The dedicated clearing wallet is not a trader,
  general Treasury, fee escrow or insurance funding.
- Clearing starts from independently authorized backing already present in an
  exclusive wallet at the approved capped amount. Registration locks the
  existing amount, not a Treasury allocation, deposit, mint, top-up or proof
  of real custody; an approval with no actual cash fails. Later actual loss
  receipts first repay used principal, then excess is kept separately as
  same-contract surplus. For future gaps, consume that surplus before drawing
  principal. If same-contract funds are insufficient, neither position,
  payout, receipt nor pool posts. A different contract's balance cannot pay.
- The database enforces one atomic set of two trader postings and one clearing
  posting balanced to zero; permits bind to the actual prior/next wallet state
  and are consumed. Commit verifies custody, original pool backing, current
  approvals/writer, and the attributed ledger. Bare balance or pool
  bookkeeping changes do not create approved funds. Exact restart replay
  returns the prior receipt without a new posting/outbox. Caller delivery
  must separately hold all success until Commit is confirmed.

## Remaining gates

1. Verify real ordinary clearing custody, wallet denomination, independent
   Treasury allocation and per-contract cap approval, authorized operator and
   nonsecret signed release/cutover evidence. The separately funded wallet
   used here is local synthetic backing. Do not transfer or move any live
   funds to perform a test. Unsupported modes and other protection pools stay
   outside this migration.
2. Independently provision and verify the real matcher-to-wallet close proof
   issuer and its ownership and permission checks, standalone registered
   standard V2 matcher/wallet backend, protected balances and receipt
   reconciliation, public/client publication, and exact production-build
   single-server enable, restart and rollback. Never silently fall back to V1
   or unlock an existing V2 lot to complete rollout. Server and frontend
   publication are separate decisions.
3. Independently approve and prove normal nonzero closing fees, partial and
   mixed open/close paths, per-lot remainder/rounding and fee custody, and
   authorized referral/affiliate/Treasury distribution. No real release with
   incomplete exit support. Bankruptcy, ADL, liquidation and legacy position
   migration are not ported or enabled here.

## Local evidence

```sh
BITDX_TEST_PAIRED_CLOSE=1 BITDX_TEST_OPENING_FEE_ESCROW=1 \
  /bin/sh internal/repo/testdata/run-standard-order-holds-native.sh
```

The freshly initialized private Unix-socket PostgreSQL run created 20 position
lots via actual prior reserve and opening transactions. In the BTC cases,
+30/−10 realized P&L consumed 20 of 40 prefunded; a later 30 net collection
repaid 20 and held 10 surplus; then +12 paid from 10 surplus and 2 principal.
A 40 gap against only 38 was all-or-nothing despite 100 isolated in ETH. A 60
loss against own risk of 50 was also rejected without ordinary or bankruptcy
cash. A bare pool bookkeeping increase failed at actual Commit. A PostgreSQL
restart replayed the same three receipts without extra payouts or touching
ETH. The test identities, proofs and funds are synthetic; no live changes.
