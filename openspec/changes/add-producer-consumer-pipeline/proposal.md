# Proposal

## Why

The current application waits for all platform downloads before artwork generation. An interruption can therefore leave a night of cached downloads without final artwork.

## What Changes

- Introduce a bounded producer-consumer scheduling model.
- Enqueue verified cache-ready ROMs in platform batches, including remainder batches and offline cached games.
- Retain Classic mode and gate concurrent execution until cache locking is available.

## Capabilities

### New Capabilities

- `scraping-pipeline`: Schedule incremental cache-ready work with bounded queues and clear phase ownership while preserving a serial fallback.

### Modified Capabilities

None.

## Impact

Lua main scene, new scheduler module, backend channels and workers. Requires fix-rom-path-handling and add-fault-isolation; cross-platform concurrency requires add-platform-cache-locking.
