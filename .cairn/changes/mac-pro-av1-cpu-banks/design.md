## Operator use

```bash
(set -o noclobber; mac-pro-avd-run --cpu-bank --av1-preview -i "$input" \
  -vf "$filter" > preview.mkv)
```

Use the existing [AV1 preview input and filter contract](../mac-pro-av1-preview/design.md). For two jobs, use separate outputs and select the flag on both. Slot 0 gets CPUs 4–11 and slot 1 gets CPUs 16–23, as in [H.264 placement](../mac-pro-avd-cpu-banks/design.md). These masks constrain the job; they do not reserve CPUs. To use the shader cache, pass `--cpu-bank --shader-cache "$filter" --av1-preview` and omit `-vf`. AV1 without the flag and raw invocations retain their original placement.

## Qualification

Compare paired SDR VP9 and HDR10 HEVC previews with 120 frames each, holding the hardware decode, Honeykrisp filtering and SVT-AV1 preset constant. Screen unrestricted, shared-performance and disjoint placement. Require at least 15% lower median summed CPU time and no more than 5% slower median pair completion for the disjoint arm. Check both live CPU masks, identical AV1 video packet and decoded frame digests, and 1080p BT.709 output. Compare video payloads rather than Matroska container metadata. Stage the exact launcher, then repeat after the Clan switch in four rotated trials per arm. Check H.264 parity, shader-cache composition, invalid selectors and EFI recovery.
