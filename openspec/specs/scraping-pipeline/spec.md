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
