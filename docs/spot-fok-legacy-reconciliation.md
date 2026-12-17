# Legacy Spot FOK reservations

A historical lock receipt identifies the order ID and the wallet asset and amount
originally locked. It does not prove the amount still owned by that order.
The legacy wallet used pooled reservations, so later unlocks or debits were
not consistently recorded against the originating order. A matching engine
journal entry or a pooled locked balance cannot fill that evidence gap.

The wallet leaves a legacy release pending or blocked when it cannot find
the current order-owned reservation. A matching historical acquisition receipt
now produces a distinct reconciliation reason. Missing or mismatched historical
evidence and inconsistent owned rows are also reported separately. None of
those outcomes applies a release, creates a reservation, or leaves an applied
idempotency receipt.

For a held case, reconcile the exact order, account, Spot market, asset, and
remaining raw units using independent authoritative order-level accounting and
wallet history, including any later consumption or release. If complete
order-level evidence is unavailable, keep the release on hold. Do not treat
a matching receipt or pool balance as approval, seed a presumed reservation,
or clear the wallet's pooled locks. Any corrective custody operation needs
separate review and an authorized reconciliation procedure; this change
introduces no override or automatic backfill.

For a release candidate, test with synthetic accounts and a fresh disposable
PostgreSQL database in an isolated environment. Run the focused legacy
diagnostics/reconciliation tests and the existing normal owned release and
settlement tests. Confirm legacy cases leave all funds and receipts unchanged,
current owned releases still apply exactly once, and restarts only process
releases for which ownership is independently proved. A normal restart does
not establish recovery from a forced interruption.
