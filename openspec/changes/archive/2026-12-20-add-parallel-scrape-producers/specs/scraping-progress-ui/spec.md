# Spec Delta

## MODIFIED Requirements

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
