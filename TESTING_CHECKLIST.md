# Platform testing checklist

Updated: 14 December 2026. ✅ means the specifically stated check passed; it does not mean the whole feature is fully tested. ❌ means pending, incomplete, or known to fail. Tests must use isolated data and must not place live orders or alter real balances.

1. ✅ Existing matching-engine Go suite passed locally, including fixed-point boundary regression tests. The parser fix is committed locally but not deployed.
2. ✅ Existing frontend suite: 137 tests passed locally after updating outdated fixtures and expectations.
3. ✅ Existing backend Go tests passed with database connections disabled. Database-dependent tests were skipped.
4. ✅ Existing bots Go suite passed locally; this does not verify live order placement.
5. ✅ Existing price-fetcher Go suite passed locally; external provider availability is not covered.
6. ✅ Existing prediction-service Go suite passed locally; the service remains disabled in deployment.
7. ✅ Prop-firm backend compiled through `go test`; it contains no Go tests, so feature behavior remains unchecked.
8. ❌ Provision an isolated PostgreSQL instance and run backend database integration tests without production credentials.
9. ❌ Wallet deposits: token and chain validation, confirmations, duplicates, reorganizations, indexing failures and balance updates.
10. ❌ Wallet withdrawals: authorization, balance holds, fees, duplicate requests, failed or ambiguous chain transactions.
11. ❌ Wallet transfers: both directions, asset and precision boundaries, insufficient funds, retry, concurrency and engine/database failures.
12. ❌ Spot orders: market and limit, partial fills, cancel, reservations, fees, concurrent activity and reconnects.
13. ❌ Futures: open, increase, reduce, close, margin, liquidation, fees and funding across long and short positions.
14. ❌ Rewards: activation, qualifying deposits, futures fills, multiple offers, deadlines, claims and duplicate events.
15. ❌ Prices and charts: sources, stale feeds, missing prices, symbol switching, timeframes and reconnection.
16. ❌ Authentication and authorization: wallet sign-in, expiry, account switching, admin access and cross-account isolation.
17. ❌ P2P: listings, payments, fees, disputes, wallet transfers, expiry and concurrent orders.
18. ❌ Staking, swaps and SIP/SWP: balance changes, fees, scheduling, dates, errors and retries.
19. ❌ Bots: starting, stopping, funding, order placement, risk limits, failure handling and persistence.
20. ❌ Prop firm: registration, challenge lifecycle, trading rules, funding, payout and administration.
21. ❌ Smart contracts: local-chain deposit/withdrawal authorization, token behavior and failure cases.
22. ❌ Browser workflows: responsive layout, disconnected and expired sessions, accessibility and error messages.
23. ❌ Integration and resilience: service outages, duplicate or delayed messages, concurrent transactions and reconciliation.
24. ❌ Matching-engine restart recovery of positions, orders and reservations: separately deferred at the user's request.
25. ❌ Deployment checks: independently verify each production change and service health; the existing engine parser fix is not yet live.

## Batch log

- Wallet numeric conversion: boundary cases cover zero, one raw unit, truncation, large values and malformed or negative values. Database-backed transfer and deposit flows still require item 8.
- Wallet transfer API: isolated engine-stub tests cover method and session validation, malformed requests, invalid and identical wallet areas, authenticated account isolation, market normalization, success forwarding and insufficient-balance rejection without retries. Item 11 remains incomplete: real ledger state, duplicate requests, concurrency and network failures need further tests.
- Isolated PostgreSQL batch (14 December): a separate temporary PostgreSQL cluster was created on the data VM and removed after testing. Deposit/withdrawal lifecycle cases passed for duplicate transaction hashes at the database ledger, supported asset separation, invalid amounts, pending holds, confirmation idempotency and failed-withdrawal hold release. The concurrent withdrawal overspending case also passed. Full database suite, chain and outage coverage remain pending.
- Deposit listener review found two unresolved risks: a repeated event can trigger a second asynchronous matching-engine credit even when the database deposit is deduplicated, and the scan cursor advances past events whose processing failed. Durable coordination and recovery need dedicated integration tests and a fix; database deduplication alone is insufficient.
