# Proposal

## Why

Device experiments found transient malformed XML when Skyscraper rewrites cache files; even generation updates quickid.xml. Successful final XML does not establish safe simultaneous use of one cache.

## What Changes

- Serialize all engine access to the same actual cache directory.
- Allow one producer and one consumer to overlap when their caches are distinct.
- Release locks only after process termination; handle cancellation and failures safely.

## Capabilities

### New Capabilities

- `platform-cache-locking`: Prevent concurrent engine access to the same cache while permitting bounded work across genuinely distinct caches.

### Modified Capabilities

None.

## Impact

Scheduler, cache resolution, fetch and generation backends, cancellation, isolated device probe. Requires add-producer-consumer-pipeline.
