# Tasks

## 1. Persistence

- [ ] 1.1 Implement versioned, atomic checkpoint storage and secret-free schema; test corrupted/truncated writes and fallback recovery.
- [ ] 1.2 Persist verified cache-ready/consolidated transitions; inject interruption before and after verification and verify the durable state.

## 2. Resumption

- [ ] 2.1 Reconcile checkpoint against current ROM/cache/output/settings evidence; test unchanged, missing image, changed ROM and changed profile.
- [ ] 2.2 Implement recovery decision interface and explicit fresh job behavior; test incompatible job and one active owner.

## 3. Device restart

- [ ] 3.1 Interrupt an isolated RG35XX run, restart the app and resume; verify already-valid outputs are reused and incomplete work completes without duplicate or false success.
