# Proposal

## Why

The incremental Scrappy pipeline was validated primarily with ScreenScraper and cached artwork. TheGamesDB and IGDB use the same Skyscraper engine, but their routing, authentication errors, media availability and provider-change recovery have not yet been demonstrated on the RG35XX. The current recovery fingerprint also omits the selected scraper provider.

## What Changes

- Validate the three existing providers through the shared Classic and Consumer paths; prioritize TheGamesDB and IGDB with small, isolated online and offline workloads.
- Preserve provider selection, existing platform-specific routing (including Ports), cache identity, credentials handling and legacy mixed-cache reuse.
- Verify provider-specific result/error classification, bounded transient retries, safe rate-limit/authentication handling, and optional missing media without false success or unbounded refetch.
- Include the effective provider selection in recovery compatibility; a provider change requires an explicit re-plan/fresh-run decision, with existing cache and artwork preserved.
- Correct only demonstrated incompatibilities, add regression fixtures, and record real-device evidence and limitations. Keep Classic default, Consumer experimental, overlap off by default, and the fixed one-producer/one-consumer topology.

## Capabilities

### New Capabilities

- `scraping-provider-compatibility`: Respect configured provider routing and report provider-specific outcomes and media availability consistently across existing scraping modes.

### Modified Capabilities

- `scraping-checkpoints`: Treat a changed provider selection/effective routing as incompatible with unqualified resume.
- `scraping-fault-isolation`: Explicitly distinguish provider authentication/authorization failures from individual ROM failures.

## Impact

Provider routing in `lib/skyscraper.lua`, terminal parsing in `lib/parser.lua` and `lib/scrape_outcome.lua`, fetch planning and profile fingerprint in `scenes/main.lua`, cache/media handling in `helpers/artwork.lua`, recovery and regression tests. Existing credentials servers and provider API integration are not redesigned. Device validation requires valid user-supplied authorized credentials and observance of service quotas; missing access remains pending, not a passing test. No dependency, version, worker-count, overlap UI or unrelated UI redesign is proposed.
