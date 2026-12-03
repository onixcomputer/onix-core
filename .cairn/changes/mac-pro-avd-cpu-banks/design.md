## Operator use

Run the following in two privileged shells with distinct inputs and outputs. Use the established SDR or HDR10 [filter recipes](../mac-pro-avd-allocation/design.md).

```bash
(set -o noclobber; mac-pro-avd-run --cpu-bank --h264-preview \
  -i "$input" -vf "$filter" > "$output")
```

Slot 0 uses CPUs 4–11; slot 1 uses CPUs 16–23. The transient service's cpuset limits its entire process tree. It does not reserve those CPUs from other workloads. The bank definitions are shared with the Mac Pro's existing performance slice and OpenBLAS launcher. The allocation locks and sandbox are unchanged.

For shader caching, use `--cpu-bank --shader-cache "$filter" --h264-preview -i "$input"` without an additional `-vf`. The flag also supports [AV1 previews](../mac-pro-av1-cpu-banks/design.md). Without it, the launcher retains its ordinary placement; raw invocations do not receive a CPU mask.

## Qualification

Compare unrestricted placement, a shared 16-P-core mask, and distinct eight-core banks with paired 120-frame 4K SDR VP9 and HDR10 HEVC inputs. Use both hardware decoders and Honeykrisp; verify the effective masks, byte-identical encoded outputs, decoded frame digests, and 1080p BT.709 metadata. Require at least 15% lower summed CPU time and no more than 5% slower pair completion than the unrestricted preset. Stage the exact launcher and run four rotated pairs per arm, then repeat after Clan deployment. Also verify the bank and cache options compose, invalid modes are rejected, and boot and management stay intact.
