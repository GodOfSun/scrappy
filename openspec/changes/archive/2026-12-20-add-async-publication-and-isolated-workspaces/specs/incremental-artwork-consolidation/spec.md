# Spec Delta

## ADDED Requirements

### Requirement: Bounded asynchronous publication

Bulk artwork publication SHALL use one dedicated publisher with bounded outstanding work, independent of UI rendering and input.

#### Scenario: Slow publication
- **WHEN** a verified generation batch awaits slow copying
- **THEN** the UI remains responsive and generated and consolidated counts stay distinct

#### Scenario: Queue full
- **WHEN** generated, queued and publishing items reach the bound
- **THEN** generation admission waits without losing items

#### Scenario: Last batch
- **WHEN** engine work finishes while publication remains outstanding
- **THEN** final summary and checkpoint closure wait for correlated publication results and the final partial batch

### Requirement: Safe publisher settlement

Scrappy SHALL accept only correlated current-run publication results and settle in-flight writes safely before cancellation or reuse.

#### Scenario: Failed copy
- **WHEN** publication fails or the worker stops unexpectedly
- **THEN** unverified work remains recoverable and prior valid artwork is preserved

#### Scenario: Cancel
- **WHEN** the user cancels during a copy
- **THEN** admission stops, the active copy settles safely and verified results are recorded; unpublished items remain eligible

#### Scenario: Stale result
- **WHEN** a duplicate or delayed acknowledgment arrives
- **THEN** it cannot double-count, affect another task or release its files
