# Spec Delta

## ADDED Requirements

### Requirement: Bounded producer pool

Consumer SHALL support a configurable bounded fetch pool, one generator and one publisher, retaining a serial fallback.

#### Scenario: Distinct caches
- **WHEN** two independent cache keys have eligible work and opt-in concurrency is authorized
- **THEN** two producers can overlap within the configured global and service limits

#### Scenario: Reservations full
- **WHEN** ready items plus outstanding per-ROM reservations across all active manifests fill the capacity
- **THEN** producer admission waits and no task is lost

#### Scenario: Batched producer admission
- **WHEN** a producer admits a compatible multi-ROM manifest
- **THEN** every member reserves capacity and the entire manifest has one exclusive cache owner until confirmed child exit and reconciliation

#### Scenario: Insufficient resource headroom
- **WHEN** measured device headroom is insufficient or unverified for concurrent batched producers
- **THEN** Scrappy retains safe serial admission or reduces the effective batch size with visible diagnostics, without silently enabling higher concurrency

#### Scenario: Serial fallback
- **WHEN** overlap is disabled or prerequisites are unavailable
- **THEN** engine invocations remain serial

### Requirement: Producer claim correlation

The scheduler SHALL own each active fetch claim and accept terminal outcomes only for matching run, batch, source, task, worker and attempt, retaining claim ownership through confirmed child exit and reconciliation of every manifest member.

#### Scenario: Out of order
- **WHEN** a later fetch returns first
- **THEN** only its own verified ROM becomes eligible

#### Scenario: Duplicate or stale
- **WHEN** a result from another claim arrives
- **THEN** it cannot change another task, lock or reservation

#### Scenario: Cancel
- **WHEN** several fetches are active when the user cancels
- **THEN** all admissions stop and outstanding claims safely settle before closure
