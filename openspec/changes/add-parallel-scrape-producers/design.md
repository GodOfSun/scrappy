# Design

## Context

Requires archived add-async-publication-and-isolated-workspaces and optimize-batched-rom-fetch. Re-read the current implementation before editing; the singleton producer now supports bounded homogeneous manifests, literal multi-positional ROM argv, provider-specific opt-in and per-member post-exit cache reconciliation. Device evidence in tests/batched_fetch_trace.md: TheGamesDB 22 ROMs took 206 s individually versus 109 s with batch 10 including cancellation/resume, but engine RSS peak rose from 147 to 231 MB; batch 25 reached 253 MB in the engine probe. ScreenScraper gains were smaller and only TheGamesDB was exercised in the app. v2 TSV is five fields followed by output triples; strict parse.

## Goals / Non-Goals

**Goals:** N:1 fetch-generation with initial cap two, one publisher, deterministic claims and measurable throughput.

**Non-Goals:** no extra generation workers, Classic changes, cache duplication/merge, provider assignment/fallback.

## Decisions

1. Validated Consumer setting pipelineProducers (1–2 initially, default 1), independent of concurrentGeneration; expose simple control and effective count. Require explicit overlap and verified workspace isolation, authorized provider concurrency, preserve default serial and Classic. If limits unknown stay one. Test 1 vs 2 only when authorized.
2. Replace singleton active fetch with per-slot claims, explicit channel routing and stable run/batch/task/source/worker/attempt identifiers. A worker owns one immutable homogeneous manifest and its cache lock until confirmed child exit and all member reconciliation; individual terminal results cannot free another member or release a running child. Preserve provider eligibility, exact cache evidence, and finite individual fallback from optimize-batched-rom-fetch. Earliest eligible deterministic admission, skip blocked cache without starvation; hold physical lock until confirmed child exit. Distinct platform caches only, unknown key serial. Keep literal ROM argv, verified cache handoff, bounded retries. No more than one generator/publisher.
3. Reserve a ready slot per outstanding ROM across all active manifests (not per child); shrink batches to available capacity: ready + reserved <= capacity; existing cache admission respects reservation, release on failure, convert on verified success. Publisher pressure gates generation and indirectly fetch; flush partial batches and test tiny capacities. No read of XML during conflicting writes. UI shows active producer count/latest activity position, not completion of all earlier positions.
4. Scheduler owns claims, workers never write checkpoints. For diagnostic metadata, introduce explicitly versioned platform-row header with fixed optional last fetch worker, attempt/token and reserved provider fields before output triples; read v2 unchanged, no job-wide migration, existing generation attempt and evidence unchanged. No per-claim synchronous writes; use existing soft/verified interval. Older binary fails closed on unknown header, document rollback re-plan. Live ownership never restored; partial/corrupt data cannot mark skip.
5. Global cancellation/failure stops admission, signals all workers, confirms child exit and retains locks/workspaces if uncertain. Avoid one shared consumed signal as sole stop mechanism. Drain publisher, terminal ledger counted once. Don’t alter provider routing or service limits. Measure same-provider isolated distinct-cache workloads; single cache is expected to remain serial. First compare 1 vs 2 producers with fetch size 1, instrument total available memory, RSS of all engine processes, swap/pressure, UI and confirmed termination. Test two batched producers only incrementally with explicit authorization and demonstrated device headroom; if unsafe or not beneficial, retain one producer or reduce effective batch size with visible diagnostics. Do not infer a safe aggregate memory budget from one engine RSS sample. Preserve batch opt-in and default size 1; never enable multiple producers by default.

## Risks / Trade-offs

HEAD-of-line blocking and starvation: deterministic bounded eligible scan; tests. RAM and quotas: cap two and default one. Multiple active claims: explicit identity, lock ownership and stop tests. TSV format extension: versioned parser, old evidence preserved and safe rollback.

## Migration Plan

Default unchanged; no forced cache refresh. Device comparison required before advancing; if no meaningful gain, retain one and reconsider next change.