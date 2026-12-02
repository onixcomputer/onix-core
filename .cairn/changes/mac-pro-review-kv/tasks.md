## Mac Pro exact-prefix review

- [x] [serial] Compare GPU prefill widths and exact-prefix reuse on the pinned physical renderer. r[onix.britton-mac-pro.review-kv]
  - 128 and 256 tokens regressed cold TTFT by 26%–90%; 1024 and 2048 tokens hurt repeat latency. The wide cooperative tile flags made no material difference with the deployed driver. Keep 512-token prefill.
  - Counterbalanced stock/candidate trials on `docs/kiln-fleet.md` and `docs/dgx-machines.md` matched all greedy IDs, including uncached replay of the second question. Repeating an identical prompt reused all but its last token; short unrelated requests stayed cold. No matching GPU fault records.

  | Prompt | Cold TTFT stock → candidate (ms) | Repeat TTFT stock → candidate (ms) | Reused tokens stock → candidate | Repeat peak stock → candidate (GiB) |
  | --- | ---: | ---: | ---: | ---: |
  | 2976 tokens | 7433.9 → 7447.3 | 1340.7 → 528.7 | 2560 → 2961 | 3.50 → 2.59 |
  | 5958 tokens | 17769.3 → 17793.4 | 1556.2 → 680.6 | 5632 → 5944 | 3.86 → 3.03 |

- [x] [serial] Prebuild the Mac Pro closure with the qualified package and check the kernel, initrd and SSH policy. r[onix.britton-mac-pro.review-kv]
  - The only package delta is `onixpkgs` `2047170875`. The native AArch64 build kept identical kernel and initrd paths, root and reviewer authorized keys, and an identical sshd configuration except for the forced command's executable path.
- [ ] [serial] Switch from main via Clan and prove the live reviewer, management paths and previous boot slot. r[onix.britton-mac-pro.review-kv]
