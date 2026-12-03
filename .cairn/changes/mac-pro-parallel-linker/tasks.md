## Mac Pro parallel linker

- [x] [serial] Measure native parallel linking against GNU ld. r[onix.britton-mac-pro.parallel-linker]
  - Four counterbalanced runs per arm linked a PIE against 44 LLVM archives (138,747,372 input bytes). The default GNU link took 711.570 ms; mold took 141.206, 97.909, 71.521 and 58.357 ms with one, two, four and eight threads. Two was the smallest passing parallel budget. All runs had the expected loader, dependencies and hardening; each linked program emitted the same AArch64 object digest.
- [x] [serial] Build the exact Mac-only generation and qualify the projected commands. r[onix.britton-mac-pro.parallel-linker]
  - The `wii65xlfgjnbp46xl04azzcn9bqpdgik` closure adds only `mold` and `ld.mold` to the command profile. All other command links, kernel, initrd, firmware, EFI hook, mounts, Nix settings, resource slices and management inputs match generation 36. `nixfmt` passed.
  - The exact staged projection reported mold 3.0.0. GCC selected GNU ld 2.46 by default and the projected wrapper only with `-fuse-ld=mold`. Four runs per arm measured 710.814 ms with GNU ld, 135.669 ms with one mold thread, and 98.824 ms with two. The loader, dependencies, TLS segment, PIE, non-executable stack, RELRO, immediate binding and generated object met the gates. Mold also set the `STATIC_TLS` dynamic flag; the binaries ran with the same loader.
- [ ] [serial] Switch through Clan from main; verify installed links and the retained recovery and management paths. r[onix.britton-mac-pro.parallel-linker]
