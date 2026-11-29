## Why

The archived `2026-10-30-add-grok-bot-aspen3` change declares `grok-bot` in
Aspen3's system packages but deployed nothing. A full
`clan machines update aspen3` from the current tree would also ship unrelated
uncommitted work, and Aspen3's `/nix` has 9.2 GiB free against a 100 GiB
`min-free`, so any store write there starts an auto-GC. The user asked to
deploy Grok Bot through a Nix profile for now.

## What Changes

- Copy the `grok-bot` store path that Aspen3's evaluated configuration selects
  to Aspen3 and add it to brittonr's existing Nix profile.
- Keep auto-GC off for each store write, and hold a temporary GC root until
  the profile generation owns the path.
- Smoke-start the installed app on Aspen3 under a virtual display, away from
  the live Niri session.
- Once a Clan deployment puts `grok-bot` in Aspen3's system generation, remove
  the profile entry so that it cannot shadow a later system package.

## Impact

- brittonr's profile gains one entry; its six existing entries, the NixOS
  system generation and the Home Manager generation stay as they are.
- No service, secret, credential or system switch.
- This change stays active until the profile entry is retired.

## Affected Specs

- `llm-agents-tools`: interim profile install of Grok Bot on Aspen3 and its
  retirement.
