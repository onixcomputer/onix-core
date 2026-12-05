## Mac Pro low-memory manifest sort

- [x] [serial] Compare native worker and memory budgets and select a bounded sorter. r[onix.britton-mac-pro.manifest-sort]
  - Four rotated runs on 181,404,152 and 281,020,132-byte manifests. Stock / stock on 4–11 / two workers with 128 MiB elapsed medians were 323.6 / 279.3 / 344.0 ms and 888.3 / 861.9 / 780.2 ms. Median CPU was 710 → 460 and 1935 → 1040 ms; peak RSS was 337.1 → 132.0 and 816.3 → 132.0 MiB. Four pinned workers at the same budget also passed but used more CPU. All byte manifests matched; select two.
- [x] [serial] Build and qualify the exact staged sorter and edge inputs. r[onix.britton-mac-pro.manifest-sort]
  - The `3xh72yjg` closure adds only the launcher link with the same native GNU sort binary. Existing profile, `/etc`, kernel, initrd, firmware and boot hook matched generation 101. Targeted `nixfmt` and ShellCheck passed.
  - Nine staged rotations gave stock / stock on 4–11 / exact elapsed medians of 324.6 / 261.5 / 346.7 ms and 873.3 / 864.5 / 790.7 ms. Peak tuned RSS was 132.0 MiB on both. Both full byte manifests, independent edge ordering, stdin, multiple inputs, leading dashes and missing-file failure passed; temporary sort runs were removed.
- [x] [serial] Switch through Clan and repeat the installed workload and EFI rollback checks. r[onix.britton-mac-pro.manifest-sort]
  - `onix-deploy --backend clan` activated `0a6d36ece6fd` as generation 102 in EFI slot 1. No reboot or new failed units. Generation 101's profile and slot 2 payload, rescue files, kernel, management and storage matched.
  - Nine live rotations gave stock / stock on 4–11 / tuned elapsed medians of 323.7 / 275.6 / 349.3 ms and 899.4 / 858.5 / 777.2 ms. Median CPU was 700 → 450 and 1930 → 1040 ms; peak RSS was 337.1 → 132.0 and 816.3 → 132.0 MiB. Exact ordering and edge cases matched staging, and all private scratch and temporary runs were removed.
