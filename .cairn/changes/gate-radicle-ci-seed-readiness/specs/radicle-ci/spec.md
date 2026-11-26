## ADDED Requirements

### Requirement: Bounded pinned-seed readiness r[onix.radicle_ci.seed_readiness]

Before requesting a CI fetch, the sync shell MUST establish a native connection to its configured production seed NID and address within explicit bounded attempts. Exhaustion MUST fail without requesting a fetch. Existing bot authority, exact RID, replica count, fetch timeout and outer service deadline MUST remain unchanged.

#### Scenario: Seed listener starts late

- GIVEN the bot is ready but its pinned seed is not yet listening
- WHEN the seed becomes available within the readiness budget
- THEN native connection readiness succeeds before the fetch is requested

#### Scenario: Seed is already connected

- GIVEN an existing connection to the pinned seed
- WHEN the sync shell checks readiness
- THEN readiness succeeds without waiting for a new listener or changing the peer

#### Scenario: Seed never becomes ready

- GIVEN an unreachable configured seed
- WHEN the readiness budget is exhausted
- THEN the shell fails within its bound and requests no fetch
