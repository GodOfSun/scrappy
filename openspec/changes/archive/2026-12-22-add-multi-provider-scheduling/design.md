# Design

## Context

Requires archived add-parallel-scrape-producers. validate-multi-provider-compatibility proved three providers separately; cache indexes aggregate resources, get_default_module_for handles existing Ports exception; recovery includes selected/effective routing. Predecessor provides claims, private HOME and reserved provider diagnostic field.

## Goals / Non-Goals

**Goals:** explicit per-platform assignments in Consumer, bounded service-specific admission, truthful diagnostics.

**Non-Goals:** no automatic fallback/load balancing, cache splitting/merging, API redesign or Classic change.

## Decisions

1. Opt-in explicit mapping from platform folder to known provider using existing INI config and minimal controls/docs. Unassigned platforms keep default route; retain Ports exception, validate unsupported overrides and credentials before dispatch. Freeze effective assignments for job. Per-provider integer caps default one unless authorized; global cap remains two initially. No hardcoded service quotas or unauthorized requests.
2. Route immutable request explicitly to provider; existing workers may service different providers sequentially. Scheduler reserves one provider concurrency slot per engine invocation, cache lock and one ready reservation per manifest ROM before launch, rolls back failed dispatch, releases only after confirmed exit and correlated per-member reconciliation. A manifest is homogeneous in effective provider and retains the inherited provider-specific batch opt-in and producer memory guard; count actual service activity separately from engine processes. Same physical cache serial across providers. Credentials follow existing config without leaking in logs/checkpoint. No duplicate persistent cache.
3. Reliable provider-specific rate limit/auth failure suspends that provider for the current run. Already dispatched claims settle, and unrelated providers may proceed while shared infrastructure is safe. Skyscraper output does not reliably provide an authoritative retry deadline. Resume explicitly after the service permits requests or credentials are corrected. Shared/uncertain network/storage failure retains global stop. Drain verified ready and published work before stopping for suspended providers. Never auto-reroute.
4. Fingerprint deterministic sorted effective route map, excluding worker count/ID, HOME and credentials; equivalent existing single-provider profile stays compatible when demonstrable, otherwise explicit re-plan/fresh. Diagnostic provider recorded for fetch attempts, never implies provenance for cached resources. Preserve cache reuse and optional media behavior; no cross-provider image equality requirement.
5. Mock provider failures and limits, then tiny isolated authorized online matrix on distinct physical caches. Compare same-provider baseline, confirm overlap, effective route, per-provider counts and bounds, outputs, RAM, source/cache integrity; one-provider/offline regressions. No deliberate live quota exhaustion or invalid authentication.

## Risks / Trade-offs

Different media: explicit routes and existing cache semantics. Ambiguous errors: conservative global stop. Missing credentials or quotas: leave device tests pending. Avoid extra UI or auto balancing.

## Migration Plan

Default single provider unchanged. Remove the optional route and cap settings for rollback, and re-plan if the output profile changes. The prior benchmark found UI stalls with two engines. The approved isolated comparison uses up to one fetch per provider, a single engine thread per fetch, and measures overlap, UI latency, CPU, memory and I/O before considering broader use.
