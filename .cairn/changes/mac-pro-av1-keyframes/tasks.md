## Mac Pro native AV1 keyframe indexing

- [x] [serial] Screen decoder settings on the M2 Ultra with exact frame and timestamp parity. r[onix.britton-mac-pro.av1-keyframes]
  - Changing dav1d frame delay for ordinary frame grabs did not qualify: smaller buffers often lengthened seeks, and no arm met both first-frame gates. Defaults stay unchanged.
  - For keyframe-only output on the same performance bank, four rotated medians were 1939 → 56 ms on SDR and 764 → 57.5 ms on 10-bit texture. Default decoder threading with keyframe selection was faster than the four-thread, delay-one candidate (106.5 and 89 ms). All eight keyframes and their PTS, durations and color tags matched the full-decode reference.
- [x] [serial] Build the exact Mac-only generation and qualify the projected options. r[onix.britton-mac-pro.av1-keyframes]
  - The `q4lvwl1d` closure adds only `/etc/ffmpeg-asahi/av1-keyframes.opts`. The option bytes, staged NAR hash, profile, kernel, initrd, boot hook, firmware and prior `/etc` entries matched. Targeted `nixfmt` passed.
  - Four staged medians (full decode and select → decoder-side select) were 1930.5 → 61 ms on SDR and 854 → 58 ms on 10-bit texture. Process CPU fell from 4.190 → 0.120 and 3.590 → 0.180 s. Peak RSS was 201.02 and 351.48 MiB, both below the baseline. All four keyframes per clip matched for pixels, PTS and durations at the input time base, format and color tags.
- [ ] [serial] Activate through Clan and repeat the installed keyframe and EFI checks. r[onix.britton-mac-pro.av1-keyframes]
