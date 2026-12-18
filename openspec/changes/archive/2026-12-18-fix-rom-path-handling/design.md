# Design

## Context

The current flow uses include lists, display-title keys and shared chunk names. Skyscraper 3.21.2 rejected a filename with adjacent spaces.

## Goals / Non-Goals

**Goals:** Preserve and unambiguously identify the exact discovered ROM path across scraping and artwork generation.

**Non-Goals:** ROM renaming, firmware modification or pipeline implementation.

## Decisions

1. Use absolute source directory plus literal filename rather than display title; normalize directory identity only, preserve whitespace and case.

2. Compare literal positional arguments with include lists using isolated probes. Prefer the proven literal-safe invocation; when neither works report a specific unsupported-path outcome.

3. Assign run/task-scoped include files and correlate results by exact source identity; avoid shared chunk names.

## Risks / Trade-offs

- Engine normalization may occur even with positional arguments -> report unsupported path and preserve the ROM.
- Duplicate names on SD cards -> verify path identity.

## Migration Plan

Ship with the existing flow; revert independently if necessary without touching ROMs.

## Implementation clarification

- Source identity is the absolute directory plus the literal filename, not an extensionless title. Distinct storage sources remain distinct even with identical platform folder names.
- The existing shared muOS catalogue layout is retained. Generation dispatches single-ROM requests to the existing parallel workers so ambiguous parser titles cannot identify the wrong member of a batch; equal catalogue basenames on the same platform are serialized until the prior result is copied. This may add process startup overhead; actual device performance and filename acceptance are still to be validated.
- Fetch and generation metadata carry the requested source independently of the human-readable engine output. The exact-path cache index avoids treating a basename match as proof that another ROM was cached.

Local verification: LuaJIT compile checks and `tests/test_rom_paths.lua` plus `tests/test_rom_path_workers.lua` passed on Windows using the locally installed Lua runtime. The latter uses mocked engine output. RG35XX probes and real engine acceptance remain pending.

## Verified invocation decision

On RG35XX, the offline synthetic probe showed positional arguments process the double-space and normal filenames successfully, while the include parser collapses adjacent spaces. Known per-ROM requests now use the literal positional form; unique manifests remain task ownership tokens. See `probe-results.md` for the evidence and limits.
