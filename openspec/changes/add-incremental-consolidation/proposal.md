# Proposal

## Why

Downloaded cache and generated temporary images are not equivalent to catalogue output. Artwork should survive an interruption after each completed batch without waiting for every platform.

## What Changes

- Consolidate successful generated ROMs in bounded batches, including a final partial batch.
- Verify selected artwork outputs before reporting consolidated success.
- Keep existing good files and make publication safe to retry.

## Capabilities

### New Capabilities

- `incremental-artwork-consolidation`: Publish verified artwork incrementally, without deleting valid existing artwork or overstating completion.

### Modified Capabilities

None.

## Impact

helpers/artwork.lua, main scene, consumer, generation backend, metadata/output directories. Requires path, fault, pipeline and cache-locking changes.
