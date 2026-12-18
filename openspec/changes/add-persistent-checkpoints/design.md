# Design

## Context

The provider cache survives individual engine exits, but phase and final-output state are not equivalent. The device may lose power at any point.

## Goals / Non-Goals

**Goals:** Resume interrupted scraping from durable verified progress without blindly trusting transient state or modifying existing ROMs.

**Non-Goals:** Cross-device sync, persistent credentials, a second concurrent job, or a database dependency.

## Decisions

1. Use a small versioned checkpoint file in app-owned persistent storage, not /tmp. Write a temporary sibling then replace atomically; retain previous valid generation where supported. Record job ID, platform/cache/source identities, relevant settings/output profile fingerprint, per-ROM phase, attempt state and verification references; exclude credentials and raw secrets.

2. Persist cache-ready and consolidated only after the corresponding verification, with bounded checkpoint writes; on resume treat in-flight phases as pending/reconciliation candidates. Verify cache and catalogue outputs again, including output settings and source identity; detect changed inputs using recorded file attributes and revalidate rather than trust stale data.

3. Only one active resumed job may own the journal. Explicit restart starts a fresh job after preserving existing cache/artwork; keep incomplete/corrupt checkpoint available for diagnostics and fall back safely rather than interpreting it as a completed run.

4. Provide an internal recovery decision interface. Offer compatible resume by default; incompatible settings require an explicit restart or re-plan decision in the UI change.

## Risks / Trade-offs

- SD wear or sudden power loss -> coalesce nonterminal writes, flush verified publication boundaries and validate journal on load.
- Stale evidence -> revalidate actual artifacts; never skip a ROM solely because checkpoint says complete.
- Lost checkpoint -> use existing cache safely but do not invent success.

## Migration Plan

Apply after consolidation; introduce version 1 journal with no existing state migration necessary. Disabling resume leaves cache and final artwork intact.
