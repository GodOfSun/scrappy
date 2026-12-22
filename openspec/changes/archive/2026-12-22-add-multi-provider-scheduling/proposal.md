# Proposal

## Why

Once the producer pool is proven, independent authorized providers may be used concurrently across distinct platform caches without competing for a single service's quota. Media availability differs between providers, and the shared cache has no exclusive provenance.

## What Changes

- Prerequisite: add-parallel-scrape-producers must be implemented, validated and archived before applying.
- Add opt-in explicit provider assignment by platform, defaulting to the existing route, and independently configurable per-provider concurrency limits within the global producer limit.
- Freeze effective routing for a run, preserve Ports routing and existing credential flow; report effective provider for fetch attempts and diagnose it in platform TSV without claiming provenance for old cache hits.
- Scope provider throttling/authentication failures to that provider where safe; do not circumvent service quotas, automatically fallback or mix concurrent writers to one cache.
- Keep existing default single-provider behavior and Classic unchanged. No cache duplication, merging, API redesign, automatic balancing or image equivalence guarantee across providers.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `scraping-provider-compatibility`: explicit per-platform routing and bounded provider concurrency with accurate attribution.
- `scraping-checkpoints`: effective route map in compatibility fingerprint and optional provider attempt diagnostic.
- `scraping-fault-isolation`: provider-scoped pause without weakening existing safety.

## Impact

Existing settings/configuration, provider route resolver, scheduler, worker command builder, v2 checkpoint and dashboard/log diagnostics. Verify with redacted fixtures and tiny authorized real-device matrix, independent caches and unchanged sources.