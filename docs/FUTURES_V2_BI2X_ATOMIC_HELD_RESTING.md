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
