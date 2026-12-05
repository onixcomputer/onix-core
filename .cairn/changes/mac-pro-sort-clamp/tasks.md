## Manifest sort clamp

- [x] [serial] Probe the floor on a 1 GiB manifest. r[onix.britton-mac-pro.manifest-sort]
  - The first probe's fixture wrote literal backslash-zero bytes instead of NUL separators, so sort treated it as one record and the timing was discarded. The exact pair with a real NUL manifest, five rotations, gave plain 1342.8 ms / 1.581 s CPU versus clamped 1133.6 / 1.324 (0.844× wall, 0.838× CPU), digests identical. Clamp the preset.
- [x] [serial] Build the exact launcher and verify identity, gates and arguments. r[onix.britton-mac-pro.manifest-sort]
  - The `9l2mqq8n` closure changes only the sort link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 153. Targeted `nixfmt` passed.
  - Five exact rotations on a 1 GiB NUL manifest: installed 1342.8 ms / 1.581 s CPU vs clamped 1133.6 / 1.324 (0.844×), output digest identical (b77366d3b990bcca…).
- [x] [serial] Switch through Clan and repeat installed sort checks and rollback. r[onix.britton-mac-pro.manifest-sort]
  - `onix-deploy --backend clan` activated `327ca881e5df` as generation 154 in the first boot slot without a reboot or new failed units. Generation 153's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the sort link is the only changed readback.
  - The deploy ran from a shared clone at the change commit because trunk carries other agents' uncommitted edits; the clone's toplevel matched the qualified closure. Five live rotations gave 1131.9 ms / 1.324 s CPU, matching the staged clamped arm, with identical sorted output.
