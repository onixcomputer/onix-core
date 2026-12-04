## Mac Pro paired CPU inference

- [x] [serial] Compare isolated worker settings and qualify independent jobs with exact output parity. r[onix.britton-mac-pro.llama-cpu-banks]
  - Reducing workers on one job changed the Qwen greedy output. The fixed-24-worker placement preserved output but did not improve both models. Neither single-job candidate is deployed.
  - With identical 8/8 threads per job, four screened serial / concurrent / banked medians were 221.17 / 99.82 / 75.06 ms for TinyStories and 1.308 / 0.708 / 0.667 s for Qwen. All prompt and token counts and answer digests matched the serial control. Both banked arms passed CPU and RSS bounds.
- [x] [serial] Build and qualify the exact native executable and paired option file. r[onix.britton-mac-pro.llama-cpu-banks]
  - Four exact serial / unpinned / banked runs gave median pair times of 184.59 / 110.00 / 84.25 ms for TinyStories and 1.319 / 0.725 / 0.697 s for Qwen. Banked total CPU was 0.346 s (−27.0%) and 6.935 s (+3.9%), with summed RSS maxima of 179.77 and 1611.66 MiB. Both masks, prompt/decode counts and exact answer digests matched the measured contract.
  - The `v66snr9q` toplevel adds only `/etc/mac-pro-llama-completion` and `/etc/mac-pro-llama-cpu-pair.opts`. The pinned signed llama.cpp 0.9.0 binary and option bytes match. Kernel, initrd, boot hook, firmware, profile commands and existing entries match generation 79. Targeted formatting passed.
- [ ] [serial] Activate through Clan and verify installed inference and retained rollback. r[onix.britton-mac-pro.llama-cpu-banks]
