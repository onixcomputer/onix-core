## Mac Pro foreground CPU placement

- [x] [serial] Compare default and Avalanche-only placement with identical H.264 output. r[onix.britton-mac-pro.performance-slice]
  - Before deployment, four pairs yielded idle medians of 1890.5 → 1048.5 ms and loaded medians of 1518.5 → 1055.5 ms. All sixteen encodes returned the same SHA-256; effective masks were verified in the encoding processes.
- [x] [serial] Build the exact AArch64 candidate and verify unchanged management, boot, and existing resource policies. r[onix.britton-mac-pro.performance-slice]
  - The `kmvns5z2csny8vq622qdc43dia1dflb1` closure preserves the kernel, initrd, firmware, system profile, pinned SSH and Tailscale units, NVMe read-ahead, and all existing slices. Targeted `nixfmt` passed and nothing automatically starts the new slice.
- [ ] [serial] Switch via Clan from main, verify inherited affinity and repeat the paired encode tests. r[onix.britton-mac-pro.performance-slice]
