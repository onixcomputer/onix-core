## Operator use

For a native GCC link outside a Nix build sandbox, explicitly opt in without changing project-wide flags:

```sh
c++ -fuse-ld=mold -Wl,--thread-count=2 -o app main.o helpers.o
```

Use an existing Nix C/C++ toolchain; the Mac profile adds only the wrapped linker commands. The two-thread budget is the smallest tested parallel setting that passed the performance gates. For sandboxed builds, add the pinned linker as a declared build input rather than relying on the host profile.

## Qualification

Relink the same native PIE against the 44 pinned LLVM 21.1.8 archives for IR parsing and AArch64 code generation. Use the existing performance-core slice and bounded RAM workspace. Choose the smallest tested parallel setting at least 30% quicker than the default GNU link and 15% quicker than the same mold build with one thread, by median elapsed time. Retain the same ELF interpreter and dependencies, TLS segment, non-executable stack, RELRO and immediate binding. Execute each linked program and require identical generated object digests. Repeat with the exact installed profile, verifying the default linker and the prior boot slot.
