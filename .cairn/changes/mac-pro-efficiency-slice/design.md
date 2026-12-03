## Placement

On the running J180d Asahi kernel, CPUs 0–3 and 12–15 report capacity 561. The other 16 report 1024. Set `AllowedCPUs=0-3 12-15` on a top-level systemd slice so forked workers inherit the same cpuset. No existing unit joins the slice, and unassigned jobs retain the default mask. Recheck CPU numbering when qualifying a kernel update.

Run deferrable work from a privileged shell with `systemd-run --scope --slice=macprobackground.slice -- <command>`. Use the default slice for throughput-sensitive work: the restriction can slow the background command and does not reserve or isolate the performance cores from other jobs. No energy savings are assumed.

## Qualification

Compare four counterbalanced pairs of foreground H.264 encodes with eight CPU-bound checksum workers. Change only the workers' CPU mask. Encode 240 frames of FFmpeg's synthetic 1080p60 input using `libx264`, `medium` and 16 encoder threads. Require bit-identical output and at least an 8% reduction in the loaded median. The fixture and the infinite checksum inputs need no disk writes; bound and stop the transient workers.

Confirm the exact generation keeps the kernel, initrd, profile commands, and management units. After the Clan switch, repeat the same paired workload using the installed slice, verify the effective mask inside the job, and check pinned SSH, the boot ID, and the previous ESP payload.
