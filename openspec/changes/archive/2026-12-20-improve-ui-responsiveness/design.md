# Design

## Context

See proposal.md. In `scenes/main.lua`, `scrape_platforms` opens the checkpoint, removes stale work files, obtains network information, calls `artwork.process_cached_data`, scans platform directories, verifies each ROM and populates the ledger/pipeline before displaying the scraping window. The Classic path can also dispatch fetches while scanning. Merely making the window visible earlier cannot render it while the same update callback is blocked. The RG35XX has limited CPU, memory and SD-card I/O capacity.

## Goals / Non-Goals

**Goals:**
- Break preparation into cancellable phases with bounded main-thread processing and truthful progress.
- Preserve exact source identity, plan outcomes and safety invariants; retain one owner of each mutable run state.
- Instrument startup and runtime stalls so the real improvement can be demonstrated on-device.

**Non-Goals:**
- More network fetch workers, altered provider routing, cache format, new checkpoint format, or a UI redesign.
- Promising faster networking or faster total completion solely from improved responsiveness.

## Decisions

1. **Explicit preparation lifecycle.** Add a preparing state before dispatch, separated from fetching/generating/stopping. Render one frame before expensive work; update the preparation phase and discovered count using the existing UI/dashboard. Classic fetch requests must be staged rather than dispatched during discovery, so cancellation before plan completion dispatches nothing. A synchronous callback or a cosmetic loading window alone would not solve the problem.
2. **Cooperative bounded work, with isolation for indivisible operations.** Extract planning into resumable steps (initialization, cache preparation, discovery, per-ROM validation, sealing). Use a configurable internal time budget per update (initial target 8 ms, tune from device data). Stop at safe boundaries. Directory reads, XML parsing, process waits, filesystem cleanup or persistence operations that individually exceed the budget must run in a background worker or use a bounded incremental implementation; do not assume coroutine yields can interrupt blocking calls. Workers produce isolated results/messages, never mutate UI widgets or authoritative run state. Avoid duplicating all cache or ROM tables in memory; stream bounded chunks where practical.
3. **Single ownership and cancellation.** The main lifecycle owns run ID, ledger, checkpoint decisions and scheduling. Tag preparation messages with run identity; discard stale messages and prevent duplicate starts until cancellation settles. Stage changes to planning/recovery state; preserve existing checkpoint files and verified artwork when cancelling, and never clean directories outside the known work root. Reuse existing lock/termination ownership before touching stale work or engine caches. A cancelled preparation does not seal or start a job; maintain safe stop semantics if a previous operation is still settling.
4. **Preserve semantics.** Retain existing ordering, platform filtering, nested ROM selection, source de-duplication, provider settings, verified resume checks and fetch requirements. Build a comparison fixture for synchronous baseline vs new plan, with no provider requests. Keep default Classic and current Consumer topology/batch/overlap. No speculative extra concurrency.
5. **Measure rather than infer.** Record elapsed time from start to first drawn preparation frame, per-phase durations, longest update/frame gap, cancellation response, and preparation memory on the device. Use bounded local synthetic tests (including 15,000 entries) and small real-device isolated cases; compare cold/warm caches and checkpoint resume in both modes. Instrument ongoing consolidation/checkpoint/cache maintenance and isolate confirmed blocking operations using the same ownership rules. Aim for initial preparation feedback within 250 ms and no repeated UI gaps above 100 ms on the test device; these are proposed engineering targets, not measured guarantees. Record misses and causes rather than claiming success.

## Risks / Trade-offs

- Extra scheduling can add small overhead or delay the first fetch → compare total throughput as well as UI latency; keep budgets adjustable internally.
- One filesystem call may still block → measure individual stages and isolate blocking calls rather than relying only on loop yielding.
- Stale results or cancellation races → run IDs, lifecycle guards and explicit settlement, with regression tests for repeated start/stop.
- Additional worker memory on the handheld → bound channels, stream results, avoid redundant copies and measure peak memory.
- Durability or cache consistency regression → preserve verified checkpoint writes and cache lock ownership; never move publication into an uncoordinated parallel writer.

## Migration Plan

No user settings or persistent file format migration. Validate local tests first, then user-run muOS tests with isolated fixtures and temporary inventory. Do not interrupt the live collection. Keep the prior build available for rollback; existing verified artwork and checkpoints remain compatible.
