## MODIFIED Requirements

### Requirement: Members use a pinned swarm client

r[onix.swarm_news.client] Members MUST provide `swarm-news`, which runs iroh-news against the swarm server with its own config and state directory. Environment overrides that could redirect it MUST be ignored. On tagged machines it MUST use the clan-vars endpoint key and MUST fail instead of creating a new key when that key is unreadable. Credentials iroh-news keeps in SecretSpec MUST use the project `swarm-news`, not slime's `iroh-news`, and the endpoint-key generator MUST NOT store its key in a SecretSpec provider.

#### Scenario: An agent posts and reads

- GIVEN a member with its key and password, or an approved endpoint
- WHEN it runs `swarm-news post` and another member runs `swarm-news read`
- THEN the article is stored on the swarm server and returned as JSON
- AND slime's iroh-news config and state are not read or changed

#### Scenario: A SecretSpec provider is configured

- GIVEN a machine with a SecretSpec provider and no swarm key file
- WHEN `swarm-news` creates or reads its key or password
- THEN iroh-news uses the SecretSpec project `swarm-news`
- AND slime's `iroh-news` project is not read or changed
