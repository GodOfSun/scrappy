# Spec Delta

## ADDED Requirements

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
