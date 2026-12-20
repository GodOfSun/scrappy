# Tasks

## 1. Baseline and Lifecycle

- [x] 1.1 Add opt-in timing measurements for start-to-first-render, preparation phases, maximum frame/update gap, cancellation response and execution maintenance; verify instrumentation locally with a deterministic clock and capture an isolated baseline on the RG35XX via user-run commands.
  - Local: `lib/ui_metrics.lua` (opt-in `timingDiagnostics=1` / `SCRAPPY_TIMING=1`, `Timing:` log lines) verified by `tests/test_ui_metrics.lua` with a deterministic clock (including the open interval closed by `report`, fixed after the device run showed `max_gap=0ms`). RG35XX baselines captured on the old build: Classic 15,000-ROM fixture, Consumer 3,000-ROM fixture and Consumer real SFC folder (1,915 ROMs); see `tests/ui_responsiveness_trace.md`.
- [x] 1.2 Introduce explicit preparing/ready/stopping lifecycle and immediate first-frame rendering for Classic and Consumer; verify UI state transitions, unknown total, empty work and failure with mocked engine dispatch and a first-render assertion.

## 2. Incremental Preparation

- [x] 2.1 Extract resumable cache loading, platform discovery and per-ROM planning while preserving existing cache/ROM selection and order; verify equivalent plan entries, resume decisions, fetch flags and counts against synchronous fixtures, including a synthetic 15,000-entry collection.
- [x] 2.2 Bound per-update work and isolate measured indivisible blocking calls through bounded background results or incremental processing; verify input/render callbacks interleave with large discovery, and measure queue/working-set bounds.
- [x] 2.3 Stage Classic fetch submissions and Consumer sealing until the entire validated plan is ready; verify no engine dispatch occurs on cancellation or failed preparation and successful plans match baseline in both modes.

## 3. Cancellation and Runtime Responsiveness

- [x] 3.1 Guard preparation messages and ownership with run identity, safe settlement and duplicate-start prevention; verify cancellation during each phase, stale results, storage failure and subsequent fresh/resume start using deterministic tests, with existing outputs and durable checkpoints unchanged.
- [x] 3.2 Profile runtime cache, checkpoint and consolidation operations and isolate demonstrated main-thread stalls without concurrent cache writers or premature publication; verify lock, checkpoint and incremental consolidation regression suites plus cancellation during maintenance.
- [ ] 3.3 Expose truthful preparation phase, discovered count and stopping state in the existing UI/dashboard, document behavior and timing diagnostics, and verify the progress UI tests and manual observation in both modes.
  - Local: preparation lines in the scraping window, `preparing` dashboard status, docs in `tests/ui_responsiveness_trace.md` and `config.ini.example`; progress/dashboard suites pass. Device: observed by the user in Consumer on the RG35XX (20/12/2026). **Not executed in Classic** — the user scoped device verification to Consumer only; left unchecked on purpose.

## 4. Integrated Verification

- [x] 4.1 Run syntax checks and the full existing local Lua regression suites plus new responsiveness tests; record results and any limitations.
- [ ] 4.2 Supply exact user-run muOS test commands for isolated cold/warm-cache and resumed jobs in Classic and Consumer, including a large discovery fixture; compare start-to-first-render, frame gaps, cancellation, memory and total elapsed time with baseline, verify identical expected outcomes and unchanged source ROMs, and record results and temporary paths in the test evidence and `tests/MUOS_TEMP_INVENTORY.md`. Leave this task pending until device evidence is received.
  - Executed on the RG35XX (20/12/2026), Consumer only: real SFC folder (first render 5.3 s → 0.47 s, start→summary 6.7 s → 3.6 s, identical summary) and 3,000-ROM fixture (~14 min → 23 s, identical summary); source ROMs unchanged in every run. **Not executed:** Classic on the new build, resumed job, warm-cache generation (no `snes` cache on the device) and cancellation (preparation finished before B). Left unchecked on purpose; the remaining checkpoint-write stall (8.6 s on the 3k fixture, ~1.6 s on SFC) moves to `simplify-scrape-checkpoint`.
