## SHA default jobs

- [x] [serial] Probe job counts under the clamp. r[onix.britton-mac-pro.sha256-batch]
  - 32 × 32 MiB, four rotations: 4 jobs 0.1 ms / 0.511 s CPU; 6 0.1; 8 0.1 / 0.509. Manifests identical. Make eight the default.
- [x] [serial] Build the exact launcher and verify identity, gates and rejections. r[onix.britton-mac-pro.sha256-batch]
  - The `jz87yhqs` closure changes only the `mac-pro-sha256sum` link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 150. Targeted `nixfmt` passed.
  - Five exact rotations on 32 × 32 MiB: installed (four jobs) 136.9 ms / 0.513 s CPU; new default 73.3 / 0.508 (0.535× wall, 0.992× CPU); `--jobs 4` 137.5 (1.004×). All digests identical.
- [x] [serial] Switch through Clan and repeat installed defaults and rollback. r[onix.britton-mac-pro.sha256-batch]
  - `onix-deploy --backend clan` activated `6d8b2e86d422` as generation 151 in the second boot slot without a reboot or new failed units. Generation 150's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the profile `mac-pro-sha256sum` link is the only changed readback.
  - Because trunk's worktree carried another agent's uncommitted configuration edits and trunk main had advanced to an unrelated flake pin, the deploy ran from a shared clone checked out at this change's commit; the clone's toplevel matched the qualified closure exactly. Live default runs 72.9 ms / 0.508 s CPU, the explicit `--jobs 4` control 137.4 / 0.512; manifests identical.
