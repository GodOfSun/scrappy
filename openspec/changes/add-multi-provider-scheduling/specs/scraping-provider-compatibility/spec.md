# Spec Delta

## MODIFIED Requirements

### Requirement: Provider routing

Scrappy SHALL honor configured provider and platform-specific routing consistently in Classic and Consumer. Opt-in explicit Consumer assignment by platform SHALL freeze the effective route for the run.

#### Scenario: Selected provider
- **WHEN** an eligible ROM requires online fetching with ScreenScraper, TheGamesDB or IGDB selected
- **THEN** the appropriate existing provider route is used and the outcome is correlated to the exact source ROM

#### Scenario: Platform exception
- **WHEN** a platform uses an existing provider routing exception such as Ports
- **THEN** both modes preserve the same effective route and report it without exposing credentials

#### Scenario: Explicit assignments
- **WHEN** Consumer has valid assignments for independent platform caches
- **THEN** each fetch uses its frozen route and unassigned platforms use the existing default

## ADDED Requirements

### Requirement: Provider admission limits

Scrappy SHALL bound global and per-provider concurrency and respect service limits and credentials without automatic rerouting.

#### Scenario: Provider at capacity
- **WHEN** one effective provider reaches its authorized limit
- **THEN** its requests wait while independent eligible providers may proceed within the global bound

#### Scenario: Provider-dependent batches
- **WHEN** an eligible manifest is dispatched to an effective provider
- **THEN** all members retain that provider, its independent validated batch gate and per-ROM capacity reservations, and the child counts against provider concurrency until confirmed exit and reconciliation without bypassing actual service limits

#### Scenario: Shared cache
- **WHEN** different providers resolve to the same physical cache
- **THEN** their engine access remains mutually exclusive

#### Scenario: Invalid credentials
- **WHEN** provider credentials or assignments are invalid
- **THEN** affected fetches are reported and paused or rejected without repeatedly sending unauthorized requests or logging secrets

### Requirement: Accurate fetch attribution

Scrappy SHALL report the effective provider of current fetch attempts without inferring provenance of aggregate cached resources.

#### Scenario: Cache hit
- **WHEN** existing usable resources satisfy the ROM
- **THEN** the result is cache-ready and not attributed to a new provider download
