## Operator use

```bash
/etc/mac-pro-squashfs-restore ./package.squashfs ./restored-package
```

Use a trusted image and a new destination in a directory you control. Run without elevated privileges for ordinary package and artifact restores. The launcher pins native `unsquashfs` to Avalanche CPUs 4–11, uses four decompression workers and a 64 MiB cache budget (not a process memory limit), and returns nonzero on any extraction error. A failure during extraction can leave partial output; use the destination only after a zero exit. Stock `unsquashfs` remains available for other policies.

## Qualification

Measure unprivileged warm-cache extraction into private RAM: a Zstandard 128 KiB-block image with 12,389 small-tree entries and a 1 MiB-block image with eight large mixed-entropy payloads and a sparse file. Rotate stock and one, two, four and eight 64 MiB workers; include stock, four and eight workers on CPUs 4–11 to isolate affinity. Compare original and extracted path, type, contents, hardlink groups, symlink targets, mode, mtime, user xattrs and sparse output. Require peak extractor RSS at most 96 MiB, worst elapsed within 20% of stock worst, and either at least 18% lower median elapsed with at most 10% more CPU, or at least 28% lower process CPU with no more than 7% higher median elapsed. Use the smallest measured passing preset.

Repeat with the exact staged and installed commands. Require at least 45% lower peak RSS than stock on the same bank, so the buffer savings are not conflated with affinity. Exercise missing and truncated input, existing directories and symlinks, and leading-dash and whitespace paths. Activation must preserve the prior EFI slot, boot identity and management.
