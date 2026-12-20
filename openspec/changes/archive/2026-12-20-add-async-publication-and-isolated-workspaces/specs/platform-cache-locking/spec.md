# Spec Delta

## ADDED Requirements

### Requirement: Isolated engine auxiliary workspace

Managed concurrent engine invocations SHALL isolate mutable auxiliary workspaces while retaining persistent platform caches and their existing exclusive locks.

#### Scenario: Distinct workspaces
- **WHEN** two processes on independent cache keys overlap
- **THEN** each uses its own mutable HOME and auxiliary files, intended cache and task outputs

#### Scenario: Isolation unavailable
- **WHEN** required workspace isolation cannot be established
- **THEN** Scrappy stops safely or uses a confirmed serial fallback

#### Scenario: Uncertain termination
- **WHEN** a child may still be active
- **THEN** its workspace is not reused or removed and cache ownership is retained
