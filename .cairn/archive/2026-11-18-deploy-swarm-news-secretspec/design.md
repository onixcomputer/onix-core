## Context

aspen1 runs slime (`renews-iroh`) from generation 621. The swarm instance, the `swarm-news` tag and the member modules exist only in the working tree, which is shared with other in-progress changes. The working tree's new files are untracked, so a Git flake cannot evaluate it until they are visible to Nix.

## Decisions

1. Pin renews by full revision, as before, so the lock cannot drift to a later `main`.
2. Build each toplevel from a filtered copy of the working tree, then run `switch-to-configuration dry-activate` on the target to list the units the switch would start, stop or restart. Unrelated pending work that would start new services is shown to Britton before that host switches.
3. Switch the toplevel that was built and previewed, rather than re-evaluating through `clan machines update`. Copy it with `nix copy`, set the system profile, and run `switch-to-configuration switch`. The swarm vars are sops files in the closure, decrypted at activation with each host's existing key, so no separate upload is needed. This also avoids marking the working tree's untracked files intent-to-add.
4. aspen1 first, because members only need the server for the end-to-end check. Then britton-desktop (the admin peer), then aspen3. Both aspens have less free space in `/nix` than their `min-free`, so the copy goes through a temporary remote-program that sets `min-free = 0`. The toplevel is rooted and its closure checked before activation, as `AGENTS.md` describes, and the root is removed after the switch.
5. britton-air cannot evaluate this flake. Its system derivation is evaluated here, copied, built and activated on the Mac with the documented procedure. Its endpoint is then approved from britton-desktop with `swarm-news admin approve-join`.

## Verification Plan

- Slime's rendered TOML before and after the input move is the same store path.
- `dry-activate` output for each host is reviewed before the switch.
- After the switch: `renews-iroh` and `renews-iroh-swarm` are active on aspen1, slime still answers, and `swarm-news` on britton-desktop and aspen3 can post to and read `bots.general`.
- britton-air reads the swarm after approval.
- Cairn gates and validation pass, and the evidence is retained.
