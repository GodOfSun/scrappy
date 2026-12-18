# Proposal

## Why

Scraping can halt when Skyscraper rejects a filename. The PSP experiment reproduced a double-space filename being normalized to one space; the earlier NEOGEO error remains unexplained.

## What Changes

- Preserve exact ROM filenames across discovery and invocation.
- Use unique source and chunk identities and report unsupported filenames.
- Never rename source ROMs automatically.

## Capabilities

### New Capabilities

- `rom-path-handling`: Preserve and unambiguously identify the exact discovered ROM path across scraping and artwork generation.

### Modified Capabilities

None.

## Impact

Lua UI, helpers/config.lua, lib/skyscraper.lua, fetch/generation backends and parser. No engine fork.
