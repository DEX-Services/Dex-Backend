# Ordinary Futures clearing admin: standard read candidate

This snapshot is an opt-in GET only and never installs a V2 schema. The independently configured standard Treasury action is a separate default-off route; it is not part of this GET. A disabled route returns 404 and doesn't construct a read connection; an unauthorized, malformed, unhealthy or unverified source is rejected. No funding, settlement or prod schema is created by this path.

Configuration (operator review required, none set by this source):
- FUTURES_V2_ORDINARY_CLEARING_ADMIN_READ_ENABLED: literal true after independent approval.
- FUTURES_V2_ORDINARY_CLEARING_ADMIN_READ_DSN: separate verified-TLS dedicated SELECT-only login, never the service write pool or a lab DSN.
- FUTURES_V2_ORDINARY_CLEARING_ADMIN_READ_SYMBOLS: exact approved stored Futures symbols, no wildcard.
- FUTURES_V2_ORDINARY_CLEARING_ADMIN_RELEASE_REF: exact independently approved release identifier.
- FUTURES_V2_ORDINARY_CLEARING_ADMIN_READ_ORIGIN: exact HTTPS origin aligned with actual API CORS.

Manually provision (separate reviewed authority work) the non-updatable security-barrier projection public.bitdx_futures_v2_ordinary_admin_v1 owned by bitdx_futures_v2_wallet_authority. Grant only SELECT on this view and schema USAGE to bitdx_futures_v2_ordinary_admin_reader. No schema CREATE, write privileges, authority membership or privileged role attributes for the reader; require TLS with verified hostname and no fallback. Use one consistent, current projection from actual reconciled standard wallet custody; the view must not be a fixture, synthetic adapter, or source chosen by a client. The handler does not administer this source, pay users, or prove the engine/ledger is activated. Scope is before client input, enforce role via ordinary bearer admin login plus current Super Admin record.

| Field | Requirements |
| --- | --- |
| symbol | exact approved contract; one row per approved symbol, including explicit unconfigured markets |
| release_ref, contract_version, ledger_mode, currency | match approved ref, version integer 1, mode standard-wallet-v2, currency BI2XUSD |
| healthy, configured | booleans; healthy only with independently reconciled current wallet/immutable ledger data, configured false only if approved contract has no allocated pocket |
| prefunded_raw, remaining_raw, surplus_raw | integer numeric raw atoms (six fractional wallet decimals); configured principal >0, remaining <= prefund, liability surplus held separately only at full remaining principal |
| total_advanced_raw, total_repaid_raw | cumulative nonnegative integer numeric principal only; advanced minus repaid = initial minus remaining |
| last_activity_at | timestamptz true last ledger event, or null for unknown legacy timing; all amount/time fields null when unconfigured |

Missing, duplicate, mismatched, non-canonical, malformed or unhealthy data fails closed; it is not substituted with zero. Do not expose authority identities, customer/custodian details, credentials or internal funding refs. The one test suite uses only a disposable loopback TLS fixture and a synthetic authority view; it proves reader behavior, not approved live authority, capital, data freshness, engine readiness or deployment.

Verification: `sh internal/repo/testdata/run-standard-ordinary-admin-native.sh` uses a fresh local test-only PG cluster, synthetic role/browser and exact native amounts. No repository service settings are consumed. Roll back by disabling admin read/frontend flags or revoking the reader SELECT; no money is moved. The separate [Treasury admin action](FUTURES_V2_TREASURY_FIRST_ALLOCATION.md) must use its own verified authority, scope and approval. Activating V2 trading remains a separately approved implementation.
