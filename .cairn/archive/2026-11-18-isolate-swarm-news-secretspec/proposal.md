## Why

renews now integrates SecretSpec (renews branch `secretspec`, not yet on `main`). With no `secretspec` setting in its config, iroh-news keeps a newly created endpoint key and its NNTP password in the user's SecretSpec provider whenever one is configured (`SECRETSPEC_PROVIDER` or the global default), in the project `iroh-news`. Slime clients use that default project. Once the renews input moves, a `swarm-news` client with a provider and no key file (britton-air, `cproof-brittonr`) would store its swarm key under slime's project and read slime's `IROH_NEWS_PASSWORD`. That breaks the swarm client requirement that slime's iroh-news configuration and state are not read or changed.

The `swarm-news-identity` generator has the same exposure: clan runs generators with the caller's environment, so an exported `SECRETSPEC_PROVIDER` would put the new key in that provider instead of the file the generator copies.

## What Changes

- The generated `swarm-news` client config sets `secretspec_project = "swarm-news"`.
- The endpoint-key generator unsets `SECRETSPEC_PROVIDER` and `SECRETSPEC_PROFILE` before running `iroh-news id`. It already isolates `HOME`.

## Impact

- Files: `modules/swarm-news/client.nix`, `modules/swarm-news/lib.nix`, `docs/swarm-news.md`, and the swarm-news spec.
- Runtime: none at the current renews pin (`a6bb3d3`), whose iroh-news ignores unknown config keys and has no SecretSpec support. Tagged members keep using their clan-vars key and password files, which iroh-news reads before SecretSpec.
- Vars: no regeneration. Clan regenerates only when a generator's `validation` data changes, and these generators declare none.
- Deployment and lock: none. The renews input moves in a later change, after the renews branch is merged.
