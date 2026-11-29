## Why

Aspen3 is an ASUS ROG Flow Z13 GZ302EAC (Ryzen AI Max+ 395, Radeon 8060S, XDNA NPU). Its reused GV302X module forces unsupported deep sleep and aggressive PCIe power saving. Inherited graphics environment variables force validation and missing driver filenames despite successful native driver discovery. The configured Nix free-space policy targets 100–128 GiB free on a 175 GiB quota-limited dataset with 31 GiB available. The IR camera uses a fragile ordinal device name, and declared Bluetooth LE-audio roles lack their LC3/BlueZ prerequisites.

## What Changes

- Replace unrelated-model quirks with the same model-neutral AMD/laptop/SSD modules, explicitly retaining ASUS control, sensors, KVM, and the mic-mute key fix. Select the firmware-supported s2idle mode without forcing PCIe power-supersave.
- Restore native Vulkan/OpenCL/HSA discovery and make graphics validation opt-in, without removing drivers, 32-bit support, or optional NVIDIA eGPU support.
- Use the observed stable IR capture identity and systemd device tagging without changing authentication policy or biometric templates.
- Complete the existing LE-audio configuration with LC3 and narrowly selected BlueZ ISO support.
- Fit Nix automatic-GC watermarks to the local quota and expose firmware/sensor/storage diagnostic tools. Do not flash firmware automatically.
- Classify the detachable cover as internal for libinput palm rejection, grant the approved standard brightnessctl screen/LED permissions, and target Aspen3’s tablet panel from its brightness keys without changing other hosts’ current-output behavior.
- Verify each detected feature with distinct working, enumerated-only, physical-check-needed, absent-optional-device, and blocked-runtime states; never declare all features working from enumeration.

## Impact

- **Scope**: Aspen3 only: `machines/aspen3/configuration.nix` plus a host-selected brightness target in the existing Noctalia/Niri binding pipeline. Other hosts retain current-output brightness behavior. The existing AC-lid/idle policy, user-selected power profiles, custom fan curves, and application workloads remain unchanged.
- **Risks**: Bluetooth activation can interrupt connected devices; firmware flashing, suspend/reboot, biometric/image/audio tests, storage remount/reset, and eGPU hot-plug need explicit coordination. The external SSD already has USB protocol/UAS reset errors, so it must not be described as healthy merely because it is mounted.
- **Verification**: Read-only inventory, native graphics/media API queries, approved physical input/IR/audio checks, non-destructive SMART inspection, Nickel export, Nix parsing and runtime KDL validation were exercised. The genuine full Aspen3 flake configuration passed twelve focused hardware contract checks after its real Wasm dependency built. No complete system-generation build, deployment or reboot is claimed; remaining physical/runtime limits are retained in the design evidence.
