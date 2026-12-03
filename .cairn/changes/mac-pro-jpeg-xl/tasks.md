## Mac Pro JPEG XL banks

- [x] [serial] Select a measured bank and worker count on the live Mac Pro. r[onix.britton-mac-pro.jpeg-xl]
  - Optional SHA-3 ARM unroll choices did not improve the installed SHA-3 hasher on the Mac; no digest defaults changed. Unpinned two-, four-, and eight-worker JPEG XL transcodes did not meet the paired auto-latency gate.
  - Four rotated banked trials gave paired one worker → auto → banked eight medians of 704.5 → 345.2 → 338.7 ms and auto → banked CPU time of 2.781 → 1.289 s. Four banked workers were slower; lower encoder effort did not improve paired time. Both fixture JPEGs reconstructed exactly and encoded sizes matched across arms.
- [x] [serial] Build and qualify the exact pack and restore command and compare host inputs. r[onix.britton-mac-pro.jpeg-xl]
  - The `02mbgp31` generation adds only `mac-pro-jpeg-xl` among profile commands. Targeted `nixfmt` passed; kernel, initrd, firmware, EFI hook, mounts, management, Nix, and checked resource and GPU inputs matched generation 62.
  - The digest-matched launcher passed four rotations. Paired one worker → auto → banked medians were 674.6 → 350.9 → 365.2 ms; process CPU time went from 2.726 s on auto to 1.326 s banked. Both original JPEG digests matched; sizes matched auto. Invalid selectors, a leading-dash filename with a space, missing and non-JPEG inputs, truncation, and a valid JXL without reconstructible JPEG bytes passed.
- [ ] [serial] Activate through Clan and verify installed performance, reconstruction and retained recovery. r[onix.britton-mac-pro.jpeg-xl]
