# Owner-only ordinary V2 placement and opening proof candidate

`internal/repo/sql/futures_v2_ordinary_owned_authority_v1.sql` extends the
opt-in canonical wallet/recovery SQL. It creates no authenticated external
issuer, listener, route, service credentials, caller grants, or market
activation. The standard matcher remains inactive: the SQL is not a complete
implementation of its gateway, lookup, sealed recovery and publication
interfaces.

## Exact bounded state transitions

1. A separately authenticated gateway/policy authority must independently
   verify the account, session authorization and approved policy, and record
   the immutable owned approval with exact account, client ID, contract,
   release/epoch, previously verified signed-checkpoint reference, price/
   quantity limits, fee and margin policy, valid-until, exact wallet command
   digest and gateway ticket digest. Neither an authenticated browser nor
   a matcher is entitled to insert an approval. The SQL compares the
   scoped current checkpoint reference; it does **not** itself verify the
   checkpoint signature or mint gateway authentication. The reviewed external
   producer must consume the independently signed recovery proof and commit a
   real authorization before invoking this primitive.
2. An exact current fenced writer and the matching gateway ticket may use
   the canonical order ID. The wallet code independently recomputes the
   opening reservation, validates the exact original command, and atomically
   writes the real wallet reserve receipt and its immutable **PENDING**
   admission mapping. Missing proof, expired custody authority, an unowned
   account, self-cross, stale or unresolved book, unsupported or over-limit
   math, changed replay or insufficient funds cannot produce a new accepted
   effect. A directly created raw open hold cannot be silently ignored.
3. Pending is not resting. Only the canonical uncrossed result can
   seal a resting placement; a terminal filled placement requires the
   actual committed wallet receipt. A crossing taker is pending until
   custody settles a verified fill, and the recovery reader refuses to
   hide it. Database triggers confirm writer fence and approval at Commit.
4. The wallet-owned opening proof factory binds the exact candidate bytes and
   digest, two currently owned orders/current versions/prefill counters,
   price-bounded quantity, separate accounts, an independently admitted
   pending taker, and the best sealed resting maker at its actual executable
   price. It does not accept an arbitrary match against a later queue
   position. The stable effect identity matches the current matcher
   convention, independent of new trade IDs after restart; changed
   candidate terms on that same identity conflict. The actual custody
   procedure still separately validates policy/holds, conserves money and
   atomically seals the receipt and outbox. The proof itself is not a fill.
   A nonzero execution-fee lane requires separate current fee custody.
5. This is regular two-sided, risk-increasing isolated Limit GTC **opening**
   match authority for verified crypto contracts, never BI2X, V1, order
   amend, crosses, Market, liquidation or bankruptcy. It does not resolve
   abandoned pending holds, mixed/partial closing fees, closing-order
   admission, allocation or live outbox delivery. A blocked pending order
   must be reconciled by a separately approved authority, not dropped.

## Disposable evidence and outstanding live proof

```sh
BITDX_NATIVE_STANDARD_OWNED_AUTHORITY=1 \
  /bin/sh internal/repo/testdata/run-standard-canonical-treasury-native.sh
```

This fixture uses synthetic preapproved gateway/checkpoint inputs and real
canonical PostgreSQL custody. It proves pending vs sealed, exact reserve,
blocked unauthorized account/ticket and unfunded attempts, canonical
price-time choice, exact match-proof retry, one actual fill/outbox, correct
resting recovery records, and exact reserve/seal/proof replays after a real
PostgreSQL restart. It does not verify the actual production signing or
gateway issuer. Before any deployment: independently verify authorized
gateway account authentication and signed policy and recovery issuers,
complete real matcher transport/cleanup and all required exit paths,
verify actual ordinary funds and approved release flags, then rehearse the
exact single-server enable/restart/rollback. No real approvals, money,
database/network settings, or live systems were used or changed.
