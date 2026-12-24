# V1 retirement queue sources: bounded PostgreSQL count projection

This optional read-only collector is not a deploy, independent retirement
attestation, or authorization to stop/drain queues. It never replays a job,
deletes history, writes wallet funds, contacts Kafka, or signs output.

The actual reviewed scope is the colocated public PostgreSQL native engine
and backend schema: `engine_state_meta`, `settlement_journal`,
`attachment_outbox`, `event_outbox`, `pending_backend_sync` and
`engine_backfill_failures`. A missing table, split database, RLS source,
unknown owner/reader or missing scoped grant refuses the projection. It does
not reinterpret an unobserved source as empty.

- The event fallback rows are outstanding local PostgreSQL persistence
  work. Their exact typed outer FUTURES symbol/market/event shape can be
  counted by one of the ten contracts. Malformed or unrecognized rows are
  unknown. No local row is a broker delivery acknowledgment.
- Protective attached work separates pending with an exact applied-parent
  body proof, pending without that proof, installing, and blocked. Named
  FUTURES attribution requires concordant native row/body identity in this
  source. Unknown active and other-market work are separate; done is only a
  historical counter. The observer does not arm or validate any protection.
- Current settlement journal pending and blocked differ from historical
  applied and aborted. General batches do not have a universally
  authoritative contract field, so these counts stay unattributed. Each
  distinct queue remains independent; overlap is not summed as unique work.
- Engine-to-backend retry and backend-to-engine backfill are actual
  outstanding records. Their own explicit FUTURES bucket is not a contract;
  generic, other-market and unknown rows remain separate. No current remote
  processing, worker queue or backend wallet side effect is inferred.

Collection requires a separately pinned short-lived independent Ed25519
fence specifying known legacy generation, tracking and last-flush, exact
ten Futures, matching approved engine/wallet count heads and the expected
queue projection head. It compares two repeatable read-only serializable
observations. The projection hashes counts and native metadata, not raw
identities or a full committed-state history. Engine generation and flush
are read from native state; the stop declaration still comes from outside
the collector. A dedicated mTLS count role may read only the aggregate
function, not underlying tables, rows, payloads, or account/order IDs.

Kafka acknowledged/pending and nonlocal/in-memory worker jobs are explicit
null. Even a zero in every native queue would not prove all V1 processing
drained, that Kafka is caught up, that custody migrated, or that V1 can
retire. Those require separately approved signer and source proofs.

## Offline correlation with wallet counts

`CorrelateV1RetirementCountObservations` rechecks the two independently
provided, directly pinned, unexpired signed expected-head fences and the
actual unsigned projections. It requires distinct pinned public keys, the
same release/epoch/generation/fence instant and engine checkpoint, and the
queue's approved wallet head equal to the recomputed wallet count head.
It rejects mismatched commitment, out-of-window observation, different
contract roster, invented wallet attribution, or invented Kafka/nonlocal
counts. A correlation may contain nonzero observations; **it is not a drain
check**. The result is unsigned and `CanRetire=false`. Actual independent
custody is not established merely by distinct keys, and caller-provided
signed fences or correlation do not prove a current external writer stop.
This helper does not collect additional data or write to any source.
