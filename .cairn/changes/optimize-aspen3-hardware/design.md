## Context

Live inspection identifies the GZ302EAC, not the GV302X. Its firmware exposes only `s2idle`; the current kernel command line nevertheless requests `mem_sleep_default=deep` and `pcie_aspm.policy=powersupersave` through the reused module. The native AMD P-State driver, boost, ASUS AC/Battery profiles, Wi-Fi, and AMD graphics/NPU drivers are present. Power state changed from power-saver to performance during inspection without assistant writes, so retain the user's dynamic profile ownership instead of enforcing a new profile.

The actual user session inherits forced Vulkan validation plus nonexistent AMDVLK and incorrectly named NVIDIA ICD files. Native discovery succeeds for Vulkan, OpenCL and HSA; user EGL and VA-API queries also succeed. Existing transfer/workload-specific HIP/SDMA settings lack sufficient workload evidence for removal and stay unchanged.

The external JMicron152d:0583 enclosure is connected at10Gb/s with UAS and runtime PM already disabled. The kernel reports protocol error-71, UAS aborts/resets, and failed I/O, while ext4's error counter is zero. Do not force UAS off, reset the device, run fsck on a mounted filesystem, or blame the SSD media without further evidence.

## Decisions

1. Compose the model-neutral AMD P-State, AMD GPU, laptop and SSD hardware modules. Preserve ASUS daemon/sensors/KVM/mic-mute behavior, but remove GV302X-only sleep/PCIe and keyboard quirks. Keep default firmware-managed PCIe policy and select supported s2idle.
2. Use the supported `environment.variables = null` override mechanism for unwanted inherited driver-selection/validation exports. Preserve actual Mesa/NVIDIA/32-bit packages and existing workload tuning not covered by a representative workload check.
3. Keep existing Howdy enablement, `sufficient` control and password fallback. Only replace ordinal video2 references with the observed stable IR capture path, use correct systemd path escaping, and tag the exact capture interface for systemd. The approved manual emitter check reported “already working” and skipped calibration with exit1 after the user confirmed flashing; no saved calibration was produced. Cold-boot/resume operation remains unverified, rather than treating an absent calibration file alone as a defect.
4. Preserve existing Bluetooth codecs/roles and LDAC quality; add LC3 plus BlueZ experimental BAP and the specific ISO-socket kernel experimental UUID. No pairing/security reset or daemon restart without coordination.
5. Override only Aspen3's Nix watermarks to5GiB minimum/15GiB target. The global100/128GiB policy is inappropriate for its175GiB /nix quota. Use command-local no-GC settings and a no-GC receiving-daemon wrapper for temporary diagnostics; do not change unrelated daemon jobs or store roots.
6. Enable the existing fwupd module for firmware-management capability and install standard sensor/SMART utilities. No automatic flashing or unreviewed driver/runtime packaging. Retain existing GPU, NPU, USB4 authorization/rescan, mount UUID, touchpad palm rejection and AC-powered remote-operation policy.
7. Keep a feature matrix with actual evidence and precise remaining physical/runtime checks. Obtain explicit approval before disruptive checks, camera/biometric work, and any production activation that includes unrelated changes.
8. Mark cover0b05:1a30 as internal for libinput; a fresh context then enables disable-while-typing. Enable the standard brightnessctl udev rules after explicit permission approval: existing video/input groups control backlight/LED brightness respectively. Keep external-monitor DDC disabled. Aspen3’s Niri brightness bindings explicitly target eDP-1; other hosts explicitly retain Noctalia’s equivalent current-output selector. Restore the cover LED to its lowest nonzero level through the kernel interface; do not restart ASUS control or invent a color-effect change.

## Verification Plan

- Confirm the native driver discoveries and metadata-only peripheral audit already collected by the independent hardware investigations.
- Evaluate the actual updated NixOS module against real dependencies; check environment removal, supported boot policy, stable camera/device-unit identity, Bluetooth configuration, quota-sized GC settings and preservation of existing features.
- Inspect external SMART health without data writes, device reset, remount or stress; keep transport failures visible even when media health passes.
- Run only focused build/scenario checks after integration, then native Cairn gates/validation. Record full-system/bootstrap blockers explicitly.
- Export the actual Nickel bindings, parse all three edited Nix files, validate the runtime KDL with the running Niri package, exercise the real Noctalia brightness command, and obtain physical confirmation after the live binding change.
- Coordinate remaining physical input, rotation, audio, SD, Bluetooth/eGPU attachment, IR setup and suspend/resume checks with the user before making an all-features claim.

## Verification Results

### Completed source and runtime checks

- Native Cairn proposal, design and tasks gates passed with the explicit canonical policy. Installed native validation returned valid=true with no issues. The canonical Nix-launched validator timed out at150seconds and is not counted as a successful run.
- The genuine full Aspen3 flake configuration passed all twelve hardware contract checks: supported sleep, native driver exports, ASUS/sensor/KVM preservation, NPU and optional NVIDIA preservation, stable IR/systemd ordering, LE-audio prerequisites, quota-sized GC, brightness permissions, firmware tooling, remote lid policy and unchanged mount identity. The real Wasm dependency built successfully; the earlier configuration-evaluation bootstrap blocker is resolved. This is focused configuration evaluation, not a complete system-generation build or activation. Machine-readable results are retained in verification.json.

- Nickel1.18 exported the edited bindings successfully. All three edited Nix files parsed successfully. Nil diagnostics timed out and are not counted as passing checks.
- The running Niri package validated the prepared runtime KDL. The live mutable configuration was updated with only the two brightness-target arguments, preserving file ownership/mode and without restarting the compositor.
- The user explicitly approved the standard brightnessctl permissions. The targeted live nodes became mode664, root:video for the panel and root:input for the cover LED; no group membership changed.
- The real Noctalia command for eDP-1 changed the backlight, and the previous brightness was restored. The user then confirmed the physical brightness keys work. Noctalia's unsuccessful sync-all trial was reverted to its original false value; DDC remains disabled.
- The cover-specific runtime udev rule changed fresh libinput contexts from unavailable disable-while-typing to enabled. The user reattached the cover and confirmed keyboard/touchpad input, touchscreen taps, rotation and volume keys. The kernel LED control restored the cover to its lowest nonzero level and the user confirmed it was lit.
- The approved microphone check received80000 nonzero samples over five seconds; samples were discarded. Speaker playback exited0, but the user left the physical hearing check unverified. No second microphone capture was made.
- The approved manual IR check exited1 with “The emitter is already working, skipping the configuration” after the user confirmed flashing. No calibration was saved and the risky scan was not repeated.
- The approved follow-on SSD repair changed its controller path and restored default PCIe policy. Four isolated16MiB files initially passed fsync and direct-read checksum verification, but later protocol-71/UAS resets and failed writes aborted the ext4 journal and forced emergency read-only mode. Approved containment left the original UUID and all eight storage units offline. The reconnect retained the Intel/Realtek hub chain. A separately approved offline read-only check completed all five passes in32seconds with exit4 and inconsistencies, but deliberately skipped journal replay; no new read/transport errors appeared during that check. The user chose backup-first; the configured Borg scope excludes the SSD and no adequate reachable image destination was found. No metadata repair or restoration is authorized. See [retained evidence](../enable-aspen3-npu-and-repair-usb-ssd/ssd-verification.json); neither bounded check certifies lasting link reliability.
- The admitted canonical XRT2.21.75 runtime queries the NPU and completed1,500 invocations of the unmodified official ordinary GEMM recipe as brittonr with the approved256MiB allowance. The report records100 iterations/depth15, one kernel and eight columns; power stayed Default. The managed account policy is now deployed, and fresh normal-user SSH plus an ordinary user service both queried the NPU without a command-local resource override. This proves workload completion, not numerical correctness. The separate xrt-smi GEMM benchmark still fails its unsupported debug-buffer assignment.

### Feature matrix

| Feature | Observed status | Limit or remaining prerequisite |
| --- | --- | --- |
| CPU, boost and power profiles | AMD P-State/boost/profile interfaces queried | No stress/benchmark; user-selected profile ownership preserved |
| Sleep | Firmware exposes s2idle; source no longer requests deep sleep | No suspend/resume or reboot approval/exercise |
| Graphics and media APIs | Native Vulkan discovery, hardware EGL and VA-API capability queries passed | Managed generation selected; no fresh-session graphics, codec-quality, HIP or model-workload proof |
| HSA/OpenCL | Native enumeration succeeded | Enumeration is not a compute workload |
| Cover keyboard/touchpad | User-confirmed after reattachment; fresh libinput DWT enabled | Palm-rejection classification repaired without enabling tap-to-click |
| Touchscreen and rotation | User-confirmed; existing iio-niri bridge started successfully | Pen input and suspend wake not exercised |
| Display and volume keys | User-confirmed, including repaired tablet brightness routing | External LG DDC remains intentionally disabled; other special keys unverified |
| Cover keyboard lighting | User-confirmed lit at lowest nonzero level | Color effects and cold-boot/hot-plug persistence not claimed |
| Microphone | Five-second nonzero PCM receipt | No retained recording or intelligibility claim |
| Speakers | Playback stream completed | Physical hearing/channel check remains unverified |
| Cameras/IR/Howdy | Camera metadata queried; IR flashing confirmed | No color-image check, enrollment, face-auth test or cold-boot/resume proof |
| Wi-Fi and Bluetooth | Existing Wi-Fi link observed; Bluetooth controller available | Managed generation selected; no headset/LE-audio interoperability or boot-dependent behavior proof |
| USB4 and external NVMe | Offline read-only assessment completed with exit4 after journal abort; journal deliberately not replayed; filesystem and all storage units remain offline | User requires a verified backup before recovery; configured Borg scope excludes SSD, reachable destinations lack image capacity, and hub path is unchanged |
| NPU | Canonical runtime and account policy admitted; fresh-user queries and1,500 official ordinary GEMM invocations completed on Linux6.18.60; power stayed Default | Debug-buffer benchmark unsupported; no numerical-golden or model-inference claim |
| SD, wired dock Ethernet and eGPU | Devices/interfaces inventoried as applicable | No SD media test; wired link disconnected; optional NVIDIA eGPU unattached |
| Firmware and Nix storage policy | Managed generation selected with firmware tooling and5/15GiB GC watermarks | No firmware flash, reboot or exercised GC-trigger proof |

### Activation boundary

The reviewed managed generation was built and selected in both /run/current-system and the system profile. Approved activation completed Home Manager and admitted the NPU SDK/account policy while preserving the graphical session; no logout or reboot occurred. The switch exited4 for storage-backed service failures after an independently earlier USB/journal fault, so it is not a clean-switch claim. Storage clients, RustFS and the affected mount/automount are now stopped under separate explicit containment approval. These are runtime stops, not persistent masks; reboot or manual activation can bring the mount back. Boot-dependent behavior still requires a coordinated reboot after storage recovery, and physical feature checks remain limited to the evidence above. No firmware flash, filesystem repair or blind hardware reset was performed. The change remains active while prerequisites are unresolved; it does not assert that every hardware feature works.
