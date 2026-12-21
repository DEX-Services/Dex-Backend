# Held-only BI2X atomic LIMIT GTC candidate

This candidate adds a native wallet transaction and an explicit typed internal
client, not a matcher registration, private HTTP listener, public API,
release approval, automatic migration, production SQL grant or fund action.
It has no path for a crossing order, fill, cancel, close, Market, leverage
above 50, Collateral Cross, a non-BI2X contract or alternate book/wallet.

- Install only after the independently reviewed shared-ledger BI2X, close and
  read-only inspection migrations, in that order. No live install performed.
- Separate scoped TLS PostgreSQL login can call exactly the atomic procedure;
  it cannot read raw tables, stage minting decisions or invoke prior dispatch.
  Independently approved trusted issuer and wallet policy must issue and stage
  one distinct exact `BI2X_HELD_RESTING_ATOMIC_PLACE_V1` decision, not upgrade a
  PREPARE_ONLY review. The typed client validates independent mutation signer,
  exact mark signature and original source timestamp, typed review consent,
  and the independently signed drained checkpoint before transaction commit.
- The same canonical BI2X lease row serializes wallet mutations, checkpoint
  inserts and the atomic decision; actual BI2X mutations and checkpoints
  bump its MVCC version to reject a writer waiting with a stale snapshot.
  Existing stock contract lock path remains untouched. Trusted authority
  must not mutate wallet/book state outside these canonical entry points.
- In one serializable transaction the wallet checks authoritative custody,
  latest exact checkpoint, full existing order inventory, opposite side incl.
  equal limit, account and current approval, then existing canonical reserve,
  exact empty-fill RESTING seal and immutable scoped audit. Deferred
  permission/expiry checks remain active at commit. Uncertainty returns a
  conflict/error; only reconcile the original ID, never create a new ID or
  fall back to V1. Exact historical replay makes no changes and preserves the
  original placement digest; current writer, runtime and revocation still
  gate it. It is a historical outcome, not a statement of current working
  order state. Inspection/confirmation endpoints remain read-only/closed.
- No independent approver/pin provisioning, actual release-bound BI2X custody,
  public activation, publish/rollback or full all-ten cutover is inferred.

## Dedicated private transport

`POST /internal/v2/futures/bi2x/held/opening/place` is only a constructible,
unmounted handler. Its direct TLS 1.3 caller must have a verified URI/leaf
SPKI distinct from the inspection and recovery principals and send the
exact current writer fence. This is not the old inspection or confirmation
URI; neither route can be replayed as a place operation. The request is
canonical JSON with one exact candidate, an independently signed mutation
authority, original ticket digest and the canonical exact reserve command.
Successful reply is the original immutable result, not a book arrival time.
Verified newer signed native recovery is required before adding the order to
a matcher mirror. A network failure must reconcile the original request; it
cannot authorize V1, another gateway or another client/order ID.

Isolated probe fixtures cover same-CA wrong caller/leaf, forged authority,
wrong generation, an actual lost response after commit, pre-expiry admission
versus exact terminal replay after expiry and a cold native PostgreSQL restart.
A separate lab matcher probe can validate a newer independently signed native
recovery checkpoint. No private listener is automatically registered, and
that fixture does not provision a live authority, custody or release.
