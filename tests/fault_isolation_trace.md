# Fault isolation regression evidence

Date: 2026-12-18. Target: RG35XX with muOS, Skyscraper 3.21.2 and the LuaJIT
library shipped with Scrappy.

## Output contract

The earlier NEOGEO generation/fetch logs show a per-ROM found message followed
by the process summary (including the number successfully processed and the
number skipped). The generation run also reports writing Pegasus metadata; the
fetch run reports writing the resource cache. A found message alone is not a
terminal result. Require a single-ROM positive result, a processed count of one,
no parsed failure/skip, and a verified child exit after closing the stream.

## Automated regression

The initial device run reported successful syntax checks for the main scene
and both backends, plus passing fault-isolation, ROM path, and worker identity
tests. These tests exercise the Lua protocol and ledger without LÖVE UI or live
provider calls. See `test_fault_isolation.lua` and `test_rom_path_workers.lua`.
The second device validation also passed the syntax check for
`lib/skyscraper.lua` and all three Lua regression suites.

## Mixed real generation (offline)

Probe: `/mnt/sdcard/scrappy-fault-tests/probe-8mlcqaak`.

| Order | ROM | Terminal outcome | Generated PNGs |
|---|---|---|---:|
| 1 | `2020bb.zip` | success | 1 |
| 2 | `__scrappy_missing_rom_probe__.zip` | failed (ROM) | 0 |
| 3 | `3countb.zip` | success | 1 |

Reported: 3 total, 2 successful, 1 failed, 0 pending; return code 0;
`source_cache_unchanged: true`, `source_roms_unchanged: true`, `passed: true`.
The probe calls the actual Skyscraper executable with the same process outcome
and ledger functions used in Classic, using copied cache and isolated output.
It does not exercise the interactive LÖVE scene or real API retry/rate limits;
those cases are covered by the deterministic Lua tests.
