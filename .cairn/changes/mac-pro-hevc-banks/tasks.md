## Mac Pro paired HEVC CPU banks

- [x] [serial] Screen worker caps and independently verify two enforced CPU masks on generation 66. r[onix.britton-mac-pro.hevc-banks]
  - `taskset` alone did not hold x265's worker masks. Worker caps alone missed the CPU-time gate. With cgroup cpusets and eight workers/four frame threads, stock → tuned medians were 1754.2 → 1520.9 and 2097.4 → 1990.4 ms; process CPU was 27.303 → 19.844 and 34.132 → 25.465 s. All decoded pixels and encoded sizes matched. Four frame threads retained the stock setting and beat the three-frame alternative's elapsed time on both fixtures.
- [x] [serial] Build the Mac-only configuration and qualify the exact budget, slices and image output. r[onix.britton-mac-pro.hevc-banks]
  - The `x5czl2wf` closure adds only the budget asset and the two `.slice` units. Their `AllowedCPUs` values match the qualified `4-11` and `16-23` masks. The profile, encoder, pre-existing `/etc` inputs and units, kernel, initrd, firmware, command line and EFI hook match generation 66. Targeted `nixfmt` passed.
  - The built budget matched the staged bytes. Four rotated runs on each format gave 1754.1 → 1553.4 and 2132.3 → 2010.5 ms, with summed CPU time of 27.376 → 19.872 and 34.479 → 25.483 s, respectively. Both outputs matched stock's decoded samples, size, VUI, cadence and frame count. NEON dispatch and eight-worker/four-frame-thread settings were read back in both processes.
- [ ] [serial] Switch through Clan and verify installed bank enforcement, throughput and retained EFI recovery. r[onix.britton-mac-pro.hevc-banks]
