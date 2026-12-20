# Design

## Context

For the motivation and the device measurements, see proposal.md (Why).

Today `lib/scrape_checkpoint.lua` keeps one JSON document with a row per ROM, keyed by full source path, in two alternating slots (`scrape-job.0` and `scrape-job.1`). `lib/scrape_resume.lua` builds on it:

- `decide` and `prompt` choose what to do with the previous job;
- `classify` decides per ROM, re-reading and hashing published outputs;
- `Job` provides `plan`, `phase`, `cache_ready`, `consolidated`, `flush`, `close` and `discard`.

`scenes/main.lua` uses the journal at three points:

- `peek_recovery`, before the prompt;
- `open_checkpoint`, in the preparation `checkpoint` phase;
- during the run, through `checkpoint_flush`, the consolidation callback and `close_checkpoint`.

Classic and Consumer share that callback and the `Job` API. The output profile (`output_profile`) does not include the mode.

The device runs LuaJIT 2.1.0-beta3. Interning many long strings that differ only near the end is quadratic there. So each read and write has to stay proportional to one platform, and must not create many temporary strings per row.

## Goals / Non-Goals

**Goals**

- Keep the `Job` API, so the call sites in `scenes/main.lua` and `lib/scrape_prep.lua` change little.
- Bound every checkpoint read and write by one platform's size (at most about 3,000 rows).
- Make the recovery prompt independent of the job's size.

**Non-goals**

- No compaction or append-only log. A full rewrite of a single platform file is cheap enough.
- No migration of v1 journals.

## Decisions

### D1. Layout: a job directory with a summary and one file per platform

```
data/checkpoints/
  current/            the active or interrupted job
    job.txt           summary
    p-<slug>.tsv      progress of one platform
  previous/           last job set aside by restart or re-plan (one rename)
  legacy/             scrape-job.0/.1 from the v1 format, moved, never read
```

`job.txt` is a short `key=value` file:

- `version=2`, `job_id`, `profile` (the existing fingerprint, which already includes provider routing), `finished=0|1`, `current=<index>`;
- one `platform=` line per platform with work, in run order: index, folder name, file name, state (`pending`, `active` or `done`), completed count and planned count.

The recovery prompt reads only this file. That gives the position "N of M" and the completed count without opening any platform file.

`<slug>` is the platform folder name with every byte outside `[A-Za-z0-9._-]` percent-encoded. It is stable, readable, and valid on exFAT.

*Alternative considered:* a single summary plus one big TSV. Its writes would still grow with the job, so it was rejected.

### D2. Platform file: sorted TSV with a header and an end marker

```
#scrappy-checkpoint 2	<folder name>
<name>	<size>	<mtime>	<phase>	<attempt>[	<kind>	<out size>	<out path>]...
#end	<row count>
```

- `name` is the ROM path relative to the platform folder, the same key the planner uses. Rows are sorted by bytewise comparison, which is the order `table.sort` gives.
- Names and paths containing tab, CR, LF or NUL are not recorded. The planner already rejects them as "Unsupported include-list filename". exFAT does not allow these characters in names anyway.
- A file without its `#end` line, or whose row count does not match, is treated as corrupt (the "Corrupt platform progress" scenario). The file is renamed to `p-<slug>.tsv.corrupt-<time>`.
- Tab-separated text is used instead of JSON. It is parsed line by line with `string.find` (plain) and `tonumber`, with no recursive decode. Building it with `table.concat` of each row's fields avoids intermediate strings per field.

*Alternatives considered:*

- Comma-separated values: ROM names contain commas.
- Keeping JSON per platform: decoding cost on the device is the very problem being fixed.

### D3. Atomic, platform-scoped writes

Each write goes through `tmp`, `fsync`, `rename` and `fsync` of the directory, reusing today's `fs.sync`. There is no second slot. A rename is atomic on exFAT under muOS, so a cut during a write leaves the old complete file or the new one (the "Interrupted checkpoint write" scenario). A corrupt file costs at most the checkpoint evidence of one platform, and that platform then falls back to reconciliation.

`Job` tracks dirty platforms:

- **Verified transitions** (`cache_ready`, `consolidated`, `failed`) mark the platform dirty with `verified`.
- **Phases still in progress** mark it `soft`, as today.
- **`flush(force)`** writes only the dirty platforms: the verified ones always, the soft ones after the 30 s interval. `job.txt` is rewritten only when the position, a platform's state, a counter or `finished` changes.

The forced flush at plan installation (`install_plan`) writes only `job.txt` (the "Plan installed" scenario). Rows of ROMs that have not progressed are not written: on resume, a missing row means pending, which is the same verdict as a recorded `pending` row.

### D4. Resume by merge of two sorted lists

When the planner reaches a platform, it lists the folder, as it already does, sorts the names, and loads that platform's file, already sorted. One simultaneous pass over both lists gives:

| Situation | Result |
|---|---|
| Name only in the folder | `pending`: new ROM |
| Name only in the file | dropped: ROM removed |
| Name in both | `classify(row, attrs)` |

This covers the "Same count, different files" scenario without comparing counts. The cost is O(n) per platform after sorting.

As implemented, the same single pass uses a by-name index of the loaded rows instead of two cursors. Each current ROM claims its row; unclaimed rows are dropped at the platform's next write. The result does not depend on call order, and the cost stays O(n).

`classify` keeps today's verdicts (`skip`, `repair`, `changed`, `pending`). For a `consolidated` row, the output check becomes `getInfo(path)`, which must exist with `size == recorded`. It no longer reads the output or computes `djb2`. `M.digest` remains only where something other than resume uses it.

The platform file is loaded inside the cooperative preparation coroutine, once per platform, and released at the end of that platform. The peak memory then stays proportional to the largest platform.

### D5. Alphabetical order in the planner, for both modes

`Prep.plan` sorts the selected platforms by folder name before iterating, and sorts each platform's ROMs. Classic dispatches fetches per group in `plan.platforms` order. Consumer pumps `plan.adds` in insertion order. So the sort in one place gives the same order in both modes, as `Mode parity` requires.

The index N of a platform is its position among the platforms with planned work (M). `job.txt` records the index and the order, so a resume with the same selection keeps the numbering.

### D6. Previous job and legacy format

- **Restart or re-plan with a `current/` present:** remove `previous/` if it exists, then rename `current/` to `previous/`. This keeps only the latest diagnostic copy, which is app-owned data and never artwork, cache or ROMs. The previous job is no longer re-encoded.
- **`scrape-job.0` or `.1` present:** move them to `legacy/` without reading them. `decide` returns `decision` with the reason "legacy checkpoint format", matching the provider rule "legacy checkpoint data cannot establish provider compatibility".
- **Corrupt or unparsable `job.txt`:** `decision` (the "Corrupt job summary" scenario). Re-planning moves the directory to `previous/`.

### D7. Position in the UI and on the dashboard

`state` gains `platform_index` and `platform_count`. They are updated when dispatch moves to another platform: in Classic, the current group; in Consumer, the platform of the next entry returned by `pipeline:next`. They are shown as "Platform N of M: <name>" in the progress window, and exported in the dashboard state with the fields `platform_index` and `platform_count`. The recovery prompt uses the values from `job.txt`.

## Risks / Trade-offs

- **[An image replaced by another of the same size is not detected on resume.]** This was accepted (see proposal). The same applies today to anything changed outside Scrappy between runs, apart from the hash. "Scrape Only Missing Artwork" and a fresh run still cover the case.
- **[Clock or timezone changes alter the source `mtime`.]** In that case the ROM is reprocessed (`changed`): safe, only slower. This is today's behavior.
- **[exFAT may not honor `rename` over an existing file in some kernels.]** The current journal already relies on `rename` over `scrape-job.N`, and it works on the device. A device test cuts power during writes (tasks).
- **[A platform with thousands of ROMs and many output types still rewrites its whole file at every verified batch.]** About 3,000 rows of roughly 150 bytes is 450 KB of text. The design expects tens of milliseconds, and it is measured on the device with `maint_checkpoint_flush` and `maint_checkpoint_close`. If it goes past 100 ms, the fallback is to write every N batches (the soft interval), without changing the format.
- **[Two runs open in parallel.]** Unchanged: a single owner per journal (`active[path]`), now keyed by the directory.

## Migration Plan

1. Install the new version. On the first start, any v1 journal goes to `legacy/` and the prompt offers re-plan or fresh run. Cache and catalogue are not touched.
2. **Rollback:** reinstalling the previous version ignores `current/`, `previous/` and `legacy/`. It sees no `scrape-job.N` and starts without a previous job. Restoring `legacy/scrape-job.*` to `data/checkpoints/` brings back the old job, if wanted.

## Open Questions

- The exact width of the "Platform N of M" text in the 640x480 window (truncating the name) is a layout detail, settled during implementation.
