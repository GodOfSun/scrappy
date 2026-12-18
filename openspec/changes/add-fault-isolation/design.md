# Design

## Context

The main scene clears queues on error, falls back to the oldest pending game for unknown outcomes, and processes child output before final exit. Backend events need a stable contract.

## Goals / Non-Goals

**Goals:** Isolate individual ROM errors and account for every task with a correlated, truthful terminal outcome.

**Non-Goals:** New scheduler, durable checkpoint file or changing upstream Skyscraper.

## Decisions

1. Use run ID, task ID, exact ROM identity, phase and outcome in backend messages. Emit terminal success only after child closure and exit/result checks; progress lines are nonterminal. Do not infer success from rc=0 alone if per-ROM output indicates failure.

2. Distinguish recoverable per-ROM failures, transient API/network failures with bounded retry/backoff, rate limits and infrastructure failures. Pause or abort only when continuing is unsafe; preserve unrelated results.

3. For failed batch generation reconcile verified individual outputs or retry unaffected ROMs in smaller groups, with a bounded attempt cap. Remove oldest-task fallback; report unmatched event as diagnostic.

## Risks / Trade-offs

- Retry storms -> cap attempts, honor rate limit and avoid treating missing ROM as transient.
- App cancellation -> issue explicit cancelled/pending state, never success.

## Migration Plan

Apply after path identity. Retain Classic scheduling; introduce correlated events and change summary in both backends.
