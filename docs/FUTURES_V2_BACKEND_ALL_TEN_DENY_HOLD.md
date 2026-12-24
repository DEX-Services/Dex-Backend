# Protected backend all-ten Futures hold

This is an independent **deny-only**, normal backend startup candidate,
not an admission or V1 retirement authorization. The standalone ordinary
clearing Admin process is unchanged.

The fixed root-owned `/etc/bitdx/futures-v2-gateway` anchor consists of
`all-ten-hold.json` and `all-ten-hold.sha256` (one lower-case SHA-256 plus LF),
both protected regular files. Its parent and directory must not be group- or
world-writable. When that directory exists, the ordinary environment release
path cannot override it. Missing/invalid artifacts abort normal backend
startup. If the directory has never been installed, previous V1 defaults are
unchanged unless the separate protected retirement checkpoint exists.

Under a separately approved operational hold, the independently managed
sibling `/etc/bitdx/futures-v2-gateway-retirement` may retain the exact same
version 2 hold document and digest using the same protected file names,
ownership and modes. It is a deny-only checkpoint, not a retirement
attestation. A checkpoint that exists but is partial, corrupt, or invalid
refuses startup. A valid checkpoint requires the primary hold to exist and
match its complete release identity (including epoch, legacy generation and
both evidence references); divergence in either direction refuses startup.
No in-process reset, update, override, creation, or removal is provided.
The ordinary release environment variable cannot take precedence. Neither
version 2 document or checkpoint permits a provider.

Do not delete anchors as a rollback. This code cannot distinguish a never
installed checkpoint from one removed by an administrator, cannot detect
rollback of **both** protected documents together, and cannot constrain older
binaries that do not check the checkpoint. Durable monotonic administrative
storage, exclusive control of both roots, and independent deployment and
writer fencing that survive image rollback remain external prerequisites.
Direct matcher, wallet, and bot consumers still require their own enforcement.
No deployment change, DDL, or production retirement is performed here.

Only version 2 `held-all` is accepted there. It pins exactly nine sorted
stock Futures and a separately declared `BI2X-BI2XUSD` in the
`bi2x-shared-ledger-held-v1` provider domain with distinct approval/evidence
reference. The all-ten fence and legacy generation are references to
independent operator evidence, not signatures or approval validated by the
gateway. No fields in this format can authorize a provider; none is called.
The four public mutation endpoints share Spot routes but deny all Futures
when held, including unknown contract aliases and any attempted position
exit. Spot operation is unchanged.

A later admitted release still needs current independent all-ten custody,
checkpoint/matching/exit/publication proof; the durable parent fence and
no-fallback lifecycle; actual scoped runtime authority; precisely supported
complete order and exit paths; and explicit separate approval. This
backend candidate alone is not the off-switch for direct matcher calls,
bots, or wallet writes and is not a live migration or deployment.
