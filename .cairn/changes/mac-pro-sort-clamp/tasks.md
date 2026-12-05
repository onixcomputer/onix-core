## Manifest sort clamp

- [x] [serial] Probe the floor on a 1 GiB manifest. r[onix.britton-mac-pro.manifest-sort]
  - The first probe's fixture wrote literal backslash-zero bytes instead of NUL separators, so sort treated it as one record and the timing was discarded. The exact pair with a real NUL manifest, five rotations, gave plain 1342.8 ms / 1.581 s CPU versus clamped 1133.6 / 1.324 (0.844× wall, 0.838× CPU), digests identical. Clamp the preset.
- [x] [serial] Build the exact launcher and verify identity, gates and arguments. r[onix.britton-mac-pro.manifest-sort]
  - The `9l2mqq8n` closure changes only the sort link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 153. Targeted `nixfmt` passed.
  - Five exact rotations on a 1 GiB NUL manifest: installed 1342.8 ms / 1.581 s CPU vs clamped 1133.6 / 1.324 (0.844×), output digest identical (b77366d3b990bcca…).
- [ ] [serial] Switch through Clan and repeat installed sort checks and rollback. r[onix.britton-mac-pro.manifest-sort]
