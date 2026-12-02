## Mac Pro reviewer startup

- [x] [serial] Qualify CPU overlap on the physical GPU and prove that verification failures block import or load as appropriate. r[onix.britton-mac-pro.review-startup]
  - With four counterbalanced runs per arm, the exact source lowered median warm process-to-first-response from 5447.3 to 4454.2 ms (18.2%), with no material change in either request's first-token or response timing. All eight runs matched greedy IDs and miss/hit state and observed physical Vulkan dispatch.
  - Performance-core affinity and simpler parallel hashing missed the gain threshold. Synthetic checksum and file-set failures confirmed that an invalid vendor cannot import and an invalid checkpoint cannot load.
- [x] [serial] Pin and prebuild the exact Mac generation; compare the kernel, initrd and SSH policy. r[onix.britton-mac-pro.review-startup]
  - Only the `onixpkgs` lock node moved, to `3cbeeebfc6`. The AArch64 closure kept identical kernel and initrd paths and authorized keys. OpenSSH parsed the built configuration; only the review forced-command path changed. The package sandbox and launcher were identical after normalizing the Python source path.
- [ ] [serial] Deploy via Clan from main, repeat the startup comparison, and verify restricted SSH, management and boot recovery. r[onix.britton-mac-pro.review-startup]
