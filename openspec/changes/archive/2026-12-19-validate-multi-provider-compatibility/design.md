# Design

## Context

See proposal.md. `lib/skyscraper.lua` selects the effective provider through `get_default_module_for`; Classic and Consumer dispatch through the same engine and fetch backend, while Ports has special provider routing. `helpers/artwork.lua` indexes cached resources by source identity and platform, not provider. `scenes/main.lua` builds a recovery output profile that presently omits provider selection. `lib/parser.lua` and `lib/scrape_outcome.lua` handle terminal evidence and some provider-specific output; authentication/authorization handling needs verification. Single-ROM dispatch was introduced to protect exact filenames, and must not regress.

## Goals / Non-Goals

**Goals:**
- Confirm actual behavior of all three providers, including cold/warm cache, media availability, error taxonomy and recovery.
- Keep the existing provider selection, effective routes, shared cache identity, lock ownership and artwork output semantics.
- Repair only verified compatibility defects, with deterministic regressions and real RG35XX evidence.

**Non-Goals:**
- Reimplement APIs, change credentials flow, force provider-exclusive cache refreshes, redesign regional artwork selection or perform bulk network tests.
- Change the fixed one-producer/one-consumer topology, enable overlap by default or add provider fallback.

## Decisions

1. **Common path, explicit routing.** Exercise the same fetch function and effective module selection in both modes, including the existing Ports exception. Retain the legacy single-scrape IGDB regional cover override where applicable; do not change it merely to make all providers return identical media. Verify provider command construction with deterministic fixtures before any network request.
2. **Provider-neutral cache reuse.** Cache keys remain platform-based, with exact ROM source identity; existing mixed-provider cache entries can be reused when verified. Do not claim attribution for an aggregate cache hit or delete old resources upon changing selection. Compare modes against each other only for the same provider and profile, not artwork bytes across different providers.
3. **Terminal classification.** Capture redacted real provider output; add deterministic fixtures for success, not found, optional media missing, rate limit, transient transport/server error, authentication/authorization and unknown failures. Respect explicit rate-limit signals even where HTTP status overlaps with access denial; distinguish infrastructure errors from per-ROM failures. Reuse bounded retry and stop behavior; never deliberately exhaust real service quotas or repeatedly submit invalid credentials. No secret-bearing output in reports/checkpoints.
4. **Recovery compatibility.** Extend the stable profile fingerprint with selected provider and deterministic effective routing information, not credentials. Legacy profiles without sufficient evidence are incompatible with unqualified resume. Use existing explicit re-plan/fresh-run workflow, retaining verified catalogue and shared cache. No automatic destructive provider refresh.
5. **Isolated validation matrix.** Use 2–3 supported ROMs per provider with authorized credentials, separate copied/isolated cache and destination paths, cold fetch then warm reuse/offline checks, same-provider Classic/Consumer comparison and an offline ScreenScraper regression. Keep the user's live 15,000-ROM scrape untouched; prove source ROMs and original cache remain unchanged. Verify Ports route locally; capture live routing only when supported and authorized. Run fault fixtures locally rather than deliberately triggering real provider failures. Record actual results and limitations; missing credentials or unavailable service leave device validation pending.

## Risks / Trade-offs

- Providers may return different artwork or incomplete media: report verified availability; do not require cross-provider visual equivalence.
- Existing mixed caches may hide online defects: isolate cold and warm cases, and distinguish cache hits from actual provider calls.
- Network quotas and service failures vary: bound workload, respect rate limits and separate environment limitations from code failures.
- Older checkpoints may need explicit re-planning: preserve source cache and catalogue; avoid silent resume with unknown provider provenance.
- Device resources and shared cache locks constrain future parallelism: retain one producer and one consumer in this change.

## Migration Plan

No cache format migration or dependency changes. Persist provider compatibility in new recovery profiles; offer safe re-planning or a fresh run for incompatible profiles. Validate locally first, then provide exact user-run muOS commands, record evidence and update `tests/MUOS_TEMP_INVENTORY.md`. Keep existing build available for rollback.

## Follow-up (separate change)

After provider compatibility is demonstrated, evaluate bounded N fetch producers feeding one artwork generation consumer (`N:1`). Start with distinct platform cache keys, global and per-provider request limits, backpressure, retry coordination, and measured memory/throughput on the RG35XX. Never permit concurrent conflicting access to the same cache. Investigate safe engine-native multi-ROM concurrency separately from multiple processes, retaining literal filename correctness. Provider fallback and multiple-provider artwork precedence require their own specification and validation. This change does not implement that topology.
