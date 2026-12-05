## Operator use

```bash
/etc/mac-pro-bulk-grep 'asset-index:ready' ./export/*.trace > matches.nul
```

Pass a nonempty literal with no newline and one or more readable, stable regular files. The launcher does not walk directories or read stdin; spell a file named `-` as `./-`. It returns NUL-delimited matching pathnames in unspecified order, status 0 for matches, 1 for no matches, and a nonzero error other than 1 on failure. It uses byte search, includes files with embedded NUL or non-UTF-8 bytes, and does not transcode BOM-marked inputs.

Three ripgrep workers use memory mapping on CPUs 4–11. Do not use it on growing, replaced or truncated inputs. Matches are held in a private temporary file until the search succeeds; ordinary temporary-file settings apply. Use stock grep for other workflows. The tested speedups concern warm inputs, not cold disks or many tiny files.

## Qualification

Compare GNU `grep -aFlZ`, the same pinned to CPUs 4–11, and the signed AArch64 ripgrep variants at one, two, four and eight workers. Compare two, three and four workers with the actual validation and staged output, with both automatic I/O and explicit mapping. Use 96 CRLF traces totaling 336 MiB and 48 binary-like assets totaling 360 MiB, with early and late matches, unusual pathnames and byte-order-sensitive data. Require independently expected path manifests, at least 25% lower median elapsed than unpinned stock and 20% lower than pinned stock, worst elapsed within 90% of unpinned stock worst, aggregate CPU at most 1.45× stock, and peak RSS at most 160 MiB. Select three mapped workers for margin on the tighter trace layout with less mapped memory than four.

Repeat using the exact staged and installed launcher. Check missing and unreadable inputs after a matching input, directories, invalid literals, no matches, and temporary-file cleanup. Preserve the previous EFI slot through the gated Clan switch.
