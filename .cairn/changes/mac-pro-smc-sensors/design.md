## Discovery module

`smc_dump` (source kept beside this change) walks the `macsmc` platform device, reads `key_count`, enumerates keys with `apple_smc_get_key_by_index`, and reads each key whose type is numeric (sp78, flt, fpe2, ioft, ui8/16/32, si16). It skips keys whose read returns ENOENT; the SMC returns status 4 (interpreted as -EINTR by callers) together with valid data, so that status is accepted and the buffer is printed.

## Matching the running kernel

An out-of-tree module loads only when `sizeof(struct module)` matches. The following were required:

1. The exact Nix kernel source (`/nix/store/2dlhiynx…-source`) and config (`/nix/store/pf084…-linux-config-7.3.7`), not the `asahi-7.3.7-1` tag tarball.
2. The repo's three kernel patches (DART, Broadcom PCI IDs, randstruct seed) applied to that tree.
3. `pahole` present when running `modules_prepare`: without it `PAHOLE_VERSION=0` drops `CONFIG_DEBUG_INFO_BTF_MODULES`, removing the BTF fields from `struct module` and producing a 64-byte section-size mismatch at load (stock modules carry 0x500, the module built without BTF carried 0x4c0).
4. `RUST_LIB_SRC` set to a `rust-src` path and libelf/zlib headers on `CPATH` for `resolve_btfids`.

## Observed keys

`key_count=2536`. Fans and temperatures are of type `flt` (little-endian IEEE 754):

| Key | Value |
|---|---|
| `F0Ac` | 501.5 (actual fan 0 RPM) |
| `F0Mn` | 500.0 |
| `F0Mx` | 1800.0 |
| `F0Tg` | 500.0 (target) |
| `F1Ac`/`F1Mn`/`F1Mx`/`F1Tg` | present |
| `F0Md`, `F0ID`, `F0St` | absent or permission error |
| `TCMb`/`TCMz` | 30.9 / 43.3 °C |
| `TH0p`/`TH1p` | 23.0 / 23.0 °C |
| `TBHp`/`TBUp`/`TBVp` | 26.0 / 25.0 / 24.3 °C |

Fan keys are unambiguous (actual/min/max/target); temperature labels are not yet mapped to physical locations, so the DT map will start with fans only.

## Next step

Add `fan-F0Ac`/`fan-F1Ac` nodes (with min/max/target keys) to the J180d `&smc_hwmon` node, rebuild the kernel, deploy, and verify `hwmon` exposes both fan speeds. Temperature nodes follow once labels are established.

## Fan nodes

`patches/j180d-smc-fan-sensors.patch` appends the two fan nodes to `&smc_hwmon` in `t6022-j180d.dts`. The patch was generated against the tree with the DART and Broadcom patches already applied (the Broadcom patch also touches this file), so it applies last in `kernelPatches`. The DTB builds and decodes with both `fan-F0Ac` and `fan-F1Ac` nodes; the driver requires only `apple,key-id`, and the min/max/target keys make the limits visible without enabling `fan_control`.
