## Why

The private swarm news network (`add-private-swarm-news`) and its SecretSpec isolation (`isolate-swarm-news-secretspec`) are configured but not running anywhere. renews `main` is now `1017e10`, which keeps iroh-news credentials and `$SECRET{}` config values in SecretSpec. Britton asked to push renews and deploy.

## What Changes

- Move the renews input from `a6bb3d3` to `e26fa8f`: `1017e10`'s SecretSpec support plus a fix the swarm's first start exposed, where multi-entry peer and prefix lists rendered without commas and failed to parse. No other lock entry changes.
- Turn off `llamacpp-rocm-qwen4exp`'s checks, as `llamacpp-rocm-rpc`'s already are. Its build 10809 test fixtures need the network (`test-download-model`) and a GPU backend (`test-generate-models`), so aspen1's toplevel from the working tree failed in the sandbox.
- Deploy aspen1, so the `renews-iroh-swarm` server starts beside slime with its clan-vars key, allowlist and accounts.
- Deploy the tagged members aspen3 and britton-desktop, which install `swarm-news` with their clan-vars keys and passwords.
- Deploy britton-air by the darwin procedure in `AGENTS.md`, print its endpoint id, and approve it from britton-desktop's admin identity.

## Impact

- Files: `flake.nix`, `flake.lock`, `inventory/tags/common/shared-nix.nix`, and `docs/swarm-news.md` (the manual member setup moves to `e26fa8f` and sets `secretspec_project`).
- Hosts: aspen1, aspen3, britton-desktop and britton-air switch to configurations built from the working tree, which also carries other uncommitted changes. Each switch is previewed with `dry-activate` first.
- Slime: its rendered configuration must stay byte-identical. The renews package is rebuilt from the new source, so the unit restarts.
- Secrets: the swarm vars generated in `add-private-swarm-news` reach each host as sops files in its system closure. No vars are regenerated.
