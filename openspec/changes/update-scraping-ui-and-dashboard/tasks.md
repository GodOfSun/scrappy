# Tasks

## 1. Settings and controls

- [x] 1.1 Add backward-compatible settings and validated mode/batch/resume controls; test old config, invalid size and switching modes.
- [x] 1.2 Implement phase-based UI counters and error summary; test cache hit, partial success, cancellation and long names on 640x480 display.

## 2. Dashboard and recovery

- [x] 2.1 Extend dashboard events and parser additively; test old and new event fixtures, consistent counts and no credential leakage.
- [x] 2.2 Connect resume/restart and cooperative cancellation controls; verify compatible and incompatible checkpoint flows.

## 3. Release acceptance

- [x] 3.1 Run Classic and Consumer on RG35XX, including PSP literal paths, same-cache batches, cross-platform overlap and interrupted resume; compare outputs, peak resource use, timing and summary. (Evidence: `tests/scraping_ui_trace.md`. With a warm cache, the overlap run checked only for regressions; its gain was not measured.)
- [x] 3.2 Document new settings, limitations, recovery and Classic fallback; confirm Consumer remains opt-in until the device acceptance criteria pass.
