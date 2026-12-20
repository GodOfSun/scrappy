# rom-path-handling Specification

## Purpose

Preserve and unambiguously identify the exact discovered ROM path across scraping and artwork generation. Scraping can halt when Skyscraper rejects a filename.

## Requirements

### Requirement: Literal paths

Scrappy SHALL preserve literal discovered names in requests and report unsupported filenames without renaming ROMs.

#### Scenario: Double spaces

- **WHEN** a PSP ROM has adjacent spaces
- **THEN** the accepted invocation uses its exact name or a specific unsupported-path result identifies that name

#### Scenario: Special characters

- **WHEN** a filename contains shell-sensitive or non-ASCII characters
- **THEN** the filename is treated as data and not a command or another name

### Requirement: Distinct identities

Scrappy SHALL distinguish ROMs by source path and avoid include-file collisions.

#### Scenario: Duplicate title

- **WHEN** two source directories contain the same title
- **THEN** their tasks and outcomes are distinct

#### Scenario: Multiple chunks

- **WHEN** two groups for a platform are prepared
- **THEN** their include files do not overwrite each other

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
