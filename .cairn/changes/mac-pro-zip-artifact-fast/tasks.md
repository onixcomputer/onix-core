# Tasks

## 1. Ship the measured fast writer

- [x] [serial] Add the launcher, build it, and verify member validity, size and wall. r[onix.britton-mac-pro.zip-artifact-fast]
  - The `vw3k40b7` closure adds only `/etc/mac-pro-zip-artifact`; the opts file, stock pigz, profile, kernel, initrd, firmware and boot hook matched generation 157.
  - Five exact rotations with `-K -6 -p 2`: 512 MiB text 1606.9 → 786.0 ms (0.489×, +0.098%); mixed 2983.3 → 2100.6 ms (0.704×, +0.011%). One member each, same name, zipfile CRC and SHA-256 equal to the input.
- [x] [serial] Deploy generation 158 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `61af806b5ab7` as generation 158 in the first boot slot without a reboot or new failed units. Generation 157's profile and closure, kernel, initrd, firmware, boot hook, opts file and stock pigz matched; the zip launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Three live rotations: 1597 → 776 ms and 2991 → 2099 ms, both members valid with input-equal SHA-256 and sizes within 1.2%.

## Verification

- [x] Exact pair on both fixtures: member CRC/digest equal, size within 1.2%, wall at most 0.75x.
