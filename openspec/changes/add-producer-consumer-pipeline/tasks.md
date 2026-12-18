# Tasks

## 1. Scheduler model

- [ ] 1.1 Build queue and state transitions with configurable capacity and batch target; test backpressure, exact accounting, final remainder and cancellation.
- [ ] 1.2 Route verified cache-ready terminal events to the scheduler; test stdout-before-exit and offline cached inputs.

## 2. Integration

- [ ] 2.1 Connect one producer and one consumer to existing backends with serial gating; test eligibility before last download and no overlaps without locks.
- [ ] 2.2 Keep Classic selectable and compare results on a small ROM set; verify no dropped tasks or false consolidated states.
