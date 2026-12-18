# Design

## Context

In the NEOGEO probe, 12 overlaps caused four transient XML errors. Cross-platform PSP/NEOGEO probe had five transient reads in NEOGEO quickid, but final XMLs remained valid. The experiment is evidence of transient writes, not proof of universal cross-platform safety.

## Goals / Non-Goals

**Goals:** Prevent concurrent engine access to the same cache while permitting bounded work across genuinely distinct caches.

**Non-Goals:** Changing Skyscraper internals or guaranteeing safety against arbitrary outside processes.

## Decisions

1. Determine the resolved absolute platform cache directory used by each engine invocation; normalize path aliases/symlinks and platform aliases so the same storage is one key. If resolution is ambiguous serialize globally rather than guess.

2. Use a scheduler-owned exclusive lock for both fetch and generate; a generation process is not a read-only client. Acquire before launch, release only after confirmed termination and relevant cache verification. Use a single ownership protocol for Scrappy-controlled launches; do not imply external process coordination.

3. With distinct verified keys, permit at most one download and one generation in the new mode. Alternate bounded work on one cache with fairness; do not launch a second writer just because the producer has emitted stdout.

4. On cancellation retain lock until child is actually stopped/reaped; if termination is uncertain suspend the affected cache. Inspect final XML and record observed integrity rather than treating polling failures as corruption.

## Risks / Trade-offs

- Shared global engine files beyond platform cache may still race -> isolate writable command artifacts, test two real platforms and disable overlap on any incompatibility.
- Lock leakage -> deterministic cleanup and failure injection checks.
- External Skyscraper instance can bypass in-process locks -> document scope and exclude concurrent manual runs.

## Migration Plan

Apply after scheduler. Enable overlap only for different resolved cache paths in the internal Consumer mode after isolated device tests; retain serial/Classic fallback. No automatic repair of existing XML.
