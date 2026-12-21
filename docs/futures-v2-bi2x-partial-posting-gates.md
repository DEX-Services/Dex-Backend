# BI2X partial settlement: held integration gates

The shadow close cash audit and residual lineage are **not** settlement. They
neither insert an economic effect nor open a runtime, signer, or publisher role.
Version 1 entry points, close guards, recoveries and receipts stay unchanged.

## 1. Durable residual authority

A position needs exactly one authoritative active owner/quantity/collateral
head. Seal the exact native opening identity and both owners' current heads
before the first slice. Atomically consume the prior heads and persist their
immutable successors. The guarded posted receipt schema and the typed
residual fold provide arithmetic evidence, not authorization. A v1-only
recoverer/closer must fail closed once a residual exists, not see the old v1
quantity or apply a new trade. Keep legacy rows/receipts for audit. At terminal
re-close, consume the remainder and keep the terminal receipt; include a
position in the active snapshot only while its verified head remains active.

Use a separate audited terminal receipt format (not a partial receipt with
zero remainder) and independent owner consent for the current lot versions.
First support only the certified zero closing charges, exact-divisible,
voluntary paired Isolated Limit GTC case. A larger product scope is a separate
policy decision.

## 2. Atomic custody and exact replay

Use one SERIALIZABLE authority transaction, with current fenced approval,
separate writer/independent proof roles, current checkpoint, and the two
exact owned lots. Check no incompatible current close proof; lock the scoped
pool, owners, and positions in a fixed order. Reconcile signed scope,
authoritative assets, both before/after heads, cash and three-party postings in
one commit. The deferred gate must join v1 full closes and v2 committed slice
or terminal receipts and reject a naked balance/pool write. Do not replace the
existing guard until the common invariant also covers historical receipts,
native collateral, custody identity, and all v2 receipt forms. Exact retries
return one immutable receipt after response loss and cold restart; different
bytes or obsolete/noncurrent approval cannot spend again.

## 3. Signed recovery and independently observed publication

Introduce distinct canonical typed effect kinds for a committed slice and a
terminal residual close. Bind both successors, the original opening IDs,
versions and lot-chain heads, the physical close cash-chain head, candidate and
command digests, and the full release/contract/writer/checkpoint scope. The
existing signer must never sign an unrecognized effect as a normal v1 close.
Use a separately reviewed release signature and matcher verifier for the
new format. This shadow SQL returns digests but grants no signing or broker
authority.

Publish from the durable committed economic receipt and bind an independent
observer's attestation to the existing approved destination and the exact
receipt. Broker acknowledgment alone is not custody evidence. One durable
observed logical effect must remain after lost acknowledgment and repeat delivery.

## 4. Required observed result before changing the guard

Run in one isolated Sydney PostgreSQL lane with demo funds only. From actual
paired native lots, commit an exact slice and observe one same-contract cash
movement, matching partial release, and two exact residual lots. Restart and
recover them from the signed native snapshot; re-close the residual under
separate consent and verify the final zero, cleared collateral and immutable
receipts. Repeat each request after deliberately losing a reply and restart;
cash, lots and event counts must not change. Test stale versions, underfunded
same-contract pool, wrong contract/account/writer, non-exact splits, revoked
permission, concurrent conflicts and delivery replay. Verify unchanged v1
full-lot replay and other books. Until this evidence exists, neither a shadow
proof pass nor old full-lot pass counts as #4d actual settlement.
