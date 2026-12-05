## MODIFIED Requirements

### Requirement: Banked fast H.264 render

r[onix.britton-mac-pro.x264] The Mac Pro MUST expose an opt-in launcher that renders the first video stream to H.264 `veryfast` CRF 23 8-bit 4:2:0 Matroska on both performance clusters by default, with CPUs 4-11 and 16-23 available through `--bank 0|1` and both clusters explicit through `--bank wide`. It MUST keep decoded quality within the qualified floor, refuse an existing output, and leave stock FFmpeg unchanged.

### Requirement: Banked SVT-AV1 render

r[onix.britton-mac-pro.av1] The Mac Pro MUST expose an opt-in launcher that renders the first video stream with SVT-AV1 preset 6 CRF 30 Main 8-bit Matroska on both performance clusters with `lp=8:pin=1` by default, with CPUs 4-11 and 16-23 available through `--bank 0|1` keeping `lp=4:pin=1`. It MUST match the banked output size and decoded frames, meet the measured bounds, refuse an existing output, and leave stock FFmpeg and the AV1 preview preset unchanged.

### Requirement: Banked lossless AVIF encode

r[onix.britton-mac-pro.avif] The Mac Pro MUST expose an opt-in launcher that encodes the qualified lossless AVIF settings with sixteen aom jobs on both performance clusters by default, with CPUs 4-11 and 16-23 available through `--bank 0|1` at eight jobs. It MUST produce bytes identical across the banked and wide modes, meet the measured bounds, and leave the existing presets and encoder link unchanged.

### Requirement: Banked JPEG XL

r[onix.britton-mac-pro.jpeg-xl] The Mac Pro MUST expose an opt-in pack and restore pair that turns a readable JPEG into a lossless JPEG XL archive on a selectable performance CPU set, with pack defaulting to both clusters and sixteen threads when no selector is given, CPUs 4-11 or 16-23 through an explicit `0|1` at eight threads, and restore reconstructing the original JPEG with sixteen decode threads. It MUST refuse unknown selectors, missing or non-JPEG inputs, and archives without reconstructible JPEG bytes, and leave stock `cjxl` and `djxl` unchanged.
