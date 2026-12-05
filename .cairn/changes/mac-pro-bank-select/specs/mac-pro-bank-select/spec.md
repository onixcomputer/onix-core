## MODIFIED Requirements

### Requirement: Banked fast H.264 render

r[onix.britton-mac-pro.x264] The Mac Pro MUST expose an opt-in launcher that renders the first video stream to H.264 `veryfast` CRF 23 8-bit 4:2:0 Matroska on a selectable performance bank, defaulting to CPUs 4–11, with CPUs 16–23 available through `--bank 1`. It MUST meet the measured bounds, keep decoded quality within the qualified floor, refuse an existing output, and leave stock FFmpeg unchanged.

### Requirement: Banked HEVC Main render

r[onix.britton-mac-pro.x265] The Mac Pro MUST expose an opt-in launcher that reads the first video stream's height and renders it to HEVC Main 8-bit `fast` CRF 24 4:2:0 Matroska on a selectable performance bank, defaulting to CPUs 4–11, with CPUs 16–23 available through `--bank 1`. Sources below 2160 lines MUST use a four-frame-thread pool and sources at or above 2160 lines MUST use eight frame threads. It MUST keep source-referenced quality and size within the qualified bounds, refuse unreadable input or missing height metadata, refuse an existing output, and leave stock FFmpeg and the paired HEVC slices unchanged.

### Requirement: Banked SVT-AV1 render

r[onix.britton-mac-pro.av1] The Mac Pro MUST expose an opt-in launcher that renders the first video stream with SVT-AV1 preset 6 CRF 30 Main 8-bit Matroska on a selectable performance bank, defaulting to CPUs 4–11, with CPUs 16–23 available through `--bank 1`. It MUST match stock output size and source-referenced quality, meet the measured bounds, refuse an existing output, and leave stock FFmpeg and the AV1 preview preset unchanged.

### Requirement: Banked lossless AVIF encode

r[onix.britton-mac-pro.avif] The Mac Pro MUST expose an opt-in launcher that encodes the qualified lossless AVIF settings with eight aom jobs on a selectable performance bank, defaulting to CPUs 4–11, with CPUs 16–23 available through `--bank 1`. It MUST produce bytes identical to the installed preset, meet the measured bounds, and leave the existing preset and encoder link unchanged.
