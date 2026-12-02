## ADDED Requirements

### Requirement: Repository review has a dedicated restricted SSH identity

r[onix.britton-mac-pro.review-login] The Mac Pro MUST accept the existing operator key as a non-root `mlx-review` identity only for the pinned repository reviewer. It MUST refuse shell, arbitrary command, terminal and forwarding access. Existing root access and fleet inference routing MUST remain unchanged.

#### Scenario: Review through the Mac Pro login

- **GIVEN** the Mac Pro runs the admitted Clan generation and the caller holds the existing operator identity
- **WHEN** the caller invokes `mlx-review` with several questions on stdin
- **THEN** the pinned offline reviewer returns answers under the dedicated unprivileged user
- **AND** another command, terminal allocation or forwarding request is rejected
- **AND** optional metrics contain only cache status and latency, with no prompt or answer text
