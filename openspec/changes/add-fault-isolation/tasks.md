# Tasks

## 1. Event contract

- [ ] 1.1 Implement typed correlated phase and terminal messages after process close; test premature success, nonzero exit, missing result and unmatched events.
- [ ] 1.2 Replace title/oldest-task fallback in state accounting; verify duplicate IDs and exact per-ROM summary.

## 2. Recovery

- [ ] 2.1 Classify parser and process errors; test missing path, network failure, rate limit and card failure.
- [ ] 2.2 Implement bounded split/retry and retain verified unaffected results; test mixed batch and finite attempts.

## 3. Classic integration

- [ ] 3.1 Run isolated mixed valid/invalid ROM test on device; verify valid results survive and summary accounts for all inputs.
