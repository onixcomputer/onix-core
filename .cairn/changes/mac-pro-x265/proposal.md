## Why

Stock libx265 sizes its pool from every logical CPU, and a 1080p HEVC encode can spend 2.8 s and 26 s of CPU. Eight frame threads on one performance bank cut that to 1.7 s and 18 s while keeping memory near the stock envelope. The existing paired HEVC bank preset needs root and systemd slices; this user-space launcher complements it.

## Scope

Add one opt-in Mac-only launcher for an 8-bit Main HEVC render. Keep stock FFmpeg, the paired HEVC bank slices, the x264 launcher, CPU policy and boot unchanged.
