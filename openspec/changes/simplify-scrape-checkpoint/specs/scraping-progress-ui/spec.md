## ADDED Requirements

### Requirement: Deterministic processing order

In Classic and Consumer, Scrappy SHALL process the selected platforms in alphabetical order of their folder names, and the ROMs of each platform in filename order.

#### Scenario: Several platforms selected

- **WHEN** a run includes several platforms
- **THEN** their work starts in alphabetical order of folder name, independently of the order in the configuration file

#### Scenario: Resumed run

- **WHEN** an interrupted job is resumed with the same selection
- **THEN** the platforms keep the same order and position numbering as in the interrupted run

### Requirement: Platform position

The progress UI, the dashboard and the recovery prompt SHALL show the current platform's position in the run as "N of M", where M is the number of selected platforms that have planned work.

#### Scenario: Run in progress

- **WHEN** the third of sixteen platforms with work is being processed
- **THEN** the progress UI and the dashboard show platform 3 of 16 with that platform's name

#### Scenario: Recovery prompt

- **WHEN** an interrupted job is found at start
- **THEN** the recovery prompt shows the platform position where it stopped and the number of ROMs already completed, without delaying the prompt to load per-ROM progress

#### Scenario: Platform without work

- **WHEN** a selected platform has no ROMs to process
- **THEN** it is not counted in M and does not get a position
