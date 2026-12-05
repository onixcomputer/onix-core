## Mac Pro native AVIF-to-PNG restore

- [x] [serial] Compare job and PNG compression budgets and select the exact-pixel path. r[onix.britton-mac-pro.avif-png]
  - Four rotated trials gave stock / stock on 4–11 / four jobs at level 3 wall medians of 1799.7 / 1753.8 / 872.4 ms at 2160p and 160.8 / 122.3 / 96.0 ms at 1440p. Stock → tuned median CPU was 2715 → 1785 and 225 → 150 ms. Peak tuned RSS was 108.1 and 36.1 MiB.
  - Level 3 added 171,199 and 87,719 bytes, less than level 1. Four jobs were within 5% of eight on both fixtures and faster than two. All RGBA samples and non-IDAT chunks matched their references.
- [x] [serial] Build and qualify the exact staged decoder and option file. r[onix.britton-mac-pro.avif-png]
  - The `70k7ldi1` closure adds only `/etc/mac-pro-avifdec` and `/etc/mac-pro-avif-png.opts`. The decoder hash matched the native binary already on the host. Existing `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 102. Targeted `nixfmt` passed.
  - Nine exact rotations gave stock → preset medians of 1789.0 → 873.9 ms and 157.5 → 102.3 ms. Peak tuned RSS was 108.1 and 36.9 MiB. The exact PNG hashes, all RGBA samples and non-IDAT chunks matched the qualified references. Leading-dash and whitespace paths worked, and a truncated input was rejected without an output file.
- [x] [serial] Switch via Clan and verify the installed decode and prior EFI slot. r[onix.britton-mac-pro.avif-png]
  - `onix-deploy --backend clan` activated `6e256a8f26fb` as generation 103 in EFI slot 2 without reboot or new failed units. Generation 102's profile and slot 1 payload, rescue files, management, storage and previous tools matched.
  - Nine live rotations per arm measured stock → tuned elapsed medians of 1786.4 → 874.5 ms and 153.6 → 97.8 ms. Median CPU was 2710 → 1780 and 220 → 150 ms. Peak tuned RSS was 108.9 and 36.1 MiB. Both file sizes, PNG hashes, original RGBA bytes, stock metadata chunks and path and truncation checks matched staging. Transient state was removed.
