# Spec Delta

## ADDED Requirements

### Requirement: Effective route map compatibility

Recovery compatibility SHALL include deterministic effective provider assignments and exclude credentials, worker count and transient claims.

#### Scenario: Route changed
- **WHEN** the effective provider of planned work changes since the previous job
- **THEN** unqualified resume is blocked and explicit re-plan or fresh run preserves existing cache and artwork

#### Scenario: Worker count changed
- **WHEN** worker count changes but effective routes and compatible output settings do not
- **THEN** this alone does not invalidate verified completed ROMs

#### Scenario: Attempt provider
- **WHEN** a fetch attempt is recorded
- **THEN** its effective provider is optional diagnostic metadata and not cache provenance or proof of current ownership
