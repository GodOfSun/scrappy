# scraping-fault-isolation Specification

## Purpose

Isolate individual ROM errors and account for every task with a correlated, truthful terminal outcome. A single filename rejection or failed generation currently interrupts unrelated work, and successful-looking stdout events can precede process failure.

## Requirements

### Requirement: ROM error containment

Scrappy SHALL isolate recoverable ROM failures and continue unrelated work.

#### Scenario: Missing ROM

- **WHEN** one requested file is missing or unsupported
- **THEN** it is reported as failed or skipped by exact identity and other ROMs continue

#### Scenario: Mixed batch

- **WHEN** one ROM breaks a generation group
- **THEN** verified outputs are retained and unaffected ROMs can complete without unbounded retries

### Requirement: Terminal outcome accuracy

Scrappy SHALL report success only when the relevant phase actually succeeds after process termination and correlate it to the original task.

#### Scenario: Premature stdout

- **WHEN** a process prints a success-like line then exits unsuccessfully
- **THEN** the line alone does not mark the task successful

#### Scenario: Unknown event

- **WHEN** an event lacks a matching current task
- **THEN** it does not mark any unrelated ROM as complete

### Requirement: Infrastructure handling

Scrappy SHALL bound retries and pause or stop safely on failures that prevent continued work, distinguishing provider authentication and authorization failures from individual ROM failures.

#### Scenario: Rate limit
- **WHEN** provider indicates rate limiting
- **THEN** requests back off or pause rather than looping aggressively

#### Scenario: Unreadable card
- **WHEN** the target storage is no longer accessible
- **THEN** the run stops or pauses safely and existing outputs remain intact

#### Scenario: Authentication or authorization failure
- **WHEN** provider output identifies invalid or missing credentials, or access denial not attributable to a rate limit
- **THEN** Scrappy pauses or stops affected provider requests safely, reports an actionable infrastructure failure without credentials, and does not repeatedly retry each ROM using the same invalid credentials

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

### Requirement: Provider-scoped infrastructure handling

Consumer SHALL coordinate backoff or suspension for workers of a reliably identified affected provider, retaining safe global stop for shared infrastructure failures.

#### Scenario: Rate limit or authorization
- **WHEN** one provider signals a quota or credential failure
- **THEN** all new requests to it pause or back off, and unrelated authorized providers remain eligible only while shared infrastructure is safe

#### Scenario: Shared infrastructure failure
- **WHEN** storage or network is unavailable
- **THEN** the run pauses or stops globally without claiming unverified completion

#### Scenario: All remaining providers blocked
- **WHEN** no authorized fetch can progress
- **THEN** the run pauses or stops with actionable status, not busy-looping or silently rerouting
