# Standard Futures V2 publication reconciliation (not active)

This optional owner-installed PostgreSQL journal records reconciliation of
**explicitly staged, committed ordinary owned opening receipts**. It does not
run on startup, grant privileges, alter a wallet balance, by itself mount an HTTP path,
send an event, connect to a broker, attest an external response, fan out to
WebSocket clients, or report live delivery. It does not handle closes.

1. The migration owner stages an exact canonical wallet effect and command
   digest, under the same approved release/contract and a currently approved
   destination. It must resolve both the immutable wallet receipt and its
   independently prepared owned-opening proof. Supplying another contract,
   an unapplied effect, or a different command digest does not stage anything.
   Restaging the same event returns the same index. The internal evidence
   envelope contains the original effect, evidence, trade, candidate and wallet
   digests and original writer generation. It carries no customer identity or
   authorization credentials. Its exact deterministic PostgreSQL JSON bytes
   are stored and hash-bound, carried as hex; do not reserialize them.
2. An explicitly granted dedicated PostgreSQL login role and current scoped
   publisher grant may read the next outstanding envelope and the durable
   acknowledged cursor. Identity is bound to PostgreSQL `session_user` and an
   approved grant token digest, release epoch, contract, destination and active
   release fence. Run calls in bounded serializable transactions, over
   independently authenticated verify-full TLS; commit before treating a call
   as completed. The dispatch index orders **journal intake only**. It does not
   encode trade chronology or an external broker offset, and its absence does
   not prove every wallet receipt has been staged or delivered.
3. The publisher cannot stage an event, write a cursor, or register destination
   evidence. A separate trusted evidence importer must authenticate the
   destination's actual receipt independently and place its verified evidence
   reference and digest into the owner-controlled attestation table. That
   importer and its approved verification policy **are not implemented** here;
   an operator marker or a caller-supplied broker offset is not proof. The
   publisher may acknowledge only the next exact persisted effect/event digest,
   destination receipt reference and attestation digest against that evidence.
   An acknowledgement atomically advances one cursor index and is recorded as
   `attestation-recorded`, without asserting downstream client receipt.
4. Reconcile ambiguous results by the exact identity. After reconnect or grant
   rotation, exact retries under a current same-destination grant return the
   original acknowledgement and original acknowledging generation. Stale,
   revoked or expired grants fail, including expiry at COMMIT for a new ack.
   Staging and receipt/attestation/ack records are durable; no delivery is
   inferred from the existence of an opening receipt or outbox reference.

The journal migration does not provision publisher identity, clients, role
grants, or network listeners. The separate opt-in transport is described below. Production would additionally need independently approved
publisher identity, secure connection configuration, evidence importer and
signer/destination validation, a broker and payload schema plus consumer
deduplication/fan-out evidence, proved complete source intake and a rollback
rehearsal. Do not treat a synthetic fixture attestation as a real broker
response, or use this journal for critical live output before those gates.

Disposable native check:

```sh
BITDX_NATIVE_STANDARD_PUBLICATION=1 \
  /bin/sh internal/repo/testdata/run-standard-canonical-treasury-native.sh
```

The runner commits an actual synthetic-user canonical opening, stages only its
exact receipt, reads as a dedicated login over TLS, refuses self-attestation
and changed/out-of-scope requests, rolls back an acknowledgement whose grant
expires before actual COMMIT, then verifies one cursor movement and exact
replay after PostgreSQL cold restart and grant rollover. No broker is invoked.


## Optional private transport

Only the separate standard `futures-v2-wallet` command can explicitly mount
`POST /internal/v2/futures/publication-authority`. The public backend and
default configuration do not register it. On the private listener, provide
`publication: {enabled, databaseDSNFile, grants}`. Every grant pins exact
`contract, clientURI, releaseRef, releaseEpoch, destination` in the already
configured release, with publisher SPIFFE leaf identities distinct from
the wallet server and all matcher identities. The existing bounded private
listener requires mutual TLS 1.3 and separate trusted server/client roots.
Browser credentials and matcher/gateway headers are rejected.

The transport requires the separate opt-in SQL dispatcher migration and
one protected verify-full PostgreSQL DSN for
`bitdx_futures_v2_publication_caller`. A reviewed operator grant must allow
only the pinned dispatcher (no base table, owner, direct read/ack, or other
authority grants). The application checks the catalog each transaction;
a revoked or excess grant is unavailable. An independent current publisher
grant is separately checked in SQL against workload scope, destination, the
exact role, opaque token digest, publisher epoch and release fence. Publish
credentials travel only on this TLS path and are not logged or returned.

- Headers: exact `X-BitDx-Publisher-Epoch` and `X-BitDx-Publisher-Token`.
- Read body: `{operation:"read",symbol}`. Reply is the current `cursor`
  and `destination`, with optional next `dispatchNo,effectId,eventHex,eventDigest`.
  Hash and embedded exact scope are checked. The bytes are an internal
  reconciliation envelope, not a public or broker payload.
- Acknowledge body: `{operation:"ack",symbol,dispatchNo,effectId,eventDigest,
  destinationReceiptRef,attestationDigest}`. Only previously independently
  verified evidence may be acknowledged. Reply gives the original grant
  epoch, exact receipt ref and event, and whether this was a replay. Status
  is `attestation-recorded`, never a claim of direct delivery. Successful
  reply happens only after a confirmed commit; unavailable responses require
  same-identity retry or reconciliation.

```sh
BITDX_NATIVE_STANDARD_PUBLICATION_HTTP=1 \
  /bin/sh internal/repo/testdata/run-standard-canonical-treasury-native.sh
```

This test exercises the real mTLS handler, catalog-pinned dispatcher and
native PostgreSQL grant. The operator proof is synthetic test data; no live
evidence importer, broker, or public client took part.
