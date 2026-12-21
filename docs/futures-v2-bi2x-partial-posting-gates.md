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

### Physical residual-head increment

`futures_v2_ordinary_native_residual_heads_v2.sql` introduces an immutable
opening anchor, a persisted per-lot head, and an append-only version history.
A staged version-1 head leaves the old position as the only active
position. The private activation path derives both successor steps from the
canonical slice receipt, independent candidate binding and the exact
e9dc8ac cash-intent postings **from the same transaction**. The old row is
preserved for audit and is value-preservingly MVCC-bumped before activation,
so a V1 writer holding an older serializable snapshot cannot delete it. A
new guard refuses later changes to a retired original. A deferred native
history check requires both the physical head and matching cash CAS seal.

This defines a distinct immutable terminal re-close receipt format but
intentionally refuses to insert it. No monetary writer, terminal payout,
signed active recovery loader, or Kafka route was mounted. Staging and cold
restart cannot be reported as positive activated CAS, payout or Kafka tests.

### Exact remaining integration

1. **Private wallet transaction.** Add the reviewed independently signed
   candidate/checkpoint intake and one transaction binder that issues both
   before/after cash postings from native receipts, invokes the physical
   CAS and consumes each exact permit in the shared wallet trigger. Preserve
   the original V1 and, when installed, Treasury permit branches. Replace
   the BI2X pool's deferred legacy-only receipt sum only after the combined
   invariant covers historical V1, V2 slice **and** separately typed terminal
   receipts. At present the old pool trigger correctly blocks V2 cash.
2. **Canonical collateral and terminal.** While staged, old v1 routes are
   unchanged. Once activated, use the canonical selected-lot data for
   wallet aggregate checks and block any unconverted writer for those
   accounts/scope. At least the hold/release reader in
   `ordinary_order_holds_v1.sql`, the opening-leg exposure and lock checks in
   `ordinary_opening_fill_v1.sql`, and the native cancel collateral checks
   in `ordinary_bi2x_held_cancel_v1.sql` still read the legacy relation.
   Current V1 close proofs require version 1; add a distinct approved
   terminal V2 cash/lot transition instead of forcing a residual into V1.
3. **Signed recovery and Kafka.** Extend the canonical recovery snapshot
   and pinned consumer so real active heads and typed terminal effects are
   recovered from the shared physical ledger; current V1 snapshot/outbox
   and held Kafka journal join only old position/close sources. Persist the
   typed independent observer's receipt for actual committed effects, not a
   direct ACK or a synthetic signature packet.
4. **Actual Sydney success criterion.** Use disposable canonical opposing
   1.0 lots at entry 80/100 with the already-certified zero closing-fee
   lane. At 110, an exact 0.5 slice would realize +15/−5 and reduce only the
   own demo pool 40→30, leaving 0.5 each with the exact retained locks.
   After a cold restart and independent new consent, re-close exactly that
   0.5; the expected pool is 20, both residual positions are absent, and
   the native wallet and Kafka observer each record two distinct immutable
   logical outcomes. Verify unchanged unrelated custody and no second
   payout after identical lost-reply retries. These numbers are test
   expectations, not observed partial payouts.

### Compound fixture-only approval and terminal cash bridge

`futures_v2_ordinary_compound_close_contract_v2.sql` cannot install outside
the owned local test database. It defines a fresh independently verified
demo grant covering two distinct effect/approval IDs, the same owner pair
and exact original versions, the recovery identity and one exact-currency
custody allocation. The terminal path may use that grant only when the
original slice's three permit consumptions and both exact next-version
physical heads exist. The terminal cash admission check binds the exact
funded pool/version, the two current head digests, quantities and entry
bases, and the terminal P&L under the same loss/zero-fee rules. The shared
movement projection preserves separate V1, slice and terminal identities
in the contiguous cash-chain calculation.

This contract layer by itself neither imports a signed grant nor consumes
terminal permits. The inserts remain hard denied unless the separate
fixture-only intake, native CAS and physical permit consumer described
below are composed. It neither replaces the legacy guards nor grants
access to an existing runtime role.

### Integrated terminal wallet body and opt-in bridge

The isolated-only `futures_v2_ordinary_native_terminal_permits_v2.sql`
contains the actual private terminal execution body: derive the two active
owner releases and the same-contract clearing posting from an immutable
terminal receipt; CAS both exact residuals to durable zero heads; consume
one transaction/account/market/currency/delta-bound permit per physical
wallet row; CAS the pool; and defer physical cash, immutable histories and
mixed V1/slice/terminal audit until COMMIT. Cold replay compares the exact
command digest, writer fence and original consumed permits and returns the
receipt without moving cash. No caller supplies arbitrary balance deltas.

The separate `bi2x_native_compound_wallet_bridge.sql` is limited to the
owned disposable database and requires exact legacy function fingerprints.
It puts the unified V2 permit fallback after all unchanged original
custody branches, and invokes mixed audit only when a scoped BI2X V2 receipt
exists. Default runtime setup does not load this bridge or grant a role.
The legacy regression loads this bridge to exercise existing V1 cash and
unauthorized-V2 refusal. A positive demo payout additionally requires the
separate independently signed intake and dedicated isolated writer.

### Complete isolated Sydney result

The disposable suite ran three fresh, serialized phases. The legacy
full-lot close and existing recovery/cancellation checks passed. The exact
one-atom-short terminal attempt failed closed after an approved slice,
leaving balances, residual versions and receipt/permit counts unchanged
relative to the pre-attempt snapshot. The independently authorized funded
path committed both a half-lot slice and the final half-lot residual close.
Wallet totals in BI2XUSD were long 100 → 115 → 130, short 100 → 95 → 90,
and same-contract clearing 40 → 30 → 20. The 8 and 10 remaining collateral
locks went to zero only at final close. The unrelated BTC clearing balance
remained 70. Both exact retries and the physical PostgreSQL restart
preserved the financial outcomes without a second debit.

The separately authenticated observer read four actual Apache Kafka 4.4.0
offsets (two intentionally duplicated logical events), verified the signed
committed-wallet event bytes and independently persisted exactly two
immutable receipts. Re-reading the same broker offsets after a physical
PostgreSQL restart returned the original first offsets rather than
creating new receipts. Native scope and fixture TLS 1.3 were checked;
plaintext was rejected. PostgreSQL/Kafka processes were torn down.

Verified whole candidate manifest:
`ea7d039ece77022de2e961f38c292c7d1412d428dbfb9fed6abe8dee21976336`.
This is an isolated BI2X exact-divisible, isolated, Limit GTC, zero-close-fee
paired-close result. It is not a production release, public route, real
funding authorization, or proof of Market/Cross, other contracts, or
nonzero-fee handling.
