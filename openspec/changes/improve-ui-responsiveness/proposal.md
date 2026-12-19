# Proposal

## Why

On the RG35XX, selecting Scrape All can freeze the interface before the progress window appears. The current start path processes caches, scans ROM directories and validates checkpoints synchronously before displaying progress; collections exceeding 15,000 ROMs make this especially noticeable.

## What Changes

- Show an immediate, rendered preparation state before expensive startup work, for both Classic and Consumer.
- Keep input, rendering and cancellation responsive during preparation, with truthful phase and discovery progress even before the total ROM count is known.
- Move or incrementally schedule expensive planning and maintenance work without changing ROM identity, cache locks, artwork publication or verified checkpoint recovery semantics.
- Measure preparation and frame responsiveness on the RG35XX; investigate other blocking operations during scraping and fix demonstrated safe-to-isolate stalls.
- Preserve existing settings, provider behavior, worker topology and scraping outcome accounting. Online fetch concurrency is explicitly out of scope.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `scraping-progress-ui`: Provide responsive preparation and safe cancellation before scraping workers start; preserve responsive progress during execution.

## Impact

`scenes/main.lua`, startup planning, `helpers/artwork.lua` cache preparation, progress UI/dashboard, cancellation, and regression tests. No new dependencies or worker-count changes are proposed. Device measurements require user-run tests on muOS; local tests cannot substitute for real-device evidence.
