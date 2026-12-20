# Tasks

## 1. Per-platform checkpoint store

- [x] 1.1 Rewrite `lib/scrape_checkpoint.lua` as the v2 store: `job.txt` summary (read/write), platform TSV with header, sorted rows and `#end <count>` (read/write), slug encoding, atomic `tmp`→`fsync`→`rename`→dir `fsync`; verify with `tests/test_scrape_checkpoint.lua` using a fake fs: round-trip of names with spaces, commas, parentheses, accents and subfolders; rejection of tab/CR/LF/NUL; truncated file, missing `#end` and wrong count reported as corrupt and preserved as `.corrupt-<time>`; a write interrupted before rename leaves the previous file readable.
- [x] 1.2 Implement job directory lifecycle: `current/`→`previous/` by rename on restart (keeping only one previous), v1 `scrape-job.0/.1` moved to `legacy/` without being read, corrupt `job.txt` reported as unknown; verify with fake-fs tests that no v1 file is opened for reading, and that cache/catalogue paths are never touched.
- [x] 1.3 Add a local micro-benchmark to the checkpoint test that builds, writes and parses a 3,000-row platform file with realistic names and asserts it stays linear (per-row cost at 3,000 rows within 1.5× of the per-row cost at 1,000 rows on the same machine; a quadratic cost would be about 3×); record the local numbers in `tests/simplify_checkpoint_trace.md`.

## 2. Resume rules and Job API

- [x] 2.1 Adapt `lib/scrape_resume.lua`: `decide`/`prompt` from `job.txt` only (legacy and corrupt summary → `decision`; prompt carries platform position and completed count), `classify` using output existence and size via an injected `info(path)` instead of read+hash; verify `tests/test_scrape_resume.lua` covers skip, repair on missing output, repair on size change, changed source, pending phases, provider/profile change and legacy format, and that `classify` never calls `read`.
- [x] 2.2 Keep the `Job` API (`plan`, `phase`, `cache_ready`, `consolidated`, `flush`, `close`, `discard`) with per-platform dirty tracking: verified transitions flush only their platform, soft phases after the interval, `job.txt` only when position/state/counters/finished change, and plan installation writes only `job.txt`; verify with a fake fs that counts writes per file across a simulated run of 3 platforms, including `discard` writing nothing.
- [x] 2.3 Implement per-platform reconciliation by merge of the sorted folder listing and the sorted platform rows (added → pending, removed → dropped, matched → `classify`); verify with tests for added, removed, same-count swap, unchanged and empty platform cases, and that each platform file is loaded once and released after its platform is planned.

## 3. Planner order and mode parity

- [x] 3.1 In `lib/scrape_prep.lua`, sort selected platforms by folder name and each platform's ROMs by name, load each platform's checkpoint rows inside the cooperative plan, and record the platform order/index for `job.txt`; update `tests/test_scrape_prep.lua` so the reference loop and the equivalence check use the same order, and verify the 15,000-entry test still meets the 8 ms budget.
- [x] 3.2 Wire `scenes/main.lua` (`peek_recovery`, `open_checkpoint`, `install_plan`, consolidation callback, `checkpoint_flush`, `close_checkpoint`) to the v2 store for Classic and Consumer, including the "Platform N of M" position tracking; verify with prep/resume tests that a Classic-interrupted job resumes in Classic and in Consumer with the same skipped set, and with the syntax check of `scenes/main.lua`.

## 4. Platform position in the UI

- [x] 4.1 Show "Platform N of M: <name>" in the progress window and the recovery prompt, export `platform_index`/`platform_count` in `lib/dashboard_state.lua` and render them in `scripts/scrape_dashboard.py`; verify `tests/test_dashboard_state.lua` and `tests/test_scrape_dashboard.py` cover the new fields, the absent-field fallback and a platform without work not being counted.

## 5. Integrated verification

- [x] 5.1 Run every local Lua suite with `scripts/run_lua_tests_local.py`, the syntax checks of changed Lua files and the dashboard Python tests; record the results in `tests/simplify_checkpoint_trace.md`.
- [x] 5.2 Supply exact user-run commands for the RG35XX (install, then Consumer and Classic runs on a real platform folder with timing on): measure `maint_recovery_check`, `phase_checkpoint`, `maint_checkpoint_flush` and `maint_checkpoint_close` against the `improve-ui-responsiveness` numbers; interrupt with B mid-run and resume in each mode; cut power during a run and confirm resume; confirm source ROMs unchanged. Record results in `tests/simplify_checkpoint_trace.md` and every device path in `tests/MUOS_TEMP_INVENTORY.md`. Leave this task pending until device evidence is received.
