## Context

- Aspen3 runs
  `/nix/store/gclcnvkhl27bmxwvd6sjz8lb9yi03a7g-nixos-system-aspen3-26.11.20261028.58deea6`,
  which has no `grok-bot`. The evaluated configuration selects
  `/nix/store/41ddzczd65087s6i40kbamg3pr03affx-grok-bot-0.77.0`, already
  built on britton-desktop and smoke-tested there by `add-grok-bot-aspen3`.
- Only that path is missing on Aspen3: its other 292 closure members are
  present, and its NAR is 368 MiB.
- Aspen3's `/nix` has 9.2 GiB free, with `min-free = 100 GiB` and
  `max-free = 128 GiB`. Any build, substitution or copy that reaches the
  local store therefore starts an auto-GC, which the store waits for before
  its process exits.
- brittonr's profile is a version 3 `nix profile` at generation 10 with six
  entries: `branchfs`, `chatgpt`, `collie`, `omp`, `pympress` and
  `signal-desktop`. Aspen3's daemon trusts brittonr (`nix store info`:
  `Trusted: 1`), so the settings his client overrides reach his daemon
  connection.

## Decisions

### Copy the evaluated path

Copy the exact store path the configuration selects instead of evaluating or
building on Aspen3. The profile then runs the same bits that were smoke-tested
and that the next Clan deployment will install.

### Keep auto-GC off for each write

- `nix copy` uses the temporary `remote-program` wrapper recorded in
  `AGENTS.md`: it exports `NIX_CONFIG='min-free = 0'` and execs `nix-daemon`.
  Root's `--stdio` daemon opens the local store directly, so the setting
  applies to the process that receives the path.
- A direct symlink under `/nix/var/nix/gcroots` holds the path from the end of
  the copy until the new profile generation roots it. Plain `ln` avoids
  `nix-store --realise`, which would start an auto-GC itself.
- brittonr runs `nix profile add` with `NIX_CONFIG='min-free = 0'`. His
  trusted connection forwards it to the daemon process that realises the path
  and adds the profile generation.

Disabling `min-free` per operation avoids collecting garbage nobody asked to
collect and avoids the multi-hour waits recorded for this host.

### Add an entry, replace nothing

`nix profile add` writes generation 11 with one new entry. `nix profile
rollback` or `nix profile remove grok-bot` undoes it.

### Smoke on the target without the live session

Copy `xvfb-run` and `xdotool` (four missing paths, 2 MiB) and start the
profile's `grok-bot` under Xvfb with an isolated home and D-Bus session. Delete
those throwaway paths afterwards. The live Niri session is not touched.

### Retire the entry after the system deployment

`~/.nix-profile/bin` precedes `/run/current-system/sw/bin` on PATH, so a kept
entry would shadow a newer system `grok-bot` after a later input bump, as the
old OMP profile entry did. Keep this change active until a Clan deployment puts
`grok-bot` in Aspen3's system generation, then remove the entry.

## Risks / Trade-offs

- A concurrent build on Aspen3 that starts its own auto-GC could collect the
  path between copy and rooting; the temporary root closes that window to the
  time `ln` takes.
- The profile entry is a bare store path, so `nix profile upgrade` cannot move
  it; only the system deployment updates Grok Bot.
- Launchers that cache desktop entries may list Grok Bot only after they
  rescan; `grok-bot` from a shell works immediately.

## Verification

- Compare brittonr's profile entries and `/run/current-system` before and
  after the update.
- Resolve `grok-bot` through brittonr's fish login shell, and check that the
  live Niri session's `XDG_DATA_DIRS` reaches the profile's desktop entry.
- Start the profile's `grok-bot` on Aspen3 under Xvfb with an isolated home.
- Check that the temporary root, wrapper and smoke paths are gone.

## Observed activation and verification (2026-10-30)

- `nix copy --no-check-sigs` through `remote-program=/root/nix-daemon-min-free-0`
  sent `/nix/store/41ddzczd65087s6i40kbamg3pr03affx-grok-bot-0.77.0`, the
  only missing path, in 3 min 44 s. A direct root at
  `/nix/var/nix/gcroots/install-grok-bot-aspen3-profile`, created before the
  copy, held it until the profile did. No `nix-daemon --stdio` process
  lingered afterwards.
- `NIX_CONFIG='min-free = 0' nix profile add` as brittonr exited 0 without a
  settings warning and moved the profile from generation 10 to 11
  (`/nix/store/jv911qc88wg8b7gjgg9v05lgxk0n0y4m-profile`). The new `grok-bot`
  entry is active at priority 5 with the evaluated store path. The other six
  entries kept their store paths, priorities and active state. After the
  temporary root was removed, `profile-11-link` was the path's only GC root.
- `/run/current-system` stayed
  `/nix/store/gclcnvkhl27bmxwvd6sjz8lb9yi03a7g-nixos-system-aspen3-26.11.20261028.58deea6`.
  Neither the NixOS nor the Home Manager generation was switched.
- brittonr's fish login shell resolves `grok-bot` to
  `/home/brittonr/.nix-profile/bin/grok-bot`, which is
  `/nix/store/41ddzczd65087s6i40kbamg3pr03affx-grok-bot-0.77.0/bin/grok-bot`.
  The live `niri --session` process's `XDG_DATA_DIRS` reaches
  `/home/brittonr/.nix-profile/share/applications/grok-bot.desktop`.
- As brittonr, in a transient `grokbot-smoke.scope` with an isolated home,
  runtime directory and D-Bus session, the profile's launcher ran under Xvfb.
  Its main process was alive after 25 seconds with one visible 1091x797
  "Grok Bot" window. The framebuffer showed the sign-in screen. The only
  Chromium errors were a missing portal interface and the X connection loss
  when `xvfb-run` stopped Xvfb. Stopping the scope left no process with the
  smoke home.
- Cleanup: the smoke directory, the four smoke store paths (2.6 MiB), their
  roots, the temporary package root and the wrapper are gone. `/nix` had
  8.5 GiB free afterwards.
- Not exercised: a launch inside the live Niri session, launcher indexing and
  sign-in.
