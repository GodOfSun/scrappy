# Spec Delta

## ADDED Requirements

### Requirement: Bounded online fetch batches

Consumer SHALL support bounded multi-ROM fetch groups for proven-compatible engine invocations while preserving single-ROM fallback and per-ROM capacity accounting.

#### Scenario: Eligible batch
- **WHEN** several pending online ROMs have the same physical cache, source platform, effective provider and compatible invocation settings
- **THEN** a supported batch may use one engine process and each member reserves its own ready-queue capacity

#### Scenario: Capacity or remainder
- **WHEN** remaining work or available capacity is smaller than the configured fetch batch
- **THEN** the admitted group is reduced and no work is lost or admitted beyond the bound

#### Scenario: Unsupported provider or disabled batching
- **WHEN** batching is disabled or the effective provider/invocation has not been validated
- **THEN** the proven single-ROM path remains available without changing provider routing

#### Scenario: Progress
- **WHEN** the engine processes a multi-ROM manifest or multiple manifests for one platform
- **THEN** progress distinguishes individual ROMs, manifest completion and actual platform completion without falsely claiming completion

#### Scenario: Cache lock
- **WHEN** a fetch group is running
- **THEN** its cache stays exclusively owned until confirmed process exit and persisted cache verification; generation cannot consume an unverified ROM
