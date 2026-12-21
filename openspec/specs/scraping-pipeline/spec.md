# scraping-pipeline Specification

## Purpose

Schedule incremental cache-ready work with bounded queues and clear phase ownership while preserving a serial fallback. The current application waits for all platform downloads before artwork generation.

## Requirements

### Requirement: Bounded work delivery

The pipeline SHALL make cache-ready work available incrementally without losing tasks or growing its queue without bound.

#### Scenario: Batch threshold

- **WHEN** a configured batch becomes cache-ready while downloads remain
- **THEN** generation becomes eligible before the entire run completes

#### Scenario: Remainder

- **WHEN** the producer completes with fewer items than the batch threshold
- **THEN** the remaining ready work is scheduled

#### Scenario: Full queue

- **WHEN** consumer throughput is lower than producer throughput
- **THEN** producer admission is throttled and no task is silently discarded

### Requirement: Phase ordering

The pipeline SHALL schedule generation only for persistently cache-ready work and account for terminal outcomes.

#### Scenario: Fetch process still running

- **WHEN** stdout reports a result before the fetch process closes
- **THEN** generation is not scheduled for that result yet

#### Scenario: Offline work

- **WHEN** requested ROMs already have usable cached data
- **THEN** they can enter generation without unnecessary remote requests

### Requirement: Safe transition

Classic scheduling SHALL remain available; the new mode SHALL NOT enable overlapping engine access before the cache-locking capability is integrated.

#### Scenario: Locking absent

- **WHEN** new scheduling mode is exercised before cache locking is available
- **THEN** engine calls run serially

#### Scenario: Producer finished

- **WHEN** there are outstanding eligible consumer items
- **THEN** run completion waits until they have terminal outcomes

### Requirement: Bounded online fetch batches

Consumer SHALL support bounded multi-ROM fetch groups for proven-compatible engine invocations while preserving single-ROM fallback and per-ROM capacity accounting.

#### Scenario: Eligible batch
- **WHEN** several pending online ROMs have the same physical cache, source platform, effective provider and compatible invocation settings
- **THEN** a supported batch may use one engine process and each member reserves its own ready-queue capacity

#### Scenario: Capacity or remainder
- **WHEN** remaining work or available capacity is smaller than the configured fetch batch
- **THEN** the admitted group is reduced and no work is lost or admitted beyond the bound

#### Scenario: Unsupported provider or disabled batching
- **WHEN** batching is disabled or the effective provider/invocation has not been validated
- **THEN** the proven single-ROM path remains available without changing provider routing

#### Scenario: Progress
- **WHEN** the engine processes a multi-ROM manifest or multiple manifests for one platform
- **THEN** progress distinguishes individual ROMs, manifest completion and actual platform completion without falsely claiming completion

#### Scenario: Cache lock
- **WHEN** a fetch group is running
- **THEN** its cache stays exclusively owned until confirmed process exit and persisted cache verification; generation cannot consume an unverified ROM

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
