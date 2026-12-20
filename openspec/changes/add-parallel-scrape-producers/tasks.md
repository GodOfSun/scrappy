# Tasks

## 1. Prerequisites and scheduler

- [ ] 1.1 Confirm both predecessors archived, review workspace/publisher and batched-fetch device evidence (including memory and unverified app cases); verify baseline 1-producer results, document current configuration and provider authorization in tests/parallel_producers_trace.md.
- [ ] 1.2 Add validated pipelineProducers 1–2 setting, default 1, effective serial fallback; tests for missing, fractional, out-of-range, overlap off, missing prerequisites, Classic settings unchanged and provider authorization cap.
- [ ] 1.3 Implement per-slot immutable batch/member claims and deterministic eligible admission; preserve provider opt-in, exact identity and post-exit reconciliation; test same physical cache/alias/global key, distinct cache overlap, earlier blocked candidate, fairness, single cache workload, partial batch drain and no duplicate claim.
- [ ] 1.4 Reserve queue capacity per outstanding ROM across manifests, shrink groups to budget; test simultaneous/out-of-order success, failure, cache hits, tiny capacity, publisher backpressure, final empty/partial work and no deadlock.
- [ ] 1.5 Add deterministic randomized interleaving stress tests for 15,000 logical items (no network), varied capacities, mixed single/group manifests, member and child failures, assert bounds at every transition, one consumer/publisher, no dropped or double-counted identities; record timing and memory.

## 2. Worker integration and recovery

- [ ] 2.1 Wire worker-slot channels, request/attempt identity and per-child workspace, preserve literal multi-ROM argv, existing provider routes and bounded per-member fallback; test actual command construction, out-of-order terminals, stale run and late/duplicate results, retry, failed launch and correct reservation/lock release.
- [ ] 2.2 Handle stop, provider failure, global signals and termination settlement across every active worker; test cancellation with two fetches plus generation/publisher, uncertain child, restart, full queue and no reuse before confirmed termination.
- [ ] 2.3 Extend platform TSV with explicit version and optional last worker/attempt/reserved provider fields; round-trip old v2 and new rows, malformed/truncated cases, unchanged recovery evidence, interrupted claim/new assignment, discard and write bounds, rollback-safe behavior. Test no worker checkpoint writes and no whole-job rewrite.
- [ ] 2.4 Wire scheduler, progress UI/dashboard and settings; tests for mode switching, actual platform/count, out-of-order completions, default behavior, one producer when disabled, no false completion, and docs/config example.

## 3. Integrated verification

- [ ] 3.1 Run full local Lua and syntax checks plus Python tests, isolated simulation of Classic and Consumer 1/2, v2 checkpoint and publisher regression; record evidence.
- [ ] 3.2 Supply exact user-run RG35XX commands for repeated matched 1-vs-2 producer online runs on distinct isolated caches with the same authorized provider/profile and small selected ROM sets; first compare fetch batch size 1 for both producer counts; compare actual intervals, requests, cache XML integrity, generated/consolidated counts, time/ROM, CPU, aggregate engine/app RSS, available RAM, swap/pressure, SD and UI gaps; only test two batched producers incrementally if authorized and measured headroom permits; otherwise document safe serial/reduced-batch fallback; verify source hashes unchanged. Keep quotas and credentials private, do not disturb real catalogue.
- [ ] 3.3 Test one-cache serialization, offline no-request, cancellation/resume, mixed single/batched claims and late worker termination on isolated device case; verify partial batch recovery and cache ownership. Carry forward unverified app cases from the batch trace without claiming them passed. Document results and every temporary path in tests/parallel_producers_trace.md and tests/MUOS_TEMP_INVENTORY.md. Leave device tasks pending until actual evidence; if benefit not demonstrated retain 1 and explicitly review next change.

## Workflow follow-up

- Apply add-multi-provider-scheduling only after archive and review of actual gain and available resources.
