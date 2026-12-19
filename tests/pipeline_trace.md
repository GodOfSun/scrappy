# Producer/consumer pipeline regression evidence

## Local LuaJIT validation

The scheduler tests cover a capacity smaller than the batch threshold,
cache-identity batches, final remainder, cancellation, stale/duplicate and
premature progress events, offline work, and a missing persisted cache.
The worker comparison exercises the production fetch and generation workers
with deterministic subprocesses: five distinct ROMs, four generated and one
skipped, identical Classic/Pipeline ledger reports, no concurrent child
processes, and generation before the last fetch. Existing fault isolation and
ROM identity tests are also included in the regression suite.

## Target-device validation (passed, 2026-12-18)

`scripts/pipeline_probe.py` compares two exact cached ROM paths with the real
Skyscraper executable and LuaJIT. Each mode gets a separate copied platform
cache, private HOME/configuration and output folders; no provider requests are
made. The report compares terminal ledger rows, generated PNG counts and the
unchanged source cache XML / ROM metadata. It does not exercise the interactive
LÖVE scene or actual online provider calls; online ordering is covered by the
deterministic worker comparison. Interactive UI validation and benchmarking
remain necessary before making Pipeline the default.

The RG35XX passed the syntax checks for `scenes/main.lua`,
`lib/scrape_pipeline.lua`, and `helpers/artwork.lua`, and all five Lua test
suites (fault isolation, ROM paths, ROM worker identity, pipeline scheduler,
and Classic/Pipeline worker comparison).

Real-engine probe: `/mnt/sdcard/scrappy-pipeline-tests/probe-7bybj7vg`.

| ROM | Classic | Pipeline | Classic PNGs | Pipeline PNGs |
|---|---|---|---:|---:|
| `2020bb.zip` | success | success | 1 | 1 |
| `3countb.zip` | success | success | 1 | 1 |

Both modes returned code 0, generated 2 ROMs, and left 0 pending.
The reported `source_cache_unchanged`, `source_roms_unchanged`, and `passed`
flags were all true. No live catalogue publication was attempted.
