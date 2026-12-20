# Private standard Futures V2 wallet endpoint

The standard build includes a handler constructor, not an activated listener.
Do not mount it on the regular user/admin HTTP server or trust identity
headers published by a public proxy. The endpoint requires TLS 1.3,
verified client certificates, and one approved service URI per scoped
writer grant. It does not accept cookies, browser origin, or legacy engine
authorization tokens as credentials.

## Contract

- `POST /internal/v2/futures/settlement`, no query parameters.
- Request is exact canonical JSON for `futuresv2wire.Command` version 2.
  `Idempotency-Key` must equal `effectId`. Writer name, current writer
  generation, and opaque lease token are authenticated/scoped separately
  using `X-BitDx-Writer`, `X-BitDx-Writer-Epoch`, and `X-BitDx-Lease-Token`.
  Release ID and release epoch are server-side grant data, not caller data.
- Initial scope is approved normal Futures Limit GTC: `reserve`, `cancel`
  and proof-backed `execute`. This endpoint does not enable Market/Cross,
  BI2X, bankruptcy, ADL, window recovery or Treasury administration.
- A 200 contains only the wallet's committed receipt, exact
  `commandDigest`, and original `writerEpoch`. A prior epoch is accepted
  only as audited exact replay under a current valid writer. 503 gives no
  success guarantee: reconcile/retry the original immutable request only.
  Never fall back to a V1 settlement, generate a replacement effect ID,
  or read an in-memory balance as proof. Never log the opaque lease token.
- The PostgreSQL adapter independently auth-checks, fences the exact
  writer and proof, audits receipt and balance movement, and only reports
  success after commit. The route is not authority to bootstrap or run a
  lab procedure in a production database.

## Verification and deployment boundaries

```sh
go test -race ./internal/api -run '^TestStandardFuturesV2SettlementPrivateTLSAndExactReceipt$'
BITDX_STANDARD_SETTLEMENT_ENDPOINT_TEST=1 sh internal/repo/testdata/run-standard-ordinary-admin-native.sh
```

The test runner creates only a disposable TLS PostgreSQL store. It checks
invalid writer lease, one exact effect, lost response, a new endpoint and
wallet pool, exact replay, changed-command denial, and one balanced ledger
entry. An optional separately compiled matcher client probe exercises the
same native wallet against a private loopback TLS fixture. No synthetic
credential, candidate grant, or external fixture is production evidence.

A production owner must provision the independently reviewed canonical
wallet procedures, scoped execute-only identity, release/fence grants,
private listener/endpoint identity, backing and exact compatible contracts.
Prove the complete standard matcher intake, evidence publication, durable
wallet, read-side recovery, drain and rollback on the actual rollout shape.
This file and the handler do not enable any standard live order path.
