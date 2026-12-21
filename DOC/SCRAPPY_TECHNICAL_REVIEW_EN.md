# Scrappy — technical review of incremental, recoverable scraping

**Contributor:** Aladim, software architect and RG35XX/muOS user based in Curitiba, Brazil.  
**Review date:** December 19, 2026.  
**Review snapshot:** `feat/scraping-ui-and-dashboard`, HEAD `74d5288`, internal version 8.0.7.  
**Status:** Seven scoped OpenSpec changes implemented, synchronized and archived. This is a contribution for upstream review, not an official Scrappy release.

## 1. Motivation and scope

An overnight run stopped after Skyscraper rejected access to a PSP ROM whose real filename contained consecutive spaces: `God of War  Chains of Olympus.iso`. On a large collection, a single exceptional item should not render the rest of the run unusable or require hours of repeated work. Cached resources, generated temporary artwork and published catalogue files are different forms of progress; a long job should preserve and report them accordingly.

The target use case is my own library of more than 15,000 ROMs. The changes are designed to make long scrapes incremental, resilient, observable and safely resumable. The full-library field run is a further validation step, not a completed benchmark.

The existing LÖVE/Lua application, Skyscraper engine, provider integration and muOS catalogue layout are retained. Classic remains the default and the familiar fallback. Consumer is opt-in and experimental. The work is intentionally divided into seven dependent, reviewable changes.

## 2. Architecture and contracts

The original conceptual flow was platform discovery → acquisition → generation → catalogue copy. The new Consumer mode makes verified work available to subsequent stages incrementally:

    Literal source ROM identity
                │
                ▼
    Producer: remote fetch or existing usable cache
                │ (verified child termination / persisted cache)
                ▼
    Bounded cache-ready queue  ← backpressure
                │ (eligible cache/platform batch)
                ▼
    Consumer: Skyscraper generation in isolated working paths
                │ (verified child termination)
                ▼
    Consolidation: mandatory outputs verified and published
                │
    Correlated ledger / persistent journal / UI + dashboard

The producer and consumer are distinct logical roles, not a guarantee of simultaneous engine processes. The scheduler has one of each; same-cache access is serialized and optional overlap is allowed only across resolved distinct caches. Default overlap is disabled. A full ready queue throttles admission, and the final remainder is drained. Completion waits for terminal outcomes.

Key invariants:
- Source path identity is distinct from display title and shell syntax.
- A success-looking stdout line is not a terminal success; correlate a confirmed process outcome to the original task.
- Cache-ready, generated and consolidated are separate stages. Only required, verified catalogue outputs establish consolidation.
- Same-cache ownership survives until confirmed termination, including cancellation or ambiguous shutdown.
- Failed publication must not be counted as completion; retain prior valid output where possible and use deterministic retry paths.
- Resume must revalidate real artifacts and compatible source/settings evidence, rather than trust a journal flag blindly.
- Preserve existing cache, catalogue and ROMs during a fresh start unless the user separately requests deletion.

## 3. Review map: seven changes and their implementation

| OpenSpec change | Motivation | Main implementation surfaces |
|---|---|---|
| `fix-rom-path-handling` | Literal paths; duplicate titles, shell quoting, include collisions | `lib/rom_paths.lua`, `lib/skyscraper.lua`, fetch/generation workers in `lib/backend/`, `scenes/main.lua` |
| `add-fault-isolation` | Contain per-ROM failures, avoid false or misattributed success | `lib/scrape_outcome.lua`, `lib/scrape_ledger.lua`, backend workers, main scene |
| `add-producer-consumer-pipeline` | Incremental dispatch instead of waiting for all acquisition | `lib/scrape_pipeline.lua`, `helpers/artwork.lua`, main scene |
| `add-platform-cache-locking` | Exclusive access to resolved engine caches | `lib/cache_lock.lua`, scheduler, engine invocation integration |
| `add-incremental-consolidation` | Safely publish verified outputs while a run continues | `lib/catalogue_publish.lua`, `lib/consolidation_batch.lua`, `lib/consolidation_work.lua`, artwork helpers |
| `add-persistent-checkpoints` | Resume interrupted work without blindly trusting transient state | `lib/scrape_checkpoint.lua`, `lib/scrape_resume.lua`, ledger/lifecycle integration |
| `update-scraping-ui-and-dashboard` | Expose modes, phase counters, safe stop/recovery and dashboard compatibility | `lib/scrape_settings.lua`, `lib/scrape_progress.lua`, `lib/dashboard_state.lua`, settings/main scenes, `scripts/scrape_dashboard.py` |

### 3.1 Path fidelity and outcome correlation

The original risk extended from filesystem discovery through shell command construction, shared include files, human-readable output parsing and task correlation. Extensionless or sanitized display names can collide; trimming include lines can alter legitimate filenames. A fallback that removes an unrelated pending task on an unmatched completion can silently lose work.

The path helper preserves the literal discovered filename and absolute source identity, applies POSIX single-quote escaping, disambiguates leading hyphens and reserves unique include files. ROMs are not renamed. The device probe distinguished shell argument handling from Skyscraper's internal interpretation: the engine explicitly rejected the double-space include case. The contract is to preserve the literal path or report an unambiguous unsupported-path outcome, not to claim that Skyscraper now accepts every possible filename.

Terminal results require correlation and confirmed process closure. An individual missing or unsupported ROM can fail while later ROMs continue. Unknown/duplicate/premature events do not imply completion. Infrastructure failures such as provider throttling and inaccessible destination storage should use bounded retry or safe pause/stop. Deterministic tests cover those paths; the real offline probe did not exercise actual provider throttling.

### 3.2 Bounded scheduling and cache ownership

`scrape_pipeline.lua` schedules eligible work when persisted cache evidence is ready, accepts offline cache hits, drains the final partial batch and bounds queue growth. The default batch is 25 and the queue default 50. Classic remains selectable. The initial pipeline deliberately serialized engine calls before cache locking was added.

`cache_lock.lua` establishes an exclusion boundary for the resolved cache path, including aliases, not merely a platform label. Generation itself may update `quickid.xml`; treating it as read-only would not be safe. Cancellation does not prematurely release ownership. Ambiguous identities use the conservative serial path.

The device test demonstrated three overlaps between PSP fetch and NEOGEO generation, none on the same cache. However, Skyscraper also uses a shared engine-home `artwork.xml`, outside the per-cache lock. A test that produced matching output is not proof that this shared file is safe. Optional overlap is therefore **off by default** and should remain experimental; do not run unmanaged Skyscraper processes alongside Scrappy.

### 3.3 Incremental verified publication

Previously, generation could look successful before artwork had safely reached the destination. Isolated working directories now separate tasks, generation media and metadata; reconciliation takes place after engine closure. The output policy distinguishes required template outputs from optional absent media or metadata. Conflicting catalogue destinations are detected rather than silently overwritten.

Publication stages data in a sibling temporary file on the destination filesystem, verifies size/format as applicable, attempts a rename-based replacement and verifies the final file. Where direct replacement is not supported, a fallback preserves the old file during the attempted replacement. Each successful ROM is committed independently for accounting purposes. A failed ROM stays eligible for repair; no complete-run barrier is required to publish an eligible batch.

Review caveat: this is not a multi-file transactional database, nor an unconditional guarantee against physical power loss or card removal. Atomic replacement depends on filesystem support. The device PNG checks establish signature/end-marker completeness, not exhaustive decoding of all image data.

### 3.4 Durable progress and evidence-based resume

The checkpoint is a small versioned journal in application-owned persistent storage, not /tmp. Two alternating generations preserve the preceding valid slot; the temporary write is verified before replacement and a corrupt slot may be retained for diagnostics. The journal records job ID, source/cache identity, source size/timestamp, relevant settings/output profile fingerprint, phase, attempt state and output references. Provider credentials are excluded.

A resume treats in-flight work as incomplete until reconciled. Source attributes, profile and actual output/cache evidence are checked before skipping work. Missing output becomes repair work; changed input or an incompatible profile requires safe re-plan/restart. A fresh job preserves the existing cache and final catalogue. Only one active job owns the journal within the application's lifecycle. This is not a multi-process/distributed lock or a cross-device sync mechanism.

### 3.5 Settings, UI and dashboard compatibility

| `[main]` key | Default | Meaning |
|---|---|---|
| `scrapePipelineMode` | `classic` | `consumer` is experimental opt-in; `pipeline` is a supported alias |
| `pipelineQueueCapacity` | 50 | Effective capacity cannot be smaller than the batch |
| `pipelineBatchTarget` | 25 | Integer 1–50; invalid values restore default; UI provides preset options |
| `pipelineOverlap` | 0 | 1 permits optional cross-cache overlap, subject to exclusions |
| `pipelineProducers` | 1 | 1–2 fetch producers (opt-in). 2 needs `pipelineOverlap=1`, engine workspace isolation and every provider listed in `pipelineProducerProviders`; otherwise it stays 1 and the log says why. Distinct caches only; no benefit demonstrated yet (see `tests/parallel_producers_trace.md`) |
| `resumeJobs` | 1 | Offer compatible resume; 0 starts a fresh job |
| `concurrentGeneration` | 3 | Existing Classic setting; not used to multiply Consumer workers |

The UI distinguishes network downloads from cache hits, generated from consolidated, and unsuccessful/skipped/cancelled outcomes. Phase counters are not mutually exclusive totals; the terminal per-ROM report avoids double counting. Safe stopping is explicit until the child process terminates, and a partial cancellation must not be reported as complete.

Dashboard events extend the previous payload additively (schema 2: status, mode, counts and recovery); old fixtures are tested, and an explicit field allowlist prevents sending provider configuration or credentials. Recovery prompts offer compatible resume or fresh start, reject an incompatible resume and allow cancellation.

## 4. Evidence and reproducibility

Validation was staged: deterministic Lua/LuaJIT and Python tests, isolated real-engine probes on RG35XX/muOS (Skyscraper 3.21.2), followed by interactive device tests. The contributor ran device-side actions and returned the evidence. The original cache/ROMs were preserved in isolated probes. The following traces are the authoritative test records, not a claim of comprehensive product certification.

| Evidence in the repository | Observed result |
|---|---|
| `tests/rom_path_trace.md`; ROM-path and worker tests | Literal identity, unique include and rejection cases; actual PSP probe distinguishes engine rejection from shell escaping |
| `tests/fault_isolation_trace.md` | Real offline sequence: valid ROM, missing ROM, valid ROM; 2 successful, 1 failed, 0 pending, 2 PNGs; source ROMs/cache unchanged |
| `tests/pipeline_trace.md` | Two cached NEOGEO ROMs: Classic and Pipeline both produce 2 PNGs, 2 successes, 0 pending, return code 0; source unchanged; five Lua suites pass on device |
| `tests/platform_cache_locking_trace.md` | 13/13 checks; serial baseline vs 3 cross-cache overlaps; no same-cache overlap; valid final XML and matching key sets/PNG counts; source unchanged. Global engine-home sharing remains a caveat |
| `tests/incremental_consolidation_trace.md` | Abrupt process interruption after first three consolidated ROMs: six complete PNGs according to the test, no incomplete PNG or leftover counted temporary |
| `tests/persistent_checkpoints_trace.md` | Interrupted 16-ROM PSP run; eight verified ROMs resumed without regeneration, remaining eight completed; 32 complete PNGs by the test and no pending work; journal did not contain tested credential patterns |
| `tests/scraping_ui_trace.md` | 15 Lua suites and six Python tests passed locally, then real interactive acceptance and comparative benchmark on PS/PSP (below) |

Useful reviewer entry points: `tests/test_*.lua`, `tests/test_scrape_dashboard.py`, `tests/fixtures/`, `scripts/run_lua_tests.py`, `scripts/rom_path_probe.py`, `scripts/fault_isolation_probe.py`, `scripts/pipeline_probe.py`, `scripts/cache_lock_probe.py`, `scripts/parallel_cache_probe.py`, and `tests/ui_bench.sh`. Trace documents include test prerequisites, commands and cleanup/restore procedures; adapt local paths to your environment. `tests/MUOS_TEMP_INVENTORY.md` records device-side test artifacts.

### On-device acceptance benchmark (December 19, 2026)

RG35XX/muOS, PS + PSP, 56 selected ROMs, one identical skip in all runs, warm cache, one Classic generator, isolated catalogues. Each final catalogue contained 165 files (24,448 KB).

| Metric | Classic | Consumer, overlap off | Consumer, overlap on | Consumer resumed |
|---|---:|---:|---:|---:|
| Batch target | 25 | 25 | 25 | 3 |
| Elapsed | 222 s | **107 s** | 105 s | 126 s (includes pause) |
| Completed | 55/56 | 55/56 | 55/56 | 55/56 |
| Catalogue files | 165 | 165 | 165 | 165 |
| Cache hits / downloads | 55/0 | 55/0 | 55/0 | 46/0 |
| Resumed without regeneration | 0 | 0 | 0 | 9 |
| Sampled avg/peak CPU | 41% / 80% | 32% / 52% | 31% / 53% | — |
| Peak system memory | 258 MB | 282 MB | 259 MB | — |
| Peak LÖVE / Skyscraper memory | 156 / 131 MB | 152 / 127 MB | 131 / 127 MB | — |
| Per-file MD5 differences vs Classic | Baseline | 0 | 0 | 0 |

Consumer without overlap reduced elapsed time by 115 seconds (51.8%, approximately 2.07× throughput for this fixed workload). Average sampled CPU decreased, while peak total system memory was 24 MB higher on that run. Per-process peaks were slightly lower; the figures do not establish a global memory reduction. All four final catalogues matched byte-for-byte according to the per-file MD5 comparisons. The resume run stopped after nine verified ROMs, reused those nine and completed the other 46.

**Important limitation:** the overlap-enabled benchmark had a warm cache and zero remote downloads; no two simultaneous Skyscraper processes were observed. The 105-second result is a regression check, not a measurement of overlapping fetch/generation speedup. The separate cache-lock probe did observe three controlled cross-cache overlaps. A cold-cache online benchmark and a large-library field run are still needed, respecting provider quotas.

## 5. Development workflow and OpenSpec

I used AI-assisted specification-driven development (ChatGPT/Codex and Claude), with human direction, review and hands-on device validation. We first scoped the problem, divided the changes by dependencies, defined observable contracts and acceptance scenarios, implemented each change, ran tests, and recorded evidence before synchronizing and archiving it. The AI helped analyze code, implement changes, create test/probe scripts and organize validation; I set the goals, operated the RG35XX, reviewed results and made acceptance decisions. I am sharing the workflow transparently, not suggesting that generated code should be trusted without review.

`openspec/` is optional engineering documentation, **not a runtime or build dependency**. An active change has a proposal, design, requirement deltas and tasks. The `spec-driven` schema makes the reasoning and acceptance criteria reviewable. Synchronization moves the accepted behavioral contracts into `openspec/specs/`; archiving retains the change's original artifacts and completed tasks. A maintainer can inspect, retain, reorganize or remove this documentation without adopting the OpenSpec CLI, and the app does not require it to run. For anyone interested, `openspec validate --specs` reported seven valid current specifications and zero failures.

Some comments, evidence files and local test notes are in Portuguese because that was my working language. I apologize for the inconvenience and am happy to help translate or revise any portions that make upstream review harder.

### Commit map

| Local commit(s) | Scope |
|---|---|
| `6933838` | Earlier LÖVE rendering / UTF-8 / color fallback / nil-path hardening; review separately if included in the upstream diff |
| `c916083` | Literal ROM paths and source identity |
| `373ceac` | Fault isolation and terminal outcomes |
| `4c704be` | Bounded producer/consumer pipeline |
| `bb72fa7` | Platform cache locking |
| `728ae72` | Incremental safe artwork publication |
| `6c83f49`, `b72a41f` | Durable checkpoint and OpenSpec sync/archive |
| `1693c6e`, `039a1ee`, `74d5288` | UI/dashboard, RG35XX acceptance, OpenSpec sync/archive |

A subsequent local build also fixed a missing opening block around optional scripts copying in `build.ps1`; this is not yet committed at the review snapshot. Local full and update packages (version 8.0.7, 52.05 MiB and 4.07 MiB) passed ZIP CRC and file identity checks, with no personal config or cache payload. No upstream release or version-bump claim is made.

## 6. Review priorities and follow-up

- Review main-scene lifecycle integration, worker correlation, safe stop and fallback paths against upstream changes.
- Confirm the catalogue output policy and collision handling across different platform aliases/card layouts. No claim is made that every filename is supported by Skyscraper.
- Check publication and journal behavior on the target filesystem; process interruption tests do not constitute a physical power-loss test or a universal filesystem atomicity guarantee.
- Keep Classic default and overlap disabled by default; consider isolating shared engine-global files before increasing concurrency.
- Run cold-cache and large-library trials, tracking throughput, storage pressure, CPU/memory, provider limits, failure accounting and recovery. Avoid extrapolating a warm-cache benchmark to network scraping.
- Before upstream submission, inspect the exact diff against the intended upstream base, decide whether to include the packaging fix and earlier unrelated changes, and review test traces for private local paths/configuration information.

Thank you to the original developer and the Scrappy community for making this project available. I hope this review makes it easier to assess the contribution without needing to adopt my tools or workflow. I am happy to narrow, split or revise the changes in line with the project's standards.
