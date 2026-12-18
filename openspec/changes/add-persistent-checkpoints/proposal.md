# Proposal

## Why

An overnight run may stop before the user sees any output, and a restart currently lacks reliable per-ROM progress. Persisted verified outcomes allow a safe resume instead of restarting all downloads.

## What Changes

- Persist a versioned job journal with per-ROM phase and outcome.
- Resume interrupted runs using actual cache and output evidence.
- Handle changed ROMs, changed settings, corrupt checkpoint and explicit restart without silently losing progress.

## Capabilities

### New Capabilities

- `scraping-checkpoints`: Resume interrupted scraping from durable verified progress without blindly trusting transient state or modifying existing ROMs.

### Modified Capabilities

None.

## Impact

New checkpoint storage module, scheduler lifecycle, cache/output verification and recovery paths. Requires incremental consolidation and its prerequisite changes.
