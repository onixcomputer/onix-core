## Context

Measured on generation 141 with the launcher's own shapes, three rotations per arm, `uclampset -m 1024 --` wrapping the same banked ffmpeg command:

| source | without clamp | with floor 1024 |
|---|---|---|
| 1080p8, 60 frames, pool shape | 0.768 s / 5.31 s CPU | 0.649 / 4.43 |
| 1440p8, 60 frames, eight threads | 1.084 / 11.47 | 0.686 / 8.57 |

Output sizes were identical (1005009 and 1643080 bytes). The floor is the same 1024 the burst wrapper adopted in generation 141.

## Decision

Wrap both x265 launchers' execs in `uclampset -m 1024 --` inside the bank pin. The clamp raises the frequency floor for the render's lifetime; the measured CPU time falls, so it is not wasted energy.

## Gates

- Byte sizes and source PSNR identical to the unclamped launchers (matroska segment UIDs differ by mux).
- 1080p wall ≤0.90×, 1440p wall ≤0.70×, CPU ≤0.90×, both single renders.
- Paired 1080p renders ≤0.90× the unclamped pair with per-file size and PSNR identical.
- Bank selection, depth flags and validation keep their behavior.

## Risks

The floor keeps performance cores at high frequency for the render; callers wanting a cooler machine can use `mac-pro-background`-style placement instead.
