🚧🚧🚧 Under construction! Not for use *yet*™ 🚧🚧🚧

# Onix Infrastructure

## Development

Run `nix develop --accept-flake-config --no-pure-eval` to open the default devenv.sh shell.

If you use direnv, run `direnv allow` once. The `.envrc` file opens the same shell automatically.

Read [`docs/dgx-machines.md`](docs/dgx-machines.md) for native Spark management and the separate device-free DGX machine lifecycle.

Read [`docs/nemotron-spark.md`](docs/nemotron-spark.md) for the pinned public Nemotron 3.5 Spark runtime, isolated Trellis proof workflow, and temporary DeepSeek cutover/restoration.

Read [`docs/bookshelf.md`](docs/bookshelf.md) for the private ebook library endpoint, publishing procedure, and backup boundary.

Read [`docs/rustfs-build-caches.md`](docs/rustfs-build-caches.md) for private Kache and niks3 endpoints, authority, operations, and rollback.

Read [`docs/site-celld.md`](docs/site-celld.md) for the private Site fleet, publisher credential boundary, deployment, and activation.
Read [`docs/meshtop.md`](docs/meshtop.md) for the Aspen3, Bonsai, britton-desktop, and Leviathan monitor, paired identities, CPU/GPU hardware names, live checks, and scoped persistence boundaries.
Read [`docs/swarm-news.md`](docs/swarm-news.md) for the private swarm newsgroup server on aspen1 that coordinates the coding agents: members, deployment order, and approving machines without clan vars.

Read [`docs/onixos-aspen2-pilot.md`](docs/onixos-aspen2-pilot.md) for aspen2's OnixOS build beside Clan: the typed Nickel services, secrets, parity check, cutover and rollback.

Read [`docs/swarm-news.md`](docs/swarm-news.md) for the private swarm newsgroup server on aspen1 that coordinates the coding agents: members, deployment order, and approving machines without clan vars.

### Nickel configuration

Nickel owns validated inventory/configuration data and pure generators; Nix owns
packages, runtime paths, and NixOS/Home Manager option precedence. Module schemas
are registered in `modules/schemas.ncl`, checked with native dictionary/descriptor
contracts, and exported once through WASM as `self.lib.moduleSchemas`. The Nix
module loader, service module names, and settings validators share that registry.
Add a module's schema there and its service definition in `modules/default.nix`;
do not add separate schema/name lists in the inventory validators.

Use `nickel export --format json <file.ncl>` to force exported contracts, not just
`nickel typecheck`: custom predicates and dependent constraints run at evaluation.
Contracts on projected input must be attached to the consumed value; an unused
lazy `let` binding does not enforce a subcontract. Grouped MIME authoring data is
`not_exported`; only its checked flat record crosses into Home Manager. Theme
wallpaper URLs/hashes likewise stay in Nickel, with fetching performed in Nix.

A negative fixture should override only the field under test in a valid fixture
and must fail at that field's contract. Two `force` definitions of one field
conflict rather than override, and a bare `{ host_uid, … }` field declares a
field without a value; either way the fixture fails before reaching its contract.

The focused schema check also compares native and WASM exports:

```sh
nix build --builders "" --no-link .#checks.x86_64-linux.nickel-schema-contracts
```

Do not duplicate flake locking with Nickel packages, replace module merge
priorities with data-level overrides, or pass opaque derivations into data
contracts. Small reusable helpers can benefit from static types; dynamic input
still needs runtime contracts. Keep independent runtime/content-integrity checks.

### Local checks

From the development shell, run the maintained root Python suite without traversing
generated environments, build outputs, or agent worktrees:

```sh
python3 -m pytest -q
```

This runs `tests/`, including the Tailscale/OpenSSH behavior checks. Runtime-specific
module tests, including SearXNG's patched-runtime tests, remain in their dedicated
[`checks.<system>` derivations](flake-outputs/checks.nix); root pytest does not replace
those checks or NixOS VM tests. `validate` runs formatting and pre-commit hooks and
can modify source files; it is not a non-mutating full-repository test command.

The opt-in [Kiln implementation runbook](modules/kiln-implementer/README.md)
documents the strict actual-cohort scripted VM check, its required native fixture
helper and immutable source inputs, protected runtime bindings, and explicit
local-scripted versus live-worker/retained-guest qualification boundary.

See the [Cairn quickstart](docs/cairn-quickstart.md) for native lifecycle validation.

The MPD credential boundary has an isolated production-startup regression check:

```sh
nix build --builders "" --no-link .#checks.x86_64-linux.upmpdcli-mpd-credentials
```

This keeps the check local and does not start MPD or upmpdcli.

## Backups

Machines with the `backup` tag send general Borg backups to Aspen1 daily at
01:00, retaining 7 daily and 4 weekly archives plus archives from the last day.
`modules/borgbackup-extras/default.nix` excludes home-level `.cargo-target` and
`.cargo-target-*` output and honors standard `CACHEDIR.TAG` markers with
`--exclude-caches`. Untagged directories named `target` remain eligible; source
trees are not excluded by name.

Borg receivers (`aspen1` and `britton-desktop`) must use OpenSSH on the existing
port 22, not Tailscale SSH. Borg's relative `:.` URL relies on each public key's
forced repository-changing command and `--restrict-to-repository`; Tailscale SSH
bypasses those OpenSSH restrictions. The shared
`modules/borgbackup-extras/transport.nix` policy explicitly sets `--ssh=false`
even for already-authenticated receivers and rejects contradictory startup
flags. Other peers' SSH policy and all repository paths/keys remain unchanged.
General clients use the canonical `aspen1.local` endpoint and authenticate its
existing `aspen1.clan` host certificate through the already-trusted Clan CA.
Host checking remains strict; no host key is replaced to accommodate an alias.

Aspen3's configured local ZFS policy applies only to its opted-in home dataset:

| Interval | Snapshots retained |
| --- | ---: |
| 15-minute | Disabled |
| Hourly | 8 |
| Daily | 7 |
| Weekly | 4 |
| Monthly | 1 |

These are local rollback points, not independent backups. This repository-only
change has not been deployed or pruned existing snapshots. After deployment,
hourly retention converges on subsequent runs; disabling the frequent timer
leaves existing frequent snapshots intact. Other hosts' snapshot policies, the
dedicated Radicle backup and RustFS's 14-day object history are unchanged.

The recorded live inspection confirmed Aspen1's `RunSSH=true` and intact forced
Borg keys. Certificate-verified LAN OpenSSH read the encrypted manifests: the
desktop's latest archive was a March 21 `.failed` archive and Aspen3 had none;
the dedicated Radicle repository had a November 8 archive. Candidate builds do
not refresh those observations or establish a recent successful general backup.

The repository transport repair and isolated encrypted round-trip/isolation
proof are complete. The [frozen-source deployment review](.cairn/changes/repair-borg-openssh-transport/evidence/deployment-plan.md)
now records all three full replacement generations, built and GC-rooted from
one immutable source. The narrowly repaired package passed all 52 inherited
selected checks without disabling checks or changing runtime sources/GPU flags.
Aspen1's broad kernel/networking/storage/inference/scheduler changes, desktop
attachments and Bootvine/initrd/secret addition, and Aspen3's Home Manager and
snapshot-retention changes still require explicit rollout approval. The isolated
package repair was not published or canonically adopted by this work.

Native dry activation was not run: the pinned SOPS installer writes transient
secret material even in dry mode. Read-only unit/closure comparisons are not an
authoritative ordered restart list. Aspen1's certified/encrypted host identity
matches the deployed identity; only raw public metadata is stale. No activation,
vars upload, preference/trust change, manual service-control command, production
backup start, pruning, archive repair, host-key rotation or SSD recovery occurred.
Aspen3's SSD remains unmounted with its held units inactive. Niks3 became active
during the build window; its requester is unestablished, so the review explicitly
does not attest that every runtime service remained unchanged.

## Herdr

`aspen1`, `aspen2`, `aspen3`, `bonsai`, and `britton-desktop` select the same
wrapped Herdr package with seven immutable bundled plugins. The `brittonr/herdr`
Home Manager profile supplies `~/.config/herdr/config.toml` and the Neovim
navigation adapter; the terminal prefix is `Alt+Space`.

Machine additions take effect after the next NixOS/Home Manager activation.
Activation does not install plugins or restart existing Herdr sessions.

## Automatic Tailscale SSH hosts

The brittonr base SSH profile includes `~/.ssh/tailscale_hosts`, generated from
that machine's local `tailscale status --json` inventory. On Tailscale-enabled
Linux hosts its user timer refreshes five seconds after user-manager startup
and every minute thereafter;
new devices do not require a Nix rebuild. Offline devices remain listed. Assigned
short DNS names and full DNS names select Tailscale IPv4 addresses; ambiguous
short names are omitted while their full names remain usable.

Keep usernames, identities and intentional routing overrides in
`inventory/home-profiles/brittonr/base/ssh.ncl`, not the generated file. Earlier
explicit settings win, including aspen3's root/LAN route and Git login policy.
Invalid or unavailable discovery preserves the last good mode-0600 file.

```sh
systemctl --user start tailscale-ssh-sync.service  # refresh now
systemctl --user status tailscale-ssh-sync.timer
ssh aspen2-1
```

Discovery reflects the local Tailscale identity's visible devices, not a shared
Britton roster. It does not enable SSH servers, grant ACL access, discover remote
Unix usernames, or change host-key trust. The implementation is packaged by
`inventory/home-profiles/brittonr/base/tailscale-ssh-sync.nix`, automatically
loaded with the existing base Home Manager profile.

Aspen3 runs the feature from its managed generation since the 2026-10-21
deploy; its temporary drop-in and selected-artifact files were moved to
`/var/lib/onix-control-handover/20261021-clan-switch/` and
`~/.local/state/onix-handover-20261021/`.

britton-desktop still runs the selected artifacts without a full system or
Home Manager switch. It retains the package GC root and prior SSH config
target in `~/.local/state/tailscale-ssh-sync/`. A persistent
`home-manager-brittonr.service` drop-in at
`/etc/systemd/system.control/home-manager-brittonr.service.d/50-tailscale-ssh-sync.conf`
runs a hash-guarded restore as brittonr after activation of the old generation;
it leaves newer, custom, or missing configs alone. After its next managed
generation adopts the SSH feature, remove this temporary drop-in, reload the
system manager, and retire the selected-artifact GC root.

Read [`modules/searxng/README.md`](modules/searxng/README.md) for the SearXNG Clan service and its private listener defaults.

Read [`docs/factorseal.md`](docs/factorseal.md) for the opt-in Factorseal prototype and its production-secret restrictions.

## References
- [BlinkDL/RWKV-LM](https://github.com/BlinkDL/RWKV-LM) — pinned official RWKV-7 model, byte-tokenizer, and PyTorch recurrence equations used by the real-weight, stateful-decode, bounded-prompt, and CPU equation-reference harnesses.
- [fla-org/flash-linear-attention](https://github.com/fla-org/flash-linear-attention) — pinned v0.3.0 checkpoint naming, cross-layer value mixing, recurrent cache, model normalization, and untied language-model head wiring used to decode and independently compare the Hugging Face model format.
- [denoland/celld](https://github.com/denoland/celld) — pinned self-hosted Durable Objects runtime used by the private RustFS-backed Celld fleet.
- [devenv](https://github.com/cachix/devenv) — developer environment framework used by the default flake shell.
- [Grafana](https://github.com/grafana/grafana) — upstream Grafana 13.2.4 generated email assets retained to repair the package's missing runtime templates.
- [ki-editor/ki-editor](https://github.com/ki-editor/ki-editor) — upstream flake used for the Ki editor package.
- [kunobi-ninja/kache](https://github.com/kunobi-ninja/kache) — upstream Rust/C/C++ build cache used by the three-node RustFS-backed Kache fleet.
- [kyuz0/amd-strix-halo-vllm-toolboxes](https://github.com/kyuz0/amd-strix-halo-vllm-toolboxes) — upstream Strix Halo RDMA/vLLM toolbox guide used for the `rdma-cluster` tag.
- [marty1885/ttWKV7](https://github.com/marty1885/ttWKV7) — upstream standalone RWKV-7 WKV7 operator packaged with its runtime JIT kernels.
- [murerkinn/bookshelf](https://github.com/murerkinn/bookshelf) — pinned self-hosted browser and OPDS library used by the private Tailnet Bookshelf service.
- [MercuryTechnologies/mercury-cli](https://github.com/MercuryTechnologies/mercury-cli) — upstream flake used for the Mercury terminal banking CLI.
- [Mic92/fast-nix-gc](https://github.com/Mic92/fast-nix-gc) — upstream fast Nix store garbage collector and optimiser used by store maintenance.
- [Mic92/niks3](https://github.com/Mic92/niks3) — pinned Nix binary cache, auto-upload hook, read proxy, and NixOS modules used by the private RustFS-backed cache.
- [niri-wm/niri](https://github.com/niri-wm/niri) — upstream compositor input used by the shared Noctalia profile and Aspen3's greeter; see [the Aspen3 upstream migration](.cairn/archive/2026-10-21-use-upstream-niri-on-aspen3/design.md) for removed fork-only settings and rollout scope.
- [OnixResearch/tenstorrent.nix](https://github.com/OnixResearch/tenstorrent.nix) — dedicated flake owning Onix's Tenstorrent Blackhole packages, ttWKV7/RWKV harnesses, and retained evidence validators.
- [paulbkim-dev/vim-herdr-navigation](https://github.com/paulbkim-dev/vim-herdr-navigation) — pinned Herdr and Neovim adapters used for pane navigation.
- [RossComputerGuy/tenstorrent.nix](https://github.com/RossComputerGuy/tenstorrent.nix) — original upstream package history retained as the base of the OnixResearch repository.
- [RWKV/RWKV7-Goose-World2.8-0.1B-HF](https://huggingface.co/RWKV/RWKV7-Goose-World2.8-0.1B-HF) — pinned Apache-2.0 BF16 checkpoint, delegator, and tokenizer/model/generation metadata used by the device-free real-weight, stateful-decode, fixed-text, bounded-prompt, and CPU equation-reference harnesses.
- [Tenstorrent software install docs](https://docs.tenstorrent.com/getting-started/README.html) — official driver, firmware, hugepages, and verification workflow mirrored by the `tenstorrent` host tag.
- [Tenstorrent software stack overview](https://docs.tenstorrent.com/software/index.html) — entry-point map for TT-Forge, TT-NN, TT-Lang, TT-MLIR, TT-Metalium, and cloud-native support mirrored in host docs.
- [tenstorrent/tt-inference-server](https://github.com/tenstorrent/tt-inference-server) — recommended model-serving workflow and model-support matrix for Tenstorrent hardware.
- [tenstorrent/tt-kmd](https://github.com/tenstorrent/tt-kmd) — official Tenstorrent kernel-mode driver flake used for NixOS KMD integration.
- [tenstorrent/tt-system-tools](https://github.com/tenstorrent/tt-system-tools) — upstream hugepages setup behavior adapted declaratively for NixOS.
- [tenstorrent/tt-system-firmware](https://github.com/tenstorrent/tt-system-firmware) — firmware bundle source packaged for manual `tt-flash` use.
- `../changebot` — sibling Remora Rust workspace used as the kache Nix-build pilot example.
- [graham33/nixos-dgx-spark](https://github.com/graham33/nixos-dgx-spark) — upstream NixOS hardware module used by the reusable `dgx-spark` machine tag.
- [cachix/devenv#3073](https://github.com/cachix/devenv/pull/3073) — experimental Devenv machines interface selected for the device-free DGX lifecycle plan.
- `docs/dgx-spark-power-profile.md` — DGX Spark GPU clock-cap serving profile, runbook, and measured power data.
- [cachix/secretspec](https://github.com/cachix/secretspec) — declarative secret resolver used by the DGX installation bootstrap boundary.
- [Mesh-LLM/mesh-llm](https://github.com/Mesh-LLM/mesh-llm) — private inference mesh patched to read invite tokens from credential files.
- [Hister installing docs](https://hister.org/docs/installing) — upstream installing documentation for the Hister self-hosted search server and terminal client, covering prebuilt binaries, builds from source, Docker, Nix package and flake modules, and Proxmox installs.
- [zvec-ai/zvec-grep](https://github.com/zvec-ai/zvec-grep) — local-first search layer that unifies ripgrep, BM25, and vector search behind one interface; npm package requiring Node.js 22 or newer, with CLI, MCP, and agent integrations.
- [umakers/collie-herdr](https://github.com/umakers/collie-herdr) — phone PWA for Herdr over Tailscale, with a Bun bridge and a React frontend. onixpkgs [`pkgs/collie-herdr/UPSTREAM.md`](https://github.com/OnixResearch/onixpkgs/blob/main/pkgs/collie-herdr/UPSTREAM.md) describes the package and trust boundaries.
- [searxng/searxng](https://github.com/searxng/searxng) — metasearch engine used by the SearXNG Clan service through the locked NixOS package.
- [czottmann/kagi-ken](https://github.com/czottmann/kagi-ken/tree/2d29014586a1f7fc012c4073890adc6987711d6f) — protocol and HTML selector reference for the private Kagi session engine. See [its credential and validation boundaries](modules/searxng/KAGI.md).
- [cachix/factorseal](https://github.com/cachix/factorseal/tree/848c0ceb9f500b7be5d6a15e63d8113ddcde619a) — pinned Linux vault packages and NixOS module for disposable evaluation secrets only.
- [NixOS/nixos-search](https://github.com/NixOS/nixos-search/tree/3a7f0dcc6d2071602e90616a62422bdea9094e62) — public options-search protocol for NixOS and Home Manager.
- [nix-community/noogle](https://github.com/nix-community/noogle/tree/bdba2c8085ab4756f3bbb789574c705cab8f42a1) — public function catalog used by the [specialist search engines](modules/searxng/DEVELOPERS.md).
- [brittonr/drift](https://github.com/brittonr/drift/tree/bb8c23f97c37bb48775d96699a2a1b8dbe26f8be) — protocol and credential-schema reference for [Tidal catalog search](modules/searxng/TIDAL.md).
- [OnixResearch/onixpkgs](https://github.com/OnixResearch/onixpkgs) — shared package overlay applied to every machine; the custom packages that `pkgs/` held now live there.

