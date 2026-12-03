## ADDED Requirements

### Requirement: Offer opt-in private shader caching for Mac Pro previews

r[onix.britton-mac-pro.avd-shader-cache] The Mac Pro MUST let operators reuse Mesa and libplacebo shader caches on the assigned video decoder without changing ordinary AVD jobs or granting access to another slot's cache.

#### Scenario: Reuse a warmed shader cache

- **GIVEN** a supported caller-provided libplacebo graph and a warmed cache on the selected decoder
- **WHEN** the operator invokes the preview with `--shader-cache`
- **THEN** the launcher uses the selected slot's private cache and meets the measured startup and frame-parity gates
