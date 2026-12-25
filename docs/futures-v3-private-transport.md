# Dedicated stock V3-only private transport and current recovery source

Optional default-off configuration for the existing private wallet binary.
With `dedicatedV3` present, legacy databaseDSNFile, owned opening,
owned authority, opening resolver, owned cancel, approved close,
recovery and publication blocks must ALL be absent; a disabled dedicated
block cannot fall through to old prepare. The protected config top-level
and separate V3 enabled flags must both allow serving. No generic public
route, legacy authority construction, role/key/credential creation,
migration, live listener or funds is performed here. Initial configured
scope ONLY stock-nine, not BI2X.

Explicit protected DSN files for separately role-bound V3 native opening,
exit, opening original read and exit original read; optional additional
separate bot opening and cancel roles, independently pinned bot issuer keys
and protected owner/spec registration. All startup native `Check` calls
perform read-only catalog/role/procedure verification only; no execute.
In-process setup closes all owned clients on failure. Config requires
distinct signer pins for owner/maker account mapping, policy, checkpoint,
matching, clearing, recovery, and optional bot open/stop. Public keys
are protected file inputs, never generated. Real independent custody,
approval, role grants, exact protected signer capabilities and current
native data still require separate actual verified provisioning.

Fixed exact private TLS1.3 URI + scope routes from
`internal/futuresv2wire/atomic_transport_v3.go`. Owner opening and exit
accept exact ordered canonical plan/signature envelopes; separate bot
endpoints require distinct registered matcher/bot service certificate
identity and independently signed additional bot grant on the exact plan,
plus separately provisioned native bot role/source. Static approved bot
owner/spec binding and actual signed per-plan grant lineage are checked;
not generic public gateway or user token. Fixed stock writer/lease/
release scope mapped by protected grant. No automatic retries. Response
original raw native bytes only after source role commit. Lost/ambiguous
acknowledgement must reconcile same original plan.

Original read endpoints return exact JSONB::text *untrusted original
reader material*, never a current or signed assertion. Independent signed
observation endpoints additionally require actual independently signed
new current checkpoint bytes under separately pinned current checkpoint
signer. Verify exact checkpoint scope/clock and current native reader
under current protected role/lease; forward only exact fixed original
plan/reader/checkpoint material + lease SHA256, never raw writer token,
over independently configured private TLS1.3 signer client (exact private
IPv4 endpoint, URI and SPKI, protected CA/client identity, fixed
purpose-specific path, no redirect/proxy/compression). External signer
must maintain independently authorized source/role/current proof; this
project neither provides nor creates that signer. Verify exact response
against the pinned separate recovery signer and the shared strict
opening/exit verifier, including original outcome/current heads and
historical-vs-current distinction; response is canonical
`{reader,manifest,signature}` bytes. Unsigned reader alone or fabricated
checkpoint never treated as authority. New counterpart private signer
producer and actual mTLS/identity configuration are NOT established by
this source.

Existing conservative bounded server deadlines remain; an actual native
12s transaction budget can exceed short transport deadlines. Unknown
commit is unknown, never proof of no effects or permission to submit a
different plan. Runtime timing/capacity tests must pass before mounting.
No DB, actual mTLS, signer, actual native execution, network or deployment
run here; only offline local source and synthetic handler/codec checks.
