# Partial voluntary paired close: no current production-compatible primitive

The current normal V2 close transport does **not** implement this. Do not change
`FullLot`, reuse the current endpoint under a different meaning, represent a
partial cancel as a position reduction, or split an economic close into fake
orders or hand-created lots.

## Why the existing candidate cannot do it

1. `futures_v2_ordinary_paired_close_v1.sql` adds an exact
   `ordinary_position_holds_v1.lot_version=1` constraint. A position's entry
   notional is generated from its entire current raw qty. Only opening fill
   inserts lot rows; no reviewed close decrements or versions one.
2. `approved_close_lots_current_v1` requires both native qty values equal the
   two separately approved identical execution sizes, checks the two owned lots'
   versions and zero-rate policy, and refuses another proof sharing either lot.
   The effect key binds the pair of lot IDs and versions, not a sequence of
   independent slices. Existing confirmation cannot attest a new residual.
3. `verify_ordinary_closed_leg_v1` independently selects the full exact lot
   for update, computes P&L from its entire entry notional and compares losses
   to its full position risk. `apply_ordinary_paired_close_v1` posts each entire
   position hold release and deletes both position rows. The receipt has released
   amounts but no before+after residual qty/version/basis/risk/fee ledger. The
   standard and dedicated BI2X transport both use this same canonical core;
   BI2X still imposes its separate roles and signer/policy.
4. The normal product uses per-contract clearing principal/surplus with balanced
   three-party cash audit, shortfall refusal and existing funds checks. That
   cash audit is useful, but it does not allocate the posted risk, fee reserve
   or entry cost between a released slice and the remainder. No fee or rounding
   rule is proposed here.

## Required new native primitive before safe implementation

An owner-installed, separately reviewed serializable wallet path must bind two
independently approved voluntary Isolated Limit GTC zero-closing-charge slice
intents, exact contract/release/writer/checkpoint, both existing lot versions,
a single requested execution size less than **both** exact current lot sizes,
and immutable effect/trade and candidate identities. No unilateral or
unmatched exit is included.

One transaction rechecks current fenced authority and no incompatible pending
proof, locks the specific positions and accounts plus the same-contract
ordinary pool, CASes the versioned lots, and releases only the approved slice
while retaining both residuals. A signed, specific allocation policy must state
precision, loss/risk caps, and deterministic independent allocation of entry
basis, released/retained risk and fees, including rounding/last-slice residue.
For each component the prior value must equal released plus retained; total
cash deltas across the two owners and their own contract's pool must sum to
zero. The opening fee already paid is not a new closing fee. No fee-rule change,
implicit cross-contract draw, or customer-available collateral assumption.

The native receipt must preserve exact pre/post lot qty/version, entry basis,
risk/fee held, realized P&L, clearing principal/surplus, exact observed writer
generation, trade and evidence identities. Publish at most one *logical*
independently observed outcome. Burn or retain pending approvals as explicitly
specified; ambiguity never approves a second slice. Signed native recovery must
restore both residual lots and the immutable slice receipt and prove cold restart
replay performs no additional postings. A future second non-conflicting slice
uses the new lot versions. A stale book, prior versions, same key with altered
terms, insufficient approved loss risk or clearing atom, or stale authority
must have no economic effects. Do not modify the signed evidence layer to waive
missing native data.

## Reproducible safe falsifier (fixture-only)

This adds one optional test branch to
`internal/repo/futures_v2_bi2x_held_close_native_test.go` in the already
disposable shared canonical PostgreSQL fixture. Use exact prepared native
fixture distro and least-privilege localhost roles, not a live database or
new production privileges. Enable the branch with:

```sh
BITDX_BI2X_HELD_CANCEL_NATIVE=1 \
BITDX_BI2X_HELD_CLOSE_NATIVE=1 \
BITDX_BI2X_HELD_PARTIAL_DENIAL_NATIVE=1 \
BITDX_BI2X_SHARED_TEST_PORT=<isolated-unused-port> \
  /bin/sh internal/repo/testdata/run-bi2x-held-shared-native.sh
```

Select the approved isolated Sydney host only, using the reviewed prebuilt
runner, existing signed PostgreSQL binary/runtime, exact module checksums,
one temporary loopback-only PostgreSQL cluster, capped process tree and private
0700 files. Do not run against user balances. The harness establishes the known
current full-lot gated pair first without a mutation. Then independently signs
and stages a matching half-quantity pair against two real synthetic full lots
and holds. Explicit truthful `FullLot:false` must fail the reviewed request
contract. An exact syntactically full flag with the independently staged
half quantity (test-only falsifier, not an approved representation of a lot)
must pass the Go signature/shape check yet fail the native canonical lot
comparison and scoped prepare with zero writes to proofs, economics,
receipt/audit and outbox. Both 1.0 synthetic lots must remain. The verified
full-lot workflow that follows still has to settle/replay using its exact old
narrow policy. Passing this test proves **denial only**, not partial settlement.
