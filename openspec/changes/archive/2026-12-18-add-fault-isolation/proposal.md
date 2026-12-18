# Proposal

## Why

A single filename rejection or failed generation currently interrupts unrelated work, and successful-looking stdout events can precede process failure. Long runs must retain completed work and expose accurate outcomes.

## What Changes

- Classify ROM-level, retryable and infrastructure errors.
- Introduce correlated terminal task outcomes after process exit.
- Continue unaffected ROMs and report errors without false success.

## Capabilities

### New Capabilities

- `scraping-fault-isolation`: Isolate individual ROM errors and account for every task with a correlated, truthful terminal outcome.

### Modified Capabilities

None.

## Impact

Lua parser, globals, state, both backends, queue logic and finish summary; depends on fix-rom-path-handling.
