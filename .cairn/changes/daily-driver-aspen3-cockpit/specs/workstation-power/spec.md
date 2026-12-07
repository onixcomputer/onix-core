## MODIFIED Requirements

### Requirement: Aspen3 idle availability

r[onix.aspen3.power.idle] `aspen3` MUST suspend after the idle suspend timeout only while running on battery. While a mains or USB power supply is online it MUST keep the session from suspending and MUST still run the non-suspend idle actions.

#### Scenario: Aspen3 suspends only on battery

r[onix.aspen3.power.idle.no_suspend]
- GIVEN the `aspen3` Home Manager configuration is evaluated
- WHEN the Noctalia `swayidle` user service command is rendered
- THEN the command includes the screensaver, dim, and DPMS idle actions
- AND its suspend timeout runs `idle-suspend-on-battery` instead of `systemctl suspend`

#### Scenario: External power keeps aspen3 awake

r[onix.aspen3.power.idle.battery_only]
- GIVEN a mains or USB power supply reports `online = 1`
- WHEN `idle-suspend-on-battery` runs
- THEN it MUST exit without suspending

#### Scenario: Shared laptop default still suspends

r[onix.aspen3.power.idle.default_suspend]
- GIVEN a Noctalia Home Manager configuration leaves the idle suspend options at their defaults
- WHEN the `swayidle` user service command is rendered
- THEN the command includes a `systemctl suspend` timeout
