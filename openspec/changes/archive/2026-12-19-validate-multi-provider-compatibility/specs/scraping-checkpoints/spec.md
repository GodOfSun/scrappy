# Spec Delta

## MODIFIED Requirements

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
