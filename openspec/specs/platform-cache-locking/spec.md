# platform-cache-locking Specification

## Purpose
Prevent concurrent engine access to the same cache while permitting bounded work across genuinely distinct caches. Device experiments found transient malformed XML when Skyscraper rewrites cache files; even generation updates quickid.xml.

## Requirements

### Requirement: Same-cache exclusion

Scrappy SHALL prevent overlap between any managed engine invocations using the same resolved platform cache.

#### Scenario: Fetch and generate

- **WHEN** producer and consumer need the same cache
- **THEN** the later invocation waits until the holder terminates

#### Scenario: Platform aliases

- **WHEN** two labels resolve to the same cache directory
- **THEN** they share the same exclusion boundary

#### Scenario: Uncertain path

- **WHEN** the actual cache identity cannot be established
- **THEN** Scrappy uses a conservative serial path

### Requirement: Independent caches

The Consumer mode SHALL permit bounded concurrent fetch and generation when their actual caches are distinct and the feature is enabled.

#### Scenario: PSP and NEOGEO

- **WHEN** fetch is active on the PSP cache while a NEOGEO batch is eligible
- **THEN** generation can overlap using a separate cache and unique outputs

#### Scenario: Same platform only

- **WHEN** both phases need one cache
- **THEN** batches alternate without simultaneous engine access

### Requirement: Safe lock lifetime

Scrappy SHALL hold cache ownership until the engine can no longer mutate the cache.

#### Scenario: Cancel

- **WHEN** the lock holder is cancelled
- **THEN** new access waits until child termination is confirmed

#### Scenario: Uncertain termination

- **WHEN** child shutdown cannot be confirmed
- **THEN** the affected cache is not reused concurrently

### Requirement: Isolated engine auxiliary workspace

Managed concurrent engine invocations SHALL isolate mutable auxiliary workspaces while retaining persistent platform caches and their existing exclusive locks.

#### Scenario: Distinct workspaces
- **WHEN** two processes on independent cache keys overlap
- **THEN** each uses its own mutable HOME and auxiliary files, intended cache and task outputs

#### Scenario: Isolation unavailable
- **WHEN** required workspace isolation cannot be established
- **THEN** Scrappy stops safely or uses a confirmed serial fallback

#### Scenario: Uncertain termination
- **WHEN** a child may still be active
- **THEN** its workspace is not reused or removed and cache ownership is retained

### Requirement: Multi-producer exclusion

Existing physical cache exclusion SHALL apply to every producer and generator.

#### Scenario: Aliases or uncertain key
- **WHEN** two candidates resolve to the same cache or a global key conflicts
- **THEN** only compatible nonconflicting work proceeds

#### Scenario: Busy first candidate
- **WHEN** an earlier item is blocked by a cache owner
- **THEN** independent eligible items may proceed without violating locks or starving pending work
