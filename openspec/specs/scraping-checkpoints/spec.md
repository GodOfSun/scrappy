# scraping-checkpoints Specification

## Purpose

Resume interrupted scraping from durable verified progress without blindly trusting transient state or modifying existing ROMs. An overnight run may stop before the user sees any output, and a restart currently lacks reliable per-ROM progress.

## Requirements

### Requirement: Durable progress

Scrappy SHALL persist verified job progress on persistent storage without storing provider credentials.

#### Scenario: Power loss

- **WHEN** a completed batch was verified and the run then stops unexpectedly
- **THEN** the next start can recover its persisted progress or reconcile its existing valid outputs

#### Scenario: In-flight phase

- **WHEN** a process was active when the run stopped
- **THEN** resume treats that phase as incomplete until verified

### Requirement: Evidence-based resume

Scrappy SHALL validate relevant source, cache, output and settings state, including the selected provider and effective provider routing, before skipping previously processed work.

#### Scenario: Valid completed work
- **WHEN** the same job resumes with verified outputs unchanged
- **THEN** completed ROMs are not unnecessarily downloaded or generated again

#### Scenario: Missing final image
- **WHEN** a recorded consolidated image is now absent
- **THEN** the affected ROM is eligible for repair

#### Scenario: Settings or source changed
- **WHEN** the prior job is no longer compatible
- **THEN** Scrappy requires a safe recovery decision and does not silently skip affected work

#### Scenario: Provider changed or unknown
- **WHEN** the selected provider or effective routing differs from the prior job, or legacy checkpoint data cannot establish provider compatibility
- **THEN** Scrappy requires explicit re-planning or a fresh run rather than unqualified resume, while preserving existing cache and artwork

### Requirement: Journal recovery

Scrappy SHALL handle incomplete or invalid checkpoint data without overwriting existing valid artwork or inventing completed results.

#### Scenario: Corrupt checkpoint

- **WHEN** the latest journal cannot be parsed
- **THEN** the previous valid journal is considered or safe restart/reconciliation is offered

#### Scenario: Explicit restart

- **WHEN** the user chooses a fresh run
- **THEN** existing cache and catalogue are preserved unless an independent explicit deletion action is requested
