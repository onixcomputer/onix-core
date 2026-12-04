## Mac Pro paired native speech transcription

- [x] [serial] Screen native CPU placement and select a mode with exact timed transcripts. r[onix.britton-mac-pro.whisper-cpu-banks]
  - The separate ext4 scan did not qualify. Gdu disagreed with GNU du and accepted an unreadable directory; dua omitted the root directory's blocks and used more CPU. No storage policies or commands change.
  - Four rotated tiny.en one-process / serial / unpinned / banked medians were 1.721 / 1.801 / 0.930 / 0.784 s, and base.en medians were 3.223 / 3.248 / 1.642 / 1.466 s. Both masks, native NEON and every timestamped transcript passed.
- [x] [serial] Build the exact Mac-only generation and qualify the installed option bytes, executable and preserved inputs. r[onix.britton-mac-pro.whisper-cpu-banks]
  - The `rvp6sfcn` closure adds only `/etc/mac-pro-whisper-cli` and `/etc/mac-pro-whisper-pair.opts`. The AArch64 Whisper 1.9.5 package signature, staged NAR, option bytes, system profile, kernel, initrd, boot hook, firmware and other `/etc` entries match the qualified inputs. Targeted `nixfmt` passed.
  - Four staged one-process / serial / unpinned / banked medians were 1.728 / 1.808 / 0.921 / 0.798 s for tiny.en and 3.170 / 3.309 / 1.642 / 1.446 s for base.en. Banked CPU was 3.665 and 6.300 s; summed process peak RSS was at most 425.44 and 707.31 MiB. All canonical timed transcript digests and masks matched screening. The public RAM fixtures were removed before activation.
- [ ] [serial] Activate through Clan and verify live transcription and the retained EFI payload. r[onix.britton-mac-pro.whisper-cpu-banks]
