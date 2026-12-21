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

### Isolated proof status

- Native PG18 common cash fold/insert hold: real existing demo v1 receipts
  reconcile to the physical dedicated pool; hypothetical mixed histories are
  validated, and both new economic insert entry points refuse.
- Native PG18 residual proof: opening anchor from a real native demo lot,
  followed by hypothetical partial and terminal re-close evidence; exact
  residual collateral and terminal zero were projected, not posted.
- Native Sydney wire fixture: the unmounted
  `internal/futuresv2wire/bi2x_residual_publication_v2.go` parser verified
  canonical synthetic recovery and separately signed observer test vectors.
  It rejected the wrong contract/identity/digest/dispatch, stale scope and
  lot version, legacy/preview aliases, and broker acknowledgment. No broker,
  database writes, or production roles were involved in this wire fixture.

The next executable integration is one disposable wallet transaction with
both exact scoped positions and authoritative same-contract custody, a shared
commit invariant for v1/v2 receipts, and a distinct terminal receipt. Only
after those amounts and authorities agree can the native recovery reader and
Kafka observer verify that actual committed effect.

### Guarded custody-permit transition (additive candidate)

`futures_v2_ordinary_partial_cash_permits_v2.sql` adds the immutable V2
authorization/posting/consumption records and the private exact permit
contract. A permit binds the effect and side to exactly one database
transaction, owner, currency, market, and before/after total and locked
balances. A consumed permit leaves an immutable witness and cannot be
re-issued for the same effect and side. At COMMIT the deferred V2 check
requires three consumed balanced postings, both exact residual CAS seals,
the current fenced independent authorization, and the real same-contract
cash head. No V2 permit can be issued through an existing role. A
separately journaled, irreversible V2 revocation updates a physical per-effect
fence version: a future serializable writer must lock that exact current
version, not just check for a revocation alongside an unchanged approval row.

The new per-receipt deferred functions **do not replace** the old balance and
pool triggers. Existing v1 operations use precisely the original function
bodies. The held V2 receipt, authority, and CAS insert guards are still hard
denies. The isolated package explicitly compares the existing V1 function
definitions and tests legacy positive/cold replay alongside rejected V2
posting/permit attempts. It does not exercise positive V2 physical posting
or a successful V2 permit consumption.

The first integrated posting migration must provide the physical active
residual CAS rather than hand-populating its proposed seal table. It must
also make legacy reads fail closed once an affected lot transitions, and
route every relevant collateral tally through the correct authoritative lots
without omitting them or double-counting their old state. Integrate terminal
re-close receipts and their verified native reader before opening any of
the current hard guards. Do not add a permissive branch to the existing
balance trigger independently.
