# Proposal

## Why

The per-platform checkpoint reduced startup latency, but real RG35XX measurements still show synchronous catalogue publication causing frame gaps of approximately 9.7 s. Earlier cache-locking tests also found a mutable shared engine HOME file (artwork.xml), so isolated engine workspaces are a prerequisite for safe future overlap.

## What Changes

- Move existing verified incremental publication to a single bounded asynchronous publisher; the UI and scheduler remain responsive, and final completion waits for publication acknowledgment.
- Preserve existing batch size, output verification, checkpoint v2, catalogue replacement and safe cancellation. Keep Classic scheduling unchanged; share the publisher where safe without further Classic optimization.
- Isolate Skyscraper HOME and mutable auxiliary files per managed worker; keep shared persistent platform caches with existing exclusive locks and unique task output directories.
- Measure latency, throughput, disk use and integrity with real-device tests before enabling more engine concurrency.
- No new dependencies, cache duplication/merging, new producers, provider scheduling or changes to provider services. Keep current defaults.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `incremental-artwork-consolidation`: bounded asynchronous single-writer publication with completion and cancellation semantics.
- `platform-cache-locking`: isolated engine auxiliary workspace and fail-closed isolation.

## Impact

scenes/main.lua, lib/consolidation_batch.lua, helpers/artwork.lua, catalogue publication helpers, LÖVE worker channels, lib/skyscraper.lua and engine startup/cleanup. Regression tests and RG35XX isolated benchmarks. Precedes add-parallel-scrape-producers.