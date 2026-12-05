## Mac Pro background runner

- [x] [serial] Measure foreground interference with unpinned and efficiency-pinned background work. r[onix.britton-mac-pro.background]
  - Three rotated probe runs: solo banked render 0.596 s; beside an unpinned 4K encode 0.655 s (+9.9%); beside the same encode pinned to CPUs 0–3 and 12–15 with uclampset minimum 0, 0.599 s (+0.6%). The pinned background encode took 1.189 s versus 0.610 s unpinned and 1.170 s alone on the cluster.
  - The interference is small but consistent, and the isolation cost appears only in the background job. Select the efficiency-cluster runner.
- [x] [serial] Build the exact Mac-only runner and verify isolation and exit semantics. r[onix.britton-mac-pro.background]
  - The `p6fm34iv` closure adds only `/etc/mac-pro-background`. Existing `/etc`, profile, kernel, initrd, firmware and boot hook matched generation 109. Targeted `nixfmt` passed.
  - Six exact rotations: banked render alone 598.5 ms; beside an unpinned background encode 642.4 ms (+7.3%); beside the runner 602.6 ms (+0.7%). The background encode took 1.221 s under the runner versus 1.181 s alone on the cluster (+3.3%). No-argument usage exited 64, `false` returned 1, `exit 7` returned 7, and a child reported affinity 0-3,12-15.
- [x] [serial] Switch through Clan and repeat installed isolation and rollback checks. r[onix.britton-mac-pro.background]
  - `onix-deploy --backend clan` activated `57020958bdab` as generation 110 in EFI slot 1 without a reboot or new failed units. Generation 109's profile and slot 2 payload, rescue files, management, storage and previous presets matched.
  - Six live rotations: banked render alone 603.7 ms; beside an unpinned background encode 642.3 ms (+6.4%); beside the installed runner 608.8 ms (+0.8%). The background encode took 1.199 s under the runner versus 1.189 s alone on the cluster. Contract checks passed and temporary fixtures were removed.
