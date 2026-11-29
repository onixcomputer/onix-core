## ADDED Requirements

### Requirement: GZ302EAC platform policy matches supported hardware

r[onix.aspen3.hardware.platform] Aspen3 MUST use model-appropriate AMD/ASUS hardware support, select firmware-supported s2idle rather than unsupported deep sleep, avoid the GV302X forced PCIe powersupersave policy, and preserve ASUS control, sensors, KVM, mic-mute, optional eGPU and existing remote-operation behavior.

#### Scenario: Hardware configuration is evaluated

- GIVEN Aspen3 is the observed GZ302EAC with only s2idle available
- WHEN its configuration is evaluated
- THEN the unrelated GV302X quirks are absent
- AND the existing AMD/ASUS and remote-operation features remain enabled

### Requirement: Graphics discovery is native and validation is opt-in

r[onix.aspen3.hardware.graphics] Aspen3 MUST remove inherited global driver-selection and validation exports where native user-driver discovery has been verified, without removing actual drivers,32-bit support or optional NVIDIA eGPU capability.

#### Scenario: A normal application starts

- GIVEN installed Mesa/ROCm/NVIDIA drivers and a fresh environment
- WHEN graphics or compute drivers are discovered
- THEN nonexistent hardcoded ICDs and global validation layers do not constrain discovery
- AND existing unverified workload-specific transfer tuning is not removed speculatively

### Requirement: Existing peripheral capabilities have complete configuration

r[onix.aspen3.hardware.peripherals] Aspen3 MUST identify its IR capture interface stably with correct systemd device ordering and MUST provide LC3 and narrowly scoped BlueZ ISO/BAP prerequisites for its already-declared LE-audio roles, without changing authentication policy, biometric templates or existing audio codecs.

#### Scenario: Video node ordinals change

- GIVEN the built-in IR capture interface retains its hardware identity
- WHEN video node numbering changes
- THEN Howdy and emitter ordering still reference the intended interface

#### Scenario: LE-audio prerequisites are rendered

- GIVEN existing BAP sink/source roles
- WHEN Bluetooth settings are rendered
- THEN LC3 and the required BlueZ ISO/BAP support are configured
- AND headset interoperability remains unclaimed until a compatible device is tested

### Requirement: Tablet input and brightness remain usable when docked

r[onix.aspen3.hardware.inputs] Aspen3 MUST classify its USB cover touchpad as internal for libinput palm rejection, provide the approved standard brightnessctl backlight/LED permissions to existing groups, and route hardware display-brightness keys to its internal tablet panel even when an external display is focused. Other hosts MUST retain current-output brightness behavior. Keyboard lighting MUST be verified physically rather than inferred from device enumeration.

#### Scenario: The detachable cover is reattached

- GIVEN cover0b05:1a30 is connected
- WHEN libinput opens its touchpad after the scoped udev rule is applied
- THEN disable-while-typing is enabled
- AND the keyboard and touchpad remain usable

#### Scenario: An external non-DDC display is focused

- GIVEN the user approved the standard brightnessctl permissions
- WHEN Aspen3's display-brightness keys are pressed
- THEN the tablet panel brightness changes
- AND external-monitor DDC control is not enabled implicitly

#### Scenario: The keyboard LED is restored

- GIVEN the cover LED starts at brightness0
- WHEN its kernel LED control is set to the lowest nonzero level
- THEN the user confirms the keyboard is lit
- AND the user's audio, power and authentication settings are unchanged

### Requirement: Storage policy fits local constraints without hiding faults

r[onix.aspen3.hardware.storage] Aspen3 MUST use Nix automatic-GC watermarks appropriate to its175GiB quota and retain access to firmware/sensor/SMART diagnostics. Storage transport errors MUST remain explicit; verification MUST NOT reset, remount, repair or stress a mounted user filesystem without coordination.

#### Scenario: Free space is healthy for the quota

- GIVEN more than5GiB is available on Aspen3's Nix dataset
- WHEN normal Nix work occurs
- THEN a global100GiB free-space target does not force collection
- AND the target collection watermark is15GiB

### Requirement: Feature evidence is honest and privacy preserving

r[onix.aspen3.hardware.evidence] Hardware verification MUST distinguish actual functional checks from enumeration, physical-action prerequisites, absent optional devices and unavailable runtimes; MUST NOT capture camera/audio/biometric data or perform disruptive checks without explicit approval; and MUST NOT claim all features work before all required checks pass.

#### Scenario: A feature cannot be fully exercised remotely

- GIVEN a missing headset, cover, SD card, eGPU, runtime or physical confirmation
- WHEN feature status is reported
- THEN the missing prerequisite and exact unverified behavior are recorded
- AND no fabricated working result replaces that prerequisite
