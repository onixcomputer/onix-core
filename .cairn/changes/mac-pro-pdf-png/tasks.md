## Mac Pro full-page PDF PNG output

- [x] [serial] Compare pixel fidelity, throughput and memory on the running Mac Pro. r[onix.britton-mac-pro.pdf-png]
  - Banded MuPDF changed the vector pixels; parallel stock PNG exceeded the memory cap, and the FFmpeg pipeline exceeded memory or size bounds. Two rowwise Netpbm workers with native zlib-ng matched all six reference pages. Two rotated medians were 11.078 → 7.411 s (vector) and 10.030 → 2.719 s (scan), with summed peak RSS at most 293.1 MiB. Vector PNGs grew by 6.1%; scan PNGs shrank by 20.6%.
- [x] [serial] Build and qualify the exact Mac-only launcher and unchanged boot and runtime inputs. r[onix.britton-mac-pro.pdf-png]
  - The `zd88j9qb` candidate adds only `/etc/mac-pro-pdf-png`. Kernel, initrd, boot hook, firmware, profile commands and all earlier `/etc` entries match generation 86. Targeted `nixfmt` and the shell application build checks passed.
  - Three exact rotations gave stock → candidate medians of 11.087 → 7.419 s (vector) and 10.026 → 2.707 s (scan), with summed sampled process peak at most 237.9 MiB. All six RGB digests, page numbers, dimensions and 600 dpi metadata matched; the new files carry an sRGB chunk. Absent/invalid input and a forced output failure returned no successful path and left no scratch directory.
- [x] [serial] Switch from main through Clan and verify installed rendering and the prior EFI payload. r[onix.britton-mac-pro.pdf-png]
  - `onix-deploy --backend clan` activated `10426fc17515` as generation 87 in EFI slot 2. Generation 86's profile and slot 1 payload, boot ID, rescue files, storage, management and prior preset readbacks matched. No new units failed.
  - Three live rotations gave median elapsed of 11.071 → 7.436 s (vector) and 10.038 → 2.710 s (scan). Sampled summed peak RSS was 229.4 and 237.8 MiB. The six page digests and both PNG totals matched staging, including page numbers, dimensions, resolution and sRGB signaling. Failure checks and transient cleanup passed.
