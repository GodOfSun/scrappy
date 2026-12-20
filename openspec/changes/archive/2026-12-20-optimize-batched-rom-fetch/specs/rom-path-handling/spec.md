# Spec Delta

## ADDED Requirements

### Requirement: Safe batch membership

Scrappy SHALL batch only names and invocation forms demonstrated to preserve exact discovered paths and distinguish task identities.

#### Scenario: Adjacent spaces or ambiguous name
- **WHEN** a filename is unsafe or ambiguous for the chosen batch invocation
- **THEN** the existing individually quoted request is used or an explicit unsupported-path result is reported without modifying the ROM

#### Scenario: Similar names
- **WHEN** a manifest contains duplicate titles, nested paths or similar filenames
- **THEN** each persisted outcome maps to its exact source identity or remains unresolved; title or ordinal alone is insufficient evidence

#### Scenario: Unsupported manifest character
- **WHEN** a name cannot be represented literally and safely by the supported invocation
- **THEN** that ROM is reported or isolated without changing or blocking unrelated valid ROMs
