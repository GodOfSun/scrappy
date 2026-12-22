# Spec Delta

## ADDED Requirements

### Requirement: Provider-scoped infrastructure handling

Consumer SHALL coordinate backoff or suspension for workers of a reliably identified affected provider, retaining safe global stop for shared infrastructure failures.

#### Scenario: Rate limit or authorization
- **WHEN** one provider signals a quota or credential failure
- **THEN** all new requests to it pause or back off, and unrelated authorized providers remain eligible only while shared infrastructure is safe

#### Scenario: Shared infrastructure failure
- **WHEN** storage or network is unavailable
- **THEN** the run pauses or stops globally without claiming unverified completion

#### Scenario: All remaining providers blocked
- **WHEN** no authorized fetch can progress
- **THEN** the run pauses or stops with actionable status, not busy-looping or silently rerouting
