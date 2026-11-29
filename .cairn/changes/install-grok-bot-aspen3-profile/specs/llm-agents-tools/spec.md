## ADDED Requirements

### Requirement: Aspen3's Nix profile carries Grok Bot until its system deployment

r[onix.llm_agents.grok_bot.profile] Until a Clan-deployed Aspen3 system
generation contains `grok-bot`, brittonr's Nix profile on Aspen3 MUST provide
the `grok-bot` store path that Aspen3's evaluated configuration selects.
Adding it MUST preserve the profile's other entries and MUST NOT switch the
NixOS or Home Manager generation. Once the system generation contains
`grok-bot`, the profile entry MUST be removed so that it cannot shadow a later
system package.

#### Scenario: The login shell starts the evaluated package

r[onix.llm_agents.grok_bot.profile.login]
- GIVEN the updated profile on `aspen3`
- WHEN brittonr's login shell resolves `grok-bot`
- THEN it MUST resolve through the profile to the evaluated store path
- AND the running graphical session's XDG data directories MUST reach the
  profile's desktop entry

#### Scenario: Unrelated state is preserved

r[onix.llm_agents.grok_bot.profile.preserve]
- GIVEN the profile entries and the running system before the update
- WHEN the profile is updated
- THEN every other entry MUST keep its store paths, priority and active state
- AND `/run/current-system` MUST be unchanged

#### Scenario: The app starts on Aspen3

r[onix.llm_agents.grok_bot.profile.launch]
- GIVEN the profile's `grok-bot` on `aspen3`
- WHEN it starts under a virtual display with an isolated home
- THEN its main process MUST keep running until it is stopped
- AND it MUST map a "Grok Bot" window without touching the live session

#### Scenario: The system deployment retires the profile entry

r[onix.llm_agents.grok_bot.profile.retire]
- GIVEN a Clan-deployed Aspen3 system generation that contains `grok-bot`
- WHEN the interim entry is retired
- THEN brittonr's profile MUST no longer contain `grok-bot`
- AND brittonr's login shell MUST resolve `grok-bot` from the system profile
