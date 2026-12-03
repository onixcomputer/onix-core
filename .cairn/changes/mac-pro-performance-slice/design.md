## Placement

The running J180d topology reports capacity 1024 on CPUs 4–11 and 16–23 and 561 on the eight Blizzard cores. A top-level slice uses `AllowedCPUs` to keep opted-in processes and their descendants on the Avalanche cores. Requalify the mask on kernel or topology changes.

From a privileged shell, run `systemd-run --scope --slice=macproperformance.slice -- <command>`. The slice does not reserve those CPUs or adjust clocks. Leave jobs that benefit from all 24 cores unrestricted; the existing efficiency-core, bulk-I/O and video-decoder slices remain independent.

## Qualification

Compare four counterbalanced pairs each on an idle machine and with eight unpinned SHA-256 workers. Encode 240 frames of synthetic 1080p60 FFmpeg `testsrc2` to H.264 using libx264 medium with 16 threads. Compare FFmpeg's elapsed time only after verifying the effective masks and identical bitstream digests. The busy median must improve by at least 8%, and idle must not regress by more than 5%. No fixture data is written to the SSD.

Keep the same boot, firmware, package, and management inputs. Repeat the comparison using the installed slice, verify its operator scope, and compare the boot ID, prior EFI slot payload, recovery files, and pinned management.
