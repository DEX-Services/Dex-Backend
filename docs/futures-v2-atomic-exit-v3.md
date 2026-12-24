# Dedicated atomic V3 native cancel, paired partial and final lot close

Optional **fresh-only**, separately reviewed successor to the guarded
dedicated V3 opening source. There is no startup installation, SQL
execution, role grant, provisioning, signer generation, funding, migration
of V1/BI2X/Spot/pooled custody, provider mount or deployment. The previous
opening schema remains a distinct source candidate. Installation requires
exclusive quiescence before any dedicated orders/effects or active scope,
including independently verified old-writer exclusion.

## Approved narrow execution

The fixed private exit executor consumes exact canonical V3 exit action
bytes, the original independently admitted proof roster, separately
pinned independent pre-checkpoint manifest, current exclusive writer lease,
exact live source/Book head and the current locked ledger. Cancellation
uses only current owned resting GTC remainder, exact order and custody
versions, risk/fee reserve and current zero-fee policy. It releases only the
actual recorded remainder hold; filled lots and original opening effects
remain unchanged. A second changed action cannot cancel the terminal
order. Same original action replay returns exact stored receipt under the
currently valid lease without another economic effect.

Whole paired close uses existing independently authorized isolated
stock-nine ordinary zero-execution-fee paired equal-current-lot semantics: opposing
equal quantities on the same contract, two distinct actual owners, exact
lot/entry/hold/custody/versions, two consent instructions, actual signed
independent matching evidence and crossing limit/price/side. No reduce-only IOC, mixed exposure, unmatched, nonzero execution fee, Cross,
liquidation, ADL or new financial policy. Approved nonfinal paired partial requires a strictly positive quantity less than both equal current remaining lots. Each basis, risk and fee reserve is independently floored from current remaining atoms times slice quantity/current remaining quantity (the existing tagged `f2CheckReduction` allocation rule, not the BI2X exact-divisibility preview): original lot remains immutable and a same-Tx immutable versioned slice row carries each remaining bucket. Full final close consumes exact stored residual; never recalculate basis from original entry price. Reject zero released/remaining basis or risk and any nonconservation. Entry notional for PnL is the actual allocated stored native amount. Exit notional is floor(qty RAW8 * price RAW8 / 10^10).
Long PnL = exit minus entry; short PnL = entry minus exit. Loss cannot
exceed each exact lot risk reserve; fee reserve is released but cannot fund
a larger loss. Actual account total after PnL must cover its remaining
holds. No other account's funds are implicitly borrowed.

The separately enrolled same-contract clearing owner is disjoint from
trader custody, must have an independently verified prefund source and
current approval even when net PnL is zero. The actual dedicated ledger
funded principal and surplus are reconciled against immutable prior
movement receipts. Net positive payout consumes surplus first, then
principal; net negative fills principal to its original funded cap and
then surplus. Exact atom conservation and sufficient funding required,
otherwise the whole transaction fails. No funding row is seeded/copied or
refilled by this source. Actual independently proven funds and custody
remain external requirements; owner-provisioned row alone is not proof.
Consumed lot and partial slice references are immutable and original lot/receipt rows remain for audit; live positions and holds use the latest exact actual residual, and omit only consumed lots. Existing opening mode checks exclude only those exactly consumed immutable lot refs. The complete source retains all original opening and close receipts.

## Proof, receipt and recovery boundary

The new canonical `AtomicV3ExitPlan` struct and independent exact original
signature roster are defined in the Go adapter. Each role signs the
original bytes under `BITDX_FUTURES_V3_EXIT_V1/<role>\\n`, preserving
distinct pinned independent identities. Cancellation roles OWNER/POLICY;
paired partial/full close LONG/SHORT/POLICY/CLEARING/MATCH. `PARTIAL_PAIRED_CLOSE` additionally signs explicit `closeQtyRaw` and returns exact nested before/released/after `slice`; existing whole/cancel canonical plan and receipt shapes unchanged (no optional keys). MATCH binds actual independently
approved matching evidence ref/digest, not approval fabricated by an
adapter or an observed price alone. Checkpoint uses prior isolated
`BITDX_FUTURES_V3_CHECKPOINT_V1\\n` domain, exact signed fields and
separately pinned key. The protected role revalidates native original
intake/proof commitments, current scope, policy/clearing/custody and
checkpoint. Mandatory separately approved actual issuers/provisioning,
signer custody and role ACLs are not created or asserted by this source.
Underlying owner authorization is not bot authorization; a separately
admitted bot-specific grant/nonce/consent path must be implemented before a
bot can use it. No direct external generic SQL access.

The distinct immutable exit receipt, holdings/lot consumption postings,
same-Tx outbox and post-image witness share the existing release source/
Book sequences and exact dispatch cursor. Common unique effect registry
prevents opening/exit collision. Source/Book JSON key schema is unchanged:
actual clearing custody is represented by an extra independently enrolled
custody owner/ref/revision/digest (no raw clearing amounts exposed in the
Book/source image), original exit effects/outcomes/events appear in the
same typed projections. Book sequence increments only if actual same-seq
projection changed; new durable decisions increment release source heads.
No stale replay adopts a current Book. The distinct read-only exit recovery
reader returns original exact UTF8 PostgreSQL JSONB result/post-image bytes
and current observed heads for a later externally verified separate
recovery signer; no reconstructed receipt, no self-issued approval. The
existing publication reader selects both original immutable outbox
families under the exact grant; no Kafka publication/ACK/offset implied.

The normal controlled executor leaves deferred checks deferred; the source
does not claim arbitrary transaction control or an irrevocable wall-clock
at COMMIT. The deferred checks compare exact postings, scope, checkpoint,
both current policies, clearing, original publication/receipt and exact
post-image. Any missing owner authorization, limit/lot/source CAS,
clearing/effect, expiry, one-atom funding or unsupported plan fails closed.

## Validation scope

The new targeted tests exercise synthetic signed proof/receipt and atom
arithmetic only, including the three-slice fractional final residue and one-atom refusal. The SQL migration has not been executed or syntax/
runtime verified by PostgreSQL; actual database, native cancellation/
partial/whole-close, reconciliation/recovery, independent authority, custody,
Kafka, broker replay and live deployment remain **NOT RUN**. No actual
funds, credentials, accounts or orders involved.
