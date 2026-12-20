# Proposal

## Why

On 20 December 2026, the current Consumer baseline on the RG35XX with 22 Sega CD (MDCD) ROMs repeatedly started and finished a platform for each ROM, including a repeated ScreenScraper limits query. The user and the implementing agent observed startup overhead of roughly 2 seconds initially and 7–9 seconds later; these are provisional observations, not a controlled benchmark. Single-ROM processes were introduced to preserve literal filenames and reliable terminal correlation, but their fixed cost may dominate large online collections.

## What Changes

- After add-async-publication-and-isolated-workspaces is validated and archived, probe actual Skyscraper command behavior and enable bounded multi-ROM fetch batches only for proven-safe names and providers (independently test ScreenScraper, IGDB and TheGamesDB); retain single-ROM fallback (especially adjacent spaces, ambiguous identities or unvalidated invocation semantics).
- Separate fetch batch size from publication/generation batch size. Begin with single-ROM default, compare 1, 5, 10 and 25 where authorized; choose a conservative opt-in value from measured evidence.
- Maintain exact per-ROM outcomes, per-ROM queue capacity reservations, verified persistent cache readiness after child exit, platform-cache exclusion, v2 checkpoint and cancel/recovery behavior. Reconcile interrupted or partial batches without inventing fetch successes.
- Report actual platform/manifest execution and ROM progress instead of a misleading whole-platform completion for each child; show number of engine launches and limits queries in the benchmark.
- Keep one producer, one generation consumer, one publisher, existing provider routes and Classic unchanged. No Skyscraper patch, cache duplication/merging, automatic provider fallback or new dependencies.
- Apply before add-parallel-scrape-producers; review its planned reservations/claims against batch semantics before implementation.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `scraping-pipeline`: bounded fetch groups and capacity accounting per ROM.
- `rom-path-handling`: only proven safe batching with individual fallback.
- `scraping-fault-isolation`: per-ROM terminal evidence and partial batch recovery.

## Impact

scenes/main.lua, lib/scrape_pipeline.lua, lib/skyscraper.lua, lib/backend/skyscraper_backend.lua, lib/parser.lua, lib/scrape_outcome.lua, lib/rom_paths.lua, cache verification, settings and test probes. Keep active async-publication baseline and the user's collection untouched. Network tests are small, authorized and isolated; no device verification is claimed until the user returns actual results.
