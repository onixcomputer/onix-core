## Context

iroh-news on the renews `secretspec` branch resolves credentials in this order: an existing `secret_key` file in the state directory, then `IROH_NEWS_PASSWORD`, `IROH_NEWS_PASSWORD_FILE`, `password_file` and `password`, then SecretSpec. With no `secretspec` setting it uses SecretSpec only when a provider is configured, and files otherwise. `secretspec_project` (default `iroh-news`) names the SecretSpec namespace. Britton chose this automatic default over opt-in.

`swarm-news` runs iroh-news with a generated config and `$XDG_STATE_HOME/swarm-news`. Tagged NixOS members link the clan-vars key into that directory and name a clan-vars password file. Approved machines (britton-air, `cproof-brittonr`) have neither and let iroh-news create a key.

## Decisions

1. Give the swarm client its own SecretSpec project instead of `secretspec = false`. Approved machines with a provider then keep their swarm key in it, as Britton chose for iroh-news generally, and the separate project keeps those values apart from slime's. Existing state-directory keys still win, so no machine changes identity.
2. Leave `SECRETSPEC_PROVIDER` set for the wrapper. A provider choice does not redirect posts, and the project keeps the values separate.
3. Unset `SECRETSPEC_PROVIDER` and `SECRETSPEC_PROFILE` in the key generator. Its output must be the key file it copies. `HOME` already points at a temporary directory, so no global SecretSpec configuration applies either.

## Verification Plan

- Evaluate a tagged member's rendered `swarm-news.toml` and the generator script.
- Run the renews end-to-end script, which checks that `secretspec_project` reaches iroh-news results and that a SecretSpec-held key and password work over iroh.
- Run Cairn gates and validation.
