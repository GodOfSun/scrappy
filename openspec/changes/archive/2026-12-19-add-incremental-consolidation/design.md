# Design

## Context

Current copying is tied to generation callbacks, and metadata files may be shared or read before child exit. A generated PNG is not proof of successful catalogue copy.

## Goals / Non-Goals

**Goals:** Publish verified artwork incrementally, without deleting valid existing artwork or overstating completion.

**Non-Goals:** Durable job checkpoint, new UI mode selector or rewriting the image generation engine.

## Decisions

1. Default target is 25 cache-ready ROMs per platform batch, configurable by later UI; a remainder is flushed when no more work is expected. Use one consumer and unique working directories per run/batch.

2. After engine termination, reconcile generated files by exact task identity and configured output types. Distinguish mandatory generated images from optional absent media/metadata. Copy using same-filesystem temporary destination and atomic replacement where supported, verify final file existence/size/format as applicable; do not remove an existing valid file before replacement.

3. Publish metadata only after process closure; isolate shared working files and serialize updates to common destinations. Report per-ROM all-required-outputs-verified result; retain generated/cache-ready phase for retry if copy fails.

4. A batch may partially succeed. Verify and commit each successful ROM independently; use idempotent deterministic destination resolution and preserve files from prior completed batches.

## Risks / Trade-offs

- Card full or removed mid-copy -> leave previous good artwork intact, mark affected item retryable and clean only owned temporary files.
- Some output types legitimately unavailable -> explicit optional-missing result; never silently label missing required image successful.
- Same-name catalogue mapping can collide -> detect and report conflicting targets rather than overwrite unrelated artwork.

## Migration Plan

Apply after safe scheduling/locking; retain existing catalogue layout, keep Classic usable and preserve valid prior artwork. Validate with interrupted real-device batches.
