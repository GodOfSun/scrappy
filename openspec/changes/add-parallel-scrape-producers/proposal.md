# Proposal

## Why

Online fetch is currently serialized by one producer; a network-bound workload may benefit from two producers working on distinct platform caches. Safely measuring this before heterogeneous provider routing avoids unnecessary complexity.

## What Changes

- Prerequisites: add-async-publication-and-isolated-workspaces and optimize-batched-rom-fetch must be implemented, validated and archived before applying this change. Preserve the independent per-provider opt-in batch policy and per-ROM outcomes.
- Introduce a configurable bounded Producer pool in Consumer mode, initially benchmark 1 vs 2, with default 1 and opt-in overlap. Retain one generation consumer and one publisher.
- Admit only distinct actual cache keys concurrently, reserve capacity per outstanding ROM (not per process), and correlate batch claims and individual members with run/batch/task/attempt/worker identity. Validate memory headroom before combining producers with larger fetch batches.
- Preserve deterministic plan order, allow completion out of order, preserve v2 checkpoint and make worker ownership diagnostic only; interrupted claims remain eligible after reconciliation.
- Preserve the existing effective provider selection, Ports routing, credentials, quotas and Classic scheduling. No automatic fallback, cache duplication or merging.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `scraping-pipeline`: bounded configurable fetch pool and correlated task ownership.
- `platform-cache-locking`: exclusion across multiple fetch producers.
- `scraping-progress-ui`: producer count control and truthful deterministic admission/order under concurrency.
- `scraping-checkpoints`: optional diagnostic attempt/worker metadata, non-authoritative on recovery.

## Impact

lib/scrape_pipeline.lua, lib/scrape_settings.lua, lib/skyscraper.lua, backend channels and terminal events, scenes/main.lua, settings/dashboard and v2 checkpoint encoding. Device tests compare the same authorized provider and isolated workloads. Next step is add-multi-provider-scheduling only if results justify it.