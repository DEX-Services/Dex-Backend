# V1 wallet retirement source counts (read-only, unsigned)

This is a bounded wallet-side companion to the engine checkpoint count and
the independent all-source retirement verifier, not a runtime signer,
retirement record, or proof that any V1 contract was drained.

The actual legacy wallet is keyed by user and market type. The FUTURES row
has cash/locked columns for BI2X, BI2XUSD, BTC, USDC, and USDT, but no
authoritative order identifier, contract, or V1/V2 tag. A BI2XUSD lock is not
attributable to BTC, BI2X, another Futures contract, or a particular order or
position by looking at that row. Legacy lock/unlock and settlement
idempotency records are completed operation fingerprints; none describe the
current per-contract outstanding wallet posting queue. No order, position
or cash attribution is inferred from keys, assets or historical receipts.

The output lists all ten canonical contracts in exact order and explicitly
uses null for each per-contract wallet order hold, position hold, cash and
pending posting count. A separate observed aggregate reports nonzero cash
cells, positive lock cells and invalid cells per asset for the exact
FUTURES wallet type, unknown market-type rows, and separately counts
historical unattributed fill, lock, and unlock completion receipts, plus
unknown fill-fingerprint rows. An observed locked zero in a covered asset
column is exactly that, not zero V1 positions, claims or posting exposure.
Corrupt cash/lock cells result in null, not a misleading net total.
No account, order, wallet or idempotency identifiers leave the source.
The non-wallet engine, Kafka/history, production deployment and authority
for actual V1 cutover remain separate unavailable proof sources.

The code does not install the optional SQL or register a service. In an
explicitly approved environment an independent wallet evidence owner must
provision a fixed NOLOGIN role that can only SELECT the two exact wallet
tables, plus a separate mTLS aggregate-only login. Runtime refuses direct
raw read, write, ownership, extra procedure, no TLS, TLS without client
certificate, fallback, ambient temporary table privileges, missing source
tables, or row-level projection. The collector requires two short read-only
serializable snapshots with matching exact count commitments and a
directly pinned, unexpired independent Ed25519 declaration binding release,
legacy generation, engine checkpoint, all ten symbols and the separately
approved expected wallet head. V1 wallet does not expose a native durable
writer generation: the imported fence generation is explicitly marked
external and must not be mistaken for a database proof of a stopped writer.

The exported commitment hashes exactly the displayed projection and scope,
rather than a raw database inventory or formal completeness attestation.
No signatures, live ACLs, source stops, or count approval are issued by the
collector. The native test creates only isolated synthetic rows and
certificates; production requires separate authorized source setup and
independent review.
