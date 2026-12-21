# scraping-progress-ui Specification

## Purpose

Expose understandable controls and accurate incremental progress on the RG35XX and its dashboard while retaining existing behavior. The existing UI implies a single scraping phase and a global success/error summary.

## Requirements

### Requirement: Mode and batch controls

Scrappy SHALL allow selection of Classic or Consumer with validated batch size, bounded producer count and backward-compatible settings.

#### Scenario: Existing installation
- **WHEN** new settings keys are absent
- **THEN** Classic is selected with existing controls preserved

#### Scenario: Consumer settings
- **WHEN** Consumer is selected with no batch or producer override
- **THEN** the batch target is 25 and concurrency is bounded to one producer and one consumer

#### Scenario: Invalid batch size
- **WHEN** a nonpositive or out-of-range value is entered
- **THEN** Scrappy rejects it or restores a valid value without starting with invalid configuration

#### Scenario: Invalid producer count
- **WHEN** a value outside the supported range is entered
- **THEN** Scrappy rejects it or restores the safe default without changing Classic generation controls

### Requirement: Truthful progress

The UI and dashboard SHALL distinguish phase progress and per-ROM outcome accurately.

#### Scenario: Generated but not copied

- **WHEN** an image exists in temporary output only
- **THEN** the generated count advances but consolidated does not

#### Scenario: Partial failure

- **WHEN** one ROM fails while others finish
- **THEN** the summary shows verified completion and failure separately without double-counting

#### Scenario: Cache hit

- **WHEN** a cached game requires no download
- **THEN** the UI identifies it as cache-ready rather than a new network download

### Requirement: Recovery and cancellation

Scrappy SHALL expose safe recovery and cancellation controls for eligible jobs.

#### Scenario: Compatible interrupted run

- **WHEN** a valid checkpoint is found
- **THEN** the UI offers resume, with resume enabled by default, or explicit fresh run

#### Scenario: Incompatible run

- **WHEN** ROMs or output settings differ
- **THEN** the user is offered safe re-plan or restart rather than an unqualified resume

#### Scenario: Cancel request

- **WHEN** the consumer or producer is active
- **THEN** the UI reports stopping until safe termination and does not claim full completion

### Requirement: Responsive preparation

Scrappy SHALL render a preparation state before intensive startup work and keep UI rendering and input responsive during preparation in Classic and Consumer.

#### Scenario: Large collection
- **WHEN** the user starts Scrape All for a large collection
- **THEN** the preparation screen appears before cache parsing and full ROM enumeration finish, and continues to update while preparation proceeds

#### Scenario: Unknown total
- **WHEN** ROM discovery is incomplete
- **THEN** progress identifies the current preparation phase and discovered count without presenting an unverified final total or completed percentage

#### Scenario: Plan ready
- **WHEN** preparation completes successfully
- **THEN** the same verified ROM identities, cache decisions and checkpoint eligibility are carried into execution as in the equivalent synchronous plan

### Requirement: Safe preparation cancellation

Scrappy SHALL allow cancellation during preparation and prevent concurrent or stale preparations from starting scraping work.

#### Scenario: Cancel before dispatch
- **WHEN** the user cancels during discovery, cache loading or checkpoint validation
- **THEN** the UI acknowledges cancellation, stops preparation safely, preserves existing artwork and checkpoints, and dispatches no new scraping workers

#### Scenario: Repeated start
- **WHEN** the user requests another start while preparation is active or stopping
- **THEN** no duplicate run is queued and late results from the cancelled run cannot start a later run

#### Scenario: Preparation failure
- **WHEN** required storage or preparation data becomes unavailable
- **THEN** the UI reports the failure, returns to a safe state and does not claim successful work or destroy verified progress

### Requirement: Responsive execution progress

Scrappy SHALL keep rendering and cancellation responsive while ongoing scrape progress and maintenance are processed without weakening cache locking, durability or publication verification.

#### Scenario: Expensive maintenance
- **WHEN** a large cache update, consolidation or checkpoint operation is underway
- **THEN** progress remains accurate and the UI continues to accept input, with stopping status shown until any in-flight operation has safely settled

#### Scenario: No work
- **WHEN** preparation discovers no eligible ROMs
- **THEN** the user receives the appropriate no-work result without entering an indefinite preparation or scraping state

### Requirement: Deterministic processing order

Scrappy SHALL plan platforms alphabetically by folder name and ROMs by filename. Parallel admission follows that priority subject to safety and capacity; completion may be out of order.

#### Scenario: Several platforms selected
- **WHEN** a serial run includes several platforms
- **THEN** their work starts in alphabetical order of folder name, independently of the order in the configuration file

#### Scenario: Resumed run
- **WHEN** an interrupted job is resumed with the same selection
- **THEN** the platforms keep the same order and position numbering as in the interrupted run

#### Scenario: Parallel completion
- **WHEN** several platforms are active
- **THEN** the UI reports the actual platform and active count without implying earlier platforms are completed

### Requirement: Platform position

The progress UI, dashboard and recovery prompt SHALL show the reported platform's position as N of M, where M counts selected platforms with planned work; concurrent activity does not imply previous positions are complete.

#### Scenario: Run in progress
- **WHEN** the third of sixteen platforms with work is being processed
- **THEN** the progress UI and dashboard show platform 3 of 16 with that platform's name

#### Scenario: Recovery prompt
- **WHEN** an interrupted job is found at start
- **THEN** the recovery prompt shows the last recorded position and completed count without loading per-ROM progress

#### Scenario: Platform without work
- **WHEN** a selected platform has no ROMs to process
- **THEN** it is not counted in M and does not get a position
