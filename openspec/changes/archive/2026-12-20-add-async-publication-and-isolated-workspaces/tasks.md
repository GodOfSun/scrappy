# Tasks

## 1. Publication baseline and worker

- [x] 1.1 Reproduce the current isolated real-platform offline benchmark, capturing publish duration, frame gaps, elapsed time, RSS, disk use and verified outputs; keep existing benchmark trace as context and record new comparable baseline in tests/async_publication_trace.md. Device commands are user-run.
- [x] 1.2 Extract worker-safe publication descriptor/resolution, preserving template, per-ROM metadata, exact source/destination identity and existing catalogue_publish verification; test synchronous versus worker output bytes (test-only), optional media, nested paths, destination collision and no unrelated overwrite.
- [x] 1.3 Implement single publisher and request/result channels with run/task/attempt correlation; fake-worker tests for ordinary, slow, duplicate, stale, malformed and failed results; verify no UI/ledger/checkpoint writes by worker.
- [x] 1.4 Implement bounded outstanding reservations including partial batches, queue and active copy; test full queue, partial batches of multiple platforms, tiny capacity, pressure flush, no lost/duplicate work, no deadlock and final remainder.
- [x] 1.5 Integrate drain, cancellation, failure/uncertain worker exit and workdir cleanup with both bulk modes without changing Classic scheduling; tests for B during copy, stale result after new run, disk full/unavailable, interrupted replace, app shutdown and safe retry; check checkpoint only acknowledges verified output and completion waits for drain.
- [x] 1.6 Add UI metrics and dashboard tests for generated versus consolidated, input during injected slow copy, stopping, final summary, worker crash; document settings unchanged and known Classic limitation.

## 2. Isolated engine workspaces

- [x] 2.1 Implement slot-scoped process environment and minimal engine workspace seed with resources, templates, alias map and explicit configured cache paths; test quoted paths, distinct IDs, no cache/ROM duplication, correct route and private HOME/XDG invocation.
- [x] 2.2 Verify ownership and cleanup on child success, failure, restart, cancellation and uncertain termination; test fallback when workspace creation fails, symlink/physical cache aliases, global lock and no premature reuse. Guard other engine/tool access during active bulk runs.
- [x] 2.3 Supply exact user-run RG35XX isolated engine probes comparing baseline and private workspace, exercising template resources, alias map, actual mutable HOME/CWD/XDG files, explicit cache path, two distinct caches with opt-in overlap, and same-cache rejection. Record output parity, cache XML validity and source hashes; leave pending until evidence received.

## 3. Integrated validation

- [x] 3.1 Run all local Lua suites (scripts/run_lua_tests_local.py), changed Lua syntax checks and Python dashboard/probe tests; record new test counts and results.
- [x] 3.2 Supply exact user-run muOS commands for baseline versus new on real isolated warm-cache platform(s), same batch/profile: run Consumer slow publication, cancellation/resume and final remainder; compare start/mean/p95/max frame gaps, >100 ms counts, total throughput, RSS, SD/disk use and outputs. Verify no repeat of multi-second publication-induced gap or explain remaining measured cause; record source/cache integrity, failures and temp paths in tests/async_publication_trace.md and tests/MUOS_TEMP_INVENTORY.md. No active user's data writes.
- [x] 3.3 Run small Classic smoke and Consumer serial/overlap regression on device, with isolated cache and unique workspaces; verify output parity, cache lock and no shared mutable path. Keep opt-in overlap/default topology unchanged; record results and limitations, do not mark unexecuted device tests passed.

## Workflow follow-up

- Archive only after verification; review measured resource headroom before applying add-parallel-scrape-producers.
