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
unchanged. Do not delete the anchor as an unsafe rollback: the independent
operational fence must survive code/config rollback and protect direct matcher
and wallet consumers too.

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
