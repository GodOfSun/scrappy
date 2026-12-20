# Spec Delta

## ADDED Requirements

### Requirement: Multi-producer exclusion

Existing physical cache exclusion SHALL apply to every producer and generator.

#### Scenario: Aliases or uncertain key
- **WHEN** two candidates resolve to the same cache or a global key conflicts
- **THEN** only compatible nonconflicting work proceeds

#### Scenario: Busy first candidate
- **WHEN** an earlier item is blocked by a cache owner
- **THEN** independent eligible items may proceed without violating locks or starving pending work
