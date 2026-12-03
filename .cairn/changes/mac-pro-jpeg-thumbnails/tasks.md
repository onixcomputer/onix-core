## Mac Pro JPEG thumbnails

- [x] [serial] Compare shrunk JPEG decode against full-resolution processing on both large fixtures. r[onix.britton-mac-pro.jpeg-thumbnails]
  - The initial libvips recipe reduced paired memory but missed the quality and elapsed objectives (landscape SSIM 0.942539; portrait latency increased). No libvips package is deployed.
  - In three rotated native FFmpeg trials per arm, full, half and quarter decode took 216.511, 167.401 and 132.295 ms for concurrent pairs. Summed peak RSS was 223.59, 112.80 and 88.70 MiB. Quarter decode retained SSIM 0.994946 / 0.999688 and both encoded sizes were within 1.1% of full decode.
- [x] [serial] Build the Mac-only generation and qualify the exact launcher and output contract. r[onix.britton-mac-pro.jpeg-thumbnails]
  - The `yl1xlh9r` generation adds only `mac-pro-jpeg-thumbnail` among profile commands and reuses the installed FFmpeg. Kernel, initrd, firmware, EFI hook, mounts, management, resource slices and tmpfiles rules matched generation 43. Targeted `nixfmt` and launcher build checks passed.
  - Four rotated trials per arm cut landscape and portrait elapsed time by 32.3% and 50.0%. The concurrent pair took 200.461 → 135.578 ms and used 223.13 → 86.04 MiB summed peak RSS. Outputs had the required dimensions, reproduced quarter-decode SSIM and size, and were deterministic. The unprivileged CLI handled a path with spaces and the no-upscale bound, and rejected missing and non-JPEG input without output.
- [ ] [serial] Switch through Clan from main and verify installed preview results and the retained EFI payload. r[onix.britton-mac-pro.jpeg-thumbnails]
