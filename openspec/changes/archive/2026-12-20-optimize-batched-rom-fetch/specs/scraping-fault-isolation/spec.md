# Spec Delta

## ADDED Requirements

### Requirement: Batch terminal reconciliation

Scrappy SHALL reconcile each fetch group member independently after confirmed process termination using exact identity and verified persisted cache evidence, without claiming success from progress output alone.

#### Scenario: Partial batch failure
- **WHEN** an engine group exits unsuccessfully after some members have usable verified persisted cache
- **THEN** those resources remain eligible for cache-ready reconciliation without claiming unproven successful network downloads, and unresolved members remain eligible for bounded repair

#### Scenario: Recoverable ROM error
- **WHEN** one member causes a group failure that is reliably attributable to that ROM or invocation
- **THEN** only unresolved members may be retried via bounded smaller-group or single-ROM fallback and unrelated verified work is preserved

#### Scenario: Infrastructure failure
- **WHEN** a group encounters a provider rate limit, authorization, network or storage failure
- **THEN** existing safe backoff/stop rules apply; no automatic batch splitting causes repeated requests to an affected provider

#### Scenario: Cancel or stale result
- **WHEN** a batch is cancelled, interrupted or a previous attempt reports late
- **THEN** no stale outcome marks another task complete, cache ownership is retained until confirmed exit, and unresolved work remains recoverable
