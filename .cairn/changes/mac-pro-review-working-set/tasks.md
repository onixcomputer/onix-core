## Mac Pro reviewer working set

- [x] [serial] Compare physical GPU latency, greedy output parity, retained memory, and count and byte eviction. r[onix.britton-mac-pro.review-working-set]
  - In two runs per setting, returning to the medium and large references reduced median first-token time from 7521.9 to 547.0 ms and from 17784.7 to 628.9 ms. First visits stayed within 0.4%; the existing consecutive hit stayed within 1%. Candidate and uncached greedy IDs matched both real references and the synthetic eviction sequence, with physical Vulkan dispatch throughout.
  - The two retained histories used 1358954496 bytes combined, with peak active MLX memory below 5 GiB. Count eviction preserved the recently refreshed entry and dropped the older entry. A reduced 200 MiB test cap kept one eligible entry and forced a miss after switching back. Uncached mode retained zero bytes.
- [x] [serial] Pin and prebuild the verified package with unchanged management and boot inputs. r[onix.britton-mac-pro.review-working-set]
  - Only the `onixpkgs` lock node moved, to `551d704164`. The AArch64 candidate kept identical kernel, initrd and authorized-key paths and contents. OpenSSH parsed the built configuration, which differs only in the reviewer executable path. The reviewer launcher and sandbox differ only in the pinned Python source path. Cairn validation and the proposal, design and tasks gates passed.
- [ ] [serial] Switch from main via Clan, verify both built wrappers, and preserve the previous boot slot. r[onix.britton-mac-pro.review-working-set]
