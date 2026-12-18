# RG35XX probe results — 2026-12-18

Device: MustardOS 2606.0 ANDROMEDA, aarch64; Skyscraper reports v3.21.2. ROM: `/mnt/sdcard/Roms/PSP/God of War  Chains of Olympus.iso` (approximately 1.7 GB). Probe ran on a disposable physical copy, using separate cache, home and output paths. Source file size and mtime comparison reported unchanged (`source_unchanged: true`).

Report: `/mnt/sdcard/scrappy-rom-path-probe/probe-m9uksm5u/report.json`.

| Case | Result | Full log | Interpretation |
| --- | --- | --- | --- |
| Double space, positional | TimeoutExpired (180 s) | Empty | Inconclusive |
| Double space, include | Exit 1, explicit path rejection | Engine reports `God of War Chains of Olympus.iso` with one space | Confirmed engine-side whitespace normalization in include path |
| Safe control, positional | TimeoutExpired (180 s) | Empty | Inconclusive |
| Safe control, include | TimeoutExpired (180 s) | Empty | Inconclusive |

The include file was written directly as UTF-8 bytes by Python and the engine was launched with an argument vector, bypassing the Scrappy Lua code and shell expansion. No successful fetch was demonstrated by this run. Empty logs may reflect buffering or a stall before visible output, not evidence of success or rejection. A small, offline follow-up is needed before selecting the production invocation; do not mark task 2.2 complete.

Cleanup inventory (device, after verification): `/tmp/rom_path_probe.py`, `/tmp/parallel_cache_probe.py`, `/mnt/sdcard/scrappy-rom-path-probe/`, `/mnt/sdcard/scrappy-parallel-tests/`. Do not delete live ROMs, cache, or Scrappy installation.

## Offline synthetic probe (same device and engine)

Report: `/mnt/sdcard/scrappy-rom-path-probe/probe-cm7vzee3/report.json`.

| Case | Exit | Processed | Explicit path rejection |
| --- | --- | --- | --- |
| Double space, positional | 0 | 1/1, exact double-space title echoed | No |
| Double space, include | 1 | 0 | Yes; engine collapsed spaces |
| Safe control, positional | 0 | 1/1 | No |
| Safe control, include | 0 | 1/1 | No |

The tiny synthetic file and local import eliminate large ISO copying and online provider latency. Skyscraper reported successfully processing the three accepted cases; the marker lookup returned false for every case, so the probe does not independently prove the intended custom title was persisted. It proves path acceptance and successful engine processing with both the problematic and control filenames through the positional interface. It does not prove ScreenScraper can finish downloading metadata for the original 1.7 GB ISO.

The user supplied both reports' `source_unchanged: true` values. The original ROM was never renamed, and probe stat checks confirmed its size and modification time remained unchanged.

Decision: use literal positional arguments for known individual ROMs in both fetch and artwork generation. Existing batch manifests remain unique tracking/cleanup tokens, not engine input for these individual requests. Legacy requests without an individual filename can still use include lists. Explicit path rejection identifies the original submitted source path rather than only the engine's normalized diagnostic.
