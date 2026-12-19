# Spec Delta

## MODIFIED Requirements

### Requirement: Infrastructure handling

Scrappy SHALL bound retries and pause or stop safely on failures that prevent continued work, distinguishing provider authentication and authorization failures from individual ROM failures.

#### Scenario: Rate limit
- **WHEN** provider indicates rate limiting
- **THEN** requests back off or pause rather than looping aggressively

#### Scenario: Unreadable card
- **WHEN** the target storage is no longer accessible
- **THEN** the run stops or pauses safely and existing outputs remain intact

#### Scenario: Authentication or authorization failure
- **WHEN** provider output identifies invalid or missing credentials, or access denial not attributable to a rate limit
- **THEN** Scrappy pauses or stops affected provider requests safely, reports an actionable infrastructure failure without credentials, and does not repeatedly retry each ROM using the same invalid credentials
