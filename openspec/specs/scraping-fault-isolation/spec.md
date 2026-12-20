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
