# Proposal

## Why

The scrape checkpoint is one JSON journal holding a row for every ROM of the job, so its cost grows with the whole collection. On the RG35XX, measured on 20/12/2026 during `improve-ui-responsiveness`:

- The recovery check decodes the full journal before the first prompt, and every verified batch rewrites it in full. A finished 1,915-ROM job cost about 0.4 s to read and 0.8 s per write. A 3,000-ROM fixture froze the screen for 8.6 s right after preparation (two full writes in one update).
- On resume, every skipped ROM's published images are read back and hashed in Lua.

The device is dedicated to scraping while a job runs. Real platforms hold at most 2,000 to 3,000 ROMs. So the per-ROM, content-hashed journal costs more than the guarantees it buys.

## What Changes

- **BREAKING (on-disk format):** replace the single JSON journal with a job directory: a small job summary file, plus one tab-separated file per platform with one row per ROM, sorted by ROM filename. Rows hold name, source size, source modification time, phase, attempt, and each published output's path and size.
- Write only what changed: the platform file whose rows changed, through a temporary file and an atomic rename, and the small summary at job start, at platform transitions and at the end. The journal is never rewritten as a whole.
- The recovery prompt reads only the job summary. It shows the platform position (for example, platform 3 of 16) and the completed-ROM count without loading any platform file.
- Process platforms in alphabetical order, and the ROMs of each platform in filename order, in both Classic and Consumer. The UI and dashboard show "Platform N of M".
- Resume reconciles each platform by walking the sorted directory listing and the sorted platform file together in one pass. New ROMs become pending; removed ROMs are dropped; matched ROMs keep their recorded state unless the source size or modification time changed.
- **BREAKING (resume evidence):** a consolidated ROM is skipped when every recorded output still exists with its recorded size. Published images are no longer read back or hashed. Replacing an image with another of exactly the same size is no longer detected on resume.
- A legacy JSON journal is never decoded. If it exists, it is moved aside for diagnosis, and the start requires an explicit re-plan or a fresh run (the existing rule for checkpoint data that cannot establish compatibility).
- A fresh run or re-plan moves the previous job directory aside with one rename, instead of serializing it again.
- The same checkpoint behavior applies to Classic and Consumer. Classic records fetch and generation progress and resumes from the same files.

## Non-goals

- No change to ROM identity, cache locks, artwork publication, consolidation batching, provider routing or worker topology.
- Classic's upfront creation of generation include files stays as it is. It is a separate, already documented stall.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `scraping-checkpoints`: durable progress stored per platform with bounded write cost; evidence-based resume uses source attributes plus output existence and size; legacy journal handling; Classic and Consumer parity.
- `scraping-progress-ui`: platform position (N of M) in the progress UI, dashboard and recovery prompt; deterministic alphabetical processing order.

## Impact

- **Code:** `lib/scrape_checkpoint.lua` (rewritten as the per-platform store), `lib/scrape_resume.lua` (decision, classification, job API), `lib/scrape_prep.lua` (ordering and merge-based reconciliation), `scenes/main.lua` (open, flush, close and peek of the checkpoint; platform position), dashboard state and `scripts/scrape_dashboard.py`.
- **Tests:** `tests/test_scrape_checkpoint.lua`, `tests/test_scrape_resume.lua` and `tests/test_scrape_prep.lua`.
- **Device:** on-device timing, resume and power-cut checks are run by the user, and every temporary path is recorded in `tests/MUOS_TEMP_INVENTORY.md`.
- **Format:** existing JSON journals are not migrated. The first run after the update asks for a re-plan or a fresh run. Cache and catalogue are untouched.
- **Dependencies:** none added.
