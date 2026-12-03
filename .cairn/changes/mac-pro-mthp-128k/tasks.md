## Mac Pro 128 KiB anonymous folios

- [x] [serial] Compare real fault granularity and memory cost before selecting a policy. r[onix.britton-mac-pro.mthp-128k]
  - Three rotated 256 MiB trials delivered 15.163 → 6.953 → 5.625 ms dense first touch for base pages, 128 KiB, and 2 MiB respectively. Including eight warm passes, medians were 36.381, 28.892, and 26.352 ms. Dense minor faults were 16,384, 2,048 and 128. Counters proved the intended folio sizes, unhinted allocations used base pages, and digests matched.
  - Sparse hinted RSS rose from 2 to 16 MiB at 128 KiB and 256 MiB at 2 MiB. Select 128 KiB only on request, not as a boot policy. The temporary test restored both settings to `never`.
- [x] [serial] Build and qualify the exact start/stop scripts, sandbox and workload. r[onix.britton-mac-pro.mthp-128k]
  - The `dl4myck5` closure adds the opt-in unit. The profile, preview presets, kernel, initrd, firmware, EFI hook, mounts, resource policies and management inputs matched generation 53. Targeted `nixfmt` and the system build passed.
  - Running the built unit from a transient runtime link proved start, stop, and readback. A deliberately changed 128 KiB setting survived stop and was rejected on the next start; the test then restored the baseline and removed the staged link. Four paired runs gave 17.166 → 6.568 ms dense first touch and 39.678 → 28.454 ms including warm passes. Minor faults fell from 16,384 to 2,048. Dense RSS and digests matched; unhinted mappings stayed on base pages and sparse RSS was 2 → 16 MiB.
- [ ] [serial] Activate through Clan from main and verify the installed unit, off state, and EFI rollback. r[onix.britton-mac-pro.mthp-128k]
