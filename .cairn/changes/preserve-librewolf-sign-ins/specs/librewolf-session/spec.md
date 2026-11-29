## ADDED Requirements

### Requirement: Normal-window login state survives browser restart

r[onix.librewolf.session.retention] The managed LibreWolf configuration MUST retain normal-window persistent cookies and site storage across clean browser restarts by disabling cookie/storage shutdown clearing in both legacy and current cleanup preferences.

#### Scenario: Persistent login data survives exit

- GIVEN a normal window stores a non-expired persistent login cookie and local storage
- WHEN LibreWolf exits cleanly and reopens the same profile
- THEN the same origin can read the cookie and local storage

### Requirement: Retention does not disable unrelated privacy controls

r[onix.librewolf.session.privacy] The retention fix MUST leave private browsing, tracking protection, other shutdown cleanup categories, telemetry policy, and managed extensions unchanged, and verification MUST use isolated synthetic browser data rather than real account state.

#### Scenario: Only login persistence changes

- GIVEN the existing managed LibreWolf privacy configuration
- WHEN cookie and site-storage retention is enabled
- THEN the master shutdown sanitizer and unrelated privacy preferences remain unchanged
- AND restart verification does not open or modify the user's real browsing profile
