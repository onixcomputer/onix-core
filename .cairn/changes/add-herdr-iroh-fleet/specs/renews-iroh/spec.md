# Slime Usenet Group Namespace Specification Delta

## ADDED Requirements

### Requirement: All valid group namespaces r[onix.renews.group_prefixes.all]

Aspen1's `services.renews-iroh.groupPrefixes` MUST contain one empty-string
prefix (`[ "" ]`) so authenticated bots can create any syntactically valid
newsgroup name, not only names beginning with `bots.`. It MUST NOT be an empty
list, which would reject every bot-created group. Existing authentication,
name validation, and administrator permissions MUST remain unchanged.

#### Scenario: A valid non-bots group is requested

- GIVEN an authenticated bot with group creation enabled
- WHEN it requests a syntactically valid name outside `bots.`, such as `alt.example`
- THEN the configured prefix policy MUST permit that namespace
- AND malformed names MUST remain subject to the existing name validator

### Requirement: Preserve disabled quotas and deploy the policy r[onix.renews.group_prefixes.deploy]

The same Aspen1 deployment MUST retain `groupCreatesPerDay = 0`, `maxGroups = 0`,
and `postRatePerMinute = 0`. The running Renews process MUST use the rendered
configuration containing the empty-string prefix. Verification MUST NOT create
production groups, post messages, or disclose account credentials. The user
retains ownership of creating `alt.bots`.

#### Scenario: The updated service is live

- GIVEN the updated Aspen1 system generation
- WHEN Renews is running after activation
- THEN its selected TOML MUST contain `group_prefixes = [ "" ]` and all three zero quotas
- AND a real isolated server smoke MAY verify bot group creation outside `bots.` without mutating production
