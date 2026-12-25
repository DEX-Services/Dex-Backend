# Fee-aware dedicated stock opening source (V1 outer protocol)

This is a source-stage milestone, not an installed or executable production
feature. Existing stock V3 zero-fee and BI2X marked V4 are unchanged. The
new outer protocol `STOCK_FEE_V1` wraps exact original typed V3 order-plan
bytes; those inner bytes alone must never authorize the fee lane.

## Exact policy and atom logic

The new bounded wire validates full exact owner/symbol/release policy-source
evidence, global and symbol rates, actual verified account class, actual
account discount input, referral source and independently approved recipient
custody prehead. Either positive symbol rate selects both symbol rates (the
other can be zero), otherwise both global rates. Effective rates use floor
discount multiplication; trusted platform desk exemption and PropFirm master
exclusion require actual protected evidence, not an owner identifier prefix.
The referral share uses floor fee × approved share /10,000. Treasury receives
exact residue, in independently enrolled nonspendable custody, not a public
or legacy wallet. No rates, recipients, funding, keys or roles are supplied.

Opening fee reserve: ceil(ceiling notional × max effective rate /10^8);
this is separate from risk margin and position bankruptcy fee reserve.
Actual fee: ceil(floor(q8 × execution-price8 /10^10) × effective role rate
/10^8). Per-component shortfall (including one atom) refuses the entire
future plan. No reserve/cancel fee. The pure canonical plan verifier binds
outer policy, owner and maker consent independently, including original
terms signatures. It cannot establish current source, signer custody,
actual role privileges or actual commit.

## Native source prerequisite

The source migration `internal/repo/sql/futures_v2_atomic_fees_v1.sql`
contains a **hard unconditional installation refusal**. It stages actual
fee-aware opening-leg logic, not a fake positive executor:
- intended fresh-only scope and immutable exact outer-plan/terms/ordered
  effect-role admission;
- separate opening fee hold and exact native fee arithmetic;
- actual locked order, existing dedicated custody and current policy/lease,
  original inner approval and actual order/lot/residual accounting;
- independent recipient nonspendable credits matched to exact actual
  terms/custody prehead; original per-leg native receipt and original
  recipient posting bytes in the same transaction; no new public or
  legacy balance credit;
- ledger conservation, per-component one-atom refusal, and deferred
  end-of-transaction checks for matching original fee plan/witness, peer
  leg, exact recipient credits and current approvals.

The schema/source **is not ready to install**. The full independent
fee protocol must first implement and review exclusive same-custody mode
admission (old zero-mode writers cannot touch fee mode), globally distinct
recipient custody claims across lanes, actual protected original plan
signature/intake and current source proof, single transaction FIFO
orchestration/reserve/remainder/cancel, exact actual fee-aware original
outcome including both leg/posting bytes, versioned Book/source/outbox
and independently signed recovery; exact current-byte replay with no
second debit. Both sides' original maker/taker fee and custody transitions
must be bound to these outcomes and actual independently verified native
head. Recipient proof remains a real separate scope; no generic signer,
ambient role or fake callback. Fee-bearing close/partial, Cross, BI2X fee
mode, liquidation/ADL/reserve and bot fee mode are not implemented by this
opening component. Hard stop cannot be lifted merely because the pure
wire tests pass. No DDL, native DB, service, deployment or real funds
authorized by this source.
