# Tasks

## 1. Routing and throttling

- [x] 1.1 Confirm producer predecessor archived and benchmark reviewed; document existing provider routes, service-authorized limits and isolated test scope without credentials in tests/multi_provider_scheduling_trace.md.
- [x] 1.2 Implement opt-in per-platform assignment and validated caps, frozen at plan time; test default routes for all providers, Ports exception, invalid/unknown mapping, missing credentials, single-provider and Classic unchanged.
- [x] 1.3 Pass immutable effective provider through claim and engine command; test exact -s and literal ROM argv including eligible homogeneous manifests and unvalidated provider single-ROM fallback, two different providers assigned to separate physical caches, same-cache aliases blocked, no accidental provider changes or duplicated cache.
- [x] 1.4 Reserve/release one provider slot per child with cache lock and per-ROM queue reservations, retaining batch gates and memory safeguards; deterministic tests for full provider, full global pool, blocked first platform, independent eligible work, dispatch failure, duplicate terminal, fairness, cache hits and no hidden network requests.
- [x] 1.5 Implement coordinated provider-specific suspension for rate limit and auth failures and a conservative shared-failure stop; fixtures for rate limit, auth, ambiguous 403, transport, storage, cancellation, all blocked, no automatic retry without an authoritative deadline, and already active claims. Verify no quota evasion, retry storms, secrets or auto fallback.

## 2. Checkpoint and diagnostics

- [x] 2.1 Extend profile fingerprint with stable sorted effective route map, excluding credentials and worker ownership/count; test equivalent legacy routes, changed routes, changed count, re-plan/fresh, preserved images and cache.
- [x] 2.2 Populate optional provider attempt diagnostic in versioned TSV from predecessor, distinguish cache hits from actual network attempts; test v2/new compatibility, unknown metadata, interrupted claims, unchanged skip evidence and provider-specific output differences.
- [x] 2.3 Expose effective provider and active counts/status using minimal settings/log/dashboard, document configuration and limits; test invalid values, absence of secrets, partial media, old config and fail-closed state.

## 3. Integrated verification

- [x] 3.1 Run every local Lua suite, syntax checks, Python tests and deterministic randomized pool/provider interleavings with fake engine, including prior publisher/workspace and recovery suites; assert no same-cache overlap, reservation leaks or incorrect results; record counts.
- [x] 3.2 Prepare exact user-run device commands for small matched isolated cold/warm runs: serial same-provider baselines, then two distinct platform caches with different authorized providers, test other provider pair only if needed. Start with fetch batch size 1, test mixed provider batch policies only with demonstrated RAM headroom and authorization; record effective routing, actual overlap, per-provider total/active requests and engine invocations, cache XML and source hashes, artwork outcomes, memory, UI gaps and elapsed time. Preserve catalogue/source/cache outside fixture, respect quotas, no deliberate live auth/rate-limit failures. Missing authorization/evidence leaves task pending.
- [x] 3.3 Test offline/cache reuse, single-provider and Classic smoke, cancel/resume with same and changed route on device; compare verified counts/outputs only within same provider/profile. Record limitations, exact evidence and temporary paths in tests/multi_provider_scheduling_trace.md and tests/MUOS_TEMP_INVENTORY.md. Do not claim success without user results.

## Workflow follow-up

- Review actual value before enabling any higher concurrency or considering fallback. No further optimization implied.
