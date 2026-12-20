# Multi-provider compatibility validation

## Local evidence (19 December 2026)

Final Windows LuaJIT (Lupa) run: syntax checks for every Lua file in lib, helpers and scenes; 16/16 Lua suites passed, exit 0. Python probe parsed and embedded Lua compiled. No network requests were made.

The production worker comparison now runs Classic and Consumer for each
selected provider (ScreenScraper, IGDB, TheGamesDB), both PSP and Ports,
including literal double spaces and apostrophes. Ports uses IGDB when selected,
TheGamesDB otherwise. The effective route is part of the terminal fetch event.
The fixture checks exact source identity, cache-only generation, equal ledger
results and a bounded single fetch per eligible ROM. Regional IGDB cover
override is exercised with invented credentials and a mocked command: existing
region priority and newest cover selection are preserved; no network call.

The cache fixture combines provider resources, distinguishes identical filenames
in different locations, allows missing optional media to request one refresh,
and confirms that offline planning schedules no fetch even with missing cache.
The recovery fingerprint includes deterministic selected/effective routes;
legacy profiles differ and require explicit re-planning. It excludes credentials.
Tests assert that the existing catalogue is not removed by fresh/replanned jobs.
Provider auth/status and quota fixtures exercise correlated failed/pending
outcomes, non-retry on invalid credentials, and redacted details. They are
synthetic; actual provider responses still require device evidence.

## RG35XX probe (pending)

Do not schedule while the main scrape is still running. The probe makes a new
cache for each mode, uses existing authorized provider credentials through a
temporary private config, and uses only two selected ROMs. It never logs raw
provider output or copies real credentials to the computer. Optional media
downloads are disabled for this small probe; the report lists actual cached
resource types. Credentials being configured is not proof that they are valid.
The probe compares cold, warm and offline generation and checks the original
platform cache XML and ROM metadata. It does not yet demonstrate actual muOS
catalogue publication or the interactive recovery popup; these remain pending.

From Windows PowerShell (repository parent):

```powershell
Set-Location 'D:\Downloads\RG35XX\Muos\Scrappy'
scp .\scrappy-provider-test.tar root@192.168.100.19:/tmp/scrappy-provider-test.tar
```

Then, in the RG35XX SSH shell:

```sh
mkdir -p /tmp/scrappy-provider-test
cd /tmp/scrappy-provider-test
tar -xf /tmp/scrappy-provider-test.tar
python3 scripts/run_lua_tests.py syntax:scenes/main.lua syntax:lib/skyscraper.lua syntax:lib/scrape_outcome.lua tests/test_provider_compatibility.lua tests/test_pipeline_workers.lua tests/test_fault_isolation.lua tests/test_scrape_recovery.lua
python3 scripts/provider_probe.py --provider igdb --platform psp --rom-dir /mnt/sdcard/Roms/PSP
```

Return the JSON report and exit status (no raw configuration/logs). After
reviewing the first result, repeat with `--provider thegamesdb` and then
`--provider screenscraper`. Optional `--rom 'Exact name.iso' --rom 'Other.iso'`
selects two known supported games instead of automatic selection. Do not repeat
a blocked/unauthorized/rate-limited test without reviewing the cause.

Recovery remains a separate isolated device verification, not a result of
the above probe. Record all confirmed paths in `MUOS_TEMP_INVENTORY.md`.

### IGDB — RG35XX evidence (passed, 19 December 2026)

Report: `/mnt/sdcard/scrappy-provider-tests/igdb-o36qe_wk/report.json`.
Selected and effective provider: `igdb`; credentials configured, and actual
fetches succeeded. ROMs: `Bloons.iso`, `Bomberman (US).iso` (PSP).

| Mode | Cold fetches | Cold PNGs | Warm fetches / PNGs | Offline fetches / PNGs | Return code |
|---|---:|---:|---:|---:|---:|
| Classic | 2 | 2 | 0 / 2 | 0 / 2 | 0 |
| Consumer | 2 | 2 | 0 / 2 | 0 / 2 | 0 |

All 12 per-ROM generation outcomes were success. Both modes reported the same
resource types, including titles, covers and screenshots. Bomberman lacked
`ages` and `rating` compared with Bloons; no false failure or repeated fetch.
Both source integrity flags were true. The preceding failed attempt
`igdb-3au9inzo` was caused by a missing probe stub, not an observed IGDB error.
ScreenScraper and interactive recovery remain pending.

### TheGamesDB — RG35XX evidence (passed, 19 December 2026)

Report: `/mnt/sdcard/scrappy-provider-tests/thegamesdb-c4v13fy6/report.json`.
Selected and effective provider: `thegamesdb`; credentials configured and
online fetches succeeded for the same two PSP ROMs.

| Mode | Cold fetches | Cold PNGs | Warm fetches / PNGs | Offline fetches / PNGs | Return code |
|---|---:|---:|---:|---:|---:|
| Classic | 2 | 2 | 0 / 2 | 0 / 2 | 0 |
| Consumer | 2 | 2 | 0 / 2 | 0 / 2 | 0 |

All 12 generations succeeded; source cache and ROM integrity flags were true.
Both modes returned identical media-type sets. Unlike IGDB, TheGamesDB
returned no screenshot for either ROM, but returned a wheel and ages for
Bomberman; both games had covers and titles. No optional-media absence caused
failure or network refetch. The two providers were tested in isolated caches;
these results do not establish simultaneous multi-provider fetch safety.

### ScreenScraper — RG35XX evidence (passed, 19 December 2026)

Report: `/mnt/sdcard/scrappy-provider-tests/screenscraper-lqa10i2v/report.json`.
Selected/effective provider was `screenscraper`, with configured and working
credentials, the same two PSP ROMs and both modes returning 0.

| Mode | Cold fetches | Cold PNGs | Warm fetches / PNGs | Offline fetches / PNGs |
|---|---:|---:|---:|---:|
| Classic | 2 | 2 | 0 / 2 | 0 / 2 |
| Consumer | 2 | 2 | 0 / 2 | 0 / 2 |

All 12 PNGs generated, and source cache/ROM metadata remained unchanged.
ScreenScraper provided titles, covers, screenshots and wheels for both ROMs;
Bomberman also had marquee and texture. All three providers now have 36/36
generation outcomes and 12 cold fetches, with zero warm/offline fetches.

### Final isolated publication/recovery probe (passed, 19 December 2026)

`scripts/provider_recovery_probe.py` consumes the three successful reports and
uses their generated PNGs, real ROM metadata, production catalogue publication,
provider routing fingerprint and persistent journal on the RG35XX. It publishes
36 PNGs to a separate temporary catalogue and simulates an interrupted two-ROM
job. Same-provider resume must skip the verified ROM only; a different provider
must block unqualified resume, allow cancel or explicit restart while keeping
valid artwork. No online requests or live catalogue writes are performed.
This exercises the recovery layer, not the interactive UI itself.

Report: `/mnt/sdcard/scrappy-provider-tests/recovery-dx7sw5a1/report.json`.
The RG35XX returned `recovery.lua: OK`, `returncode: 0`, `passed: true`.
All 36 generated images were consolidated. Same-provider resume skipped the
verified ROM and preserved the pending ROM; a changed provider blocked
unqualified resume; a legacy profile required re-planning. Cancel and explicit
re-plan preserved artwork, and the changed profile persisted to the journal.
Source cache XML, ROM metadata and original generated PNG hashes all remained
unchanged. This validates the production publication and persistent recovery
layers with real generated images and ROM metadata in an isolated job; no
interactive LÖVE popup or simultaneous multi-provider fetch was exercised.
