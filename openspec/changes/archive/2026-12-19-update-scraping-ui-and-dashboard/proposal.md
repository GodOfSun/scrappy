# Proposal

## Why

The existing UI implies a single scraping phase and a global success/error summary. A staged pipeline needs visible phase progress, recovery controls and a familiar fallback.

## What Changes

- Expose Classic and Consumer mode selection, batch size and recovery preference.
- Display downloaded/cache-ready, generated, consolidated, failed and skipped outcomes separately.
- Support safe cancellation/resume and keep dashboard compatibility.

## Capabilities

### New Capabilities

- `scraping-progress-ui`: Expose understandable controls and accurate incremental progress on the RG35XX and its dashboard while retaining existing behavior.

### Modified Capabilities

None.

## Impact

scenes/settings.lua, scenes/main.lua, settings defaults, scripts/scrape_dashboard.py and dashboard event JSON. Requires all preceding changes.
