## Phase 1: Activate

- [x] [serial] Copy the evaluated `grok-bot` store path to Aspen3 with auto-GC disabled and hold it with a temporary GC root. r[onix.llm_agents.grok_bot.profile]
- [x] [serial] Add the path to brittonr's existing Nix profile with auto-GC disabled, then drop the temporary root. r[onix.llm_agents.grok_bot.profile] r[onix.llm_agents.grok_bot.profile.preserve]

## Phase 2: Verify

- [x] [serial] Compare the profile entries and `/run/current-system` before and after the update. r[onix.llm_agents.grok_bot.profile.preserve]
- [x] [serial] Resolve `grok-bot` from brittonr's login shell and its desktop entry from the live session's XDG data directories. r[onix.llm_agents.grok_bot.profile.login]
- [x] [serial] Start the profile's `grok-bot` on Aspen3 under Xvfb with an isolated home, then remove the throwaway smoke paths. r[onix.llm_agents.grok_bot.profile.launch]

## Phase 3: Retire

- [ ] [serial] After a Clan deployment puts `grok-bot` in Aspen3's system generation, remove the profile entry and resolve the system package from the login shell. r[onix.llm_agents.grok_bot.profile.retire]

## Evidence

- Activation and verification results are under "Observed activation and
  verification (2026-10-30)" in `design.md`.
- Phase 3 stays open on purpose: this change remains active until the system
  deployment retires the profile entry.
