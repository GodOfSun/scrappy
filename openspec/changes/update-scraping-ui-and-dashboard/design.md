# Design

## Context

The new mode uses one producer and one consumer, per-cache exclusions, verified publication and checkpoint recovery. The existing concurrentGeneration setting belongs to Classic mode.

## Goals / Non-Goals

**Goals:** Expose understandable controls and accurate incremental progress on the RG35XX and its dashboard while retaining existing behavior.

**Non-Goals:** A wholesale UI redesign, new rendering framework or remote provider account changes.

## Decisions

1. Keep Classic as the initial default. Provide Consumer opt-in with batch size default 25, positive bounded integer with validated limits chosen for RG35XX after benchmarking. Keep legacy concurrency setting scoped to Classic; Consumer uses one producer and one consumer. Resume-compatible jobs is enabled by default, with clear resume/restart choice for incompatible state.

2. Use authoritative correlated state and counts: downloaded/cache-ready includes cache hits explicitly distinguished from network downloads, generated and consolidated are separate, and failed/skipped/cancelled are visible. Counts are phase counters, not additive categories; show terminal per-ROM summary without double-counting.

3. Update progress events additively/versioned to keep existing dashboard clients functioning where practical. The dashboard uses same counters and recovery state, not log inference. Do not expose secrets.

4. Keep main UI responsive and cancellation cooperative; show stopping until process is terminated and checkpoint is reconciled. Do not mark partial runs completed. Validate controls using existing visual patterns.

## Risks / Trade-offs

- Small screen -> prioritize stage counts and concise error list with detailed logs.
- Settings migration -> preserve existing Classic settings and supply safe defaults for absent keys.
- New mode instability -> Classic remains selectable; fallback does not delete cache or outputs.

## Migration Plan

Introduce settings with backward-compatible defaults; release Consumer as opt-in only after end-to-end acceptance. Reverting to Classic retains existing storage and avoids interpreting new settings as old concurrency values.
