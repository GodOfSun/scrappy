# incremental-artwork-consolidation Specification

## Purpose
Publish verified artwork incrementally, without deleting valid existing artwork or overstating completion. Downloaded cache and generated temporary images are not equivalent to catalogue output.

## Requirements

### Requirement: Incremental publication

Scrappy SHALL publish successful required artwork to its final catalogue destinations before the full run completes.

#### Scenario: Completed batch

- **WHEN** 25 eligible ROMs finish generation while other work remains
- **THEN** their verified outputs appear in the catalogue without waiting for remaining platforms

#### Scenario: Final remainder

- **WHEN** the producer finishes with fewer than a full batch
- **THEN** the final eligible outputs are published

### Requirement: Verified result

Scrappy SHALL distinguish generated artwork from successfully consolidated required outputs.

#### Scenario: Copy failure

- **WHEN** a required destination file cannot be written or verified
- **THEN** the ROM is not marked consolidated and remains eligible for recovery

#### Scenario: Optional absence

- **WHEN** an optional media type is unavailable but all required selected outputs are verified
- **THEN** the result reports optional absence without false failure

### Requirement: Retry safety

Scrappy SHALL preserve existing valid files and avoid partial replacement when publication fails.

#### Scenario: Interrupted replacement

- **WHEN** the process is interrupted during a destination copy
- **THEN** the previous valid file is retained or the complete validated replacement exists

#### Scenario: Retry

- **WHEN** publication repeats for the same task
- **THEN** the intended output is reconciled without duplicate or unrelated changes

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
