## ADDED Requirements

### Requirement: Tailnet-first Underclass access on britton-air

r[onix.britton-air.underclass-tailnet] The britton-air Underclass SSH tunnel and the OMP provider's proxy-key read MUST dial britton-desktop at its tailnet address `100.110.43.11`, verify its host key under the `britton-desktop.local` alias with strict checking, and bypass SSH connection multiplexing. The tunnel MUST time out connection attempts and be throttled by launchd while the desktop is unreachable.

#### Scenario: Underclass works off the home LAN

- **GIVEN** britton-air is on a network other than the home LAN and joined to the tailnet
- **WHEN** launchd starts `underclass-ssh-tunnel` and OMP reads the Underclass proxy key
- **THEN** both connect to `100.110.43.11`, verify the pinned britton-desktop host key, and `127.0.0.1:8080` forwards to the desktop's pool

#### Scenario: Tunnel does not spin while the tailnet is down

- **GIVEN** britton-desktop is unreachable
- **WHEN** the tunnel's SSH connection fails
- **THEN** it gives up within `ConnectTimeout=10`, and launchd waits `ThrottleInterval = 30` seconds before it retries

### Requirement: Fleet SSH aliases over the tailnet

r[onix.britton-air.tailnet-ssh] britton-air's Home Manager SSH config MUST route `britton-desktop`, `aspen3`, `aspen1` and `britton-mac-pro` to their tailnet addresses with `ServerAliveInterval 30`, `ServerAliveCountMax 3`, `ControlMaster auto`, `ControlPath ~/.ssh/cm-%r@%h:%p`, `ControlPersist 10m` and `IdentityFile ~/.ssh/framework`. The system known-hosts file MUST pin each host's Clan-vars Ed25519 key under its tailnet address.

#### Scenario: Strict host-key checking succeeds off-LAN

- **GIVEN** the user known_hosts file has no entry for a tailnet address
- **WHEN** the user runs `ssh aspen3`
- **THEN** OpenSSH verifies the host against `/etc/ssh/ssh_known_hosts` and does not prompt

### Requirement: britton-air behaves as a normal laptop

r[onix.britton-air.laptop-power] britton-air MUST NOT run the `nix.linux-builder` VM or disable lid-close sleep. Activation MUST set pmset sleep timers for AC and battery, re-enable lid sleep, and remove the retired VM's `/var/lib/linux-builder` image once its launchd daemon is gone.

#### Scenario: Lid close sleeps the laptop on AC

- **GIVEN** britton-air activated a generation from this change
- **WHEN** the lid closes while on AC power
- **THEN** the laptop sleeps, because `disablesleep` is 0 and no linux-builder VM holds a sleep assertion

### Requirement: Niri-matching AeroSpace bindings derived from keymap.ncl

r[onix.britton-air.aerospace-keymap] britton-air MUST run AeroSpace with bindings generated from `inventory/home-profiles/brittonr/base/keymap.ncl`. Those bindings MUST cover the navigation keys, workspaces 1–10, terminal and browser launch, close and fullscreen, with Niri's `Mod` mapped to Option. Herdr's terminal prefix chord MUST stay unbound, and chords MUST be unique.

#### Scenario: Muscle memory matches aspen3

- **GIVEN** aspen3's Niri binds `Mod+h` to focus left, `Mod+3` to workspace 3 and `Mod+Q` to close
- **WHEN** AeroSpace loads britton-air's generated configuration
- **THEN** `alt-h` runs `focus left`, `alt-3` runs `workspace 3` and `alt-q` runs `close`

#### Scenario: Keymap edits cannot steal Herdr's prefix

- **GIVEN** a keymap edit that would bind `alt-space`
- **WHEN** britton-air is evaluated
- **THEN** evaluation fails with an assertion naming Herdr's prefix

### Requirement: Scripted britton-air deploy

r[onix.britton-air.deploy-script] `machines/britton-air/deploy-britton-air.sh` MUST hold the `britton-air system` Kiln claim for the whole run (unless `--no-claim` is given). It MUST evaluate the system on the invoking host, copy the derivation closure to the laptop over Tailscale by default, and realise it there, refusing an output that differs from the evaluated `outPath`. It MUST upload any secret vars, set the system profile and activate. If activation fails, it MUST restore and re-activate the previous system.

#### Scenario: Dry run touches nothing remote

- **GIVEN** an onix-core checkout on britton-desktop
- **WHEN** the operator runs `deploy-britton-air.sh --dry-run`
- **THEN** the script prints the target, derivation, system path and secret generators, then exits 0 without claiming or connecting
