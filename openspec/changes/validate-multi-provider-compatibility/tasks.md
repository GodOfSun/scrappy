# Tasks

## 1. Routing and Cache Validation

- [ ] 1.1 Add deterministic command and routing fixtures for ScreenScraper, IGDB and TheGamesDB in Classic and Consumer (including Ports and literal ROM paths); verify actual effective route and unchanged existing regional cover behavior. Correct only observed regressions.
- [ ] 1.2 Verify existing mixed-cache reuse, exact source identity, offline no-network behavior and missing optional media using fixtures; correct demonstrated planning defects, ensure bounded refetch, and run cache and pipeline regression tests.

## 2. Fault Isolation and Recovery

- [ ] 2.1 Add redacted provider outcome fixtures for not-found, success, partial media, transient failures, rate limit, authorization/authentication and unknown failures. Verify correlated terminal outcomes, safe retry/stop behavior, and no credentials in reports; correct demonstrated misclassification.
- [ ] 2.2 Include selected provider and effective route in the recovery compatibility profile; test unchanged-provider resume, provider change, unknown legacy profile, explicit re-plan/fresh run, and preservation of cache, ROMs and existing artwork.

## 3. Integrated Local and Device Validation

- [ ] 3.1 Run syntax checks and all existing Lua suites plus the new provider fixtures; record results and remaining limitations.
- [ ] 3.2 Prepare exact user-run muOS commands and isolated cache/output fixtures for 2–3 ROMs per provider; verify authorized credentials are configured without logging secrets, and record temporary files in tests/MUOS_TEMP_INVENTORY.md before running the tests.
- [ ] 3.3 Validate same-provider Classic and Consumer cold/warm online and offline cases on the RG35XX, prioritizing IGDB and TheGamesDB and retaining ScreenScraper regression coverage. Compare effective route, source identity, per-ROM outcomes, generated/consolidated output, return codes and no source/cache changes outside the isolated fixture. Record actual evidence, optional-media differences and provider limitations. Keep pending if credentials, device results or provider access are missing.
- [ ] 3.4 Verify recovery with changed/unchanged provider selection and preserved valid output in a small isolated device job; record evidence and update the temporary-file inventory. Do not disturb the ongoing collection.

## Workflow follow-up

- After compatibility is verified, propose a separate change for bounded N online scrape producers feeding one artwork consumer (N:1), with distinct cache keys, provider-specific limits, backpressure and real-device benchmarks. Do not implement it as part of this change.
