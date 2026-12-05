## Operator use

```bash
mac-pro-sha256sum --bank 1 weights/*.safetensors > SHA256SUMS
```

Files are validated, up to four are hashed at once on CPUs 4–11 by default, and NUL-ordered manifest lines are published in argument order after every worker succeeds. `--bank 1` selects CPUs 16–23. The optional `--` separator still works after the bank selector. Invalid banks, missing operands and unknown options exit 64. A hashing failure still emits no manifest lines.

## Qualification

Use four deterministic 256 MiB files. Compare the previous unpinned preset with the new default and `--bank 1` over six rotations. Require identical manifest bytes, at least 10% lower median elapsed, at least 10% lower median CPU, and a worst run at least 5% below the previous worst. Check that `--bank 2`, a bare `--bank`, and no files exit 64, and that `--` still separates operands. Repeat with the exact staged and installed preset and preserve the previous EFI slot through the gated Clan switch.
