# Futures V2: optional owned-opening settlement binding

This local candidate binds the existing private mTLS wallet endpoint to the
canonical, already implemented independently prepared dual-opening
PostgreSQL procedure. It is not a rollout or complete order lifecycle.
The private CLI remains off by default. This binding cannot execute direct
reserves, cancellations, realized P&L closes, any drain, liquidation, or
Treasury transfer. Owned reserve and proof preparation remain on the separate
owned gateway. Existing V1 and generic settlement readers are unchanged
in behavior; the new path does not fall back to them.

The optional SQL is under
`internal/repo/sql/futures_v2_ordinary_opening_settlement_binding_v1.sql`.
It requires canonical wallet custody, holds, opening fees, signed recovery,
owned proof and admission already present and reviewed. It is installed only
by an approved operator, never through application startup. It creates no
login, grants no privileges, and creates no approval or funding records.
The new caller is distinct from Treasury, recovery, owned admission, and
publication. A reviewed operator may provision the new caller with schema
USAGE, SELECT on exactly the three owned-opening projections, and EXECUTE on
exactly the owned-opening ABI. Nothing in this candidate approves those
grants for a real environment. The adapter refuses excess privileges,
an insecure connection, and missing or inactive, expired or ambiguous scope.

A protected private listener configuration selects this ABI explicitly with
`ownedOpeningSettlement: true`, the restricted caller DSN, and both owned and
recovery services enabled. The existing private listener remains protected
by its independent top-level enable flag and mTLS grants. The opt-in release
rows start inactive and require explicit custody, cash reconciliation, writer,
recovery and procedure evidence. Operator evidence references are not
substitutes for those independent checks. The owner, active lease, release
approval, exact SQL-prepared command and independently prepared effect must
agree. The wallet commits both position/cash effects and immutable audit
together; the lease and release must still be valid at commit. Readback under
the current writer can return the immutable earlier receipt without replaying
the wallet effect.

## Disposable native reproduction

Run the existing temporary loopback PostgreSQL harness with
`BITDX_NATIVE_STANDARD_OWNED_HTTP=1`,
`BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF=1`, and
`BITDX_NATIVE_OWNED_OPENING_SETTLEMENT=1`. It exercises the private mTLS
wallet entry point with synthetic signed consent. It verifies default-off,
denied direct reserve and changed proof, excess PostgreSQL grant rejection,
release expiry at COMMIT without a position or receipt, exact replay and
writer succession. This is not proof of production Kafka, actual custody
or Treasury, normal startup enablement, or safe V1 handback after V2 writes.

## Exact candidate evidence and next review

| Evidence | Source and result |
|---|---|
| Wallet source | Backend code commit e957b3aa7640921a36524c2cba9885e07492843b, based on 3df4447. This follow-up updates test orchestration and this handoff, not wallet binary code. |
| Release artifacts | Local Linux amd64 private-wallet binary SHA-256 b23ef4ef9593964996afeced763a4e60fd55cbcf664a761e2cb27b764de57a77; arm64 SHA-256 360948bf79f46e9f4835138ed2f2cb3f3ef69e6057d206db04de1c744e908c13. Not published or installed. |
| Native wallet | Disposable PostgreSQL 18, verified TLS restricted SQL role plus private HTTP mTLS, synthetic signed account consent. Actual expiry at COMMIT left no position, receipt or audit. A changed proof, direct reserve, wrong authority and broader SQL grant denied; exact replay returned the original receipt. |
| Native matcher composition | Matcher 0298e6c780707333a87d45a0dd9f24c5d05b1164, real authenticated loopback POST /order, independent synthetic tickets, held BTC Isolated Limit GTC Book, new dedicated wallet binding, one committed fill and one wallet outbox, terminal seal. Successor writer 15 retained original generation 14. No V1 fallback. This run ends at the wallet outbox; it does not verify Kafka delivery for this newer binding. |
| Regression | Full backend Go suite passed. Independent native standard settlement, Treasury adapter and ordinary Admin read regressions passed on disposable TLS PostgreSQL. |

To reproduce the integrated row, use the above clean matcher commit and this
backend worktree. Set BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF=1 and
BITDX_NATIVE_OWNED_OPENING_SETTLEMENT=1 and run the matcher's
test/run-standard-wallet-owned-transport-native.sh with the backend worktree
as its argument. It creates only a local loopback test server and temporary
PostgreSQL resources.

**Live blockers, not fixture failures:**

1. The real public backend TradeServer.Order uses authenticated session claims
   with the legacy wallet reconciliation and standard Engine.SubmitOrder.
   It has no normal V2 independent intent verifier, staged approval issuer,
   or owned order handoff. Do not mint an approval from a legacy login.
2. Normal matcher startup still supplies no V2 activation provider. A verified
   separate release route, exclusive writer, read-only V1/custody reconciliation,
   safe exits, independent recovery approval, and approved delivery must exist
   before lifting the deny guard. The isolated held dispatcher is not startup.
3. Canonical cancel can release the remaining owned hold with an independently
   approved exact order/account/current-version intent. The native SQL
   primitive exists, but the approved normal cancellation intent producer
   and wallet/matcher cancellation handoff are missing. User normal cancellation
   authority cannot be replaced by a wallet fixture owner.
4. The paired close takes independent exact close proof for two voluntary,
   already-owned whole lots and zero closing fees. It is not a producer of
   those proofs; the production matcher/issuer and approved cash policy for
   real fees, partial or mixed closes, liquidation/ADL, and post-write recovery
   are not provided. Do not open new exposure when exit handling is incomplete.
5. Actual reconciled noncustomer BI2XUSD Treasury funding, per-contract
   allocations and limits, operator-reviewed database roles, release/TLS
   identities and Kafka scoped published/consumed receipt evidence are not
   proved by the native test. Reconcile drained V1 before activation. After a
   V2 effect commits, keep the contract fenced and recover forward unless a
   signed, reconciled handback is independently proved.

### Default-off normal HTTP bridge

The normal POST /trade/order handler now has an optional opening bridge. There
is no standard startup registration: the production server leaves the injected
bridge nil. Enabling it requires code-level operator assembly of an exact
release/epoch market allowlist, the existing role-scoped independently approved
issuer, and a held-only matcher sink. A public login or a browser-created
ticket is never approval. A browser may reference only an already staged
verified consent by its intent ID and digest; the gateway supplies the owner
from its authenticated session. The issuer's canonical approval and order
IDs and the exact normalized amount, limit price, direction and leverage
must match the pinned release, client order and account. Credentials are
not returned. A held-scope V2 request cannot call legacy balance reconciliation
or order submission, even when consent is unavailable, an outcome is unknown
or a receiver rejects it.

Assembly remains blocked: the production matcher has no real private
ticket-to-canonical-attestation resolver and main starts without a full
activation provider. The future sink must not be the generic legacy engine
client. Its approved receiver must independently resolve the exact opaque
ticket over a reviewed protected boundary using the active release and writer,
recheck the canonical owner/order/consent and exact normalized terms, reject
unheld scope and return only a durable bound outcome. No frontend change,
production route enablement, cancellation, closing, or fresh custody proof
is supplied by this bridge. The normal HTTP tests use an injected sink to
test routing and fail-closed behavior, not to claim real transport is ready.

### Default-off normal HTTP cancellation bridge

The normal POST /trade/cancel handler now has a separate optional held-market
adapter. Neither a request's authenticated session nor its intent reference
can create a cancellation approval. The configured sink must independently
verify the exact intent, authenticated owner, order, release/epoch, current
writer and expected order version, then commit and reconcile the native wallet
cancel before reporting success. The handler derives a stable correlation ID
and command digest from those exact terms and validates the authoritative
receipt, preservation of filled quantity and position collateral, release of
only the remaining order hold, and unchanged quote wallet total. The public
response includes only the original order ID, terminal status and filled
quantity. Lost replies get an unconfirmed response; retry only the same
order, version and cancel reference without inventing another intent.

Standard production registration leaves the cancellation adapter nil. V2
order IDs, requested V2 cancellations and explicitly held V2 symbols cannot
fall back to the legacy cancel operation. No live cancellation provider is
created by this code. The real matcher still needs its independently approved
cancel consent/intent producer, exact private ticket-to-intent resolver, and
a held cancel transport that binds its authoritative wallet receipt back to
the order book. It must reject unmatched retry or stale writer and must not
unlock separately after an uncertain wallet commit.

The normal HTTP race test exercises ownership, stale version, spoofed
ticket, preserved filled collateral, uncertainty, exact replay and rejection
of fabricated effects. The disposable native combined test adds
BITDX_NATIVE_STANDARD_CANCEL_HTTP=1 to the existing signed owned-opening
harness. In that test only, an independently staged synthetic cancel intent
for the actually partially filled order is executed by the canonical SQL
wallet operation through the injected fixture sink. The fixture drops the
first HTTP outcome after commit, restarts PostgreSQL, and rebuilds the gateway
and wallet connection before retrying. Production still has no corresponding
approved sink or cancel authorization producer.

### Standard backend release assembly

The standard executable reads an optional protected local release file path
from FUTURES_V2_GATEWAY_RELEASE_FILE before opening a database. No file means
default off. The file must be a regular non-symlink absolute path inaccessible
to group or other users; the parser rejects unknown or duplicate keys,
ambiguous encodings, unexpected scopes, and unreviewed BI2X. The supported
shape is version 1 with mode, exact releaseRef, releaseEpoch, comma-separated
symbols, and operatorApprovalRef (off mode carries only its version and mode).
These are routing inputs, not production proofs.

- **Off** leaves existing legacy routes unchanged for ordinary requests.
- **Held** fences only the listed Futures contracts. Normal order/cancel,
  attached order and the generic background reconcile-and-submit path cannot
  mutate or fall back for held Futures. Same-symbol Spot and other markets
  remain outside this scope.
- **Wired** requires one provider returning the independently approved issuer
  and both exact held-only opening and cancellation sinks. No partial path is
  registered. The provider must return the exact requested release identity
  and a binding-owned cleanup function, not merely non-nil interface values.
  A mismatch, typed-nil dependency, cancellation or failed preparation
  refuses both V2 routes, preserves the hold and runs any supplied owned
  cleanup exactly once. A provider that cannot return cleanup must release
  its own partial resources before returning. A successfully configured
  instance (including off) cannot be
  reconfigured; shutdown closes the binding once without restoring V1 for
  held markets. The release echo is only a wiring consistency check, never
  independent authority. The standard executable currently has no such
  provider and refuses this mode before database startup. In-process tests
  use an explicit synthetic provider only to verify the common registration.

A production provider still needs the authenticated matcher-only private
attestation resolver, approved issuer/consent and authoritative emergence of
the current writer, exact wallet/position and exit scopes, Kafka receipt path,
and recovery. The public backend does not open any new matcher transport,
credential fallback or live transfer during this wiring. Do not set the held
mode on a live market without the release cutover decision and verified
existing-order reconciliation.

### Private matcher opening-ticket resolution

The optional private wallet configuration openingResolver object contains
enabled and databaseDSNFile. It is off by default and also requires the owned
authority and canonical recovery modules. The wallet adds a separate private
mTLS POST /internal/v2/futures/owned-order/resolve route; the public backend
never serves it. The dedicated verify-full TLS PostgreSQL role
bitdx_futures_v2_opening_resolver gets only schema usage and exact function
execute for resolve_ordinary_opening_ticket_v1. No role, grant or approval is
created in the candidate migration itself.

Send canonical JSON fields in order: symbol, account, clientId, side
(LONG/SHORT), limitPriceRaw, qtyRaw, leverage. Headers are the approved
matcher X-BitDx-Writer, X-BitDx-Writer-Epoch (generation, not release),
X-BitDx-Lease-Token and X-BitDx-Gateway-Ticket. The pinned release/epoch and
private caller URI come from the configured transport rather than browser
claims. Only digest values for lease and ticket reach PostgreSQL. The
resolver validates exact already-issued approval and consent, current writer,
latest checkpoint and issuer grant and exact normalized account terms,
then returns the original command as JSON base64 bytes plus command digest
and expiry, with the pinned exact release/order/approval metadata.
It cannot issue, modify or execute anything. Admission still must recheck
current consent and writer at its own transaction commit.

The disposable signed native owned gateway harness adds
BITDX_NATIVE_OPENING_RESOLVER_HTTP=1. It exercises actual client certificates
and a separate restricted PostgreSQL connection. Independent issuance yields
the exact command before any holds exist; forged or absent ticket, wrong
mTLS identity, altered order terms, wrong writer lease and over-broad SQL
grants fail. Later terminal consent revocation fails under the still-current
writer. This is opening proof only, not cancellation or reduce-only proof,
normal backend routing, production startup evidence or deployment.

### Pinned private held-matcher opening client

The standard opening adapter now has a concrete outbound client for the
matching engine's private POST /internal/v2/futures/held/order, not its
legacy /order endpoint. It accepts one explicitly pinned private numeric
address, a reviewed CA, server name and matcher URI/public-key fingerprint,
and a separately pinned gateway client certificate. It requires TLS 1.3,
has no proxy or redirect handling, and never sends a legacy service secret.
The only order proof header carries the existing exact independently issued
opaque ticket. The client rechecks canonical order/approval binding on the
backend and exact pinned release, scope and deterministic order ID, quantities
and unique trade IDs on the confirmed sealed response. A route failure or an
inconsistent/unknown result must be reconciled against the original client
ID, never submitted to V1.

A real TLS test enters through the normal authenticated /trade/order handler
and crosses the concrete private client to a controlled synthetic matcher
peer. Invalid URI/fingerprint, a nonprivate address, redirects, changed order
and incoherent output are denied; the browser does not see the ticket.
The matcher workstream separately verifies the genuine held matcher handler,
read-only wallet proof resolution, exact canonical wallet and publication
integration. The standard backend provider remains uninstalled: opening
transport alone does not authorize normal startup, close/cancel, funds or
production cutover.

### Private canonical owned cancellation

Private wallet configuration optionally enables ownedCancel with protected
resolverDSNFile and executorDSNFile alongside owned authority and recovery.
The mTLS matcher may call /internal/v2/futures/owned-cancel/resolve or
/internal/v2/futures/owned-cancel/execute under the exact configured scope and
current writer. These are separate least-privilege verify-full PostgreSQL
logins. The resolver starts a read-only serializable transaction; the executor
alone can invoke the canonical wallet hold change. Neither procedure creates
a cancellation approval. The migration grants no login, installs no user
endpoint, and does not approve custody or trading.

An independent consent verifier must stage the immutable cancel approval and
the corresponding exact wallet hold intent for the original owned resting
order, full scope, account, expected current version, consent and canonical
command digest. Only that exact order’s unfilled hold is released. Position
holds, prior filled amount, and total remain unchanged. Receipt and exact
cancellation audit commit together; the writer and independent approval pass
deferred checks at commit. An exact prior committed effect under the current
writer returns the original audit/receipt with replayed=true; fresh
unauthorized, wrong account/version or expired/revoked approvals cannot
release cash. The read-only resolver returns a zero receipt before the real
cancel executes, never a synthetic terminal result.

The separate pinned backend client uses only private matcher POST
/internal/v2/futures/held/cancel, not legacy cancel. It reuses the independently
reviewed mTLS identity and validates the exact terminal response before the
browser gets a cancellation result. An authenticated public session is not
approval. The producer, provider and routing are not enabled live.

Disposable native proof: run the standard canonical treasury harness with
BITDX_NATIVE_STANDARD_OWNED_HTTP=1, BITDX_NATIVE_STANDARD_GATEWAY_HANDOFF=1,
BITDX_NATIVE_OWNED_CANCEL_AUTHORITY=1 and BITDX_NATIVE_STANDARD_CANCEL_HTTP=1.
It tests the default-off private mTLS resolver/executor against separately
staged synthetic evidence and an actual partially filled order. First result
is withheld after commit; two retries after actual PostgreSQL restart recover
one receipt, release only 22 BI2XUSD and retain 22 BI2XUSD filled collateral.
The standalone normal backend subprocess driver is for the matcher's real
private held fixture only; no production integration or activation is implied.

### Private approved whole-lot paired close

Optional private wallet approvedClose configuration takes protected
prepareDSNFile, executeDSNFile, confirmDSNFile and signerPublicKeyFile
(approved canonical Ed25519 public key). Owned authority and recovery must
already be enabled. No public /trade/order route or ordinary open endpoint
accepts a reduction. Three distinct exact PostgreSQL roles are checked before
the private matcher may use /internal/v2/futures/owned-close/prepare,
/execute or /confirm. The migration does not grant roles, produce approvals,
move Treasury funds, or enable anything.

The exact upper-camel matcher pair approval is signed under the established
BITDX_FUTURES_V2_PAIRED_CLOSE_APPROVAL_V1 domain. The wallet independently
verifies the signature. Its separately installed DB binding also requires two
independently staged owner consents and matching exact approval/signature
digests. Normal login, matcher service authentication, mutable order IDs or
a signed blob not independently staged cannot create consent. Both distinct
prior lots must match owner, scope, version and full quantity, the signed
economic position sides and resting maker limit, a live latest recovery
checkpoint, no open owned market order, and the existing zero native closing
rates. Writer generation is separate from release epoch. The narrow lane
does not support Market, Cross, partial, mixed, nonzero-fee, liquidation, ADL,
or a different contract's clearing funds.

Prepare binds the actual matcher candidate and immutable exact wallet command
before any settlement. Execute calls the existing canonical same-contract
cash procedure under the exact current writer and keep-until-commit
independently consented scope; the result and immutable audit are committed
together. A genuinely absent effect is attestable only for the current
approved writer and verified lots with no prior/conflicting preparation.
An unresolved preparation is not absent and must not be rematched. A
committed effect can be confirmed and replayed exactly; the canonical trade,
nanosecond timestamp, original generation and prior receipt are preserved.
No duplicate P&L, outbox or movement is created.

Disposable native test: BITDX_NATIVE_APPROVED_PAIRED_CLOSE=1 with
testdata/run-standard-paired-book-native.sh and the matching-engine checkout.
Real standard mTLS + distinct TLS PostgreSQL roles exercise a separately
signed staged pair, wrong consent/signature/peer and partial rejections,
pending cannot read as absent, +30/-10 P&L drawing exactly 20 of BTC 40,
unfunded 40 rejected with only BTC 20 available and ETH 100 untouched, and
exact original receipt after a real PostgreSQL restart. This does not supply
real consent production, cash, publication approval or rollout.

The deferred close fence also checks the shorter exact proof deadline, not
only the broader consent validity. A disposable test kept a valid canonical
cash execution open past the signed proof deadline. Actual PostgreSQL
COMMIT refused, both positions remained and no close receipt survived.

### Approved full-lot close publication lineage (optional)

Install `internal/repo/sql/futures_v2_ordinary_close_publication_v1.sql`
only after canonical approved paired-close, owned authority, and the original
publication journal/transport schema. It does not mount a listener, configure a
topic, grant a role, import recipient evidence, or modify wallet balances. The
migration adds a validated typed lineage foreign key before removing the
opening-only foreign key. Existing staged opening event bytes, cursors and
acknowledgements are not rewritten. If an opening ledger event does not match
its exact scoped receipt and command digest, migration validation fails.

The wallet owner may stage an independently approved canonical closing receipt
only if its release, contract, effect, command digest, recorded writer,
candidate, preparation, immutable close audit and exact wallet receipt agree.
An unfunded, uncommitted, or altered effect cannot be staged. The private
publisher receives the original canonical UTC execution timestamp, event
digest and `owned-closing-receipt` lineage, but cannot acknowledge the event
without a separately recorded recipient attestation. Reconciliation by exact
effect returns the same dispatch, and recorded acknowledgements replay without
moving the cursor again. Staging is not delivery. This SQL does not install an
independent verifier or production Kafka access, and the isolated recipient
fixture does not count as production evidence.

### Exact committed opening confirmation

After the original owned transport and canonical opening settlement binding,
`futures_v2_ordinary_owned_opening_confirmation_v1.sql` adds the exact
`confirmOpening` operation to the existing private owned authority. No separate
caller or privileges are added. The existing verified writer mTLS and lease
headers remain mandatory. Supply only `symbol`, `checkpointRef`, and `effectId`
with that operation. This invokes a non-mutating query under the existing
serializable writer fence. The latest scoped checkpoint must match, and the
opening preparation, proof, immutable wallet receipt, settlement audit and
durable wallet outbox must agree. Absence, merely prepared status, a different
writer generation and other mismatch fail closed, not as permission to rematch.
A successor relies on independently verified signed recovery instead. This
confirms committed wallet outbox lineage, not an external Kafka acknowledgement.

The same optional migration adds narrowly scoped `assertCurrent`,
`readOwnedOrder`, and `readPlacement`. The wallet checks the current
database-clock lease and current checkpoint; owner reads also require the
exact deterministic order ID for the authenticated account and client ID.
A successful missing result carries explicit `present:false` plus scoped
identity; an HTTP 404, expired writer, or incomplete prior placement is not
such a result. Before sealing, a new reserve is PENDING, not an offer to
restore into a fresh Book. The current order may change after execution,
but original placement status and trade IDs are derived only through its
immutable seal version and exact audited fill lineage. The route grants no
new wallet, Kafka, funding, or V1 cutover permissions.

### Optional same-transaction ordinary stock close publication

For a **fresh** canonical ordinary stock paired-close scope, the separately
reviewed wallet-owner SQL `futures_v2_ordinary_atomic_close_publication_v1.sql`
installs explicitly after the existing approved paired-close, publication
journal, transport and close-publication migrations. It refuses installation
over any prior non-BI2X close receipts, close audits or close events. No
history is deleted, no grants are created, and no automatic startup installs
this schema. BI2X keeps its separate policy.

The already implemented approved whole-lot, voluntary, zero-closing-fee
executor inserts the native receipt with actual locked/computed posting
values. Its receipt trigger binds the original transaction ID and current
scoped publication grant. Only after the actual audited close has executed
the native cash/lot postings does the approved close audit trigger invoke
the existing canonical v1 event formatter and journal intake. A same-XID
marker, exact native receipt/audit/proof lineage, existing current writer
lease and approved publication destination are required. The controlled
normal executor leaves the constraint checks deferred: the end-of-transaction
check rechecks the same publication grant, publisher role/dispatch privilege
and exact immutable event/cursor alongside existing custody and consent
checks. This is not proof against arbitrary transaction-control statements
or a wall-clock guarantee at the irrevocable commit instant. Missing/expired
grant, incomplete lineage or any other settlement failure rolls back custody,
receipt, audit, event and cursor together. Original effect replay takes the
existing read-only receipt branch and never re-runs capture or recreates
event bytes.

This is the existing `owned-closing-receipt` wire format, not a new
fee-bearing or partial/mixed close format. It publishes no account identity,
no new economic data, and no broker acknowledgement. Kafka delivery,
independent recipient evidence and the actual deployment authority remain
separate. Existing historical reconciliation test semantics are unchanged;
the new atomic path does not backfill a historical close.

Future disposable native verification may select
`BITDX_NATIVE_APPROVED_CLOSE_ATOMIC_JOURNAL=1` alongside the existing
approved paired-close fixture selector, rather than
`BITDX_NATIVE_APPROVED_CLOSE_JOURNAL=1`. The exact already-staged close
must refuse before destination grant, then commit the same effect and one
original event only after a separately provisioned synthetic grant. The
fixture checks same-transaction row identities and original bytes, rollback
of an expired approval/unfunded close, exact cold replay and the existing
independent synthetic receipt acknowledgement path. This selector is test
source only until separately run in an approved disposable database.

### Separate version 3 owner-mode atomic plan contract (unmounted)

The shared `owned_mode_v3.go` codec defines the strict canonical V3 owner
intent, independently approved plan, and original stored receipt/outcome
schema. It is separate from the existing V2 command and existing ordinary
LIMIT/GTC admission. No current route accepts these new messages. A codec
success is not an approval, proof of Book completeness or an atomic wallet
commit.

The ordinary stock scope is isolated margin only; BI2X retains its separate
scope. The owner intent explicitly binds the release, owner/client/order,
policy and custody version/head, requested quantity, side, leverage and
approved price bounds. The order ID uses the existing deterministic V2
owner/client identity namespace; a real V3 atomic executor must also enforce
existing-or-conflict across modes and versions, not infer availability from
the identity hash. MARKET is IOC with an explicit worst price and maximum
price cap (no assumed slippage). LIMIT IOC commits only its planned fills and
a terminal exact remainder disposition. FOK either plans the full requested
quantity or a no-effect refusal with no reserve/fill/remainder plan.
Post-only LIMIT/GTC rests the full quantity only against an independently
observed noncrossing best opposite level; a crossing order refuses without
effects. An immediate reduce-only plan binds the exact opposite-side lot,
version and quantity and cannot grow or flip it; it never plans new opening
margin. Resting reduce-only, Cross and conditional orders still require
their own approved native policy and lifecycle.

The plan binds the current writer/checkpoint, source and Book heads, separate
approval, immutable ordered maker order/custody versions and proof/effect
identities. A bounded 64-fill plan consumes each eligible maker quantity
before continuing; the actual Book must still independently establish price/
FIFO priority, source completeness, no hidden skipped maker and capacity.
The outcome must match the full original plan digest. The explicit
`OwnerModeStoredReceiptV3` schema binds each original canonical stored effect
receipt to the actual plan, command, quantity and writer generation, with
digest and identity checks. Reserve and terminal cancel receipts cannot
claim revenue, recovered profit or Treasury allocation; actual execute
amounts remain independently policy-bound. It is **not** either
repository's V2 receipt schema and old records cannot be reconstructed into it. The outcome carries
a commit reference and independent evidence digest, but these references
are not proof of actual native storage. No-effect refusal similarly requires
independent real source evidence before any operational use.

The existing standard wallet handlers execute individually authorized
GTC reserve, fill, seal and cancel operations, not an atomic multi-effect
plan. Do not sequentially emulate IOC/FOK through them or substitute a GTC
consent. A future independently approved fixed atomic-plan executor must
consume the exact signed plan/owner and maker consents and actual current
source/lot/custody versions in one transaction, derive amounts from the
approved policy, persist original V3 receipt bytes and the terminal outcome,
and expose only an authenticated scoped read/replay path. Separate
privilege, admission and delivery approvals are still needed. No such
executor or new mode has been mounted, no production policy defaults are
introduced, and the synthetic codec tests exercise shape only.
