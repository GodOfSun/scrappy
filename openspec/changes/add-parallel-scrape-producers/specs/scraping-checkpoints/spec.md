# Spec Delta

## ADDED Requirements

### Requirement: Producer attempt diagnostics

Platform checkpoints SHALL support optional last fetch worker and attempt identifiers for diagnosis, never as live ownership or skip evidence.

#### Scenario: Interrupted claim
- **WHEN** a producer attempt was interrupted
- **THEN** recovery treats it as unfinished until verified and eligible work may receive a new claim

#### Scenario: Existing v2 journal
- **WHEN** valid progress predates diagnostic fields
- **THEN** existing evidence remains readable, with unknown diagnostics and no forced re-plan solely due to the format extension
