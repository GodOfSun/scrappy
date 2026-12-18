# Tasks

## 1. Per-ROM verification

- [ ] 1.1 Define required and optional output policy and implement result-returning copy helpers; test missing image, optional absence and successful copy.
- [ ] 1.2 Add isolated working directories and metadata reconciliation after engine closure; test colliding names and concurrent platform workloads.

## 2. Safe publishing

- [ ] 2.1 Stage files in their destination filesystem and verify before replacement; test disk-full, cancellation and retry without removing valid old files.
- [ ] 2.2 Integrate batch completion into consumer and flush partial batches; test batch threshold, mixed results and accurate final counts.

## 3. Device integration

- [ ] 3.1 On isolated catalogue paths, interrupt a multi-batch RG35XX run after the first batch; verify already consolidated images remain readable and no incomplete file is counted.
