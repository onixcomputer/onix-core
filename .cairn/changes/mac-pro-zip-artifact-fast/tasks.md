# Tasks

## 1. Ship the measured fast writer

- [x] [serial] Add the launcher, build it, and verify member validity, size and wall. r[onix.britton-mac-pro.zip-artifact-fast]
  - The `vw3k40b7` closure adds only `/etc/mac-pro-zip-artifact`; the opts file, stock pigz, profile, kernel, initrd, firmware and boot hook matched generation 157.
  - Five exact rotations with `-K -6 -p 2`: 512 MiB text 1606.9 → 786.0 ms (0.489×, +0.098%); mixed 2983.3 → 2100.6 ms (0.704×, +0.011%). One member each, same name, zipfile CRC and SHA-256 equal to the input.
- [ ] [serial] Deploy generation 158 through Clan and verify live plus rollback.

## Verification

- [x] Exact pair on both fixtures: member CRC/digest equal, size within 1.2%, wall at most 0.75x.
