## JXL clamps

- [x] [serial] Probe the floor on pack, restore and pair. r[onix.britton-mac-pro.jxl-clamp]
  - Pack 0.3 → 0.2 ms (0.729×), CPU 0.963 → 0.500. Restore 0.2 → 0.1 (0.661×). Pair 0.3 → 0.2 (0.737×). Outputs identical.
- [x] [serial] Build the exact launchers and verify bytes, gates and rejections. r[onix.britton-mac-pro.jxl-clamp]
  - The `l7ii144v` closure changes only the two JXL links; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 151. Targeted `nixfmt` and the ShellCheck builds passed.
  - Five pack rotations: installed 251.2 ms / 0.57 s CPU vs clamped 224.3 / 0.46 (0.893×), archive digest identical. Five restore rotations: 165.9 / 0.53 vs 120.5 / 0.35 (0.726×), exact reconstruction. Three pair rotations: 280.0 / 1.28 vs 231.7 / 0.95 (0.827×), outputs identical.
- [x] [serial] Switch through Clan and repeat installed JXL checks and rollback. r[onix.britton-mac-pro.jxl-clamp]
  - `onix-deploy --backend clan` activated `6e2193ed1ab4` as generation 152 in the second boot slot without a reboot or new failed units. Generation 151's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the two JXL links are the only changed readbacks.
  - The deploy ran from a shared clone checked out at this change's commit, because trunk's worktree carries other agents' uncommitted edits; the clone's toplevel matched the qualified closure exactly. Live arms both show the clamped shape: pack 226.5 ms, restore 122.5, pair 232.9, matching the staged arms and with identical bytes.
