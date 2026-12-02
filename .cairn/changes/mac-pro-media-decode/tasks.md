## Mac Pro media-engine offload

- [x] [serial] Qualify unprivileged VP9 hardware decode against software for both frame parity and CPU cost. r[onix.britton-mac-pro.media-decode]
  - `vainfo` found the Asahi driver and both Request API decoder devices with the existing groups and a transient allowlist. Explicit VA-API output was observed. All 90 1080p frames and all 120 4K frames matched the software NV12 SHA-256 hashes.

  | Path | Software fps | AVD fps | Software CPU ms/frame | AVD CPU ms/frame |
  | --- | ---: | ---: | ---: | ---: |
  | 1080p decode-only | 158.2 | 207.9 | 16.01 | 0.93 |
  | 4K decode-only | 95.3 | 59.3 | 43.58 | 1.21 |
  | 4K NV12 download | 92.8 | 59.6 | 45.90 | 9.84 |

- [x] [serial] Prebuild the exact Mac-only profile and compare boot and management inputs. r[onix.britton-mac-pro.media-decode]
  - The AArch64 profile resolves FFmpeg and `vainfo` to the same binaries used for qualification. Kernel, initrd, OpenSSH configuration, authorized keys, and the graphics-driver tmpfiles rule match the active generation. `nixfmt` and Cairn validation plus proposal, design, and tasks gates passed.
- [ ] [serial] Activate through Clan from main, repeat the live 4K gate and verify management and rollback. r[onix.britton-mac-pro.media-decode]
