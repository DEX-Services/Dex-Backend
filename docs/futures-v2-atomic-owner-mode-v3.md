# Dedicated fresh V2 ordinary atomic opening (V3)

This is an optional fresh-schema source candidate following
`futures_v2_ordinary_mode_identity_v3.sql`. It does not migrate, copy,
release, debit or credit any V1/Spot/BI2X/pooled custody; it never funds a
dedicated account, creates a real role, grants privileges, provisions an
approval, installs a migration at startup or enables a route. The
independently approved fresh scope must be quiescent across all existing
writers during provisioning and remain exclusive; the new executor refuses
an observed concurrent active ordinary V2 lease. The legacy binary's
enforcement cannot be inferred. An administrator must prove exclusivity.

## Narrow native source path

The fixed `execute_atomic_owner_mode_v3` procedure consumes a canonical
V3 plan and exact independent owner, policy and per-maker signatures.
The protected Go adapter verifies externally supplied distinct public key
pins, checks the exact private database role/ACL in a SERIALIZABLE
transaction, verifies original outcome bytes and commits before returning
success. No endpoint or provider registration is supplied. Untrusted
callers cannot bind their own key pins, role, lease or plan authority.
Provisioning requires a separately reviewed, canonical plan issuer,
policy/effect approvers, authenticated role/ACL, independent checkpoint
signer, actual dedicated custody source and publication grant. SQL stores
and compares their exact commitments. Signature validation by the
protected adapter and independent approved provisioning are mandatory;
raw SQL is not a public authorization API.

Only isolated stock-nine, zero maker/taker execution fee, explicit
approved policy and actual reserve rate, opening (no opposite position)
are supported. LIMIT IOC/FOK, explicitly bounded MARKET IOC and
LIMIT post-only GTC are evaluated against actual locked price/FIFO order
state. FOK short and post-only cross are original durable no-effect
refusals. Success writes reserve, paired opening lots with exact actual
risk/fee reserve and residual recomputation, and IOC terminal remainder
release in one transaction. One-atom shortage, self-cross, capacity,
changed versions, unavailable authority, expired policy or unsupported
economics refuse the whole transaction. Dedicated total is unchanged;
held is reconciled to actual orders plus lots. No reduce-only,
closing/mixed, fee-bearing execution, Cross, conditional, real-risk/
liquidation, funding, unmounting or legacy migration is implied.
Amounts are signed integer RAW6 money / RAW8 quantity/price; exact
numeric intermediate arithmetic, bounded output; no floating point.

The independent plan issuer must generate each original command byte
sequence as the fixed ordered JSON in `atomic_v3_command_bytes`, and
bind its digest in the plan BEFORE execution. Maker consent domain is
`BITDX_FUTURES_V3_MAKER_PLAN_V1\\n<effectId>\\n<makerOwnerId>\\n<raw plan>`;
owner and policy separate domains `BITDX_FUTURES_V3_OWNER_PLAN_V1\\n`
and `BITDX_FUTURES_V3_POLICY_PLAN_V1\\n` followed by original raw plan.
These are signature-message formats, not an issuer implementation.
The shared V2/V3 identity is claimed before effects. Exact original
replay after current lease returns the original stored outcome; it never
returns a new receipt or represents an old image as current.

## Original post-state and publication

CheckpointSequence is exactly the native source sequence. A distinct
durable decision advances source sequence for all symbols in that
release; BookSequence advances for each actual changed Book snapshot,
including shared custody version changes (not assumed fill count).
The old and new source and Book digests, and exact original post
UTF-8 PostgreSQL JSONB text bytes, are recorded with the same Tx ID.
A new decision requires independently approved exact current checkpoint. The adapter verifies the separate pinned checkpoint signer under the `BITDX_FUTURES_V3_CHECKPOINT_V1\\n` domain on canonical `AtomicV3CheckpointManifest` bytes; the native row must match original signature, key, manifest digest, each pre-head/scope/sequence field and expiry, and a fresh decision must match actual current head. This does not issue the checkpoint or sign the later recovery image.
The fixed read-only outcome reader returns original outcome and post
images plus independently observed current head/sequence in one database
snapshot under a current lease. It doesn't sign or assert the old
post-image current after subsequent decisions. Actual recovery requires
a separate approved signer and verification of current exact heads before
restoring (no fill reconstruction). Book bound is 512 rows/524288 bytes,
source bound 4096 custody/1024 lots/2048 each effect/outcome/outbox and
1048576 bytes. Bound exhaustion refuses further decisions; production
capacity, segmentation and checkpoint lifecycle require separate design.
The fixed read-only publication reader supplies original same-Tx event
bytes under its current grant. It is not actual broker delivery, ACK,
offset or independent replay proof. Current normal executor leaves
deferred checks deferred; exact original taker/maker policy eligibility and expiry are rechecked at that controlled boundary; arbitrary transaction-control and post-COMMIT
wall-clock proof are not asserted.

## Validation boundary

Only local synthetic Go signature/codec checks and source review are
permitted here. No PostgreSQL migration/DDL execution, actual native
atomic test, native recovery verifier, independent approved custody/
checkpoint/grant installation, Kafka test or live provider is established.
