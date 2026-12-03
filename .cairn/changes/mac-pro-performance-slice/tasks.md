## Mac Pro foreground CPU placement

- [x] [serial] Compare default and Avalanche-only placement with identical H.264 output. r[onix.britton-mac-pro.performance-slice]
  - Before deployment, four pairs yielded idle medians of 1890.5 → 1048.5 ms and loaded medians of 1518.5 → 1055.5 ms. All sixteen encodes returned the same SHA-256; effective masks were verified in the encoding processes.
- [x] [serial] Build the exact AArch64 candidate and verify unchanged management, boot, and existing resource policies. r[onix.britton-mac-pro.performance-slice]
  - The `kmvns5z2csny8vq622qdc43dia1dflb1` closure preserves the kernel, initrd, firmware, system profile, pinned SSH and Tailscale units, NVMe read-ahead, and all existing slices. Targeted `nixfmt` passed and nothing automatically starts the new slice.
- [x] [serial] Switch via Clan from main, verify inherited affinity and repeat the paired encode tests. r[onix.britton-mac-pro.performance-slice]
  - `onix-deploy --backend clan` activated generation 24 from `197a9247c7` in EFI slot 1. Canonical Cairn validation and all three gates passed. Strict pinned SSH, the boot ID, both management routes, the previous slot 2 payload, and recovery files matched. The CPU governors, storage health and NVMe queue settings were unchanged; no new systemd units failed.
  - The documented scope and the encoders in the installed slice reported `4-11,16-23`; the controls kept `0-23`. Four live pairs each yielded 1772 → 1038.5 ms idle (41.4% less) and 1397 → 1073 ms with eight checksum workers (23.2% less). All sixteen encodes reproduced the predeploy SHA-256. The transient workloads stopped.
