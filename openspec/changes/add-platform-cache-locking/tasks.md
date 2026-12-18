# Tasks

## 1. Identity and ownership

- [ ] 1.1 Resolve actual per-invocation cache paths and aliases; test identical, distinct and ambiguous cache keys.
- [ ] 1.2 Implement exclusive lock acquisition/release around process lifetime; test fetch+generate, generate+generate, cancellation and uncertain termination.

## 2. Concurrent scheduling

- [ ] 2.1 Enable one producer plus one consumer only on distinct locks; verify scheduler fairness and same-cache batch alternation.
- [ ] 2.2 Run an isolated PSP/NEOGEO RG35XX test and compare process overlaps, final XML validity/key sets and outputs; document any unsupported engine-global sharing and retain serial fallback.
