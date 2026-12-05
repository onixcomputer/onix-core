## Shape

`generationBench` is a `writeShellApplication` beside `storageHealth` in `machines/britton-mac-pro/configuration.nix`; it is installed through the same `environment.systemPackages` list. It requires root because the fixture and result directories live under `/var/lib/mac-pro-bench` and the VA-API decode opens the render node.

## Fixtures

Created once, on first run, from the generation's own `ffmpeg`:

| Fixture | Source | Why |
|---|---|---|
| `h264-main-1080p-300.mp4` | `testsrc2` 1080p30, 300 frames, libx264 main profile | a fixed H.264 stream whose software decode is comparable across generations |
| `vp9-1080p-300.webm` | `testsrc2` 1080p30, 300 frames, libvpx-vp9 at 3M | exercises the one VA-API profile the asahi driver exposes |
| `ballast.bin` | 512 MiB from `/dev/urandom` | stable input for the parallel SHA-256 bank |

The fixtures are not rebuilt when present, so their content stays constant even if a later generation ships a different encoder; the hash of the ballast is part of the measured output.

## Measurements

Each step is timed with `date +%s%N` and its exit code is captured:

- VP9 VA-API decode: `ffmpeg -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -i vp9-1080p.webm -f null -`.
- H.264 software decode: `ffmpeg -i h264-main-1080p.mp4 -f null -`.
- Parallel SHA-256 of `ballast.bin` through the installed `mac-pro-sha256sum` bank.

Wall-clock milliseconds and return codes are written as one JSON record to `/var/lib/mac-pro-bench/results/<UTC timestamp>.json` and echoed to stdout. The command exits non-zero if any step failed, but the record is written first so a failing generation still leaves evidence. Timing is wall clock only; it is a regression guard, not a scheduler benchmark.

## Limits

The bench does not replace the removed media suite: it covers one VA-API decode path, one software decode, and one hashing path. It deliberately has no timer and no boot dependency, so it cannot add load to an unattended generation switch.

## Fixture length

The first deploy used 90-frame (3 s) fixtures; repeated records showed the software H.264 decode at 119–163 ms, a spread too wide to gate a generation. The fixtures now run 300 frames (10 s) under new file names (`…-300`) so the longer inputs are created alongside the old ones and the measurement is dominated by decode work rather than startup.
## Timing noise

With 300-frame fixtures the single-run spreads were VP9 VA-API 975–989 ms (±1.4%) but software H.264 285–369 ms (±13%), because a roughly 0.3 s software decode still carries scheduling and frequency-ramp noise. Each decode step now runs three times and records the minimum successful wall time; any failing run keeps its return code in the record. The parallel SHA-256 stays a single run, which measured 240–243 ms across records.
## Software decode pinning

The software H.264 step now runs under `taskset` on the second Avalanche bank with `-threads 4`. Unpinned default threads measured 275–333 ms (±21%); four threads pinned to CPUs 16–23 measured 331/338/340 ms (±1.5%), and single-thread measured 1.037/1.047/1.038 s — stable but slower and less representative. The bank comes from the same `performanceBanks` list the host's slices use, so a kernel core renumbering moves both together.

## Switch trigger

The first path unit watched `/nix/var/nix/profiles/system` alone. The generation 188 switch replaced that symlink but the unit did not fire, because the change is a rename of a directory entry rather than a change to the resolved system path. The unit now watches the `/nix/var/nix/profiles` directory (where `system-N-link` entries are created) as well as the `system` symlink, so the bench records every switch.

## Why the VA-API step is kept despite slower wall time

On generation 189, the 300-frame VP9 fixture decoded in 0.42–0.98 s of wall time on four pinned threads in software (0.87–1.63 s user CPU), while the VA-API path took 0.96–0.97 s wall and only 0.50–0.53 s user CPU. The hardware path is not faster in wall time for this clip but halves or better the CPU cost, which is what lets the machine decode while other work runs. The VA-API measurement therefore guards a CPU-saving path, not a wall-time record.

## Comparing records

Each record now names its fixture set. After writing, the bench finds the newest earlier record with the same VP9 fixture (results are scanned newest-first) and prints `ms vs ms (delta%)` for each measurement. The comparison is informational; the exit code still depends only on the three return codes. The first implementation scanned alphabetically and compared against the oldest matching record; generation 191 selects the newest.

## Regression gate

`mac-pro-bench` accepts `--gate PERCENT`; the switch service runs it as `--gate 20`. After printing the deltas, the command compares each absolute delta with the limit using `awk` and exits non-zero when one exceeds it. Interactive runs stay ungated. A gate failure fails the switch unit and makes `switch-to-configuration` print the unit in its failed-units warning, but an end-to-end experiment showed that `onix-deploy` still reported `OK no new failed systemd units` and exited 0: its snapshot treats the post-switch failure as already present, so the gate is a signal (failed unit, switch warning, journal, and the next run's `PRE_FAILED` line), not a deploy blocker. Blocking would need an onix-deploy post-switch hook.
