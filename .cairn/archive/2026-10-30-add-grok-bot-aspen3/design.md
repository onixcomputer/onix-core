## Context

`modules/llm-agents` maps each name in `settings.packages` to
`inputs.llm-agents.packages.${system}.<name>` in `environment.systemPackages`.
The shared `llm-agents` instance gives every `llm-client` machine (Aspen1,
Aspen3, Bonsai, britton-desktop and britton-fw) `pi`, `openspec` and
`hermes-agent`; the machine-scoped `omp-agents` instance adds `omp` to
britton-desktop and Aspen3.

The pinned input's `grok-bot` 0.77.0 repackages the upstream Debian archive:
the Electron tree, a `grok-bot` wrapper that adds `--no-sandbox` and sets
`CHROME_DESKTOP=grok-bot.desktop`, a desktop entry claiming
`x-scheme-handler/grokbot` and `x-scheme-handler/sand`, and hicolor icons. It
is GUI-only and has no `--version`.

The archived `2026-09-05-add-hermes-desktop-aspen3` change installed another
Aspen3-only Electron agent the same way: a machine delta on the shared
instance.

## Decisions

### Machine delta on the shared instance

Add `machines.aspen3.settings.packages = ["grok-bot"]` to the `llm-agents`
instance and leave the role-level list alone. Clan merges the role and
machine settings through the module system, and a `listOf` option
concatenates its definitions, so Aspen3 gets the shared set plus `grok-bot`
and no other member changes.

Rejected alternatives:

- Appending to Aspen3's `omp-agents` list would fold an unrelated GUI app into
  the instance that carries the `omp` scope contract and its focused checks.
- A third `llm-agents` instance for one package repeats what the one-line
  machine delta already does.

### System package, no Home Manager profile

Aspen3 has one interactive user, and the module has no per-user scope. A
system package puts the desktop entry under
`/run/current-system/sw/share/applications`, where NixOS rebuilds the MIME
cache, so the `grokbot://` sign-in redirect reaches the app without extra
desktop integration.

### Keep the upstream package as is

Do not override the wrapper, add Wayland flags or vendor the package. The
bundled Electron 42.11.16 (Chromium 148) maps a native Wayland window without
Ozone flags, Aspen3's Niri session also runs `xwayland-satellite`, and
gnome-keyring provides the Secret Service that Electron's credential storage
uses.

## Risks / Trade-offs

- The upstream wrapper disables Chromium's renderer sandbox (`--no-sandbox`)
  because sandboxed webview renderers crash-loop. The app still runs with
  brittonr's privileges, as the agents it ships for already do.
- The source is a vendor binary pinned by hash. If Cursor withdraws the
  archive, the build fails loudly until the `llm-agents` input moves.
- The delta depends on `listOf` concatenation. If Clan stops merging machine
  and role settings that way, Aspen3 would lose the shared agents; the scope
  verification below checks both halves.

## Verification

- A throwaway evaluation compared each `llm-client` machine's
  `environment.systemPackages` output paths with the pinned input's agents:
  - `aspen3`: `grok-bot`, `pi`, `openspec`, `hermes-agent`, `omp`,
    `qwen-code`.
  - `aspen1`: `pi`, `openspec`, `hermes-agent`.
  - `bonsai` and `britton-fw`: `pi`, `openspec`, `hermes-agent`,
    `qwen-code`.
  - `britton-desktop`: `pi`, `openspec`, `hermes-agent`, `omp`.
- Aspen3's `grok-bot` entry and `inputs.llm-agents.packages.x86_64-linux.grok-bot`
  both resolve to
  `/nix/store/41ddzczd65087s6i40kbamg3pr03affx-grok-bot-0.77.0`. This change
  edits only `inventory/services/services.ncl` and its Cairn package.
- That path was built locally (`--builders ''`: the build-farm hook failed to
  open its load lock, `File name too long`, for the gRPC store URI). `ldd`
  reports no missing library in its seven ELF files. It ships
  `bin/grok-bot`, `share/applications/grok-bot.desktop` with
  `MimeType=x-scheme-handler/grokbot;x-scheme-handler/sand`, and hicolor
  icons from 16 to 512 pixels.
- With an isolated home and a private D-Bus session:
  - Under Xvfb the main process was alive after 25 seconds with seven
    processes and one visible 1091x797 "Grok Bot" window on its sign-in
    screen.
  - Under headless Weston 16 with no `DISPLAY`, it mapped a native Wayland
    `xdg_toplevel` titled "Grok Bot" with app id `grok-bot`, stayed alive for
    25 seconds, and the screenshot showed the same sign-in screen.
  - Chromium logged zygote and GPU-process errors only when the harness sent
    SIGTERM to the process group.
- Aspen3 evaluates with `xdg.mime.enable = true` and gnome-keyring enabled.
  Its toplevel evaluates to
  `/nix/store/lx18zkfjz0k6iymp07mdp909cim7qdk1-nixos-system-aspen3-26.11.20261028.58deea6.drv`.
- Not exercised: deployment to Aspen3, a real Niri session, and sign-in,
  which needs the user's xAI account.
