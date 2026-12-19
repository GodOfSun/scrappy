# scraping-progress-ui Specification

## Purpose

Expose understandable controls and accurate incremental progress on the RG35XX and its dashboard while retaining existing behavior. The existing UI implies a single scraping phase and a global success/error summary.

## Requirements

### Requirement: Mode and batch controls

Scrappy SHALL allow selection of Classic or Consumer with validated batch size and backward-compatible settings.

#### Scenario: Existing installation

- **WHEN** new settings keys are absent
- **THEN** Classic is selected with existing controls preserved

#### Scenario: Consumer settings

- **WHEN** Consumer is selected with no batch override
- **THEN** the batch target is 25 and concurrency is bounded to one producer and one consumer

#### Scenario: Invalid batch size

- **WHEN** a nonpositive or out-of-range value is entered
- **THEN** Scrappy rejects it or restores a valid value without starting with invalid configuration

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
