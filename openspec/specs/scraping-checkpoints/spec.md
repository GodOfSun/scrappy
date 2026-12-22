# scraping-checkpoints Specification

## Purpose

Resume interrupted scraping from durable verified progress without blindly trusting transient state or modifying existing ROMs. An overnight run may stop before the user sees any output, and a restart currently lacks reliable per-ROM progress.

## Requirements

### Requirement: Durable progress

Scrappy SHALL persist verified job progress on persistent storage without storing provider credentials.

#### Scenario: Power loss

- **WHEN** a completed batch was verified and the run then stops unexpectedly
- **THEN** the next start can recover its persisted progress or reconcile its existing valid outputs

#### Scenario: In-flight phase

- **WHEN** a process was active when the run stopped
- **THEN** resume treats that phase as incomplete until verified

#### Scenario: Interrupted checkpoint write

- **WHEN** power is lost while a checkpoint file is being written
- **THEN** the next start finds either the previous complete version of that file or the new complete version, never a partial one

### Requirement: Evidence-based resume

Scrappy SHALL validate relevant source, output and settings state, including the selected provider and effective provider routing, before skipping previously processed work. A consolidated ROM is skipped only when its source size and modification time are unchanged and every recorded output exists with its recorded size; published images SHALL NOT be read back or hashed for this decision.

#### Scenario: Valid completed work

- **WHEN** the same job resumes with recorded outputs present at their recorded sizes and sources unchanged
- **THEN** completed ROMs are not unnecessarily downloaded or generated again

#### Scenario: Missing final image

- **WHEN** a recorded consolidated image is now absent
- **THEN** the affected ROM is eligible for repair

#### Scenario: Final image size changed

- **WHEN** a recorded consolidated image exists with a size different from the recorded one
- **THEN** the affected ROM is eligible for repair

#### Scenario: Source changed

- **WHEN** a recorded ROM's source size or modification time differs from the recorded values
- **THEN** that ROM is processed again as new and is not skipped

#### Scenario: Settings or source changed

- **WHEN** the prior job is no longer compatible
- **THEN** Scrappy requires a safe recovery decision and does not silently skip affected work

#### Scenario: Provider changed or unknown

- **WHEN** the selected provider or effective routing differs from the prior job, or legacy checkpoint data cannot establish provider compatibility
- **THEN** Scrappy requires explicit re-planning or a fresh run rather than unqualified resume, while preserving existing cache and artwork

### Requirement: Journal recovery

Scrappy SHALL handle incomplete, invalid or legacy checkpoint data without overwriting existing valid artwork or inventing completed results.

#### Scenario: Corrupt checkpoint

- **WHEN** the latest journal cannot be parsed
- **THEN** the previous valid journal is considered or safe restart/reconciliation is offered

#### Scenario: Corrupt platform progress

- **WHEN** one platform's progress file cannot be parsed
- **THEN** no ROM of that platform is skipped on the strength of the checkpoint, the file is preserved for diagnosis, and other platforms resume normally

#### Scenario: Corrupt job summary

- **WHEN** the job summary cannot be parsed
- **THEN** the job is treated as unknown and the user is offered a re-plan or a fresh run

#### Scenario: Legacy journal

- **WHEN** only a checkpoint written in the previous single-journal format exists
- **THEN** Scrappy does not load its contents, preserves it for diagnosis, and requires a re-plan or a fresh run

#### Scenario: Explicit restart

- **WHEN** the user chooses a fresh run
- **THEN** existing cache and catalogue are preserved unless an independent explicit deletion action is requested, and the previous job's checkpoint is kept aside for diagnosis

### Requirement: Bounded checkpoint cost

Checkpoint reads and writes SHALL scale with one platform, not with the whole job. Checking for a previous job SHALL read only a small job summary, and recording progress SHALL rewrite only the progress of the platforms that changed.

#### Scenario: Recovery check

- **WHEN** Scrappy checks for a previous job before showing the recovery choice
- **THEN** it reads only the job summary, whatever the number of platforms and ROMs in that job

#### Scenario: Verified batch

- **WHEN** a consolidation batch of one platform is verified
- **THEN** only that platform's progress and, if its position changed, the job summary are written

#### Scenario: Plan installed

- **WHEN** preparation finishes and the run starts
- **THEN** Scrappy does not write a per-ROM record of the whole plan before any work is verified

### Requirement: Reconciliation with the ROM folder

On resume, Scrappy SHALL compare each platform's recorded ROMs with that platform's current ROM files by filename, so that ROMs added or removed since the interruption are handled.

#### Scenario: ROM added

- **WHEN** a ROM file exists in the folder but has no recorded progress
- **THEN** it is planned as pending work

#### Scenario: ROM removed

- **WHEN** recorded progress exists for a ROM file that is no longer in the folder
- **THEN** that record is dropped and is never counted as completed

#### Scenario: Same count, different files

- **WHEN** one ROM was added and another removed so that the count is unchanged
- **THEN** the added ROM is planned and the removed ROM's record is dropped

### Requirement: Mode parity

Classic and Consumer SHALL record and resume progress with the same checkpoint format and the same skip, repair and reconciliation rules.

#### Scenario: Classic interrupted

- **WHEN** a Classic run stops after some ROMs were consolidated
- **THEN** resuming in Classic skips those ROMs under the same rules as Consumer

#### Scenario: Mode switched between runs

- **WHEN** a job interrupted in one mode is resumed in the other mode with otherwise compatible settings
- **THEN** verified consolidated ROMs are still skipped and the remaining work runs in the selected mode

### Requirement: Producer attempt diagnostics

Platform checkpoints SHALL support optional last fetch worker and attempt identifiers for diagnosis, never as live ownership or skip evidence.

#### Scenario: Interrupted claim
- **WHEN** a producer attempt was interrupted
- **THEN** recovery treats it as unfinished until verified and eligible work may receive a new claim

#### Scenario: Existing v2 journal
- **WHEN** valid progress predates diagnostic fields
- **THEN** existing evidence remains readable, with unknown diagnostics and no forced re-plan solely due to the format extension

### Requirement: Effective route map compatibility

Recovery compatibility SHALL include deterministic effective provider assignments and exclude credentials, worker count and transient claims.

#### Scenario: Route changed
- **WHEN** the effective provider of planned work changes since the previous job
- **THEN** unqualified resume is blocked and explicit re-plan or fresh run preserves existing cache and artwork

#### Scenario: Worker count changed
- **WHEN** worker count changes but effective routes and compatible output settings do not
- **THEN** this alone does not invalidate verified completed ROMs

#### Scenario: Attempt provider
- **WHEN** a fetch attempt is recorded
- **THEN** its effective provider is optional diagnostic metadata and not cache provenance or proof of current ownership
