# Design

## Context

tests/simplify_checkpoint_trace.md measured max_gap 9.698 s, maint_flush_idle_platforms 7.182 s and maint_flush_consolidation 4.136 s. scenes/main.lua invokes lib/consolidation_batch.lua, helpers/artwork.copy_to_catalogue and lib/catalogue_publish.lua synchronously. mux_launch.sh sets HOME and XDG_DATA_HOME to static, with .skyscraper/resources; tests/platform_cache_locking_trace.md found mutable shared artwork.xml even with -a explicit.

## Goals / Non-Goals

**Goals:** One publisher, bounded queue, safe acknowledgments, isolated engine auxiliary state.

**Non-Goals:** No new dependencies, producer count, changed overlap default, cache duplication/merge, checkpoint format or Classic scheduler optimization.

## Decisions

1. Reuse existing verified publication, conflict ownership and replacement algorithm; snapshot required template/destination/metadata paths before dispatch. Use dedicated LÖVE request/result channels, one publisher and path-only descriptors. Extract worker-safe resolver if needed; no UI, shared run state or checkpoint mutation from worker. Move expensive copy, verification and cleanup off the UI thread.
2. Count partial batches, queued and active generated items in the outstanding bound; reserve before generation. Start with internal capacity of two batches (batch default 25 unchanged); flush partial batches under pressure, idle platform or final drain to avoid deadlock. Scheduler alone accepts correlated run/task/attempt acknowledgments and records checkpoint after verified publication. Preserve destination collision rules and source files; cleanup only after confirmed safe result, do not discard failed work prematurely.
3. Completion/cancellation is a nonblocking drain, not a thread join in update. Stop admitting work on B, allow active copy to settle and record verified outcomes, leave unstarted work eligible. On worker crash or uncertain exit no false completion or deleting active paths; no new run until safe settlement. Reuse in bulk Classic without changing its engine scheduling or known upfront include-file stall; guard other catalogue writers when bulk active.
4. Seed a private HOME and XDG_DATA_HOME as needed per managed engine role/slot (fetch, generation and Classic slots), using process-local env only, explicit persistent cache/config/task output paths and required templates/resources/alias maps. Verify actual mutable file paths including CWD rather than assuming HOME suffices; preserve engine behavior, copy only necessary static files, never ROMs/cache. No reuse or deletion before confirmed exit. If isolation fails, stop or confirmed serial fallback; keep overlap opt-in.
5. Benchmark separately and together on isolated fixtures with same outputs and cache/ROM integrity. Record UI gaps, total time, RSS and SD use; seek elimination of multi-second publication-induced stalls, recurrent gaps <100 ms as a target not a claim. Distinguish residual checkpoint/SD stalls.

## Risks / Trade-offs

- SD contention: bound queue and measure throughput, not assume improvement.
- Delayed/duplicate acknowledgments: identity and ownership, deterministic tests.
- Auxiliary dependencies: real-engine template/resource and alias verification; no secrets in logs.
- Partial batches: pressure-triggered flush and tiny-capacity test.

## Migration Plan

No persistent cache/checkpoint migration, isolated device verification and previous build rollback. Precondition for next change.