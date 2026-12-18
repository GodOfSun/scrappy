# Design

## Context

Fetch backend works per ROM; main scene starts generation only after all platforms finish. RG35XX has limited CPU/RAM and existing generation concurrency is configurable.

## Goals / Non-Goals

**Goals:** Schedule incremental cache-ready work with bounded queues and clear phase ownership while preserving a serial fallback.

**Non-Goals:** Cache locking implementation, durable resume, artwork publication guarantees and UI controls are separate changes.

## Decisions

1. Use one producer and one generation consumer for the new mode; bounded queue applies backpressure without dropping tasks. Group by actual cache identity; allow a full batch (initial target 25), a final remainder, or cached-only work to become ready.

2. Only enqueue an item after fetch has closed and persisted cache availability is confirmed, not from an in-process stdout event. Use correlated phase outcomes from fault isolation.

3. Keep the scheduler selectable internally but serial until the cache lock contract exists. On the same cache alternate phases with deliberate fairness; later allow different-cache overlap. Classic remains default through integration and device validation.

4. Use explicit state transitions (pending, fetching, cache-ready, generating, generated, failed, skipped, cancelled); do not equate generated with consolidated. Propagate producer end-of-stream and drain queue before successful completion.

## Risks / Trade-offs

- Backpressure starvation -> scheduler must allow consumer to run before producer fills queue; tests for small capacity and end-of-stream.
- Extra per-batch engine startup -> benchmark and tune the batch size.
- Unproven same-cache concurrency -> never enable it without locking.

## Migration Plan

Implement behind internal mode selection after path/fault changes; keep Classic default and no unlocked concurrent access. Enable cross-cache overlap only after cache-locking integration.
