## Mac Pro AVD shader cache

- [x] [serial] Screen native uncached, Mesa-only, and combined cache startup. r[onix.britton-mac-pro.avd-shader-cache]
  - Four rotated samples per warmed arm showed 531.761 → 416.901 ms to the first SDR frame and 530.729 → 437.450 ms to the first tone-mapped HDR frame with the combined cache. Each frame digest matched; the warmed runs did not log SPIR-V translation. Mesa-only caching did not pass both first-frame gates.
- [x] [serial] Build the exact Mac-only generation and stage both private caches and the unchanged output contracts. r[onix.britton-mac-pro.avd-shader-cache]
  - Compared the `2s1hk0ld` toplevel to generation 40: kernel, initrd, firmware, boot hook, management units and slices matched. Only the AVD launcher among profile commands changed; tmpfiles gained the two seven-day retention rules. `nixfmt` and the launcher build passed.
  - Both slots reused cached SPIR-V and kept distinct mode-0700 directories (~2.25 MiB each). Staged first-frame medians were 536.184 → 420.486 ms for SDR and 510.176 → 402.991 ms for HDR. Completion improved in both arms; raw frame digests, decoded H.264/AV1 preset digests, and BT.709 output metadata matched uncached output.
- [ ] [serial] Switch through Clan from main and verify warm startup, decoder isolation, and the retained recovery payload. r[onix.britton-mac-pro.avd-shader-cache]
