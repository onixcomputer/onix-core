## Burst floor

- [x] [serial] Probe floors on a heavier short burst with reversed ordering. r[onix.britton-mac-pro.burst-boost]
  - Floors none/0/512/768/1024 gave 0.9 / 0.9 / 0.7 / 0.5 / 0.4 ms wall and 2.92 / 2.77 / 2.43 / 1.74 / 1.47 s CPU, with the 1024 arm repeated at 0.4 ms. Raise the floor to 1024.
- [x] [serial] Build the exact launcher and verify wall, CPU, exit status and rejection gates. r[onix.britton-mac-pro.burst-boost]
  - The `8ds6y1jl` closure changes only the `mac-pro-burst-run` profile link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 140. Targeted `nixfmt` passed.
  - Four exact rotations with alternating order: installed (768) 487.8 ms / 1.69 s CPU vs new (1024) 431.0 / 1.47 (0.884× wall, 0.871× CPU), RSS unchanged near 154 MiB. `false` returned 1, `sh -c 'exit 42'` returned 42, and no operands returned 64.
- [x] [serial] Switch through Clan and repeat installed burst checks and rollback. r[onix.britton-mac-pro.burst-boost]
  - `onix-deploy --backend clan` activated `1a14b81f5265` as generation 141 in the second boot slot without a reboot or new failed units. Generation 140's profile and closure, the rescue and management assets, and both slot payloads matched; this link-only change leaves the kernel and initrd byte-identical, and the profile `mac-pro-burst-run` link is the only changed readback.
  - After activation the installed link is the new launcher, so the live arms both show the 1024 shape: four alternating rotations gave 426.8 / 429.7 ms, matching the staged 1024 arm (431.0 ms) and below the staged 768 arm (487.8 ms). Exit-status checks (1, 42, 64) matched staging and the fixture was removed.
