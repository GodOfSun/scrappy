# scraping-provider-compatibility Specification

## Purpose

Ensure that existing scraping providers behave consistently with Scrappy's incremental pipeline, preserving routing, cached media and trustworthy per-ROM outcomes.

## Requirements

### Requirement: Provider routing

Scrappy SHALL honor the configured provider and existing platform-specific routing consistently in Classic and Consumer.

#### Scenario: Selected provider
- **WHEN** an eligible ROM requires online fetching with ScreenScraper, TheGamesDB or IGDB selected
- **THEN** the appropriate existing provider route is used and the outcome is correlated to the exact source ROM

#### Scenario: Platform exception
- **WHEN** a platform uses an existing provider routing exception such as Ports
- **THEN** both modes preserve the same effective route and report it without exposing credentials

### Requirement: Shared cache compatibility

Scrappy SHALL preserve existing shared cache semantics and use verified cached resources without inventing new network successes or assuming all resources came from the selected provider.

#### Scenario: Existing mixed cache
- **WHEN** a source ROM has usable resources from prior provider runs
- **THEN** existing cache entries remain eligible for reuse and are not deleted or forcibly refreshed solely because the provider selection changed

#### Scenario: Offline cache
- **WHEN** the user runs offline with valid cached resources
- **THEN** no provider request is made and cache-ready and missing-cache outcomes remain distinct

### Requirement: Provider media and outcome accuracy

Scrappy SHALL distinguish unsuccessful fetches, verified usable resources and unavailable optional media without unbounded retries or falsely claiming that missing items were downloaded.

#### Scenario: Optional media unavailable
- **WHEN** a provider returns usable game data but lacks optional artwork, video or manual requested by the current profile
- **THEN** available results remain usable, absent media is reported accurately and confirmed absence does not cause an unbounded fetch loop in the current run

#### Scenario: Provider not found
- **WHEN** a provider reports no matching game or a recoverable per-ROM failure
- **THEN** that ROM receives an accurate terminal outcome and unrelated eligible ROMs can continue

#### Scenario: Transient provider failure
- **WHEN** networking or provider service fails transiently
- **THEN** retries remain bounded and terminal results reflect verified process and output evidence
