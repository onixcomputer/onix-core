# aspen3 Daily Driver and Fleet Cockpit

## ADDED Requirements

### Requirement: Power profile follows the power source

r[onix.aspen3.power.profile] `aspen3` MUST select the power-profiles-daemon profile from its power source and USB4 dock state: `performance` with external power and an authorized USB4 device, `balanced` with only one of them, and `power-saver` on battery with nothing docked. It MUST re-evaluate on every mains or USB power-supply event and every Thunderbolt/USB4 device transition, and MUST write the profile only when that source state changes.

#### Scenario: Adapter unplugged

r[onix.aspen3.power.profile.battery]
- GIVEN no mains or USB supply reports `online = 1` and no USB4 device is authorized
- WHEN `aspen3-power-profile.service` runs
- THEN it MUST set the `power-saver` profile

#### Scenario: Docked on external power

r[onix.aspen3.power.profile.docked]
- GIVEN a mains or USB supply is online and a Thunderbolt device other than a host router is authorized
- WHEN `aspen3-power-profile.service` runs
- THEN it MUST set the `performance` profile

#### Scenario: Manual choice survives repeated events

r[onix.aspen3.power.profile.manual]
- GIVEN the service already applied a profile for the current source state
- WHEN another event arrives with the same source state
- THEN the service MUST NOT change the profile

### Requirement: Tablet mode follows the keyboard cover

r[onix.aspen3.tablet_mode] `aspen3` MUST record whether its USB `0b05:1a30` keyboard cover is attached in `/run/aspen3-tablet-mode/state` on every cover add or remove and at boot. While brittonr's graphical session runs, detaching the cover MUST start the hidden on-screen keyboard and attaching it MUST stop it. The on-screen keyboard MUST NOT use the input-method protocol.

#### Scenario: Cover detached

r[onix.aspen3.tablet_mode.detach]
- GIVEN no USB device with vendor `0b05` and product `1a30` is present
- WHEN `aspen3-tablet-mode.service` runs
- THEN the state file MUST contain `tablet`
- AND the user sync service MUST start `onix-osk.service`

#### Scenario: Cover attached

r[onix.aspen3.tablet_mode.attach]
- GIVEN the cover is present
- WHEN `aspen3-tablet-mode.service` runs
- THEN the state file MUST contain `laptop`
- AND the user sync service MUST stop `onix-osk.service`

### Requirement: Absent external NVMe never fails a switch

r[onix.aspen3.nvme.switch_clean] Evaluation of `aspen3` MUST fail if any unit outside the opt-in external-NVMe group pulls a group unit in (wants, requires, requisite, upholds, binds-to, or timer/socket activation), if a group unit or the group target gains an install hook, or if the mount loses `noauto` or `nofail`.

#### Scenario: Group stays isolated

r[onix.aspen3.nvme.switch_clean.eval]
- GIVEN the `aspen3` NixOS configuration
- WHEN its toplevel is evaluated
- THEN the isolation assertions MUST pass

### Requirement: Noctalia v5 bar

r[onix.noctalia.v5_bar] The Noctalia profile MUST declare its bar in the v5 schema as `bar.main` with `widget.*` definitions, MUST disable the leftover `widgets` bar, and MUST add the on-screen keyboard button only where `onix.osk.enable` is set.

#### Scenario: Bar validates

r[onix.noctalia.v5_bar.validate]
- GIVEN the generated `config.toml`
- WHEN `noctalia config validate` runs
- THEN it MUST report no `bar.*` or `widget.*` warning

### Requirement: Store-path plugin sources

r[onix.noctalia.plugins] Noctalia plugins MUST load from immutable `path` sources in the Nix store, MUST be activated through `[plugins].enabled`, and MUST NOT auto-update.

#### Scenario: Plugin sources resolve

r[onix.noctalia.plugins.sources]
- GIVEN the generated `config.toml`
- WHEN Noctalia exports its effective configuration
- THEN the `brittonr` and `mic92` sources MUST point at store paths
- AND `brittonr/fleet-cockpit` MUST be enabled

### Requirement: Build-time config validation

r[onix.noctalia.config_check] The Noctalia Home Manager configuration MUST enable `programs.noctalia.checkConfig`.

#### Scenario: Validation runs in the build

r[onix.noctalia.config_check.build]
- GIVEN a host with the Noctalia profile
- WHEN its Home Manager generation builds
- THEN `noctalia config validate` MUST run on the generated TOML

### Requirement: Fleet cockpit

r[onix.noctalia.fleet_cockpit] The `brittonr/fleet-cockpit` bar widget MUST report failed system and user units, swap above 4 GiB, `/` or any ZFS pool above 80 %, a failed `ssh-clipboard.service`, and open Kiln decisions. It MUST obtain them asynchronously from `fleet-cockpit-status`, whose Kiln query MUST be bounded by a 1 s timeout and MUST degrade to "unreachable" instead of failing.

#### Scenario: Nothing needs attention

r[onix.noctalia.fleet_cockpit.quiet]
- GIVEN `fleet-cockpit-status --json` reports no alerts
- WHEN the widget renders
- THEN it MUST show only its glyph, without alert text or error color

#### Scenario: Kiln offline

r[onix.noctalia.fleet_cockpit.offline]
- GIVEN the Kiln server does not answer within the timeout
- WHEN `fleet-cockpit-status --json` runs
- THEN it MUST exit 0 with `kiln.reachable = false`

### Requirement: Jump palette

r[onix.noctalia.jump] `onix-jump`, bound to `Mod+Slash`, MUST offer open Niri windows, Rex and Herdr sessions (local and configured remote hosts), Git repositories under `~/git`, and the Kiln cockpit with open decisions in one fuzzel menu, gathering sources concurrently with remote queries bounded by a timeout.

#### Scenario: Candidate listing

r[onix.noctalia.jump.list]
- GIVEN a session with Niri windows and repositories under `~/git`
- WHEN `onix-jump --list` runs
- THEN it MUST print one tab-separated row per window and repository with its action kind

### Requirement: Voice capture

r[onix.noctalia.capture] `onix-voice-capture`, bound to `Mod+C` (dictate) and `Mod+Shift+C` (type), MUST record and transcribe locally with Earwig when it is installed, MUST fall back to typed input otherwise, MUST append every capture to `$XDG_STATE_HOME/onix-capture/captures.log` before routing, and MUST route only to the destination the user picks: the clipboard, a Mneme document import, or a swarm-news post.

#### Scenario: Destination unavailable

r[onix.noctalia.capture.durable]
- GIVEN a capture whose chosen destination fails
- WHEN routing finishes
- THEN the note MUST remain in `captures.log`
