## Operator use

```bash
(set -o noclobber; mac-pro-zstd pack < bundle.tar > bundle.tar.zst)
(set -o noclobber; mac-pro-zstd restore < bundle.tar.zst > restored.tar)
```

`pack` uses eight level-3 compression workers and emits independent Zstandard frames with pzstd's skippable frame metadata. `restore` uses four workers and does not extract tar members or modify an input file. Stock `zstd` reads the output. Ordinary Zstandard streams still restore, but a single ordinary frame cannot gain parallel decoding. When using a shell pipeline, enable `pipefail`; a failed stream can leave an incomplete output file. Neither `zstd` nor `pzstd` changes.

## Qualification

Use two deterministic tarballs containing the pinned kernel and OS binaries, and the deployed Asahi FFmpeg libraries. Compare solo OS and concurrent OS+media operations from private RAM scratch. Rotate four runs per arm for stock level-3 Zstandard (`-T4` on pack), the exact eight-pack/four-restore launcher, and pzstd's host-wide 24-worker budget. Require byte-exact restoration with both decoders, rejection of a truncated stream, no more than 2% larger archives, pack medians within 10% of stock, and restore medians at least 1.8× faster than stock for both workloads. The four-worker arm must retain at least half of 24-worker restore throughput while reducing solo and summed paired peak RSS by at least 20%. Compare the exact candidate's boot and host configuration before switching through Clan; repeat the workload and recovery checks after activation.
